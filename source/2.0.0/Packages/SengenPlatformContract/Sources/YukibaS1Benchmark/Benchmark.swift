// 雪牙 S1：公開合成案例專用 Release 微基準，非正式輸入法延遲。
// SPDX-License-Identifier: MulanPSL-2.0
import Dispatch
import Foundation
import SengenPlatformContract
#if os(macOS)
import Darwin
#endif

@main
struct Benchmark {
  @inline(never) static func lmValue(_ model: YukibaS1CountModel,
                                   _ previous: String?, _ current: String) -> Double {
    model.signedDelta(previous: previous, current: current)
  }
  static func rssBytes() -> Int64 {
    #if os(macOS)
    var stats = rusage()
    getrusage(RUSAGE_SELF, &stats)
    return Int64(stats.ru_maxrss)
    #else
    return -1
    #endif
  }

  static func quantiles(_ values: [Double]) -> [String: Double] {
    let sorted = values.sorted()
    return Dictionary(uniqueKeysWithValues: [50, 95, 99].map {
      ("p\($0)_ns", sorted[(sorted.count - 1) * $0 / 100])
    })
  }

  static func measure(_ count: Int, _ body: () -> Void) -> [String: Double] {
    var durations = [Double]()
    durations.reserveCapacity(count)
    for _ in 0..<count {
      let before = DispatchTime.now().uptimeNanoseconds
      body()
      durations.append(Double(DispatchTime.now().uptimeNanoseconds - before))
    }
    return quantiles(durations)
  }

