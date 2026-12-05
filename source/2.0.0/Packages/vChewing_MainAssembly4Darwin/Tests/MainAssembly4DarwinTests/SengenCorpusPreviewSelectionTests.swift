// Sengen IME — corpus reading-preview selection is user-controlled.
// SPDX-License-Identifier: MulanPSL-2.0

import Foundation
import Testing

@testable import MainAssembly4Darwin

@MainActor
@Suite
struct SengenCorpusPreviewSelectionTests {
  private func preview(
    includeAll: Bool,
    terms: [String] = ["物質", "銀行"],
    resolving: (String) throws -> [[String]] = { word in
      switch word {
      case "物質": return [["ㄨˋ", "ㄓˋ"], ["ㄨˋ", "ㄓˊ"]]
      case "銀行": return [["ㄧㄣˊ", "ㄏㄤˊ"], ["ㄧㄣˊ", "ㄒㄧㄥˊ"]]
      default: return []
      }
    }
  ) -> SengenCorpusImporter.ReadingPreview {
    SengenCorpusImporter.readingPreview(
      terms: terms,
      includeAlternateReadings: includeAll,
      resolve: resolving
    )
  }

  @Test("Extra readings require explicit opt-in; TXT cannot silently select all")
  func extraReadingsRequireExplicitOptIn() {
    #expect(!SengenCorpusImporter.includeAllAlternateReadings(isJSON: true, userOptedIn: false))
    #expect(SengenCorpusImporter.includeAllAlternateReadings(isJSON: true, userOptedIn: true))
    #expect(!SengenCorpusImporter.includeAllAlternateReadings(isJSON: false, userOptedIn: false))
    #expect(!SengenCorpusImporter.includeAllAlternateReadings(isJSON: false, userOptedIn: true))
  }

  @Test("Encyclopedia default activates only primary reading per word")
  func defaultFirstReadingOnly() {
    let draft = preview(includeAll: false)
    #expect(draft.text.contains("物質 ㄨˋ-ㄓˋ"))
    #expect(draft.text.contains("# 物質 ㄨˋ-ㄓˊ"))
    #expect(draft.text.contains("銀行 ㄧㄣˊ-ㄏㄤˊ"))
    #expect(draft.text.contains("# 銀行 ㄧㄣˊ-ㄒㄧㄥˊ"))
    #expect(draft.uncertainCount == 2)
    #expect(draft.unresolvedCount == 0)
    let selected = SengenJSONVocabulary.validateEditedPreview(
      draft.text, allowedNames: ["物質", "銀行"]
    )
    #expect(selected.problems.isEmpty)
    #expect(selected.pairs.count == 2)
    #expect(selected.pairs.contains { $0.name == "物質" && $0.readings == ["ㄨˋ", "ㄓˋ"] })
    #expect(!selected.pairs.contains { $0.name == "物質" && $0.readings == ["ㄨˋ", "ㄓˊ"] })
  }

  @Test("Uncommenting one alternate does not implicitly select another word's alternate")
  func canIndividuallyEnableOneAlternate() {
    let draft = preview(includeAll: false)
    let edited = draft.text.replacingOccurrences(
      of: "# 物質 ㄨˋ-ㄓˊ", with: "物質 ㄨˋ-ㄓˊ"
    )
    let checked = SengenJSONVocabulary.validateEditedPreview(
      edited, allowedNames: ["物質", "銀行"]
    )
    #expect(checked.problems.isEmpty)
    #expect(checked.pairs.count == 3)
    #expect(checked.pairs.contains { $0.name == "物質" && $0.readings == ["ㄨˋ", "ㄓˊ"] })
    #expect(!checked.pairs.contains { $0.name == "銀行" && $0.readings == ["ㄧㄣˊ", "ㄒㄧㄥˊ"] })
  }

  @Test("User can replace default primary with an alternate explicitly")
  func canKeepOnlySelectedAlternate() {
    let edited = preview(includeAll: false).text
      .replacingOccurrences(of: "物質 ㄨˋ-ㄓˋ", with: "# 物質 ㄨˋ-ㄓˋ")
      .replacingOccurrences(of: "# 物質 ㄨˋ-ㄓˊ", with: "物質 ㄨˋ-ㄓˊ")
    let checked = SengenJSONVocabulary.validateEditedPreview(
      edited, allowedNames: ["物質", "銀行"]
    )
    #expect(checked.problems.isEmpty)
    #expect(checked.pairs.count == 2)
    #expect(checked.pairs.contains { $0.name == "物質" && $0.readings == ["ㄨˋ", "ㄓˊ"] })
    #expect(!checked.pairs.contains { $0.name == "物質" && $0.readings == ["ㄨˋ", "ㄓˋ"] })
  }

  @Test("Opt-in all-alternates activates all valid reading rows")
  func allAlternatesOptIn() {
    let draft = preview(includeAll: true)
    #expect(!draft.text.contains("# 物質"))
    #expect(!draft.text.contains("# 銀行"))
    let checked = SengenJSONVocabulary.validateEditedPreview(
      draft.text, allowedNames: ["物質", "銀行"]
    )
    #expect(checked.problems.isEmpty)
    #expect(checked.pairs.count == 4)
    #expect(checked.pairs.contains { $0.name == "物質" && $0.readings == ["ㄨˋ", "ㄓˊ"] })
    #expect(checked.pairs.contains { $0.name == "銀行" && $0.readings == ["ㄧㄣˊ", "ㄒㄧㄥˊ"] })
  }

  @Test("All-alternates option still allows deleting unwanted tones")
  func allAlternatesCanBeReduced() {
    let draft = preview(includeAll: true)
    let edited = draft.text
      .replacingOccurrences(of: "物質 ㄨˋ-ㄓˊ", with: "# 物質 ㄨˋ-ㄓˊ")
      .replacingOccurrences(of: "銀行 ㄧㄣˊ-ㄒㄧㄥˊ", with: "# 銀行 ㄧㄣˊ-ㄒㄧㄥˊ")
    let checked = SengenJSONVocabulary.validateEditedPreview(
      edited, allowedNames: ["物質", "銀行"]
    )
    #expect(checked.problems.isEmpty)
    #expect(checked.pairs.count == 2)
  }

  @Test("Unknown pronunciations are left commented out and never imported")
  func unknownWordStaysUnselected() {
    let draft = preview(includeAll: true, terms: ["物質", "謎語詞"])
    #expect(draft.unresolvedCount == 1)
    #expect(draft.text.contains("# 查無注音，請自行補全：謎語詞"))
    let checked = SengenJSONVocabulary.validateEditedPreview(
      draft.text, allowedNames: ["物質", "謎語詞"]
    )
    #expect(checked.problems.isEmpty)
    #expect(checked.pairs.count == 2) // two explicit proposed readings for 物質 only
    #expect(!checked.pairs.contains { $0.name == "謎語詞" })
  }

  @Test("Invalid manual tone edit cannot leak into imported readings")
  func rejectsBadManuallyEditedTone() {
    let raw = preview(includeAll: false).text
      .replacingOccurrences(of: "物質 ㄨˋ-ㄓˋ", with: "物質 ㄨˋˊ-ㄓˋ")
    let checked = SengenJSONVocabulary.validateEditedPreview(
      raw, allowedNames: ["物質", "銀行"]
    )
    #expect(!checked.problems.isEmpty)
    #expect(!checked.pairs.contains { $0.name == "物質" })
  }
}
