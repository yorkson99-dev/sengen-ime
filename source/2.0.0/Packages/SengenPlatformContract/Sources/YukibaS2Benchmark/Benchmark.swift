// 雪牙 S2：4-state finite syntax research-only Release cost on public synthetic data.
// SPDX-License-Identifier: MulanPSL-2.0
import Dispatch
import Foundation
import SengenPlatformContract
#if os(macOS)
import Darwin
#endif

@main
struct Benchmark {
  static func peakRSS() -> Int64 {
    #if os(macOS)
    var stats = rusage()
    getrusage(RUSAGE_SELF, &stats)
    return Int64(stats.ru_maxrss)
    #else
    return -1
    #endif
  }

  static func quantiles(_ samples: [Double]) -> [String: Double] {
    let sorted = samples.sorted()
    return Dictionary(uniqueKeysWithValues: [50, 95, 99].map {
      ("p\($0)_ns", sorted[(sorted.count - 1) * $0 / 100])
    })
  }

  static func measure(_ count: Int, body: () -> Void) -> [String: Double] {
    var durations = [Double]()
    durations.reserveCapacity(count)
    for _ in 0..<count {
      let before = DispatchTime.now().uptimeNanoseconds
      body()
      durations.append(Double(DispatchTime.now().uptimeNanoseconds - before))
    }
    return quantiles(durations)
  }

  // Keep the transition call observable across the module boundary; rotate
  // states and POS inputs so Release cannot fold a constant completion.
  @inline(never)
  static func transition(_ model: YukibaS2FiniteSyntaxModel, _ state: YukibaS2SyntaxState,
                         _ tag: YukibaS0POS?) -> YukibaS2SyntaxStep {
    model.advance(from: state, currentPOS: tag)
  }

