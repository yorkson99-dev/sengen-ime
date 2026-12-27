// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import TrieKit
import SwiftExtension
#if canImport(OSLog)
import OSLog
#endif

// MARK: - FactoryDictionary

/// 原廠辭典、磁帶資料、注音文資料的持有者（P316）。
///
/// 這三項在 `LXFacade` 尚為「靜態命名空間」時是行程級全域，於是「換一份辭典」必然是全有全無：
/// 任何一份 `LXFacade` 實例都無從持有自己的一份，兩個測試套房也不可能真並行。
/// 本型別把它們收攏成一個可被注入的物件：
///
/// - 生產：`FactoryDictionary.shared` 由 `Shared.InputMode.lexicon` 之兩份實例共持
///   ——同一份 TextMap 只解析一次、反查索引只建一次，行為與記憶體佔用皆與舊制相同。
/// - 測試：各套房自持一份，於是「連上測試辭典」與「斷開」只影響該套房自己。
///
/// 「世代計數器」亦隨之搬家：辭典與磁帶的異動只令**持有該份資料**的實例之查詢快取失效，
/// 不再因為別處換了一張磁帶而全體作廢。
public final class FactoryDictionary: @unchecked Sendable {
  // MARK: Lifecycle

  public init() {}

  // MARK: Public

  /// 預設共享實例（生產環境與舊有靜態 API 之落點）。
  public static var shared = FactoryDictionary()

  // Publish both resources together; preserve the cache invalidation generation.
  private var assets: SengenFactoryAssetSnapshot = .combined(nil) {
    didSet { dictionaryGeneration &+= 1 }
  }

  public var trie: VanguardTrie.TextMapTrie? {
    get { assets.trie }
    set {
      readingSupport = .init()
      assets = .combined(newValue)
    }
  }

  public var functionalTrie: VanguardTrie.TextMapTrie? { assets.functionalTrie }
  public var isComplete: Bool { assets.isComplete }

  /// Parse both before publishing either. Content/role fingerprints are
  /// verified by the asset producer and packaging path, not by this parser.
  public func connectSplit(language: Data, functional: Data) throws {
    #if SENGEN_T1_R6_ASSETS
    let began = DispatchTime.now().uptimeNanoseconds
    // Snapshot value types on the owner thread. The worker never touches
    // the live factory, its caches, or a partially installed dictionary.
    let eten = plainBopomofo.dataMap
    let result = NSMutex(SengenReadingSupportIndex())
    let group = DispatchGroup()
    if language.count >= 512 * 1024 {
      DispatchQueue.global(qos: .userInitiated).async(group: group) {
        result.value = SengenReadingSupportIndex.build(language: language, eten: eten)
      }
    } else {
      result.value = SengenReadingSupportIndex.build(language: language, eten: eten)
    }
    // Also join on malformed input before propagating a parse error.
    defer { group.wait() }
    #endif
    let languageTrie = try VanguardTrie.TextMapTrie(data: language)
    let functionalTrie = try VanguardTrie.TextMapTrie(data: functional)
    #if SENGEN_T1_R6_ASSETS
    let parsed = DispatchTime.now().uptimeNanoseconds
    group.wait()
    let ready = DispatchTime.now().uptimeNanoseconds
    #endif
    installSplit(language: languageTrie, functional: functionalTrie)
    #if SENGEN_T1_R6_ASSETS
    readingSupport = result.value
    #if canImport(OSLog)
    Logger(subsystem: "dev.yorkson99.inputmethod.Sengen", category: "InputFlow")
      .debug("cold_phase=split_build trie_ms=\(Double(parsed - began) / 1_000_000, privacy: .public) support_wait_ms=\(Double(ready - parsed) / 1_000_000, privacy: .public)")
    #endif
    #endif
  }

  // Also permits isolated missing-asset contract tests. The product loader
  // must require a complete verified pair before accepting a release.
  func installSplit(
    language: VanguardTrie.TextMapTrie?,
    functional: VanguardTrie.TextMapTrie?
  ) {
    readingSupport = .init()
    assets = .split(language: language, functional: functional)
  }

  func trie(for entryType: VanguardTrie.Trie.EntryType) -> VanguardTrie.TextMapTrie? {
    assets.trie(for: entryType)
  }

  func tries(for filterType: VanguardTrie.Trie.EntryType) -> [VanguardTrie.TextMapTrie] {
    assets.tries(for: filterType)
  }

  var allTries: [VanguardTrie.TextMapTrie] { assets.allTries }

  func reverseLookup(for value: String) -> [String]? {
    assets.reverseLookup(for: value)
  }

  // MARK: Internal

