// 川源候選字覆蓋稽核：以合法取得的 (來源／字／注音) TSV 對照完整原廠 TextMap。
// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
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
}
