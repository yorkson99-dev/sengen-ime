// 川源雪牙 R7｜正式工廠 TextMap＋教育部索引的隔離唯讀重播。
// SPDX-License-Identifier: MulanPSL-2.0
//
// The caller supplies ONLY the repo's verified, publicly redistributable
// build assets. No production input client, personal corpus, POM, disk writes,
// word output or input keystroke instrumentation.
import Darwin
import Dispatch
import Foundation
import LexiconAssembly
import SengenPlatformContract
import SengenYukibaBridge
import TrieKit

private enum ReplayError: Error {
  case arguments
  case missingFactoryAsset
  case insufficientMoeIndex
  case invalidSourceRevision
}

@MainActor
private struct Replay {
  private enum Variant: CaseIterable, Equatable {
    case full, legacy, direct
  }

  private struct Observation {
    let result: YukibaR3Result
    let session: YukibaR3Session
    let micros: Double
  }

  private let facade: LXAssembly.LXFacade
  private let bridge: YukibaExistingLexiconBridge

  init(factoryURL: URL, moeURL: URL) throws {
    // Never load a user's custom phrases or the shared factory dictionary.
    let factoryData = try Data(contentsOf: factoryURL, options: [.mappedIfSafe])
    guard factoryData.count >= 512 * 1_024 else {
      throw ReplayError.missingFactoryAsset
    }
    let factory = FactoryDictionary()
    factory.trie = try VanguardTrie.TextMapTrie(data: factoryData)

    let moeData = try Data(contentsOf: moeURL, options: [.mappedIfSafe])
    try SengenMoeLexicon.load(data: moeData)
    // A tiny hand-written fixture must not be presented as a complete
    // supplementary MOE index. Expected packaged index: 1,822 entries.
    guard SengenMoeLexicon.entryCount >= 1_800 else {
      throw ReplayError.insufficientMoeIndex
    }

    // Async loading is a class setting, never an LXFacade instance property.
    // This detached executable runs in its own process, not the IME.
    LXAssembly.LXFacade.asyncLoadingUserData = false
    let isolated = LXAssembly.LXFacade(
      isCHS: false, locator: DisabledUserDataLocator(), factory: factory
    )
    isolated.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
      $0.isPhraseReplacementEnabled = false
      $0.partialMatchEnabled = false
    }
    self.facade = isolated
    self.bridge = YukibaExistingLexiconBridge(facade: isolated)
  }

  // Publicly authored phonetic probes, no user/private text and no semantic
  // gold labels. A few may have no complete path; fallback is an expected
  // measured category, NOT silently discarded.
  private static let probes: [[String]] = [
    ["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄚ", "ㄌㄧˇ", "ㄎㄢˋ"],
    ["ㄊㄚ", "ㄗㄞˋ", "ㄎㄢˋ", "ㄕㄨ", "ㄇㄚ"],
    ["ㄨㄛˇ", "ㄒㄧㄤˇ", "ㄗㄞˋ", "ㄕˋ", "ㄧˊ", "ㄘˋ"],
    ["ㄐㄧㄣ", "ㄊㄧㄢ", "ㄗㄞˋ", "ㄕˋ", "ㄧˊ", "ㄘˋ"],
    ["ㄉㄜ˙", "ㄉㄜˊ", "ㄉㄧˋ", "ㄗㄞˋ", "ㄗㄞˋ"],
    ["ㄍㄨㄤ", "ㄔㄤˇ", "ㄓㄨㄢ", "ㄢˋ", "ㄘㄜˋ", "ㄕˋ"],
    ["ㄖㄣˊ", "ㄍㄨㄥ", "ㄓˋ", "ㄋㄥˊ", "ㄕˋ", "ㄇㄛˊ", "ㄒㄧㄥˊ"],
    ["ㄕㄥ", "ㄏㄨㄛˊ", "ㄒㄧㄥˊ", "ㄔㄥˊ", "ㄓㄨㄥ", "ㄐㄧㄢ"],
    ["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄚ", "ㄌㄧˇ", "ㄎㄢˋ", "ㄕㄨ", "ㄐㄧㄣ", "ㄊㄧㄢ"],
    Array(repeating: "ㄓㄨㄥ", count: 12),
    Array(repeating: "ㄕˋ", count: 16),
    Array(repeating: "ㄗㄞˋ", count: 16),
  ]

  private static func percentile(_ values: [Double], _ pct: Int) -> Double {
    let values = values.sorted()
    guard !values.isEmpty else { return 0 }
    return values[((values.count - 1) * pct + 50) / 100]
  }

  private static func peakRSSBytes() -> Int64 {
    var data = rusage()
    guard getrusage(RUSAGE_SELF, &data) == 0 else { return -1 }
    return Int64(data.ru_maxrss)
  }

  private func sample(_ keys: [String], variant: Variant) -> Observation {
    var session = YukibaR3Session()
    if variant != .full {
      let old = Array(keys.dropLast())
      let prefix = YukibaReadingInput(generation: 1, syllables: old)!
      let ready = bridge.inspectIncrementally(
        session: &session, input: prefix,
        cursorSyllableOffset: old.count, mode: .experimentalShadow
      )
      precondition(ready.metrics.build == .full ||
                   ready.metrics.fallback == .latticeUnavailable,
                   "R7_PREFIX_INVALID")
      // A failed source snapshot is not a valid warm cache; the next query
      // must build fresh, so no incremental result is expected in that case.
    }
    let input = YukibaReadingInput(generation: 2, syllables: keys)!
    let start = DispatchTime.now().uptimeNanoseconds
    let out = bridge.inspectIncrementally(
      session: &session, input: input,
      cursorSyllableOffset: keys.count, mode: .experimentalShadow,
      strategy: variant == .direct ? .directEdgeReuse : .legacyRebuild
    )
    let ns = DispatchTime.now().uptimeNanoseconds - start
    return Observation(result: out, session: session,
                       micros: Double(ns) / 1_000)
  }

  func run() throws {
    let warmup = 12
    let samples = 80
    var fullMicros: [Double] = []
    var oldMicros: [Double] = []
    var directMicros: [Double] = []
    var fullQueries = 0
    var oldQueries = 0
    var directQueries = 0
    var allEquivalent = 0
    var fallbackCount = 0
    var maxEdges = 0
    let rssStart = Self.peakRSSBytes()

    for round in 0..<(warmup + samples) {
      for keys in Self.probes {
        let order: [Variant]
        switch round % 3 {
        case 0: order = [.full, .legacy, .direct]
        case 1: order = [.legacy, .direct, .full]
        default: order = [.direct, .full, .legacy]
        }
        var results = [Observation]()
        for variant in order {
          results.append(sample(keys, variant: variant))
        }
        let full = results[order.firstIndex(of: .full)!]
        let old = results[order.firstIndex(of: .legacy)!]
        let direct = results[order.firstIndex(of: .direct)!]

        // A matching final phrase alone is insufficient. Compare every
        // candidate edge ID, origin, score and order inside the R3 sessions.
        let comparisonOld = full.session.compareCachedLattice(to: old.session)
        let comparisonDirect = full.session.compareCachedLattice(to: direct.session)
        precondition(comparisonOld != .different &&
                     comparisonDirect != .different &&
                     comparisonOld == comparisonDirect,
                     "R7_CANDIDATE_LATTICE_MISMATCH")
        precondition(full.result.proposal == old.result.proposal &&
                     full.result.proposal == direct.result.proposal &&
                     full.result.route == old.result.route &&
                     full.result.route == direct.result.route &&
                     full.result.metrics.fallback == old.result.metrics.fallback &&
                     full.result.metrics.fallback == direct.result.metrics.fallback &&
                     full.result.metrics.candidateCount == old.result.metrics.candidateCount &&
                     full.result.metrics.candidateCount == direct.result.metrics.candidateCount,
                     "R7_PROPOSAL_OR_FALLBACK_MISMATCH")

        if round < warmup { continue }
        allEquivalent += 1
        if full.result.route == .homa { fallbackCount += 1 }
        maxEdges = max(maxEdges, full.result.metrics.candidateCount)
        fullQueries += full.result.metrics.queriedSpanCount
        oldQueries += old.result.metrics.queriedSpanCount
        directQueries += direct.result.metrics.queriedSpanCount
        fullMicros.append(full.micros)
        oldMicros.append(old.micros)
        directMicros.append(direct.micros)
      }
    }

    let rssEnd = Self.peakRSSBytes()
    precondition(allEquivalent == samples * Self.probes.count,
                 "R7_INCOMPLETE_SAMPLES")
    print("R7_FACTORY_REPLAY_NUMERIC " +
      "probes=\(Self.probes.count) triples=\(allEquivalent) equal=\(allEquivalent) " +
      "fallback=\(fallbackCount) maxEdges=\(maxEdges) " +
      "moeEntries=\(SengenMoeLexicon.entryCount) " +
      "fullQueries=\(fullQueries) legacyQueries=\(oldQueries) directQueries=\(directQueries) " +
      "fullP50us=\(Self.percentile(fullMicros, 50)) " +
      "fullP95us=\(Self.percentile(fullMicros, 95)) " +
      "fullP99us=\(Self.percentile(fullMicros, 99)) " +
      "legacyP50us=\(Self.percentile(oldMicros, 50)) " +
      "legacyP95us=\(Self.percentile(oldMicros, 95)) " +
      "legacyP99us=\(Self.percentile(oldMicros, 99)) " +
      "directP50us=\(Self.percentile(directMicros, 50)) " +
      "directP95us=\(Self.percentile(directMicros, 95)) " +
      "directP99us=\(Self.percentile(directMicros, 99)) " +
      "processPeakRSSBeforeBytes=\(rssStart) processPeakRSSAfterBytes=\(rssEnd)")

    // The 5% threshold is a candidate signal only. One microbenchmark run
    // cannot satisfy the actual Mac Release key-to-client performance gate.
    let oldP50 = Self.percentile(oldMicros, 50)
    let oldP95 = Self.percentile(oldMicros, 95)
    let directP50 = Self.percentile(directMicros, 50)
    let directP95 = Self.percentile(directMicros, 95)
    let signal = oldP50 > 0 && oldP95 > 0
      && directP50 <= oldP50 * 0.95
      && directP95 <= oldP95 * 0.95
    print("R7_RESEARCH_SPEED_SIGNAL positive=\(signal ? 1 : 0) " +
          "requiredSavingsPct=5 appReleaseGatePassed=0")

    // Confirm source-generation invalidation using the SAME real facade.
    // Do not read personal data, reload any private store or change scores.
    var session = YukibaR3Session()
    let sample = Self.probes[0]
    let before = YukibaReadingInput(generation: 1, syllables: sample)!
    _ = bridge.inspectIncrementally(
      session: &session, input: before,
      cursorSyllableOffset: sample.count, mode: .experimentalShadow
    )
    let revision = facade.sengenYukibaReadOnlyRevision
    facade.setOptions { $0.isSymbolEnabled.toggle() }
    guard revision != facade.sengenYukibaReadOnlyRevision else {
      throw ReplayError.invalidSourceRevision
    }
    let after = YukibaReadingInput(generation: 2, syllables: sample)!
    let revised = bridge.inspectIncrementally(
      session: &session, input: after,
      cursorSyllableOffset: sample.count, mode: .experimentalShadow,
      strategy: .directEdgeReuse
    )
    precondition(revised.metrics.build == .full &&
                 revised.metrics.invalidation == .lexiconChanged &&
                 revised.metrics.reusedSpanCount == 0,
                 "R7_SOURCE_REVISION_NOT_INVALIDATED")
    print("R7_SOURCE_INVALIDATION_NUMERIC checked=1 passed=1")
  }
}

@main
struct YukibaR7FactoryReplay {
  @MainActor
  static func main() throws {
    let args = CommandLine.arguments
    guard args.count == 3 else { throw ReplayError.arguments }
    let fixture = try Replay(
      factoryURL: URL(fileURLWithPath: args[1]),
      moeURL: URL(fileURLWithPath: args[2])
    )
    try fixture.run()
  }
}
