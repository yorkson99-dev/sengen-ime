// 雪牙 S3：自編合成語義搭配研究 Release 成本，非 App 逐鍵延遲。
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
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int64(usage.ru_maxrss)
    #else
    return -1
    #endif
  }

  static func percentiles(_ data: [Double]) -> [String: Double] {
    let ordered = data.sorted()
    return Dictionary(uniqueKeysWithValues: [50, 95, 99].map {
      ("p\($0)_ns", ordered[(ordered.count - 1) * $0 / 100])
    })
  }

  static func measure(_ samples: Int, _ work: () -> Void) -> [String: Double] {
    var taken = [Double]()
    taken.reserveCapacity(samples)
    for _ in 0..<samples {
      let start = DispatchTime.now().uptimeNanoseconds
      work()
      taken.append(Double(DispatchTime.now().uptimeNanoseconds - start))
    }
    return percentiles(taken)
  }

  @inline(never) static func relationScore(
    _ model: YukibaS3SemanticModel, _ tag: YukibaS3SemanticTag
  ) -> Double {
    model.score(previous: .authorityAction, current: tag)
  }

  static func main() throws {
    #if !os(macOS)
    throw NSError(domain: "S3_MAC_RELEASE_REQUIRED", code: 1)
    #endif

    let input = YukibaReadingInput(
      generation: 303, syllables: ["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"]
    )!
    let supplier: (Int, Int, [String]) -> [YukibaLexicalHit] = {
      _, _, reading in
      let entries: [(String, Double)]
      if reading == ["ㄒㄧㄥˊ", "ㄕˇ"] {
        entries = [("行駛", 0.5), ("行使", 0)]
      } else if reading == ["ㄑㄩㄢˊ", "ㄌㄧˋ"] {
        entries = [("權力", 0)]
      } else {
        entries = []
      }
      return entries.map {
        YukibaLexicalHit(
          text: $0.0, syllables: reading,
          score: $0.1, origin: .factory
        )!
      }
    }

    let model = YukibaS3SemanticModel.pilot
    let weights = YukibaS1Weights(lexical: 1, ngram: 0, pos: 0)!
    let plain = YukibaS1Decoder(weights: weights)!
    let semantic = YukibaS1Decoder(
      semanticModel: model, weights: weights
    )!
    let prepared = YukibaS1LatticeBuilder.prepare(
      input: input, lookupSpan: supplier
    )
    guard prepared.failure == .none, let graph = prepared.lattice,
      let original = plain.analyze(graph),
      let selected = semantic.analyze(graph),
      original.path.text == "行駛權力",
      selected.path.text == "行使權力",
      selected.trace.semanticSelection == 1.5,
      selected.trace.exactWithinLattice
    else { throw NSError(domain: "S3_SYNTHETIC_BASELINE_FAILED", code: 2) }

    let rescueInput = YukibaReadingInput(
      generation: 304, syllables: ["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"]
    )!
    let baselineSurfaces = [
      "晚", "本", "回", "這", "那", "我",
      "你", "個", "杯", "家", "一", "書",
    ]
    let rescueSupplier: (Int, Int, [String]) -> [YukibaLexicalHit] = {
      _, _, reading in
      if reading == ["ㄒㄧㄥˊ", "ㄕˇ"] {
        return [YukibaLexicalHit(
          text: "行使", syllables: reading, score: 0, origin: .factory
        )!]
      }
      if reading == ["ㄑㄩㄢˊ", "ㄌㄧˋ"] {
        let candidates = baselineSurfaces.enumerated().map {
          YukibaLexicalHit(
            text: $0.element, syllables: reading,
            score: 0.6 - Double($0.offset) * 0.1, origin: .factory
          )!
        }
        return candidates + [YukibaLexicalHit(
          text: "權力", syllables: reading,
          score: -0.6, origin: .factory
        )!]
      }
      return []
    }
    let oldPrepared = YukibaS1LatticeBuilder.prepare(
      input: rescueInput, lookupSpan: rescueSupplier
    )
    let rescuePrepared = YukibaS1LatticeBuilder.prepare(
      input: rescueInput, decoder: semantic, lookupSpan: rescueSupplier
    )
    guard oldPrepared.failure == .none,
      oldPrepared.lattice?.edges.contains(where: { $0.text == "權力" }) == false,
      rescuePrepared.failure == .none,
      rescuePrepared.metrics.scoreEvidencePromotions == 1,
      let rescuedLattice = rescuePrepared.lattice,
      let rescued = semantic.analyze(rescuedLattice),
      rescued.path.text == "行使權力"
    else { throw NSError(domain: "S3_RESCUE_CONTRACT_FAILED", code: 3) }

    var checksum = 0
    var successes = [0, 0, 0, 0]
    let classes: [YukibaS3SemanticTag] = [
      .authorityObject, .roadwayObject, .protectedInterestObject
    ]
    var iteration = 0
    for _ in 0..<300 {
      checksum &+= plain.analyze(graph)?.path.edgeIDs.count ?? 0
      checksum &+= semantic.analyze(graph)?.chosenSemantic.count ?? 0
      checksum &+= semantic.analyze(rescuedLattice)?.path.edgeIDs.count ?? 0
      checksum &+= YukibaS1LatticeBuilder.prepare(
        input: input, decoder: semantic, lookupSpan: supplier
      ).metrics.candidatesRetained
    }
    // Warm the full rescue preparation too, not only its already-built DP.
    for i in 0..<300 {
      checksum &+= Int(relationScore(model, classes[i % classes.count]) * 2)
      let source = YukibaS1LatticeBuilder.prepare(input: rescueInput, decoder: semantic, lookupSpan: rescueSupplier)
      guard let lattice = source.lattice, semantic.analyze(lattice) == rescued else {
        throw NSError(domain: "S3_RESCUE_WARMUP_FAILED", code: 5)
      }
    }
    var relationCounts = [0, 0, 0]
    var scoreSum = 0.0
    let relation = measure(10_000) {
      let value = relationScore(model, classes[iteration % classes.count])
      scoreSum += value
      relationCounts[value > 0 ? 0 : (value < 0 ? 1 : 2)] += 1
      iteration &+= 1
    }
    let baseline = measure(2_000) {
      if let path = plain.analyze(graph), path == original {
        successes[0] += 1
        checksum &+= path.path.edgeIDs.count
      }
    }
    let semanticDP = measure(2_000) {
      if let result = semantic.analyze(graph),
        result == selected {
        successes[1] += 1
        checksum &+= result.chosenSemantic.count
      }
    }
    let paired = measure(2_000) {
      let lattice = YukibaS1LatticeBuilder.prepare(
        input: input, decoder: semantic, lookupSpan: supplier
      )
      if let graph = lattice.lattice, lattice.failure == .none,
        let result = semantic.analyze(graph),
        result == selected {
        successes[2] += 1
        checksum &+= result.path.edgeIDs.count
      }
    }
    let rescue = measure(2_000) {
      let candidate = YukibaS1LatticeBuilder.prepare(
        input: rescueInput, decoder: semantic, lookupSpan: rescueSupplier
      )
      if let graph = candidate.lattice,
        candidate.metrics.scoreEvidencePromotions == 1,
        semantic.analyze(graph) == rescued {
        successes[3] += 1
        checksum &+= graph.edges.count
      }
    }
    guard successes == [2_000, 2_000, 2_000, 2_000],
      checksum > 0, scoreSum == 3334.5, relationCounts == [3334, 3333, 3333] else {
      throw NSError(domain: "S3_INCOMPLETE_RELEASE_RECEIPTS", code: 4)
    }
    let overhead = measure(10_000) { checksum &+= 1 }

    let report: [String: Any] = [
      "schema": 1,
      "kind": "S3_SYNTHETIC_SEMANTIC_RELEASE_MODULE_COST_NOT_APP_LATENCY",
      "known_words": model.knownWordCount,
      "semantic_relations": model.relationCount,
      "baseline_words": original.path.edgeIDs.count,
      "semantic_selected_words": selected.path.edgeIDs.count,
      "base_path_is_wrong_for_fixture": original.path.text == "行駛權力",
      "semantic_path_is_expected": selected.path.text == "行使權力",
      "rescued_path_is_expected": true,
      "rescued_candidate_promotions": rescuePrepared.metrics.scoreEvidencePromotions,
      "warmup": 300,
      "relation_samples": 10_000,
      "decode_samples": 2_000,
      "paired_samples": 2_000,
      "successes": successes,
      "relation_counts": relationCounts,
      "relation_score_sum": scoreSum,
      "s1_states": original.trace.retainedStates,
      "s3_states": selected.trace.retainedStates,
      "s1_peak_states": original.trace.maximumBoundaryStates,
      "s3_peak_states": selected.trace.maximumBoundaryStates,
      "s1_transitions": original.trace.transitionsEvaluated,
      "s3_transitions": selected.trace.transitionsEvaluated,
      "rescue_states": rescued.trace.retainedStates,
      "rescue_peak_states": rescued.trace.maximumBoundaryStates,
      "rescue_transitions": rescued.trace.transitionsEvaluated,
      "relation": relation,
      "s1_without_semantics": baseline,
      "s3_semantic_dp": semanticDP,
      "s3_retention_and_decode": paired,
      "s3_rescue_and_decode": rescue,
      "clock_overhead": overhead,
      "rss_peak_bytes": peakRSS(),
      "checksum": checksum,
    ]
    let bytes = try JSONSerialization.data(
      withJSONObject: report, options: [.sortedKeys]
    )
    print(String(decoding: bytes, as: UTF8.self))
  }
}
