import ChihaneLexicon
import Foundation
import Testing
@testable import LexiconAssembly

@Suite(.serialized)
struct SengenMoeLexiconTests {
  @Test("MOE index is low priority, queryable, and remains independent of personal corpora")
  func independentIndex() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    let lexicon = LXAssembly.LXFacade(isCHS: false, factory: .init())
    lexicon.setOptions { $0.isCassetteEnabled = false; $0.bypassUserPhrasesData = true }
    let keys = ["ㄘㄜˋ", "ㄕˋ"]
    _ = lexicon.unigramsFor(keyArray: keys) // warm cache before loading
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    #expect(SengenMoeLexicon.entryCount == 1)
    #expect(lexicon.hasUnigramsForFast(keyArray: keys))
    #expect(lexicon.unigramsFor(keyArray: keys).contains { $0.current == "測試" && $0.probability == -10 })
    #expect(SengenMoeLexicon.readings(for: "測試") == [keys])
  }
  @Test("Invalid MOE replacement leaves the previous index intact")
  func atomicValidation() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let version = SengenMoeLexicon.generation
    #expect(throws: (any Error).self) { try SengenMoeLexicon.load(data: Data("bad\t測試\n".utf8)) }
    #expect(SengenMoeLexicon.generation == version)
    #expect(SengenMoeLexicon.entryCount == 1)
  }
  @Test("Every generated MOE pair reaches actual candidate queries",
        .enabled(if: ProcessInfo.processInfo.environment["SENGEN_MOE_AUDIT_PATH"] != nil))
  func fullGeneratedCoverage() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    let path = try #require(ProcessInfo.processInfo.environment["SENGEN_MOE_AUDIT_PATH"])
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    try SengenMoeLexicon.load(data: data)
    let lexicon = LXAssembly.LXFacade(isCHS: false, factory: .init())
    lexicon.setOptions { $0.isCassetteEnabled = false; $0.bypassUserPhrasesData = true }
    let text = try #require(String(data: data, encoding: .utf8))
    let rows = text.split(separator: "\n")
    #if SENGEN_T1_R6_ASSETS
    #expect(rows.isEmpty)
    #expect(SengenMoeLexicon.entryCount == 0)
    #else
    #expect(rows.count == 1822)
    #endif
    for row in rows {
      let cells = row.split(separator: "\t")
      let keys = cells[0].split(separator: "-").map(String.init)
      let word = String(cells[1])
      #expect(lexicon.hasUnigramsForFast(keyArray: keys))
      #expect(lexicon.unigramsFor(keyArray: keys).contains { $0.current == word })
    }
  }
}
