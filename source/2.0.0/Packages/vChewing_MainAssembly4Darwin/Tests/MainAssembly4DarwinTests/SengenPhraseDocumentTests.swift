// 川源使用者詞庫欄位編輯器：避免覆寫註解、其它行與未知格式。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
import Foundation
@testable import MainAssembly4Darwin

struct SengenPhraseDocumentTests {
  @Test("Phrase editor preserves untouched comments and unparsed lines")
  func preservesRawLines() {
    let original = """
    # 僅供檢查的詞庫標頭
    川源 ㄔㄨㄢ-ㄩㄢˊ #私人名稱
    #𝙾𝚟𝚎𝚛𝚛𝚒𝚍𝚎
    未知格式

    """
    var document = SengenPhraseDocument(source: original)
    #expect(document.records.count == 1)
    #expect(document.records[0].word == "川源")
    #expect(document.records[0].reading == "ㄔㄨㄢ-ㄩㄢˊ")
    #expect(document.records[0].notes == "私人名稱")

    var item = document.records[0]
    item.word = "川源輸入法"
    item.reading = "ㄔㄨㄢ-ㄩㄢˊ-ㄕㄨ-ㄖㄨˋ-ㄈㄚˇ"
    document.upsert(item, replacing: item.lineIndex)
    #expect(document.source.contains("# 僅供檢查的詞庫標頭\n"))
    #expect(document.source.contains("#𝙾𝚟𝚎𝚛𝚛𝚒𝚍𝚎\n"))
    #expect(document.source.contains("未知格式\n"))
    #expect(document.source.contains("川源輸入法 ㄔㄨㄢ-ㄩㄢˊ-ㄕㄨ-ㄖㄨˋ-ㄈㄚˇ #私人名稱"))
  }

  @Test("Phrase editor handles negative scores and appends new records")
  func appendsAndDeletes() {
    var document = SengenPhraseDocument(source: "# 前言\n既有 ㄐㄧˋ-ㄧㄡˇ -1.5 #old\n")
    #expect(document.records.count == 1)
    #expect(document.records[0].weight == "-1.5")
    #expect(document.records[0].notes == "old")

    let index = document.upsert(
      .init(lineIndex: -1, word: "新詞", reading: "ㄒㄧㄣ-ㄘˊ"),
      replacing: nil
    )
    #expect(document.records.count == 2)
    #expect(document.records.last?.lineIndex == index)
    #expect(document.source.hasSuffix("新詞 ㄒㄧㄣ-ㄘˊ\n"))

    document.remove(at: index)
    #expect(document.source == "# 前言\n既有 ㄐㄧˋ-ㄧㄡˇ -1.5 #old\n")
  }
}

extension SengenPhraseDocumentTests {
  @Test("Deduplication preserves comments, first weight and alternate readings")
  func duplicateScan() {
    var doc = SengenPhraseDocument(source: "# keep\n行 ㄒㄧㄥˊ -1 #first\n行 ㄒㄧㄥˊ -2 #duplicate\n行 ㄏㄤˊ -3\nunknown\n")
    #expect(doc.removeDuplicates() == 1)
    #expect(doc.records.count == 2)
    #expect(doc.source.contains("#keep") == false)
    #expect(doc.source.contains("# keep\n"))
    #expect(doc.source.contains("-1 #first"))
    #expect(doc.source.contains("unknown\n"))
    #expect(doc.removeDuplicates() == 0)
  }

  @Test("JSON export is versioned, separates imports, and round trips user fields")
  func jsonExport() throws {
    let doc = SengenPhraseDocument(source: "川源 ㄔㄨㄢ-ㄩㄢˊ -1.5 #test\n川源 ㄔㄨㄢ-ㄩㄢˊ\n")
    let data = try SengenLexiconManagement.exportData(document: doc, language: "zh-Hant")
    let decoded = try JSONDecoder().decode(SengenLexiconManagement.Export.self, from: data)
    #expect(decoded.format == "SengenLexicon")
    #expect(decoded.version == 1)
    #expect(decoded.userCreated.count == 1)
    #expect(decoded.userCreated.first?.weight == "-1.5")
    #expect(decoded.userCreated.first?.notes == "test")
    #expect(decoded.language == "zh-Hant")
  }
}
