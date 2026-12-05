// 雪牙 R8：純研究用完整詞庫多輪分層比較。不輸出任何候選字或音碼。
// SPDX-License-Identifier: MulanPSL-2.0
import Darwin
import Dispatch
import Foundation
import LexiconAssembly
import SengenPlatformContract
import SengenYukibaBridge
import TrieKit

private enum R8Failure: Error { case arguments, factory, moe, probes }

private struct Probe {
  let group: String
  let previous: [String]
  let target: [String]
}

private enum Corpus {
  static let baseline: [[String]] = [
    ["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄚ", "ㄌㄧˇ", "ㄎㄢˋ"],
    ["ㄊㄚ", "ㄗㄞˋ", "ㄎㄢˋ", "ㄕㄨ", "ㄇㄚ"],
    ["ㄨㄛˇ", "ㄒㄧㄤˇ", "ㄗㄞˋ", "ㄕˋ", "ㄧˊ", "ㄘˋ"],
    ["ㄐㄧㄣ", "ㄊㄧㄢ", "ㄗㄞˋ", "ㄕˋ", "ㄧˊ", "ㄘˋ"],
    ["ㄉㄜ˙", "ㄉㄜˊ", "ㄉㄧˋ", "ㄗㄞˋ", "ㄗㄞˋ"],
    ["ㄍㄨㄤ", "ㄔㄤˇ", "ㄓㄨㄢ", "ㄢˋ", "ㄘㄜˋ", "ㄕˋ"],
    ["ㄖㄣˊ", "ㄍㄨㄥ", "ㄓˋ", "ㄋㄥˊ", "ㄕˋ", "ㄇㄛˊ", "ㄒㄧㄥˊ"],
    ["ㄕㄥ", "ㄏㄨㄛˊ", "ㄒㄧㄥˊ", "ㄔㄥˊ", "ㄓㄨㄥ", "ㄐㄧㄢ"]
  ]
  static let stress: [[String]] = [
    Array(repeating: "ㄓㄨㄥ", count: 12),
    Array(repeating: "ㄕˋ", count: 16),
    Array(repeating: "ㄗㄞˋ", count: 16),
    Array(repeating: "ㄉㄜ˙", count: 14),
    Array(repeating: "ㄧˋ", count: 15),
    Array(repeating: "ㄋㄩㄝˋ", count: 12),
    Array(repeating: "ㄌㄧˇ", count: 10)
  ]

  static func probes(moe data: Data) throws -> [Probe] {
    guard let text = String(data: data, encoding: .utf8) else { throw R8Failure.moe }
    var documented = [[String]]()
    for line in text.split(separator: "\n") {
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
      guard parts.count == 2 else { throw R8Failure.moe }
      let keys = parts[0].split(separator: "-", omittingEmptySubsequences: false).map(String.init)
      guard (1...10).contains(keys.count), parts[1].count == keys.count,
        keys.allSatisfy({ !$0.isEmpty }) else { throw R8Failure.moe }
      documented.append(keys)
    }
    guard documented.count >= 1_800 else { throw R8Failure.moe }

    var results = [Probe]()
    var seen = Set<String>()
    func insert(_ target: [String], category: String) {
      guard (2...16).contains(target.count) else { return }
      let variants: [(String, [String])] = [
        ("append", Array(target.dropLast())),
        ("delete", target + ["ㄕˋ"])
      ]
      for (edit, previous) in variants where (1...16).contains(previous.count) {
        let group = category + "_" + edit
        let signature = group + "/" + target.joined(separator: "-")
        guard seen.insert(signature).inserted else { continue }
        results.append(Probe(group: group, previous: previous, target: target))
      }
    }
    for keys in baseline { insert(keys, category: "baseline") }
    for keys in stress { insert(keys, category: "stress") }

    // Fixed quantiles of ORIGINAL documented MOE readings, stratified by
    // length. Do not infer missing readings, inspect user writing or re-score.
    for length in 1...10 {
      let bucket = documented.filter { $0.count == length }
        .sorted { $0.joined(separator: "-") < $1.joined(separator: "-") }
      guard !bucket.isEmpty else { continue }
      for i in Set([0, bucket.count / 3, 2 * bucket.count / 3, bucket.count - 1]).sorted() {
        let keys = bucket[i]
        insert(keys.count == 1 ? keys + keys : keys, category: "moe")
      }
    }
    guard results.count >= 30,
      results.contains(where: { $0.group == "moe_append" }),
      results.contains(where: { $0.group == "stress_delete" })
    else { throw R8Failure.probes }
    return results
  }
}

