// 川源候選字覆蓋稽核：以合法取得的 (來源／字／注音) TSV 對照完整原廠 TextMap。
// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
import SengenComposition
import Testing
@testable import LexiconAssembly

@Suite(.serialized)
struct SengenCandidateCoverageAuditTests {
  @Test("Sengen: batch replay with the factory dictionary")
  func testSengenFactoryBatchReplay() throws {
    struct Replay: Decodable {
      let expected: String
      let readings: [String]
      let preceding: String?
    }
    let env = ProcessInfo.processInfo.environment
    guard let path = env["SENGEN_FACTORY_TEXTMAP"], let cases = env["SENGEN_REPLAY_CASES"] else { return }
    let oldAsync = LXAssembly.LXFacade.asyncLoadingUserData
    LXAssembly.LXFacade.asyncLoadingUserData = false
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
      LXAssembly.LXFacade.asyncLoadingUserData = oldAsync
    }
    LXAssembly.LXFacade.connectFactoryDictionary(textMapPath: path)
    try #require(LXAssembly.LXFacade.isFactoryDictionaryLoaded)
    let lexicon = LXAssembly.LXFacade(isCHS: false)
    if let pom = env["SENGEN_REPLAY_POM_COPY"] {
      lexicon.loadPOMData(fromURL: URL(fileURLWithPath: pom))
    }
    let inputs = try JSONDecoder().decode([Replay].self, from: Data(contentsOf: URL(fileURLWithPath: cases)))
    for input in inputs {
      let readings = input.readings
      let assembler = SengenComposition.Assembler(gramQuerier: { lexicon.lxQuerier.grams(for: $0) })
      assembler.sengenSemanticRankingEnabled = true
      assembler.appendStabilityEnabled = true
      assembler.updateSengenPrecedingContext(input.preceding)
      var prefixes: [String] = []
      do {
        for reading in readings {
          try assembler.insertKey(reading)
          prefixes.append(assembler.assemble().values.joined())
        }
      } catch {
        print("REPLAY " + String(decoding: try JSONSerialization.data(withJSONObject: [
          "expected": input.expected, "error": String(describing: error), "prefixes": prefixes
        ]), as: UTF8.self))
        continue
      }
      let path = assembler.assembledSentence
      let baseline = path.map(\.value).joined()
      var single = Set([baseline])
      var boundary = Set<String>()
      var start = 0
      for index in path.indices {
        let current = path[index]
        let end = start + current.segLength
        let left = assembler.fetchCandidates(at: start, filter: .beginAt)
        let prefix = path.prefix(index).map(\.value).joined()
        let suffix = path.dropFirst(index + 1).map(\.value).joined()
        for candidate in left.filter({
          $0.pair.keyArray == current.keyArray && $0.pair.value.count == current.value.count
            && $0.pair.value != current.value
        }).prefix(3) {
          single.insert(prefix + candidate.pair.value + suffix)
        }
        if index + 1 < path.count {
          let outer = end + path[index + 1].segLength
          if outer <= readings.count, outer - start <= 4 {
            for split in (start + 1)..<outer where split != end {
              let first = left.filter { $0.pair.keyArray == Array(readings[start..<split]) }.prefix(4)
              let second = assembler.fetchCandidates(at: split, filter: .beginAt)
                .filter { $0.pair.keyArray == Array(readings[split..<outer]) }.prefix(4)
              let tail = path.dropFirst(index + 2).map(\.value).joined()
              for a in first {
                for b in second { boundary.insert(prefix + a.pair.value + b.pair.value + tail) }
              }
            }
          }
        }
        start = end
      }
      let report: [String: Any] = [
        "expected": input.expected, "baseline": baseline, "prefixes": prefixes,
        "single": single.sorted(), "boundary": boundary.sorted(),
        "segments": path.map(\.value),
        "suffixCandidates": readings.count > 1
          ? Array(assembler.fetchCandidates(at: 1, filter: .beginAt).map(\.pair.value).prefix(20)) : []
      ]
      print("REPLAY " + String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self))
    }
  }

  @Test("Sengen: factory destination boundary preserves legitimate terrain phrases")
  func destinationBoundaryWithFactoryDictionary() throws {
    guard let path = ProcessInfo.processInfo.environment["SENGEN_FACTORY_TEXTMAP"] else { return }
    let oldAsync = LXAssembly.LXFacade.asyncLoadingUserData
    LXAssembly.LXFacade.asyncLoadingUserData = false
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
      LXAssembly.LXFacade.asyncLoadingUserData = oldAsync
    }
    LXAssembly.LXFacade.connectFactoryDictionary(textMapPath: path)
    try #require(LXAssembly.LXFacade.isFactoryDictionaryLoaded)
    let lexicon = LXAssembly.LXFacade(isCHS: false)
    let contextReadings = ["ㄑㄧㄢˊ", "ㄏㄡˋ", "ㄨㄣˊ"]
    let contextAssembler = SengenComposition.Assembler(gramQuerier: { lexicon.lxQuerier.grams(for: $0) })
    for reading in contextReadings { try contextAssembler.insertKey(reading) }
    let contextPath = contextAssembler.assemble().values
    print("Sengen context path: \(contextPath)")
    print("Sengen context word in factory: \(lexicon.lxQuerier.grams(for: contextReadings).contains { $0.current == "前後文" })")
    for (expected, readings) in [
      ("這條山路十分陡峭", ["ㄓㄜˋ", "ㄊㄧㄠˊ", "ㄕㄢ", "ㄌㄨˋ", "ㄕˊ", "ㄈㄣ", "ㄉㄡˇ", "ㄑㄧㄠˋ"]),
      ("目的地是小山坡", ["ㄇㄨˋ", "ㄉㄧˋ", "ㄉㄧˋ", "ㄕˋ", "ㄒㄧㄠˇ", "ㄕㄢ", "ㄆㄛ"]),
      ("這塊土地地勢平坦", ["ㄓㄜˋ", "ㄎㄨㄞˋ", "ㄊㄨˇ", "ㄉㄧˋ", "ㄉㄧˋ", "ㄕˋ", "ㄆㄧㄥˊ", "ㄊㄢˇ"]),
    ] {
      let assembler = SengenComposition.Assembler(gramQuerier: { lexicon.lxQuerier.grams(for: $0) })
      assembler.sengenSemanticRankingEnabled = true
      assembler.appendStabilityEnabled = true
      for reading in readings {
        try assembler.insertKey(reading)
        _ = assembler.assemble()
      }
      let actual = assembler.assembledSentence.map(\.value).joined()
      if actual != expected {
        // Fixed synthetic fixture only: report raw lexical supply separately
        // from the final lattice's candidate supply. These are not route scores.
        let expectedChars = Array(expected)
        let actualChars = Array(actual)
        try #require(expectedChars.count == readings.count)
        var spans: [[String: Any]] = []
        for start in readings.indices {
          let lattice = assembler.fetchCandidates(at: start, filter: .beginAt)
          for end in (start + 1)...readings.count {
            let keys = Array(readings[start..<end])
            let target = String(expectedChars[start..<end])
            let competing = actualChars.count == readings.count
              ? String(actualChars[start..<end]) : ""
            let raw = lexicon.lxQuerier.grams(for: keys).filter { $0.isUnigram && $0.probability.isFinite }
            let supplied = lattice.filter { $0.pair.keyArray == keys && $0.weight.isFinite }
            let rawMatches = raw.filter { $0.current == target || $0.current == competing }
            let suppliedMatches = supplied.filter { $0.pair.value == target || $0.pair.value == competing }
            spans.append([
              "start": start, "end": end, "target": target, "competing": competing,
              "raw_count": raw.count, "lattice_count": supplied.count,
              "raw_matches": rawMatches.map { ["surface": $0.current, "weight": $0.probability] as [String: Any] },
              "lattice_matches": suppliedMatches.map { ["surface": $0.pair.value, "weight": $0.weight] as [String: Any] },
            ])
          }
        }
        let trace: [String: Any] = [
          "expected": expected, "actual": actual, "readings": readings,
          "route": assembler.lastExclusiveOutcome.rawValue,
          "provider_attached": assembler.primaryEventRouteProvider != nil,
          "segments": assembler.assembledSentence.map(\.value),
          "segment_lengths": assembler.assembledSentence.map(\.segLength),
          "homa_runs": assembler.totalAssemblyHomaRuns,
          "spans": spans,
        ]
        print("S9_BOUNDARY_TRACE " + String(decoding: try JSONSerialization.data(
          withJSONObject: trace, options: [.sortedKeys]
        ), as: UTF8.self))
      }
      #expect(actual == expected)
    }
  }

  /// 可選的全量稽核：SENGEN_COVERAGE_REFERENCE_TSV 的三欄為「來源 TAB 單字 TAB 注音」。
  /// macOS 的實際 TextMap 使用 SENGEN_FACTORY_TEXTMAP；此測試不下載或轉存專有輸入法資料。
  /// 平時不設定環境變數就不執行此耗時測試。
  @Test("Sengen: optional full candidate coverage audit with external reference")
  func auditReferenceCharacters() throws {
    let environment = ProcessInfo.processInfo.environment
    guard let referencePath = environment["SENGEN_COVERAGE_REFERENCE_TSV"],
          !referencePath.isEmpty else { return }
    guard let textMapPath = environment["SENGEN_FACTORY_TEXTMAP"],
          FileManager.default.isReadableFile(atPath: textMapPath) else {
      Issue.record("請設定 SENGEN_FACTORY_TEXTMAP 指向已建置的 VanguardFactoryDict4Typing.txtMap")
      return
    }
    let source = try String(contentsOfFile: referencePath, encoding: .utf8)
    let records: [(source: String, character: String, reading: String)] =
      source.split(whereSeparator: \.isNewline).compactMap { row in
        if row.hasPrefix("#") { return nil }
        let columns = row.split(separator: "\t", omittingEmptySubsequences: false)
        guard columns.count >= 3 else { return nil }
        let character = String(columns[1])
        let reading = String(columns[2])
        guard character.count == 1, !reading.isEmpty, !reading.contains("-") else { return nil }
        return (String(columns[0]), character, reading)
      }
    #expect(!records.isEmpty, "參照資料沒有可用的單字／注音紀錄")
    guard !records.isEmpty else { return }

    let oldAsync = LXAssembly.LXFacade.asyncLoadingUserData
    LXAssembly.LXFacade.asyncLoadingUserData = false
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
      LXAssembly.LXFacade.asyncLoadingUserData = oldAsync
    }
    LXAssembly.LXFacade.connectFactoryDictionary(textMapPath: textMapPath)
    #expect(LXAssembly.LXFacade.isFactoryDictionaryLoaded, "無法載入正式 TextMap")
    guard LXAssembly.LXFacade.isFactoryDictionaryLoaded else { return }

    let facade = LXAssembly.LXFacade(isCHS: false)
    facade.setOptions { config in
      config.isCNSEnabled = false
      config.sengenStandardCNSCandidates = true
      config.isCassetteEnabled = false
      config.isSymbolEnabled = false
      config.alwaysSupplyETenDOSUnigrams = false
    }

    var cachedByReading = [String: Set<String>]()
    var covered = [String: Int]()
    var totals = [String: Int]()
    var missing = [String]()
    var lines = ["來源\t字\t注音\t可選"]

    for record in records {
      totals[record.source, default: 0] += 1
      if cachedByReading[record.reading] == nil {
        cachedByReading[record.reading] = Set(
          facade.unigramsFor(keyArray: [record.reading]).map(\.current)
        )
      }
      let found = cachedByReading[record.reading]?.contains(record.character) == true
      if found {
        covered[record.source, default: 0] += 1
      } else {
        missing.append("\(record.source)\t\(record.character)\t\(record.reading)")
      }
      lines.append("\(record.source)\t\(record.character)\t\(record.reading)\t\(found ? "1" : "0")")
    }

    for source in totals.keys.sorted() {
      print("[SengenCoverage] \(source): \(covered[source, default: 0]) / \(totals[source, default: 0])")
    }
    print("[SengenCoverage] Missing \(missing.count) of \(records.count):\n" + missing.prefix(100).joined(separator: "\n"))
    if let report = environment["SENGEN_COVERAGE_REPORT_TSV"], !report.isEmpty {
      try (lines.joined(separator: "\n") + "\n").write(
        toFile: report, atomically: true, encoding: .utf8
      )
    }
    if environment["SENGEN_COVERAGE_ENFORCE"] == "1" {
      #expect(missing.isEmpty, "仍有 \(missing.count) 個對照字詞無法以標準注音選取。")
    }
  }

  #if canImport(CryptoKit)
  // R93: private fixed-asset integration probe, never a live IMK or a
  // personal-data replay. Missing inputs are an explicit skipped test.
  @Test("R93: R91 full supply and manual selection",
    .enabled(if: ProcessInfo.processInfo.environment["SENGEN_R91_ASSET_DIR"] != nil &&
      ProcessInfo.processInfo.environment["SENGEN_R93_REACH_FIXTURE"] != nil))
  @MainActor
  func r93PrivateAssetCandidateReachability() throws {
    struct Row: Decodable {
      let word: String
      let reading: String
    }
    struct Fixture: Decodable {
      let low: [Row]
      let long: [Row]
    }
    func checked(_ url: URL, _ expected: String) throws -> Data {
      let bytes = try Data(contentsOf: url)
      let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
      try #require(digest == expected, "R93 fixed resource digest mismatch")
      return bytes
    }
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["SENGEN_R91_ASSET_DIR"]), isDirectory: true)
    let language = try checked(root.appendingPathComponent("ChihaneLanguage.txtMap"),
      "602928c1b3237d988fee3dbae208176fb48de0fe3a879024a7bbe504a975ae6e")
    let functional = try checked(root.appendingPathComponent("SengenFunctional.txtMap"),
      "ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf")
    let data = try checked(URL(fileURLWithPath: try #require(env["SENGEN_R93_REACH_FIXTURE"])),
      "57f7f7922f9b305e367843bcabfa968d9c7d0bf0906b11aba0453c047ca56816")
    let f = try JSONDecoder().decode(Fixture.self, from: data)
    try #require(f.low.count == 4 && f.long.count == 11)
    let factory = FactoryDictionary()
    try factory.connectSplit(language: language, functional: functional)
    try #require(factory.isComplete)
    let storage = InMemoryUserDataLocator()
    let lexicon = LXAssembly.LXFacade(isCHS: false, locator: storage, factory: factory)
    lexicon.setOptions {
      $0.isCassetteEnabled = false
      $0.isSCPCEnabled = false
      $0.partialMatchEnabled = false
      $0.isCNSEnabled = false
      $0.isSymbolEnabled = false
      $0.isPhraseReplacementEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
      $0.alwaysSupplyETenDOSUnigrams = false
    }
    for row in f.low + f.long {
      let keys = row.reading.split(separator: "-").map(String.init)
      try #require(keys.count == row.word.count)
      let raw = lexicon.lxQuerier.grams(for: keys)
      #expect(raw.contains { $0.isUnigram && $0.keyArray == keys && $0.current == row.word })
      let assembler = SengenComposition.Assembler(gramQuerier: { lexicon.lxQuerier.grams(for: $0) })
      assembler.maxSegLength = 10
      for key in keys { try assembler.insertKey(key) }
      let candidates = assembler.fetchCandidates(at: 0, filter: .beginAt)
      let selected = try #require(candidates.first {
        $0.pair.keyArray == keys && $0.pair.value == row.word
      })
      try assembler.overrideCandidate(selected.pair, at: 0, isExplicitlyOverridden: true)
      #expect(assembler.assemble().values.joined() == row.word)
      #expect(assembler.fetchCandidates(at: 0, filter: .beginAt).contains {
        $0.pair.keyArray == keys && $0.pair.value == row.word
      })
    }
    #expect(storage.sortedPaths.isEmpty)
    print("R99_MANUAL_SELECTION 15/15")
  }

  @Test("R99: R91 byte-exact full factory supply",
    .enabled(if: ProcessInfo.processInfo.environment["SENGEN_R91_ASSET_DIR"] != nil))
  @MainActor
  func r99PrivateAssetFactoryCoverage() throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["SENGEN_R91_ASSET_DIR"]), isDirectory: true)
    func checked(_ name: String, _ expected: String) throws -> Data {
      let bytes = try Data(contentsOf: root.appendingPathComponent(name))
      try #require(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == expected)
      return bytes
    }
    let language = try checked("ChihaneLanguage.txtMap", "602928c1b3237d988fee3dbae208176fb48de0fe3a879024a7bbe504a975ae6e")
    let functional = try checked("SengenFunctional.txtMap", "ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf")
    let exclusion = try checked("common-exclusion-pairs.tsv", "384ab0c064a2d4b4e6de3201f4494da142423b3921bb3b6ad611c42279695497")
    let oracle = try R99FactoryOracle(language: language, exclusion: exclusion)
    try #require(oracle.values.count == 241924 && oracle.keys.count == 134752)
    let factory = FactoryDictionary()
    try factory.connectSplit(language: language, functional: functional)
    try #require(factory.isComplete)
    let storage = InMemoryUserDataLocator()
    let lexicon = LXAssembly.LXFacade(isCHS: false, locator: storage, factory: factory)
    lexicon.setOptions { $0.partialMatchEnabled = false }
    var offset = 0, supplied = 0, expectedCount = 0, badBuckets = 0
    for line in oracle.keys {
      let b = try oracle.bucket(line, offset: offset)
      offset += b.count; expectedCount += b.entries.count
      let keys = b.key.split(separator: "-").map(String.init)
      let grams = lexicon.factoryCoreUnigramsFor(key: b.key, keyArray: keys)
      supplied += grams.count
      var actual: [Data: Double] = [:]
      var malformed = false
      for gram in grams {
        if !gram.isUnigram || gram.keyArray != keys || !gram.probability.isFinite {
          malformed = true
        }
        if actual.updateValue(gram.probability, forKey: Data(gram.current.utf8)) != nil {
          malformed = true
        }
      }
      if malformed || actual.count != b.entries.count ||
        b.entries.contains(where: { item in
          guard let score = actual[item.key] else { return true }
          return abs(score - item.value) > 1e-9
        }) {
        badBuckets += 1
        if badBuckets <= 10 { print("R99_FACTORY_MISMATCH bucket \(b.key)") }
      }
    }
    #expect(offset == 241924 && expectedCount == 241917)
    #expect(supplied == expectedCount && badBuckets == 0)
    #expect(storage.sortedPaths.isEmpty)
    if offset == 241924 && expectedCount == 241917 && supplied == expectedCount && badBuckets == 0 {
      print("R99_FACTORY_COVERAGE 241917/241917 keys=134752")
    }
  }

  #endif
}