  var plainBopomofo = LXAssembly.LXPlainBopomofo()
  var readingSupport = SengenReadingSupportIndex()

  /// 原廠辭典世代計數器。
  private(set) var dictionaryGeneration: Int = 0
  /// 磁帶資料世代計數器。
  private(set) var cassetteGeneration: Int = 0

  /// 磁帶資料（唯讀使用；中繼資料由 `LXCassette` 自身提供）。指派即遞增磁帶世代。
  var cassette = LXAssembly.LXCassette() {
    didSet {
      cassetteGeneration &+= 1
    }
  }

  /// 磁帶內容就地變更（而非整顆替換）時，由呼叫端明確遞增世代。
  func bumpCassetteGeneration() {
    cassetteGeneration &+= 1
  }

  /// 辭典內容就地變更時，由呼叫端明確遞增世代。
  func bumpDictionaryGeneration() {
    dictionaryGeneration &+= 1
  }
}

// Reading-conditioned evidence, constructed once per verified split dictionary.
// Counts are DISTINCT dictionary word types, NOT corpus occurrence frequencies.
// No per-keystroke reverse lookup, new candidates, or user data.
struct SengenReadingSupportIndex: Sendable {
  private var counts: [Character: [String: Int]] = [:]
  private var maximum: [Character: Int] = [:]
  private var etenByReading: [String: Set<Character>] = [:]
  private var etenGlyphs: Set<Character> = []
  private var ready = false

  struct Evidence {
    let adjustment: Double
    let attested: Bool
    let unbacked: Bool
  }

  nonisolated static func build(language: Data, eten: [String: [String: String]]) -> Self {
    guard language.count <= 32 * 1024 * 1024,
      let text = String(data: language, encoding: .utf8) else { return .init() }
    // LF and TAB are ASCII boundaries. Avoid a grapheme walk of the whole
    // map; retain the original Character semantics for CRLF inputs.
    let lines: [Substring]
    if text.utf8.contains(13) {
      lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    } else {
      var rows = [Substring]()
      var start = text.startIndex
      let bytes = text.utf8
      for index in bytes.indices where bytes[index] == 10 {
        rows.append(text[start..<index])
        start = bytes.index(after: index)
      }
      rows.append(text[start...])
      lines = rows
    }
    guard let v = lines.firstIndex(of: "#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES"),
      let k = lines.firstIndex(of: "#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP"), v < k else { return .init() }
    var result = Self()
    var offset = 0
    let rowCount = k - v - 1
    for line in lines.dropFirst(k + 1) where !line.isEmpty {
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
      guard fields.count == 3, let start = Int(fields[1]), let count = Int(fields[2]),
        start == offset, count > 0, offset <= rowCount, count <= rowCount - offset else { return .init() }
      let readings = fields[0].split(separator: "-").map(String.init)
      if readings.count >= 2 {
        for row in lines[(v + 1 + offset)..<(v + 1 + offset + count)] {
          let parts = row.split(separator: "\t", omittingEmptySubsequences: false)
          guard parts.count == 3 else { return .init() }
          let glyphs = Array(parts[2])
          guard glyphs.count == readings.count,
            glyphs.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.properties.isIdeographic } }) else { continue }
          for (glyph, reading) in zip(glyphs, readings) {
            result.counts[glyph, default: [:]][reading, default: 0] += 1
          }
        }
      }
      offset += count
    }
    guard offset == rowCount else { return .init() }
    result.maximum = result.counts.mapValues { $0.values.max() ?? 0 }
    for (reading, variants) in eten {
      let glyphs = Set((variants["T"] ?? "").filter { $0.unicodeScalars.allSatisfy { $0.properties.isIdeographic } })
      result.etenByReading[reading] = glyphs
      result.etenGlyphs.formUnion(glyphs)
    }
    result.ready = true
    return result
  }

  func evidence(glyph: Character, reading: String) -> Evidence {
    guard ready, glyph.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }) else {
      return .init(adjustment: 0, attested: false, unbacked: false)
    }
    let count = counts[glyph]?[reading] ?? 0
    let best = maximum[glyph] ?? 0
    let inEten = etenByReading[reading]?.contains(glyph) == true
    // Weak evidence is not an exclusion: keep legal rare readings selectable.
    // If neither source knows the glyph, do not invent a frequency.
    let unbacked = count == 0 && !inEten && (best >= 3 || etenGlyphs.contains(glyph))
    let adjustment = best >= 4 && count * 4 < best
      ? -min(4.0, 2.0 * log10(Double(best + 1) / Double(count + 1))) : 0
    return .init(adjustment: adjustment, attested: count > 0 || inEten, unbacked: unbacked)
  }
}
