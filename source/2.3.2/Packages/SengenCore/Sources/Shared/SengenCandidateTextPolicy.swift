// © 2026 川源文部院。SPDX-License-Identifier: MulanPSL-2.0
import Foundation
#if os(macOS)
import AppKit
import CoreText
#endif

/// Shared eligibility for ordinary candidates and both macOS candidate windows.
@MainActor
public enum SengenCandidateTextPolicy {
  public static func hasValidScalars(_ value: String) -> Bool {
    !value.unicodeScalars.contains { scalar in
      let point = scalar.value
      return point == 0xFFFD || (0xFDD0...0xFDEF).contains(point) || (point & 0xFFFF) >= 0xFFFE
        || scalar.properties.generalCategory == .unassigned
    }
  }

  #if os(macOS)
  public struct Style: Hashable {
    public let fontName: String
    public let size: Int
    public let locale: String

    public init(fontName: String, size: Int, locale: String) {
      self.fontName = fontName
      self.size = size
      self.locale = locale
    }
  }

  private static let fonts: NSCache<NSString, NSFont> = {
    let result = NSCache<NSString, NSFont>()
    result.countLimit = 16
    return result
  }()

  private static let glyphs: NSCache<NSString, NSNumber> = {
    let result = NSCache<NSString, NSNumber>()
    result.countLimit = 4_096
    return result
  }()

  // CoreText's actual language cascade is stable for a font configuration.
  // Keep a small set cache; a single ideographic scalar has no shaping/IVS
  // context. Complex graphemes continue to use the original CTLine oracle.
  private final class HanCoverageBox {
    let set: CharacterSet
    init(_ set: CharacterSet) { self.set = set }
  }
  private static let hanCoverage: NSCache<NSString, HanCoverageBox> = {
    let result = NSCache<NSString, HanCoverageBox>()
    result.countLimit = 4
    return result
  }()
  public private(set) static var fontCoverageRevision: UInt64 = 0
  private static let fontChangeObservers: [NSObjectProtocol] = {
    let name = Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String)
    let clear: @Sendable (Notification) -> Void = { _ in
      Task { @MainActor in
        fonts.removeAllObjects()
        glyphs.removeAllObjects()
        hanCoverage.removeAllObjects()
        fontCoverageRevision &+= 1
      }
    }
    return [
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: clear),
      DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main, using: clear)
    ]
  }()

  private static func coverage(for font: NSFont, locale: String) -> CharacterSet? {
    _ = fontChangeObservers
    let key = "\(font.fontName)#\(font.pointSize)#\(locale)" as NSString
    if let cached = hanCoverage.object(forKey: key) { return cached.set }
    let base = font as CTFont
    guard let descriptors = CTFontCopyDefaultCascadeListForLanguages(base, [locale] as CFArray) as? [CTFontDescriptor],
          !descriptors.isEmpty else { return nil }
    var set = CharacterSet()
    func include(_ font: CTFont) {
      // LastResort is exactly what shapedRunsAreSupported refuses.
      guard !(CTFontCopyPostScriptName(font) as String).lowercased().contains("lastresort") else { return }
      set.formUnion(CTFontCopyCharacterSet(font) as CharacterSet)
    }
    include(base)
    for descriptor in descriptors {
      include(CTFontCreateWithFontDescriptor(descriptor, font.pointSize, nil))
    }
    hanCoverage.setObject(HanCoverageBox(set), forKey: key)
    return set
  }

  public static func phraseFont(fontName: String, size: CGFloat, locale: String) -> NSFont {
    let key = "\(fontName)#\(size)#\(locale)" as NSString
    if let font = fonts.object(forKey: key) { return font }
    let font = (!fontName.isEmpty ? NSFont(name: fontName, size: size) : nil)
      ?? CTFontCreateUIFontForLanguage(.system, size, locale as CFString)
      ?? NSFont.systemFont(ofSize: size)
    fonts.setObject(font, forKey: key)
    return font
  }

  public static func isDisplayable(_ text: String, style: Style) -> Bool {
    guard hasValidScalars(text) else { return false }
    guard text.unicodeScalars.contains(where: needsGlyphProbe) else { return true }
    return isDisplayable(text, font: phraseFont(fontName: style.fontName,
      size: CGFloat(style.size), locale: style.locale), locale: style.locale)
  }

  public static func isDisplayable(_ text: String, font: NSFont, locale: String) -> Bool {
    guard hasValidScalars(text) else { return false }
    // On the normal Han path this is a set membership, not glyph shaping.
    // Keep the original grapheme oracle for IVS, combining marks and symbols.
    var coverageResolved = false
    var coveredHan: CharacterSet?
    for character in text where character.unicodeScalars.contains(where: needsGlyphProbe) {
      if character.unicodeScalars.count == 1,
         let scalar = character.unicodeScalars.first, scalar.properties.isIdeographic {
        if !coverageResolved {
          coveredHan = coverage(for: font, locale: locale)
          coverageResolved = true
        }
        if let coveredHan {
          guard coveredHan.contains(scalar) else { return false }
          continue
        }
      }
      let key = "\(font.fontName)#\(font.pointSize)#\(locale)#\(character)" as NSString
      if let verdict = glyphs.object(forKey: key) {
        if !verdict.boolValue { return false }
        continue
      }
      let value = NSAttributedString(string: String(character), attributes: [
        .font: font, .languageIdentifier: locale,
      ])
      let supported = shapedRunsAreSupported(value)
      glyphs.setObject(NSNumber(value: supported), forKey: key)
      if !supported { return false }
    }
    return true
  }

  private static func needsGlyphProbe(_ scalar: Unicode.Scalar) -> Bool {
    scalar.value >= 0x80 && !scalar.properties.isWhitespace
  }

  public static func shapedRunsAreSupported(_ text: NSAttributedString) -> Bool {
    let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun]
    guard !runs.isEmpty else { return text.length == 0 }
    for run in runs {
      let attributes = CTRunGetAttributes(run) as NSDictionary
      guard let font = attributes[kCTFontAttributeName] as! CTFont?,
            !(CTFontCopyPostScriptName(font) as String).lowercased().contains("lastresort") else { return false }
      let count = CTRunGetGlyphCount(run)
      if let glyphs = CTRunGetGlyphsPtr(run) {
        for index in 0..<count where glyphs[index] == 0 { return false }
      } else if count > 0 {
        var glyphs = [CGGlyph](repeating: 0, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        if glyphs.contains(0) { return false }
      }
    }
    return true
  }
  #endif
}
