// Sengen IME — versioned, profile-scoped, local corpus lexicon.
// © 2026 川源文部院. SPDX-License-Identifier: LGPL-3.0-or-later
//
// No network access, timers, silent capture of typed text, or cloud training.
// Corpus updates use an isolated file and never edit vChewing / userdata-cht.

import Foundation
import SengenComposition
#if SENGEN_STG_BUILD
import Shared
import SwiftExtension
#endif

@MainActor
public enum SengenProfileLexicon {
  public enum Profile: String, CaseIterable, Codable, Sendable {
    case general
    case creative
    case official

    public var displayName: String {
      switch self {
      case .general: "個人語料"
      case .creative: "小說創作"
      case .official: "公務文書"
      }
    }
  }

  public struct Term: Codable, Hashable, Sendable {
    public let value: String
    public let readings: [String]
    public let occurrences: Int
    public let isProperName: Bool
    public let weight: Double?

    public init(value: String, readings: [String], occurrences: Int, isProperName: Bool, weight: Double? = nil) {
      self.value = value
      self.readings = readings
      self.occurrences = occurrences
      self.weight = weight
      self.isProperName = isProperName
    }
  }

  public struct Context: Codable, Hashable, Sendable {
    public let previous: String
    public let value: String
    public let readings: [String]
    public let occurrences: Int

    public init(previous: String, value: String, readings: [String], occurrences: Int) {
      self.previous = previous
      self.value = value
      self.readings = readings
      self.occurrences = occurrences
    }
  }

  public struct Source: Codable, Sendable, Equatable {
    public let id: String
    public let filename: String?
    public let importedAt: Date?
    public let fingerprint: String
    public let terms: [Term]
    public let contexts: [Context]

    public init(id: String, fingerprint: String, terms: [Term], contexts: [Context], filename: String? = nil, importedAt: Date? = nil) {
      self.filename = filename
      self.importedAt = importedAt
      self.id = id
      self.fingerprint = fingerprint
      self.terms = terms
      self.contexts = contexts
    }
  }

  private struct Archive: Codable, Equatable {
    var version: Int = 1
    var sources: [Source] = []
  }

  public enum CorpusError: LocalizedError {
    case staleSource
    case duplicateTerm
    case unsafeDirectory
    case invalidData
    case fileTooLarge
    case unsupportedArchive

    public var errorDescription: String? {
      switch self {
      case .staleSource: "語料已由其他操作更新，請重新載入後再編輯。"
      case .duplicateTerm: "相同字詞與讀音已存在，沒有重複寫入。"
      case .unsafeDirectory: "語料庫目錄或檔案不是一般檔案，已拒絕寫入。"
      case .invalidData: "匯入資料不符合繁體中文詞音配對規則。"
      case .fileTooLarge: "個人語料庫超過每個情境 8 MB 的安全上限。"
      case .unsupportedArchive: "語料庫格式版本不受支援，沒有覆寫原始資料。"
      }
    }
  }

  public struct ImportResult {
    public let terms: Int
    public let contexts: Int
    public let replacedSource: Bool
    public let unchanged: Bool
  }

  public private(set) static var activeProfile: Profile = .general
  /// Included in LXFacade cache fingerprint. Incremented on any mutation.
  public private(set) static var generation: Int = 0

  private static var unified = false
  private static var baseURL: URL?
  private static var archives = [Profile: Archive]()
  private static var plainIndex = [String: [SengenComposition.Gram]]()
  private static var contextualIndex = [String: [SengenComposition.Gram]]()

  public static func configure(directory: URL, preferred: Profile, unified: Bool = false) throws {
    var configured = false
    defer { if !configured { invalidateConfiguration() } }
    let folder = directory.standardizedFileURL
    try verifySafeFolder(folder)
    var newArchives = [Profile: Archive]()
    for profile in Profile.allCases {
      let url = folder.appendingPathComponent(profile.rawValue + ".json")
      try verifySafeFile(url)
      guard FileManager.default.fileExists(atPath: url.path) else {
        newArchives[profile] = .init()
        continue
      }
      let data = try Data(contentsOf: url)
      guard data.count <= 8 * 1_024 * 1_024 else { throw CorpusError.fileTooLarge }
      let parsed = try JSONDecoder().decode(Archive.self, from: data)
      guard parsed.version == 1 else { throw CorpusError.unsupportedArchive }
      for source in parsed.sources { try validate(source) }
      newArchives[profile] = parsed
    }
    Self.unified = unified
    archives = newArchives
    baseURL = folder
    activeProfile = preferred
    rebuildIndex()
    configured = true
  }

