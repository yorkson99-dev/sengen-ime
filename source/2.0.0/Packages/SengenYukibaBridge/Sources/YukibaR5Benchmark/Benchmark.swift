// 川源雪牙 R5｜真實 LXFacade 查詢管線的唯讀研究量測。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Deliberately uses a dedicated in-memory factory and a bounded, public,
// generated test lexicon. Never opens personal dictionary files. Numeric-only
// output: never print candidate strings, readings, user phrases, or snapshots.
// This measures the detached bridge, NOT InputMethodKit key-to-client latency.

import Darwin
import Dispatch
import Foundation
import LexiconAssembly
import SengenPlatformContract
import SengenYukibaBridge

@main
struct YukibaR5Benchmark {
  private struct Sample {
    let microseconds: Double
    let result: YukibaR3Result
  }

  private enum Variant: CaseIterable, Equatable {
    case full, legacy, direct
  }

  private static let cases: [[String]] = [
    ["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄚ", "ㄌㄧˇ", "ㄎㄢˋ"],
    ["ㄊㄚ", "ㄗㄞˋ", "ㄎㄢˋ", "ㄕㄨ", "ㄇㄚ"],
    ["ㄨㄛˇ", "ㄒㄧㄤˇ", "ㄗㄞˋ", "ㄕˋ", "ㄧˊ", "ㄘˋ"],
    ["ㄘㄜˋ", "ㄕˋ", "ㄐㄧㄢˋ", "ㄐㄧㄣ", "ㄊㄧㄢ"],
    ["ㄐㄧㄣ", "ㄊㄧㄢ", "ㄗㄞˋ", "ㄕˋ", "ㄧˊ", "ㄘˋ"],
    ["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄚ", "ㄌㄧˇ", "ㄎㄢˋ", "ㄕㄨ"],
  ]

  /// In-memory fixtures exercise genuine LXFacade/Homa gram construction and
  /// MOE merging. They are NOT the full deployed factory or 1,822-entry MOE
  /// supplement, nor are they a natural-language quality benchmark.
  @MainActor
  private static func setupSource() throws -> LXAssembly.LXFacade {
    let entries: [([String], String)] = [
      (["ㄨㄛˇ"], "我"), (["ㄊㄚ"], "他"),
      (["ㄗㄞˋ"], "在"), (["ㄗㄞˋ"], "再"),
      (["ㄐㄧㄚ"], "家"), (["ㄌㄧˇ"], "裡"),
      (["ㄎㄢˋ"], "看"), (["ㄕㄨ"], "書"), (["ㄇㄚ"], "嗎"),
      (["ㄒㄧㄤˇ"], "想"), (["ㄕˋ"], "是"),
      (["ㄕˋ"], "試"), (["ㄕˋ"], "事"),
      (["ㄧˊ"], "一"), (["ㄘˋ"], "次"),
      (["ㄘㄜˋ"], "測"), (["ㄘㄜˋ"], "策"),
      (["ㄐㄧㄢˋ"], "件"), (["ㄐㄧㄣ"], "今"),
      (["ㄊㄧㄢ"], "天"),
      (["ㄨㄛˇ", "ㄗㄞˋ"], "我在"),
      (["ㄐㄧㄚ", "ㄌㄧˇ"], "家裡"),
      (["ㄎㄢˋ", "ㄕㄨ"], "看書"),
      (["ㄕˋ", "ㄧˊ", "ㄘˋ"], "試一次"),
      (["ㄐㄧㄣ", "ㄊㄧㄢ"], "今天"),
      (["ㄘㄜˋ", "ㄕˋ"], "測試"),
      (["ㄘㄜˋ", "ㄕˋ", "ㄐㄧㄢˋ"], "測試件"),
      (["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄚ", "ㄌㄧˇ"], "我在家裡"),
      (["ㄊㄚ", "ㄗㄞˋ", "ㄎㄢˋ", "ㄕㄨ"], "他在看書"),
      (["ㄨㄛˇ", "ㄒㄧㄤˇ", "ㄗㄞˋ", "ㄕˋ", "ㄧˊ", "ㄘˋ"], "我想再試一次"),
    ]
    let source = entries.map {
      $0.0.joined(separator: "-") + "\t" + $0.1
    }.joined(separator: "\n") + "\n"
    try SengenMoeLexicon.load(data: Data(source.utf8))
    // Static loading mode is process-scoped; set it before constructing the
    // isolated facade. A disabled locator forbids touching real user files.
    LXAssembly.LXFacade.asyncLoadingUserData = false
    let facade = LXAssembly.LXFacade(
      isCHS: false, locator: DisabledUserDataLocator(), factory: .init()
    )
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    return facade
  }

