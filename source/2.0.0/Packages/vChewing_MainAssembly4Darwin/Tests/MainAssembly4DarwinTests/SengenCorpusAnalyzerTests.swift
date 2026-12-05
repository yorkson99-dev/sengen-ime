// Sengen IME — offline corpus parsing tests.
// © 2026 川源文部院. SPDX-License-Identifier: MulanPSL-2.0

import Foundation
import Testing

@testable import MainAssembly4Darwin

@Suite(.serialized)
struct SengenCorpusAnalyzerTests {
  private func json(_ entries: [[String: Any]]) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
      "format": "tianmo-setting-database", "schemaVersion": "4.0",
      "entries": entries,
    ])
  }

  @Test("Sengen: JSON body opt-in is explicit and respects field privacy")
  func optionalJSONText() throws {
    let data = try json([
      [
        "name": "紫霷", "aliases": ["紫霷大人"], "status": "已定案",
        "summary": "本聖龍與本護龍。本聖龍與本護龍。",
        "body": "聖山行政。聖山行政。",
        "images": [["imageData": "SECRET"]],
        "sections": [
          ["content": "本護龍的重要設定。", "status": "已定案", "spoiler": false],
          ["content": "身分秘密", "status": "已定案", "spoiler": true],
          ["content": "廢止設定", "status": "廢止", "spoiler": false],
        ],
        "facts": [
          ["value": "確定內容", "status": "已定案"],
          ["value": "未定內容", "status": "尚未定案"],
        ],
      ],
    ])
    let plain = try SengenJSONVocabulary.extract(from: data)
    #expect(plain.passages.isEmpty)
    let enriched = try SengenJSONVocabulary.extract(from: data, options: .init(
      includeSpoilers: false, includeDrafts: false, includeBody: true
    ))
    #expect(enriched.passages.contains("聖山行政。聖山行政。"))
    #expect(enriched.passages.contains("本護龍的重要設定。"))
    #expect(!enriched.passages.contains("身分秘密"))
    #expect(!enriched.passages.contains("廢止設定"))
    #expect(!enriched.passages.contains("未定內容"))
    #expect(!enriched.passages.contains("SECRET"))
  }

  @Test("Sengen: text corpus only learns recurring Han tokens")
  func localTokenizerFrequency() {
    let input = "捷運站轉乘很方便。捷運站轉乘很方便。捷運站轉乘很方便。"
    let result = SengenCorpusAnalyzer.analyze([input])
    #expect(result.examinedCharacters == input.count)
    #expect(!result.terms.contains(where: { $0.value.contains("。") }))
    #expect(result.terms.allSatisfy { $0.count >= 2 })
    #expect(result.bigrams.allSatisfy { $0.count >= 2 })
  }

  @Test("Sengen: no one-off names are silently learned from free text")
  func avoidOneOffOverfitting() {
    let stats = SengenCorpusAnalyzer.analyze(["全新的神祇誕生了。"])
    #expect(stats.terms.isEmpty)
    #expect(stats.bigrams.isEmpty)
  }

  @Test("Sengen: does not cross sentence punctuation for bigrams")
  func sentenceBoundariesAreRespected() {
    let stats = SengenCorpusAnalyzer.analyze([
      "本護龍。紫霷。本護龍。紫霷。本護龍。紫霷。"
    ])
    #expect(!stats.bigrams.contains(where: {
      $0.previous == "本護龍" && $0.value == "紫霷"
    }))
  }
}