  /// A rejected root must not leave the previous root available for queries or writes.
  public static func invalidateConfiguration() {
    baseURL = nil
    archives.removeAll()
    rebuildIndex()
  }

  /// Imports use the cached union for deduplication, so verify every profile,
  /// not merely the destination. No writes on a stale or corrupt snapshot.
  public static func validateImportSnapshot() throws {
    guard let baseURL else { throw CorpusError.unsafeDirectory }
    try verifySafeFolder(baseURL)
    for profile in Profile.allCases {
      let url = baseURL.appendingPathComponent(profile.rawValue + ".json")
      try verifySafeFile(url)
      let expected = archives[profile] ?? .init()
      guard FileManager.default.fileExists(atPath: url.path) else {
        guard expected.sources.isEmpty else { throw CorpusError.staleSource }
        continue
      }
      let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
      guard size <= 8 * 1_024 * 1_024 else { throw CorpusError.fileTooLarge }
      let bytes = try Data(contentsOf: url)
      guard bytes.count <= 8 * 1_024 * 1_024 else { throw CorpusError.fileTooLarge }
      guard try JSONDecoder().decode(Archive.self, from: bytes) == expected else {
        throw CorpusError.staleSource
      }
    }
  }

  public static func activate(_ profile: Profile) {
    guard profile != activeProfile else { return }
    activeProfile = profile
    rebuildIndex()
  }

  public static func importSource(_ source: Source, into profile: Profile) throws -> ImportResult {
    guard let baseURL else { throw CorpusError.unsafeDirectory }
    try validate(source)
    try validateImportSnapshot()
    let url = baseURL.appendingPathComponent(profile.rawValue + ".json")
    try verifySafeFolder(baseURL)
    try verifySafeFile(url)

    var archive = archives[profile] ?? .init()
    let oldIndex = archive.sources.firstIndex { $0.id == source.id }
    if let oldIndex, archive.sources[oldIndex].fingerprint == source.fingerprint,
       archive.sources[oldIndex].terms == source.terms,
       archive.sources[oldIndex].contexts == source.contexts {
      // Re-reviewing a source with revised Zhuyin must still save the
      // correction even when the source JSON/TXT bytes are unchanged.
      return .init(terms: 0, contexts: 0, replacedSource: true, unchanged: true)
    }
    if let oldIndex {
      archive.sources[oldIndex] = source
    } else {
      archive.sources.append(source)
    }
    // Cap total source count / index size, not only the preview display size.
    guard archive.sources.count <= 64,
          archive.sources.reduce(0, { $0 + $1.terms.count }) <= 15_000,
          archive.sources.reduce(0, { $0 + $1.contexts.count }) <= 30_000 else {
      throw CorpusError.fileTooLarge
    }
    let payload = try JSONEncoder().encode(archive)
    guard payload.count <= 8 * 1_024 * 1_024 else { throw CorpusError.fileTooLarge }
    try FileManager.default.createDirectory(
      at: baseURL, withIntermediateDirectories: true
    )
    try validateImportSnapshot()
    do {
      try payload.write(to: url, options: .atomic)
      try verifySafeFile(url)
      guard try Data(contentsOf: url) == payload else { throw CorpusError.staleSource }
    } catch {
      // The write outcome is uncertain; do not serve or write a stale archive.
      invalidateConfiguration()
      throw error
    }
    archives[profile] = archive
    if unified || activeProfile == profile { rebuildIndex() }
    return .init(
      terms: source.terms.count,
      contexts: source.contexts.count,
      replacedSource: oldIndex != nil,
      unchanged: false
    )
  }

  public static func hasEntry(readings: [String]) -> Bool {
    plainIndex[readings.joined(separator: "-")] != nil
  }