// R99: independent byte-exact expected buckets, not a replacement provider.
private struct R99FactoryOracle {
  let values: [Substring]
  let keys: [Substring]
  let excluded: Set<Data>
  init(language: Data, exclusion: Data) throws {
    let lines = String(decoding: language, as: UTF8.self).split(separator: "\n")
    guard let v = lines.firstIndex(of: "#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES"),
          let k = lines.firstIndex(of: "#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP"), v < k else {
      throw CocoaError(.fileReadCorruptFile)
    }
    values = Array(lines[(v+1)..<k]); keys = Array(lines.dropFirst(k+1))
    let rows = String(decoding: exclusion, as: UTF8.self).split(separator: "\n")
    guard rows.first == "word\treading", rows.count == 97 else { throw CocoaError(.fileReadCorruptFile) }
    excluded = Set(rows.dropFirst().map { Data($0.utf8) })
    guard excluded.count == 96 else { throw CocoaError(.fileReadCorruptFile) }
  }
  func bucket(_ line: Substring, offset: Int) throws -> (key: String, count: Int, entries: [Data: Double]) {
    let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
    guard fields.count == 3, let start = Int(fields[1]), let n = Int(fields[2]),
          start == offset, start >= 0, start <= values.count, n > 0, n <= values.count-start else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let key = String(fields[0]); var entries: [Data: Double] = [:]
    for row in values[start..<start+n] {
      let p = row.split(separator: "\t", omittingEmptySubsequences: false)
      guard p.count == 3, p[0].first == "@", p[1] == "\u{7}",
            let score = Double(p[0].dropFirst()), score.isFinite, score <= 0 else {
        throw CocoaError(.fileReadCorruptFile)
      }
      let word = String(p[2])
      if !key.contains("-"), word.count == 1,
         excluded.contains(Data((word.precomposedStringWithCanonicalMapping+"\t"+key).utf8)) { continue }
      guard entries.updateValue(score, forKey: Data(word.utf8)) == nil else {
        throw CocoaError(.fileReadCorruptFile)
      }
    }
    return (key, n, entries)
  }
}