  static func main() throws {
    #if !os(macOS)
    throw NSError(domain: "S1_MAC_RELEASE_BENCHMARK_REQUIRED", code: 1)
    #endif

    let model = YukibaS1CountModel(
      unigramCounts: ["這": 60, "碗": 60, "晚": 60, "湯": 60],
      bigramCounts: [
        YukibaS1WordPair(previous: "碗", current: "湯"): 36,
      ]
    )!
    let decoder = YukibaS1Decoder(
      languageModel: model, weights: YukibaS1Weights()!
    )!
    let input = YukibaReadingInput(
      generation: 200, syllables: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"]
    )!

    let lookups: (Int, Int, [String]) -> [YukibaLexicalHit] = {
      _, _, reading in
      let entries: [(String, Double)]
      switch reading {
      case ["ㄓㄜˋ"]: entries = [("這", 0)]
      case ["ㄨㄢˇ"]: entries = [("晚", 0.4), ("碗", 0)]
      case ["ㄊㄤ"]: entries = [("湯", 0)]
      default: entries = []
      }
      return entries.map {
        YukibaLexicalHit(
          text: $0.0, syllables: reading, score: $0.1,
          origin: .factory
        )!
      }
    }

    let prepared = YukibaS1LatticeBuilder.prepare(
      input: input, decoder: decoder, lookupSpan: lookups
    )
    guard prepared.failure == .none, let lattice = prepared.lattice,
      decoder.analyze(lattice)?.path.text == "這碗湯"
    else { throw NSError(domain: "S1_EXPECTED_PATH_MISMATCH", code: 2) }
    let r2 = YukibaR2Decoder().decode(lattice)?.text
    guard r2 == "這晚湯" else {
      throw NSError(domain: "S1_BASELINE_NO_LONGER_COMPARABLE", code: 3)
    }
    let ablated = YukibaS1Decoder(languageModel: model,
      weights: YukibaS1Weights(ngram: 0, pos: 0)!)!
    guard ablated.decode(lattice)?.text == r2 else {
      throw NSError(domain: "S1_ABLATION_MISMATCH", code: 4)
    }
    let rescueModel = YukibaS1CountModel(
      unigramCounts: ["這": 100, "碗": 36, "晚": 100],
      bigramCounts: [.init(previous: "這", current: "碗"): 36])!
    let rescueDecoder = YukibaS1Decoder(languageModel: rescueModel, weights: YukibaS1Weights()!)!
    let rescueInput = YukibaReadingInput(generation: 201, syllables: ["ㄓㄜˋ", "ㄨㄢˇ"])!
    let rescueTarget = YukibaS1Target(start: 1, end: 2, text: "碗")!
    let common = ["晚", "本", "回", "這", "那", "我", "你", "個", "杯", "家", "一", "書"]
    let rescueLookup: (Int, Int, [String]) -> [YukibaLexicalHit] = { _, _, reading in
      if reading == ["ㄓㄜˋ"] {
        return [YukibaLexicalHit(text: "這", syllables: reading, score: 0, origin: .factory)!]
      }
      guard reading == ["ㄨㄢˇ"] else { return [] }
      return common.enumerated().map {
        YukibaLexicalHit(text: $0.element, syllables: reading,
                         score: 0.6 - Double($0.offset)*0.1, origin: .factory)!
      } + [YukibaLexicalHit(text: "碗", syllables: reading, score: -0.6, origin: .factory)!]
    }
    let noEvidence = YukibaS1LatticeBuilder.prepare(input: rescueInput,
      targets: [rescueTarget], lookupSpan: rescueLookup)
    let rescued = YukibaS1LatticeBuilder.prepare(input: rescueInput, decoder: rescueDecoder,
      targets: [rescueTarget], lookupSpan: rescueLookup)
    let r1Rescue = YukibaR1LatticeBuilder.build(input: rescueInput, lookupSpan: rescueLookup)!
    guard noEvidence.targetStatuses == [.prunedAfterSupply],
      !r1Rescue.edges.contains(where: { $0.text == "碗" }),
      rescued.targetStatuses == [.retained], rescued.metrics.scoreEvidencePromotions == 1,
      rescued.lattice.flatMap({ rescueDecoder.decode($0) })?.text == "這碗"
    else { throw NSError(domain: "S1_RESCUE_MISMATCH", code: 5) }

    var checksum = 0
    // No word/reading is printed or serialized. All fixtures are public and
    // project-authored, never B0 or any user's personal dictionary.
    let lmInputs: [(String?, String)] = [("碗", "湯"), ("碗", "晚"), (nil, "湯"), ("晚", "湯")]
    for i in 0..<300 {
      if lmValue(model, lmInputs[i % 4].0, lmInputs[i % 4].1) != 0 { checksum += 1 }
      checksum += decoder.analyze(lattice)?.path.edgeIDs.count ?? 0
      checksum += YukibaS1LatticeBuilder.prepare(
        input: input, decoder: decoder, lookupSpan: lookups
      ).metrics.candidatesRetained
      checksum += YukibaS1LatticeBuilder.prepare(input: rescueInput, decoder: rescueDecoder,
        lookupSpan: rescueLookup).metrics.candidatesRetained
    }

    var lmIteration = 0, positive = 0, negative = 0, zero = 0
    let lm = measure(10_000) {
      let pair = lmInputs[lmIteration % 4]
      let value = lmValue(model, pair.0, pair.1)
      if value > 0 { positive += 1 } else if value < 0 { negative += 1 } else { zero += 1 }
      checksum += 1; lmIteration += 1
    }
    var decodeSuccesses = 0, prepareSuccesses = 0, pairedSuccesses = 0, overflowSuccesses = 0
    let decode = measure(2_000) {
      if decoder.analyze(lattice)?.path.text == "這碗湯" { decodeSuccesses += 1; checksum += 1 }
    }
    let latticePrepare = measure(2_000) {
      let snapshot = YukibaS1LatticeBuilder.prepare(
        input: input, decoder: decoder, lookupSpan: lookups
      )
      if snapshot.failure == .none && snapshot.metrics.candidatesRetained == 4 {
        prepareSuccesses += 1; checksum += 1
      }
    }
    let paired = measure(2_000) {
      let snapshot = YukibaS1LatticeBuilder.prepare(
        input: input, decoder: decoder, lookupSpan: lookups
      )
      if let graph = snapshot.lattice,
        decoder.analyze(graph)?.path.text == "這碗湯" {
        pairedSuccesses += 1; checksum += 1
      }
    }
    let overflowPipeline = measure(2_000) {
      let snapshot = YukibaS1LatticeBuilder.prepare(input: rescueInput, decoder: rescueDecoder,
        lookupSpan: rescueLookup)
      if let graph = snapshot.lattice, snapshot.metrics.scoreEvidencePromotions == 1,
        rescueDecoder.decode(graph)?.text == "這碗" { overflowSuccesses += 1; checksum += 1 }
    }
    guard [decodeSuccesses, prepareSuccesses, pairedSuccesses, overflowSuccesses]
      .allSatisfy({ $0 == 2_000 }) else {
      throw NSError(domain: "S1_REPEATED_WORKLOAD_MISMATCH", code: 6)
    }
    let clock = measure(10_000) { checksum += 1 }

    let report: [String: Any] = [
      "schema": 1,
      "kind": "S1_SYNTHETIC_RELEASE_RESEARCH_COST_NOT_APP_LATENCY",
      "model_words": model.knownWordCount,
      "model_pairs": model.knownPairCount,
      "source_spans": prepared.metrics.spansQueried,
      "source_candidates": prepared.metrics.candidatesSupplied,
      "retained_candidates": prepared.metrics.candidatesRetained,
      "r2_is_incorrect_fixture": r2 == "這晚湯",
      "s1_corrected_fixture": true,
      "research_max_states": decoder.maximumStatesPerBoundary,
      "research_max_transitions": decoder.maximumEvaluatedTransitions,
      "warmup_iterations": 300,
      "single_lm_samples": 10_000,
      "lm_positive_samples": positive,
      "lm_negative_samples": negative,
      "lm_zero_samples": zero,
      "decode_samples": 2_000,
      "prepare_samples": 2_000,
      "paired_samples": 2_000,
      "overflow_samples": 2_000,
      "decode_successes": decodeSuccesses,
      "prepare_successes": prepareSuccesses,
      "paired_successes": pairedSuccesses,
      "overflow_successes": overflowSuccesses,
      "ablation_matches_r2": true,
      "r1_rescue_target_pruned": true,
      "no_evidence_target_pruned": true,
      "s1_rescue_target_chosen": true,
      "rescue_promotions": rescued.metrics.scoreEvidencePromotions,
      "overflow_retention_and_decode": overflowPipeline,
      "clock_and_closure_overhead": clock,
      "signed_lm": lm,
      "bounded_path_decoder": decode,
      "retention_and_lattice": latticePrepare,
      "paired_retention_and_decode": paired,
      "process_peak_rss_bytes": rssBytes(),
      "checksum": checksum,
    ]
    let data = try JSONSerialization.data(
      withJSONObject: report, options: [.sortedKeys]
    )
    print(String(decoding: data, as: UTF8.self))
  }
}