  /// Stable, read-only snapshot for the imported lexicon editor and JSON export.
  public static var importedSources: [Source] {
    var result = [String: Source]()
    for profile in [Profile.creative, .official, .general] {
      for source in archives[profile]?.sources ?? [] { result[source.id] = source }
    }
    return result.values.sorted { $0.id < $1.id }
  }

  /// Editing never appends a single new entry; the selected term must still match its snapshot.
  public static func editImportedTerm(in expected: Source, at index: Int, replacement: Term?) throws {
    guard expected.terms.indices.contains(index) else { throw CorpusError.invalidData }
    var terms = expected.terms
    let old = terms[index]
    if let replacement {
      let key = replacement.readings.joined(separator: "-")
      for source in importedSources {
        for (offset, term) in source.terms.enumerated() {
          if source.id == expected.id && offset == index { continue }
          if term.value == replacement.value && term.readings.joined(separator: "-") == key { throw CorpusError.duplicateTerm }
        }
      }
      terms[index] = replacement
    } else { terms.remove(at: index) }
    // Do not leave obsolete pronunciation/context statistics after editing or deleting a term.
    let contexts = expected.contexts.filter { $0.value != old.value && $0.previous != old.value }
    let updated = Source(id: expected.id, fingerprint: expected.fingerprint,
      terms: terms, contexts: contexts, filename: expected.filename, importedAt: expected.importedAt)
    try replaceImportedSource(updated, expected: expected)
  }

