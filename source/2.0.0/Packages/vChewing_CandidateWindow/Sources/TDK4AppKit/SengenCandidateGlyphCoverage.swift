// © 2026 川源文部院。SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import CoreText

/// Inspect actual shaped runs, including supplementary-plane Han and font fallback.
@MainActor
enum SengenCandidateGlyphCoverage {
  private static let cache: NSCache<NSString, NSNumber> = {
    let result = NSCache<NSString, NSNumber>(); result.countLimit = 4_096; return result
  }()

  static func visibleEntries<Value>(_ values: [Value], allowed: (Value) -> Bool) -> [(offset: Int, element: Value)] {
    values.enumerated().filter { allowed($0.element) }
  }

  static func shouldDisplay(_ candidate: String, baseFont: NSFont = .systemFont(ofSize: 16), locale: String = "zh-Hant") -> Bool {
    guard !candidate.unicodeScalars.contains(where: { $0.value == 0xFFFD }) else { return false }
    guard candidate.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return true }
    let key = "\(baseFont.fontName)#\(baseFont.pointSize)#\(locale)#\(candidate)" as NSString
    if let old = cache.object(forKey: key) { return old.boolValue }
    let text = NSAttributedString(string: candidate, attributes: [.font: baseFont, .languageIdentifier: locale])
    let supported = shapedRunsAreSupported(text)
    cache.setObject(NSNumber(value: supported), forKey: key)
    return supported
  }

  static func shapedRunsAreSupported(_ text: NSAttributedString) -> Bool {
    let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun]
    guard !runs.isEmpty else { return text.length == 0 }
    for run in runs {
      let attributes = CTRunGetAttributes(run) as NSDictionary
      guard let font = attributes[kCTFontAttributeName] as! CTFont? else { return false }
      guard !(CTFontCopyPostScriptName(font) as String).lowercased().contains("lastresort") else { return false }
      let count = CTRunGetGlyphCount(run)
      var glyphs = [CGGlyph](repeating: 0, count: count)
      if count > 0 { CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs) }
      if glyphs.contains(0) { return false }
    }
    return true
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
