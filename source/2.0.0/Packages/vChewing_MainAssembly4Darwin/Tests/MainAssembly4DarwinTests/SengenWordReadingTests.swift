import Foundation
import Testing
@testable import MainAssembly4Darwin

struct SengenWordReadingTests {
  @Test("Sengen corpus keeps alternate readings for a known word")
  func corpusReadingAlternates() throws {
    let keys = try SengenWordReading.corpusReadings(for: "物質") {
      $0 == "物質" ? ["ㄨˋ-ㄓˋ", "ㄨˋ-ㄓˊ", "ㄨˋ-ㄓˊ"] : []
    }
    #expect(keys == [["ㄨˋ", "ㄓˋ"], ["ㄨˋ", "ㄓˊ"]])
  }

  @Test("Automatic reading avoids the old first-character reverse-lookup errors")
  func inferredReadings() throws {
    #expect(try SengenWordReading.infer("法嘉索陸", lookup: { _ in [] }) == ["ㄈㄚˇ", "ㄐㄧㄚ", "ㄙㄨㄛˇ", "ㄌㄨˋ"])
    #expect(try SengenWordReading.infer("霷", lookup: { _ in [] }) == ["ㄧㄤˊ"])
  }
  @Test("Known word readings resolve polyphonic phrases instead of character guesses")
  func knownWords() throws {
    let keys = try SengenWordReading.infer("新銀行", lookup: { $0 == "銀行" ? ["ㄧㄣˊ-ㄏㄤˊ"] : [] })
    #expect(keys == ["ㄒㄧㄣ", "ㄧㄣˊ", "ㄏㄤˊ"])
  }
  @Test("Invalid words fail explicitly rather than silently saving no entry")
  func invalidWord() {
    #expect(throws: (any Error).self) { try SengenWordReading.infer(" ") }
    #expect(throws: (any Error).self) { try SengenWordReading.infer("ABC") }
  }
}