  private static func replaceImportedSource(_ replacement: Source, expected: Source) throws {
    guard let baseURL else { throw CorpusError.unsafeDirectory }
    guard importedSources.first(where: { $0.id == expected.id }) == expected else { throw CorpusError.staleSource }
    try validate(replacement)
    try verifySafeFolder(baseURL)
    var next = archives
    var snapshots = [URL: Data]()
    var pending = [URL: Data]()
    for profile in Profile.allCases {
      guard var archive = next[profile], archive.sources.contains(where: { $0.id == expected.id }) else { continue }
      let url = baseURL.appendingPathComponent(profile.rawValue + ".json")
      try verifySafeFile(url)
      let bytes = try Data(contentsOf: url)
      guard try JSONDecoder().decode(Archive.self, from: bytes) == archives[profile] else { throw CorpusError.staleSource }
      snapshots[url] = bytes
      archive.sources = archive.sources.map { $0.id == expected.id ? replacement : $0 }
      next[profile] = archive
      pending[url] = try JSONEncoder().encode(archive)
    }
    let backup = baseURL.appendingPathComponent("EditBackups", isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
    for (url, bytes) in snapshots { try bytes.write(to: backup.appendingPathComponent(url.lastPathComponent), options: .atomic) }
    var written = [URL]()
    do {
      for (url, bytes) in pending {
        guard try Data(contentsOf: url) == snapshots[url] else { throw CorpusError.staleSource }
        try bytes.write(to: url, options: .atomic)
        written.append(url)
      }
    } catch {
      for url in written where (try? Data(contentsOf: url)) == pending[url] {
        if let bytes = snapshots[url] { try bytes.write(to: url, options: .atomic) }
      }
      throw error
    }
    archives = next
    rebuildIndex()
  }

  /// Remove one batch from every legacy archive, committing memory only after disk succeeds.
  public static func removeImportedSource(id: String) throws {
    guard let baseURL else { throw CorpusError.unsafeDirectory }
    try validateImportSnapshot()
    var next = archives
    var snapshots = [URL: Data]()
    var pending = [URL: Data]()
    for profile in Profile.allCases {
      guard var archive = next[profile], archive.sources.contains(where: { $0.id == id }) else { continue }
      let url = baseURL.appendingPathComponent(profile.rawValue + ".json")
      try verifySafeFile(url)
      let bytes = try Data(contentsOf: url)
      guard bytes.count <= 8 * 1_024 * 1_024,
            try JSONDecoder().decode(Archive.self, from: bytes) == archives[profile] else {
        throw CorpusError.staleSource
      }
      snapshots[url] = bytes
      archive.sources.removeAll { $0.id == id }
      next[profile] = archive
      pending[url] = try JSONEncoder().encode(archive)
    }
    guard !pending.isEmpty else { return }
    // Check each file immediately before writing and verify readback.
    var attempted = [URL]()
    do {
      for url in pending.keys.sorted(by: { $0.path < $1.path }) {
        try verifySafeFolder(baseURL)
        try verifySafeFile(url)
        guard let bytes = pending[url], try Data(contentsOf: url) == snapshots[url] else {
          throw CorpusError.staleSource
        }
        attempted.append(url)
        try bytes.write(to: url, options: .atomic)
        try verifySafeFile(url)
        guard try Data(contentsOf: url) == bytes else { throw CorpusError.staleSource }
      }
      // Recheck even unchanged profiles before publishing the next union.
      for profile in Profile.allCases {
        let url = baseURL.appendingPathComponent(profile.rawValue + ".json")
        try verifySafeFolder(baseURL)
        try verifySafeFile(url)
        let expected = next[profile] ?? .init()
        if FileManager.default.fileExists(atPath: url.path) {
          let bytes = try Data(contentsOf: url)
          guard bytes.count <= 8 * 1_024 * 1_024,
                try JSONDecoder().decode(Archive.self, from: bytes) == expected,
                pending[url].map({ $0 == bytes }) ?? true else {
            throw CorpusError.staleSource
          }
        } else if pending[url] != nil || !expected.sources.isEmpty {
          throw CorpusError.staleSource
        }
      }
    } catch {
      let originalError = error
      var rollbackFailed = false
      for url in attempted.reversed() {
        do {
          try verifySafeFolder(baseURL)
          try verifySafeFile(url)
          guard let original = snapshots[url], let proposed = pending[url] else {
            throw CorpusError.staleSource
          }
          let observed = try Data(contentsOf: url)
          if observed == original { continue }
          guard observed == proposed else { throw CorpusError.staleSource }
          try original.write(to: url, options: .atomic)
          try verifySafeFile(url)
          guard try Data(contentsOf: url) == original else { throw CorpusError.staleSource }
        } catch {
          // Never overwrite an unrecognized external edit.
          rollbackFailed = true
        }
      }
      invalidateConfiguration()
      if rollbackFailed {
        throw NSError(domain: "SengenCorpus", code: 7, userInfo: [
          NSLocalizedDescriptionKey: "刪除語料失敗，部分檔案無法確認還原；已停用語料索引，請重新檢查。",
          NSUnderlyingErrorKey: originalError,
        ])
      }
      throw originalError
    }
    archives = next
    rebuildIndex()
  }

  /// Call only after the UI has confirmed deletion and backed up these files.
  public static func clearImportedSources() throws {
    guard let baseURL else { throw CorpusError.unsafeDirectory }
    try verifySafeFolder(baseURL)
    for profile in Profile.allCases {
      try verifySafeFile(baseURL.appendingPathComponent(profile.rawValue + ".json"))
    }
    for profile in Profile.allCases {
      let url = baseURL.appendingPathComponent(profile.rawValue + ".json")
      if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    archives.removeAll()
    rebuildIndex()
  }

  public static func unigrams(readings: [String]) -> [SengenComposition.Gram] {
    plainIndex[readings.joined(separator: "-")] ?? []
  }

  public static func contextualGrams(readings: [String]) -> [SengenComposition.Gram] {
    contextualIndex[readings.joined(separator: "-")] ?? []
  }

  private static func rebuildIndex() {
    var plain = [String: [SengenComposition.Gram]]()
    var contexts = [String: [SengenComposition.Gram]]()
    // Preserve legacy files. General imports override same-source older profiles.
    var sourcesByID = [String: Source]()
    for profile in (unified ? [.creative, .official, .general] : [activeProfile]) {
      for source in archives[profile]?.sources ?? [] { sourcesByID[source.id] = source }
    }
    let sources = sourcesByID.values.sorted { $0.id < $1.id }
    var terms = [String: Term]()
    var neighbors = [String: Context]()

    // The same phrase can appear in an encyclopedia and a novel. Combine
    // offline frequency evidence instead of making the first import win.
    for source in sources {
      for term in source.terms {
        let signature = term.readings.joined(separator: "-") + "\t" + term.value
        if let old = terms[signature] {
          terms[signature] = .init(
            value: term.value, readings: term.readings,
            occurrences: min(1_000_000, old.occurrences + term.occurrences),
            isProperName: old.isProperName || term.isProperName, weight: old.weight ?? term.weight
          )
        } else {
          terms[signature] = term
        }
      }
      for pair in source.contexts {
        let signature = pair.readings.joined(separator: "-")
          + "\t" + pair.previous + "\t" + pair.value
        if let old = neighbors[signature] {
          neighbors[signature] = .init(
            previous: pair.previous, value: pair.value,
            readings: pair.readings,
            occurrences: min(1_000_000, old.occurrences + pair.occurrences)
          )
        } else {
          neighbors[signature] = pair
        }
      }
    }

    for term in terms.values {
      let key = term.readings.joined(separator: "-")
      // Explicit names rank above inferred terms, but never use an
      // unbounded hard override and never mutate the manual user dictionary.
      let score = term.weight ?? (term.isProperName ? -0.5
        : -7.5 + min(1.3, Double(term.occurrences) * 0.08))
      plain[key, default: []].append(
        SengenComposition.Gram(keyArray: term.readings, current: term.value, probability: score)
      )
    }
    for pair in neighbors.values {
      let key = pair.readings.joined(separator: "-")
      let score = -6.0 + min(2.0, log(Double(max(2, pair.occurrences))) * 0.55)
      contexts[key, default: []].append(
        SengenComposition.Gram(
          keyArray: pair.readings,
          current: pair.value,
          previous: pair.previous,
          anterior: nil,
          probability: score
        )
      )
    }
    plainIndex = plain
    contextualIndex = contexts
    generation &+= 1
  }

  private static func validate(_ source: Source) throws {
    guard !source.id.isEmpty, source.id.count <= 128,
          !source.fingerprint.isEmpty, source.fingerprint.count <= 128,
          source.terms.count <= 3_000, source.contexts.count <= 8_000 else {
      throw CorpusError.invalidData
    }
    for term in source.terms {
      guard (1...40).contains(term.value.count),
            term.value.count == term.readings.count,
            term.occurrences > 0, term.occurrences <= 1_000_000,
            term.value.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }),
            (term.weight == nil || (term.weight!.isFinite && term.weight! <= 0)),
            validReadings(term.readings) else { throw CorpusError.invalidData }
    }
    for pair in source.contexts {
      guard (2...12).contains(pair.value.count),
            pair.value.count == pair.readings.count,
            (2...12).contains(pair.previous.count),
            pair.occurrences >= 2, pair.occurrences <= 1_000_000,
            validReadings(pair.readings) else { throw CorpusError.invalidData }
    }
  }