  private static func percentile(_ values: [Double], _ percent: Int) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    return sorted[((sorted.count - 1) * percent + 50) / 100]
  }

  // Darwin's ru_maxrss is the PROCESS peak resident size in bytes.
  // It cannot isolate the incremental cache's allocations or App RSS.
  private static func peakResidentBytes() -> Int64 {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return -1 }
    return Int64(usage.ru_maxrss)
  }

  @MainActor
  private static func evaluate(
    bridge: YukibaExistingLexiconBridge,
    syllables: [String],
    variant: Variant
  ) -> Sample {
    var session = YukibaR3Session()
    let short = Array(syllables.dropLast())
    if variant != .full {
      let prefix = YukibaReadingInput(generation: 1, syllables: short)!
      let warm = bridge.inspectIncrementally(
        session: &session, input: prefix,
        cursorSyllableOffset: short.count, mode: .experimentalShadow
      )
      precondition(warm.metrics.build == .full)
    }
    let next = YukibaReadingInput(generation: 2, syllables: syllables)!
    let start = DispatchTime.now().uptimeNanoseconds
    let result = bridge.inspectIncrementally(
      session: &session, input: next,
      cursorSyllableOffset: syllables.count, mode: .experimentalShadow,
      strategy: variant == .direct ? .directEdgeReuse : .legacyRebuild
    )
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    return Sample(microseconds: Double(elapsed) / 1_000, result: result)
  }

  @MainActor
  static func main() throws {
    let facade = try setupSource()
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    let warmupRounds = 20
    let measurementRounds = 150
    var fullTimes: [Double] = []
    var legacyTimes: [Double] = []
    var directTimes: [Double] = []
    var fullQueries = 0
    var legacyQueries = 0
    var directQueries = 0
    var equalPairs = 0
    var fullFallbacks = 0
    var maxEdges = 0
    let rssBefore = peakResidentBytes()

    for round in 0..<(warmupRounds + measurementRounds) {
      for keys in cases {
        // Rotate order across three strategies to reduce systematic cache
        // warmth bias; each result times the same detached bridge call.
        let order: [Variant]
        switch round % 3 {
        case 0: order = [.full, .legacy, .direct]
        case 1: order = [.legacy, .direct, .full]
        default: order = [.direct, .full, .legacy]
        }
        var measurements = [Sample]()
        for variant in order {
          measurements.append(evaluate(bridge: bridge,
                                       syllables: keys, variant: variant))
        }
        let full = measurements[order.firstIndex(of: .full)!]
        let legacy = measurements[order.firstIndex(of: .legacy)!]
        let direct = measurements[order.firstIndex(of: .direct)!]
        precondition(full.result.proposal == legacy.result.proposal)
        precondition(full.result.proposal == direct.result.proposal)
        precondition(full.result.route == legacy.result.route)
        precondition(full.result.route == direct.result.route)
        precondition(full.result.metrics.candidateCount ==
                     legacy.result.metrics.candidateCount)
        precondition(full.result.metrics.candidateCount ==
                     direct.result.metrics.candidateCount)
        precondition(full.result.metrics.build == .full)
        precondition(legacy.result.metrics.build == .incremental)
        precondition(direct.result.metrics.build == .incremental)
        precondition(legacy.result.metrics.queriedSpanCount ==
                     direct.result.metrics.queriedSpanCount)
        precondition(legacy.result.metrics.reusedSpanCount ==
                     direct.result.metrics.reusedSpanCount)
        precondition(full.result.metrics.queriedSpanCount ==
                     keys.count * (keys.count + 1) / 2)
        precondition(legacy.result.metrics.queriedSpanCount == keys.count)
        if round < warmupRounds { continue }
        equalPairs += 1
        if full.result.proposal == nil { fullFallbacks += 1 }
        fullTimes.append(full.microseconds)
        legacyTimes.append(legacy.microseconds)
        directTimes.append(direct.microseconds)
        fullQueries += full.result.metrics.queriedSpanCount
        legacyQueries += legacy.result.metrics.queriedSpanCount
        directQueries += direct.result.metrics.queriedSpanCount
        maxEdges = max(maxEdges, full.result.metrics.candidateCount)
      }
    }
    let rssAfter = peakResidentBytes()
    precondition(equalPairs == measurementRounds * cases.count)
    precondition(legacyQueries == directQueries)
    // Only scalar values. Do not log any candidate or user-provided text.
    print("YUKIBA_R6_LXFACADE_AB " +
          "cases=\(cases.count) triples=\(equalPairs) equal=\(equalPairs) " +
          "fallback=\(fullFallbacks) fullQueries=\(fullQueries) " +
          "legacyQueries=\(legacyQueries) directQueries=\(directQueries) " +
          "maxEdges=\(maxEdges) " +
          "fullP50us=\(percentile(fullTimes, 50)) " +
          "fullP95us=\(percentile(fullTimes, 95)) " +
          "fullP99us=\(percentile(fullTimes, 99)) " +
          "legacyP50us=\(percentile(legacyTimes, 50)) " +
          "legacyP95us=\(percentile(legacyTimes, 95)) " +
          "legacyP99us=\(percentile(legacyTimes, 99)) " +
          "directP50us=\(percentile(directTimes, 50)) " +
          "directP95us=\(percentile(directTimes, 95)) " +
          "directP99us=\(percentile(directTimes, 99)) " +
          "peakRSSBeforeBytes=\(rssBefore) peakRSSAfterBytes=\(rssAfter)")
  }
}