  static func main() throws {
    #if !os(macOS)
    throw NSError(domain: "S2_RESEARCH_MAC_REQUIRED", code: 1)
    #endif
    let input = YukibaReadingInput(
      generation: 202, syllables: ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"]
    )!
    let sources: (Int, Int, [String]) -> [YukibaLexicalHit] = {
      _, _, reading in
      let entry: (String, Double)?
      switch reading {
      case ["ㄓㄜˋ"]: entry = ("這", 0)
      case ["ㄧ"]: entry = ("一", 0)
      case ["ㄨㄢˇ"]: entry = ("碗", 0)
      case ["ㄊㄤ"]: entry = ("湯", 0)
      case ["ㄓㄜˋ", "ㄧ"]: entry = ("這一", 0.2)
      default: entry = nil
      }
      guard let entry else { return [] }
      return [YukibaLexicalHit(
        text: entry.0, syllables: reading, score: entry.1,
        origin: .factory
      )!]
    }
    let weights = YukibaS1Weights(lexical: 1, ngram: 0, pos: 0)!
    let plain = YukibaS1Decoder(weights: weights)!
    let model = YukibaS2FiniteSyntaxModel(
      completedNominalPhraseBonus: 1.5
    )!
    let finite = YukibaS1Decoder(
      syntaxModel: model, weights: weights
    )!
    let prepared = YukibaS1LatticeBuilder.prepare(
      input: input, lookupSpan: sources
    )
    guard prepared.failure == .none, let lattice = prepared.lattice,
      let baseline = plain.analyze(lattice),
      let corrected = finite.analyze(lattice),
      baseline.trace.syntaxCompletion == 0,
      corrected.trace.syntaxCompletion == 1.5,
      baseline.path.edgeIDs != corrected.path.edgeIDs,
      corrected.path.text == "這一碗湯",
      corrected.trace.exactWithinLattice
    else { throw NSError(domain: "S2_SYNTHETIC_EXPECTATION_FAILED", code: 2) }

    var checksum = 0
    for _ in 0..<300 {
      checksum &+= plain.analyze(lattice)?.path.edgeIDs.count ?? 0
      checksum &+= finite.analyze(lattice)?.syntaxStates.count ?? 0
    }
    var score = 0.0
    var transitionIndex = 0
    let transitionStates = YukibaS2SyntaxState.allCases
    let transitionTags: [YukibaS0POS?] = [.determiner, .numeral, .classifier, .noun, nil]
    // Warm each phase (including preparation), not only the two decoders.
    for i in 0..<300 {
      checksum &+= transition(model, transitionStates[i % 4], transitionTags[i % 5]).next.rawValue.count
      let source = YukibaS1LatticeBuilder.prepare(input: input, decoder: finite, lookupSpan: sources)
      guard let graph = source.lattice, finite.analyze(graph) != nil else {
        throw NSError(domain: "S2_WARMUP_FAILED", code: 4)
      }
    }
    var plainSuccess = 0, finiteSuccess = 0
    let stateTransition = measure(10_000) {
      let d = transition(model, transitionStates[transitionIndex % 4], transitionTags[transitionIndex % 5])
      transitionIndex += 1
      score += d.score
      checksum &+= d.next.rawValue.count
    }
    let noSyntax = measure(2_000) {
      if let result = plain.analyze(lattice), result.path == baseline.path,
        result.trace == baseline.trace {
        checksum &+= result.path.edgeIDs.count; plainSuccess += 1
      }
    }
    let withSyntax = measure(2_000) {
      guard let result = finite.analyze(lattice),
        result.path == corrected.path, result.trace == corrected.trace
      else { return }
      checksum &+= result.path.edgeIDs.count
      finiteSuccess += 1
    }
    var pairedSuccess = 0
    let paired = measure(2_000) {
      let source = YukibaS1LatticeBuilder.prepare(
        input: input, decoder: finite, lookupSpan: sources
      )
      if let graph = source.lattice,
        let result = finite.analyze(graph),
        result.path == corrected.path, result.trace == corrected.trace {
        checksum &+= result.path.edgeIDs.count
        pairedSuccess += 1
      }
    }
    guard plainSuccess == 2_000, finiteSuccess == 2_000, pairedSuccess == 2_000, transitionIndex == 10_000, checksum > 0, score == 750 else {
      throw NSError(domain: "S2_RESEARCH_MEASUREMENT_INCOMPLETE", code: 3)
    }
    let overhead = measure(10_000) { checksum &+= 1 }
    let report: [String: Any] = [
      "schema": 1,
      "kind": "S2_FINITE_SYNTAX_SYNTHETIC_RELEASE_NOT_APP_LATENCY",
      "finite_state_count": YukibaS2SyntaxState.allCases.count,
      "synthetic_sentence_syllables": input.syllables.count,
      "candidate_edges": lattice.edges.count,
      "baseline_syntax_disabled": baseline.trace.syntaxCompletion == 0,
      "synthetic_syntax_gain": corrected.trace.syntaxCompletion,
      "baseline_uses_other_segmentation": baseline.path.edgeIDs != corrected.path.edgeIDs,
      "warmup": 300,
      "transition_samples": 10_000,
      "decode_samples": 2_000,
      "paired_samples": 2_000,
      "paired_successes": pairedSuccess,
      "plain_successes": plainSuccess,
      "finite_successes": finiteSuccess,
      "transition_successes": transitionIndex,
      "transition_score_checksum": score,
      "s1_retained_states": baseline.trace.retainedStates,
      "s2_retained_states": corrected.trace.retainedStates,
      "s1_transitions": baseline.trace.transitionsEvaluated,
      "s2_transitions": corrected.trace.transitionsEvaluated,
      "s1_peak_boundary_states": baseline.trace.maximumBoundaryStates,
      "s2_peak_boundary_states": corrected.trace.maximumBoundaryStates,
      "finite_transition": stateTransition,
      "s1_without_syntax": noSyntax,
      "s2_with_syntax": withSyntax,
      "s2_retention_and_decode": paired,
      "clock_overhead": overhead,
      "process_peak_rss_bytes": peakRSS(),
      "checksum": checksum,
    ]
    let bytes = try JSONSerialization.data(
      withJSONObject: report, options: [.sortedKeys]
    )
    print(String(decoding: bytes, as: UTF8.self))
  }
}
