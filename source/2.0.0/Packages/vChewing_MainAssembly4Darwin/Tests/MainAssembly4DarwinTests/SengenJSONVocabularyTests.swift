// Sengen IME local JSON vocabulary import tests.
// © 2026 川源文部院. SPDX-License-Identifier: MulanPSL-2.0

import Foundation
import Testing

@testable import MainAssembly4Darwin

@Suite
struct SengenJSONVocabularyTests {
  private func source(_ entries: [[String: Any]], nested: Bool = false) throws -> Data {
    let root: [String: Any] = nested
      ? ["state": ["entries": entries]]
      : ["format": "tianmo-setting-database", "schemaVersion": "4.0", "entries": entries]
    return try JSONSerialization.data(withJSONObject: root)
  }

  @Test("Sengen JSON: uses names and aliases, not bodies, notes or images")
  func extractOnlyCanonicalNames() throws {
    let json = try source([
      [
        "name": "紫霷", "aliases": ["紫霷大人", "紫霷"],
        "status": "已定案", "spoiler": false,
        "body": "秘密神器", "summary": "覆寫者",
        "facts": [["value": "機密身分"]],
        "images": [["imageData": "data:image/png;base64,aGVsbG8="]],
      ],
      ["name": "雱璃", "status": "部分定案", "aliases": ["小雱璃"]],
    ])
    let result = try SengenJSONVocabulary.extract(from: json)
    #expect(result.sourceEntryCount == 2)
    #expect(Set(result.terms) == ["紫霷", "紫霷大人", "雱璃", "小雱璃"])
    #expect(!result.terms.contains("秘密神器"))
    #expect(!result.terms.contains("機密身分"))
  }

  @Test("Sengen JSON: hides spoilers, drafts and retired entries unless opted in")
  func excludeRiskyNamesByDefault() throws {
    let json = try source([
      ["name": "公開角色", "status": "已定案", "spoiler": false],
      ["name": "秘密角色", "status": "已定案", "spoiler": true],
      ["name": "未定角色", "status": "尚未定案", "spoiler": false],
      ["name": "廢止角色", "status": "廢止", "spoiler": false],
    ])
    let baseline = try SengenJSONVocabulary.extract(from: json)
    #expect(baseline.terms == ["公開角色"])
    #expect(baseline.omittedEntries == 3)

    let expanded = try SengenJSONVocabulary.extract(
      from: json, options: .init(includeSpoilers: true, includeDrafts: true)
    )
    #expect(Set(expanded.terms) == ["公開角色", "秘密角色", "未定角色"])
    #expect(!expanded.terms.contains("廢止角色"))
  }

  @Test("Sengen JSON: accepts backup-wrapped state.entries without a ZIP")
  func supportsNestedState() throws {
    let data = try source([["name": "本聖龍", "aliases": ["本護龍"]]], nested: true)
    let extraction = try SengenJSONVocabulary.extract(from: data)
    #expect(Set(extraction.terms) == ["本聖龍", "本護龍"])
  }

  @Test("Sengen JSON: never invents reading for arbitrary prose or symbols")
  func rejectInvalidWords() {
    #expect(SengenJSONVocabulary.isSafeName("天魔舞"))
    #expect(SengenJSONVocabulary.isSafeName("紫霷"))
    #expect(!SengenJSONVocabulary.isSafeName("的"))
    #expect(!SengenJSONVocabulary.isSafeName("TiAnMo"))
    #expect(!SengenJSONVocabulary.isSafeName("雱璃。"))
    #expect(!SengenJSONVocabulary.isSafeName("http://example.com"))
    #expect(!SengenJSONVocabulary.isSafeName(""))
  }

  @Test("Sengen JSON: editable preview validates tone and stays within source names")
  func editableReviewChecksReadings() {
    let result = SengenJSONVocabulary.validateEditedPreview(
      """
      # 需補注音：雱璃
      紫霷 ㄗˇ-ㄧㄤˊ
      紫霷 ㄗˇ-ㄧㄤˊ
      本聖龍 ㄅㄣˇ-ㄕㄥˋ-ㄌㄨㄥˊ
      不相關詞 ㄅㄨˋ-ㄒㄧㄤ-ㄍㄨㄢ
      小雱璃 ㄒㄧㄠˇ-ㄧㄤˊ
      """,
      allowedNames: ["紫霷", "本聖龍", "小雱璃", "雱璃"]
    )
    #expect(result.pairs.count == 2)
    #expect(result.problems.count == 2)
    #expect(result.pairs.first?.dictionaryLine == "紫霷 ㄗˇ-ㄧㄤˊ -3.0")
  }

  @Test("Sengen JSON: malformed structure is rejected")
  func rejectsUnrelatedJSON() throws {
    let data = Data(#"{"users":[{"email":"example@example.com"}]}"#.utf8)
    #expect(throws: SengenJSONVocabulary.ImportError.self) {
      try SengenJSONVocabulary.extract(from: data)
    }
  }
  @Test("Encyclopedia import never learns body vocabulary even if body analysis is requested")
  func importerNamesOnly() throws {
    let bytes = try source([["name": "測試山莊", "aliases": ["測試別館"],
      "body": "防禦系統防禦系統防禦系統", "status": "已定案"]])
    let plan = try SengenCorpusImporter.makePlan(data: bytes, isJSON: true, profile: .general,
      includeSpoilers: false, includeDrafts: false, includeBody: true)
    #expect(Set(plan.terms) == ["測試山莊", "測試別館"])
    #expect(plan.pairs.isEmpty)
    #expect(plan.counts.isEmpty)
  }
}
