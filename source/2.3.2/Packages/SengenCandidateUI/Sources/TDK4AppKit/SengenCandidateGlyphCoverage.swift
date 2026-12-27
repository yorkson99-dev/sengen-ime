// © 2026 川源文部院。SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import CoreText
import Shared

/// Inspect actual shaped runs, including supplementary-plane Han and font fallback.
@MainActor
enum SengenCandidateGlyphCoverage {
  static func visibleEntries<Value>(_ values: [Value], allowed: (Value) -> Bool) -> [(offset: Int, element: Value)] {
    values.enumerated().filter { allowed($0.element) }
  }

  static func shouldDisplay(_ candidate: String, baseFont: NSFont = .systemFont(ofSize: 16), locale: String = "zh-Hant") -> Bool {
    SengenCandidateTextPolicy.isDisplayable(candidate, font: baseFont, locale: locale)
  }

  static func shapedRunsAreSupported(_ text: NSAttributedString) -> Bool {
    SengenCandidateTextPolicy.shapedRunsAreSupported(text)
  }

  /// Pin the renderer to the same actual fallback fonts used by the coverage probe.
  static func resolvedAttributedString(_ text: NSAttributedString) -> NSAttributedString {
    let result = NSMutableAttributedString(attributedString: text)
    for run in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun] {
      let attributes = CTRunGetAttributes(run) as NSDictionary
      guard let font = attributes[kCTFontAttributeName] else { continue }
      let range = CTRunGetStringRange(run)
      if range.length > 0 { result.addAttribute(.font, value: font, range: NSRange(location: range.location, length: range.length)) }
    }
    return result
  }
}
