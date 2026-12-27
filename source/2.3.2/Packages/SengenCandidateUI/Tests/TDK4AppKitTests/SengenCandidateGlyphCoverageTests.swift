// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import Testing
@testable import TDK4AppKit

@Suite(.serialized)
struct SengenCandidateGlyphCoverageTests {
  @Test("Normal Chinese characters remain selectable")
  func commonGlyphsRemainVisible() {
    #expect(SengenCandidateGlyphCoverage.shouldDisplay("我"))
    #expect(SengenCandidateGlyphCoverage.shouldDisplay("注"))
    #expect(SengenCandidateGlyphCoverage.shouldDisplay("A"))
    #expect(SengenCandidateGlyphCoverage.shouldDisplay("川源"))
    #expect(!SengenCandidateGlyphCoverage.shouldDisplay("\u{FFFD}"))
    // 實際「霷」是否有字型支援取決於使用者 Mac，不應在無此字型的 CI 強制通過。
  }

  @Test("Filtered candidate indexes retain their original source indexes")
  func preserveSourceIndexes() {
    let candidates = ["我", "無法顯示的候選", "霷", "你"]
    let visible = SengenCandidateGlyphCoverage.visibleEntries(candidates) {
      $0 != "無法顯示的候選"
    }
    #expect(visible.map(\.offset) == [0, 2, 3])
    #expect(visible[1].element == "霷")
    #expect(candidates[visible[1].offset] == "霷")
  }

  @Test("Unsupported candidates are never restored as question boxes")
  func noGlyphFallback() {
    let candidates = ["甲", "乙"]
    let visible = SengenCandidateGlyphCoverage.visibleEntries(candidates) { _ in false }
    #expect(visible.isEmpty)
  }
  @Test("Supplementary missing Han uses actual LastResort runs, not surrogate length")
  func supplementaryCoverage() {
    let unknown = String(UnicodeScalar(0x323AF)!)
    let font = NSFont.systemFont(ofSize: 16)
    let text = NSAttributedString(string: unknown, attributes: [.font: font, .languageIdentifier: "zh-Hant"])
    #expect(SengenCandidateGlyphCoverage.shouldDisplay(unknown, baseFont: font)
      == SengenCandidateGlyphCoverage.shapedRunsAreSupported(text))
    let rare = NSAttributedString(string: "霷", attributes: [.font: font, .languageIdentifier: "zh-Hant"])
    let resolved = SengenCandidateGlyphCoverage.resolvedAttributedString(rare)
    #expect(SengenCandidateGlyphCoverage.shapedRunsAreSupported(rare)
      == SengenCandidateGlyphCoverage.shapedRunsAreSupported(resolved))
    #expect(resolved.string == "霷")
  }
}