  private static func validReadings(_ readings: [String]) -> Bool {
    let symbols = CharacterSet(charactersIn:
      "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙"
    )
    return !readings.isEmpty && readings.allSatisfy { reading in
      !reading.isEmpty && reading.unicodeScalars.allSatisfy(symbols.contains)
    }
  }

  private static func verifySafeFolder(_ url: URL) throws {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir)
      else { throw CorpusError.unsafeDirectory }
    #endif
    guard !url.path.isEmpty else { throw CorpusError.unsafeDirectory }
    let fm = FileManager.default
    // An existing symlink can redirect corpus writes to vChewing or other files.
    for component in [
      url,
      url.deletingLastPathComponent(),
    ] {
      guard (try? fm.destinationOfSymbolicLink(atPath: component.path)) == nil else {
        throw CorpusError.unsafeDirectory
      }
      guard fm.fileExists(atPath: component.path) else { continue }
      let kind = try component.resourceValues(forKeys: [
        .isSymbolicLinkKey, .isDirectoryKey,
      ])
      guard kind.isSymbolicLink != true,
            kind.isDirectory == true else { throw CorpusError.unsafeDirectory }
    }
  }

  private static func verifySafeFile(_ url: URL) throws {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir)
      else { throw CorpusError.unsafeDirectory }
    #endif
    guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else {
      throw CorpusError.unsafeDirectory
    }
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    let value = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard value.isSymbolicLink != true,
          value.isRegularFile == true else { throw CorpusError.unsafeDirectory }
  }
}
