// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import MainAssembly4Darwin

struct SengenVChewingLexiconImportTests {
  @Test("Merge exported personal phrases without deleting existing lines and comments")
  func preservesExisting() {
    let old = "# original\n原有詞 ㄩㄢˊ-ㄧㄡˇ-ㄘˊ\n"
    let imported = """
    # FORMAT org.atelierInmu.vchewing.userLanguageModelData.formatted
    川源 ㄔㄨㄢ-ㄩㄢˊ
    本護龍 ㄅㄣˇ-ㄏㄨˋ-ㄌㄨㄥˊ #𝙾𝚟𝚎𝚛𝚛𝚒𝚍𝚎
    原有詞 ㄩㄢˊ-ㄧㄡˇ-ㄘˊ
    錯誤 ㄘㄨㄛˋ
    """
    let result = SengenVChewingLexiconImport.preview(
      source: imported, into: SengenPhraseDocument(source: old)
    )
    #expect(result.addedCount == 2)
    #expect(result.duplicateCount == 1)
    #expect(result.invalidCount == 1)
    #expect(result.mergedDocument.source.hasPrefix(old))
    #expect(result.mergedDocument.source.contains("川源 ㄔㄨㄢ-ㄩㄢˊ"))
    #expect(result.mergedDocument.source.contains("本護龍 ㄅㄣˇ-ㄏㄨˋ-ㄌㄨㄥˊ #𝙾𝚟𝚎𝚛𝚛𝚒𝚍𝚎"))
  }

  @Test("Ignore BOM, invalid phonetics, and repeated same word/reading")
  func rejectsInvalid() {
    let result = SengenVChewingLexiconImport.preview(
      source: "\u{FEFF}川源 ㄔㄨㄢ-ㄩㄢˊ\n川源 ㄔㄨㄢ-ㄩㄢˊ\n奇異 abc\n",
      into: SengenPhraseDocument(source: "")
    )
    #expect(result.addedCount == 1)
    #expect(result.duplicateCount == 1)
    #expect(result.invalidCount == 1)
  }
}