@MainActor
private struct Research {
  enum Strategy: Equatable { case full, legacy, direct }
  struct Observation {
    let session: YukibaR3Session
    let result: YukibaR3Result
    let us: Double
  }
  struct Stats {
    var count = 0, eligible = 0, fallback = 0
    var fullQueries = 0, legacyQueries = 0, directQueries = 0
    var full = [Double](), legacy = [Double](), direct = [Double]()
  }
  let bridge: YukibaExistingLexiconBridge
  let probes: [Probe]
  let run: Int

  init(factoryURL: URL, moeURL: URL, run: Int) throws {
    let factoryData = try Data(contentsOf: factoryURL, options: [.mappedIfSafe])
    guard factoryData.count >= 512 * 1024 else { throw R8Failure.factory }
    let factory = FactoryDictionary()
    factory.trie = try VanguardTrie.TextMapTrie(data: factoryData)
    let moe = try Data(contentsOf: moeURL, options: [.mappedIfSafe])
    try SengenMoeLexicon.load(data: moe)
    guard SengenMoeLexicon.entryCount >= 1_800 else { throw R8Failure.moe }
    self.probes = try Corpus.probes(moe: moe)
    self.run = run
    // This is process-scoped and must be configured before the facade exists.
    LXAssembly.LXFacade.asyncLoadingUserData = false
    let facade = LXAssembly.LXFacade(
      isCHS: false, locator: DisabledUserDataLocator(), factory: factory
    )
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
      $0.isPhraseReplacementEnabled = false
      $0.partialMatchEnabled = false
    }
    self.bridge = YukibaExistingLexiconBridge(facade: facade)
  }

  static func percentile(_ values: [Double], _ pct: Int) -> Double {
    let values = values.sorted()
    guard !values.isEmpty else { return 0 }
    return values[((values.count - 1) * pct + 50) / 100]
  }

  func measure(_ probe: Probe, _ variant: Strategy) -> Observation {
    var session = YukibaR3Session()
    if variant != .full {
      let prefix = YukibaReadingInput(generation: 1, syllables: probe.previous)!
      _ = bridge.inspectIncrementally(
        session: &session, input: prefix,
        cursorSyllableOffset: probe.previous.count, mode: .experimentalShadow
      )
    }
    let target = YukibaReadingInput(generation: 2, syllables: probe.target)!
    let start = DispatchTime.now().uptimeNanoseconds
    let result = bridge.inspectIncrementally(
      session: &session, input: target,
      cursorSyllableOffset: probe.target.count, mode: .experimentalShadow,
      strategy: variant == .direct ? .directEdgeReuse : .legacyRebuild
    )
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    return Observation(session: session, result: result,
                       us: Double(elapsed) / 1_000)
  }

  func execute() {
    let warmup = 8, rounds = 24
    var totals = [String: Stats]()
    var groups = [String: Int]()
    for sample in probes { groups[sample.group, default: 0] += 1 }
    var rssStart = rusage()
    _ = getrusage(RUSAGE_SELF, &rssStart)
    for round in 0..<(warmup + rounds) {
      for (index, probe) in probes.enumerated() {
        let order: [Strategy]
        switch (round + index + run) % 3 {
        case 0: order = [.full, .legacy, .direct]
        case 1: order = [.legacy, .direct, .full]
        default: order = [.direct, .full, .legacy]
        }
        let readings = order.map { measure(probe, $0) }
        let full = readings[order.firstIndex(of: .full)!]
        let legacy = readings[order.firstIndex(of: .legacy)!]
        let direct = readings[order.firstIndex(of: .direct)!]

        let left = full.session.compareCachedLattice(to: legacy.session)
        let right = full.session.compareCachedLattice(to: direct.session)
        precondition(left == right && left != .different, "R8_LATTICE_MISMATCH")
        precondition(full.result.proposal == legacy.result.proposal &&
                     full.result.proposal == direct.result.proposal &&
                     full.result.route == legacy.result.route &&
                     full.result.route == direct.result.route &&
                     full.result.metrics.fallback == legacy.result.metrics.fallback &&
                     full.result.metrics.fallback == direct.result.metrics.fallback &&
                     full.result.metrics.firstUncoveredBoundary ==
                       legacy.result.metrics.firstUncoveredBoundary &&
                     full.result.metrics.firstUncoveredBoundary ==
                       direct.result.metrics.firstUncoveredBoundary &&
                     full.result.metrics.candidateCount ==
                       legacy.result.metrics.candidateCount &&
                     full.result.metrics.candidateCount ==
                       direct.result.metrics.candidateCount,
                     "R8_RESULT_MISMATCH")
        precondition(legacy.result.metrics.build == direct.result.metrics.build &&
                     legacy.result.metrics.queriedSpanCount ==
                       direct.result.metrics.queriedSpanCount &&
                     legacy.result.metrics.reusedSpanCount ==
                       direct.result.metrics.reusedSpanCount,
                     "R8_INCREMENTAL_MISMATCH")

        if round < warmup { continue }
        var stats = totals[probe.group] ?? Stats()
        stats.count += 1
        if full.result.route == .homa { stats.fallback += 1 }
        if direct.result.metrics.build == .incremental { stats.eligible += 1 }
        stats.fullQueries += full.result.metrics.queriedSpanCount
        stats.legacyQueries += legacy.result.metrics.queriedSpanCount
        stats.directQueries += direct.result.metrics.queriedSpanCount
        stats.full.append(full.us)
        stats.legacy.append(legacy.us)
        stats.direct.append(direct.us)
        totals[probe.group] = stats
      }
    }
    print("R8_HEADER run=\(run) probes=\(probes.count) " +
          "moeEntries=\(SengenMoeLexicon.entryCount) rounds=\(rounds)")
    var triplets = 0, eligible = 0
    for group in groups.keys.sorted() {
      let stats = totals[group]!
      precondition(stats.count == groups[group]! * rounds, "R8_INCOMPLETE")
      triplets += stats.count
      eligible += stats.eligible
      print("R8_TIER run=\(run) group=\(group) cases=\(groups[group]!) " +
            "triples=\(stats.count) eligible=\(stats.eligible) " +
            "fallback=\(stats.fallback) mismatch=0 " +
            "fullQueries=\(stats.fullQueries) " +
            "legacyQueries=\(stats.legacyQueries) directQueries=\(stats.directQueries) " +
            "fullP50us=\(Self.percentile(stats.full, 50)) " +
            "fullP95us=\(Self.percentile(stats.full, 95)) " +
            "fullP99us=\(Self.percentile(stats.full, 99)) " +
            "legacyP50us=\(Self.percentile(stats.legacy, 50)) " +
            "legacyP95us=\(Self.percentile(stats.legacy, 95)) " +
            "legacyP99us=\(Self.percentile(stats.legacy, 99)) " +
            "directP50us=\(Self.percentile(stats.direct, 50)) " +
            "directP95us=\(Self.percentile(stats.direct, 95)) " +
            "directP99us=\(Self.percentile(stats.direct, 99))")
    }
    precondition(triplets == rounds * probes.count && eligible > 0,
                 "R8_NO_INCREMENTAL_ELIGIBILITY")
    var rssEnd = rusage()
    _ = getrusage(RUSAGE_SELF, &rssEnd)
    print("R8_END run=\(run) triples=\(triplets) eligible=\(eligible) " +
          "groups=\(groups.count) rssStartBytes=\(rssStart.ru_maxrss) " +
          "rssEndBytes=\(rssEnd.ru_maxrss) appGatePassed=0")
  }
}

@main
struct YukibaR8StratifiedReplay {
  @MainActor
  static func main() throws {
    let args = CommandLine.arguments
    guard args.count == 4, let run = Int(args[3]), (1...20).contains(run)
    else { throw R8Failure.arguments }
    let r = try Research(
      factoryURL: URL(fileURLWithPath: args[1]),
      moeURL: URL(fileURLWithPath: args[2]), run: run
    )
    r.execute()
  }
}
