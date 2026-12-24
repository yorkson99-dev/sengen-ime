// Sengen IME — local Tianmo encyclopedia JSON vocabulary extraction.
// © 2026 川源文部院. SPDX-License-Identifier: MulanPSL-2.0
//
// Only explicitly permitted structured text is analyzed for a local corpus.
// Never read images, external links or system metadata. No network traffic.

import Foundation

enum SengenJSONVocabulary {
  struct Options {
    var includeSpoilers = false
    var includeDrafts = false
    var includeBody = false
  }

  struct Extraction {
    let terms: [String]
    let sourceEntryCount: Int
    let omittedEntries: Int
    /// Optional local-only text used for offline token statistics.
    let passages: [String]
  }

  enum ImportError: LocalizedError {
    case unsupportedStructure
    case tooManyEntries
    case noEligibleTerms

    var errorDescription: String? {
      switch self {
      case .unsupportedStructure:
        return "JSON 不含有效的 entries 陣列。請使用百科的「內容 JSON 匯出」，而非圖片備份。"
      case .tooManyEntries:
        return "JSON 條目數超出安全上限，請分批匯出後再匯入。"
      case .noEligibleTerms:
        return "沒有可匯入的繁體中文名稱。請檢查廢止、未定案與劇透過濾條件。"
      }
    }
  }

  /// Only accept whole Chinese names. Ordinary text passages, markup, URL,
  /// one-character function words and punctuation are intentionally rejected.
  static func isSafeName(_ value: String) -> Bool {
    guard (2...12).contains(value.count) else { return false }
    return value.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
  }

  static func extract(
    from data: Data,
    options: Options = .init()
  ) throws -> Extraction {
    let value = try JSONSerialization.jsonObject(with: data)
    let entries: [Any]
    if let root = value as? [String: Any] {
      if let raw = root["entries"] as? [Any] {
        entries = raw
      } else if let wrapped = root["state"] as? [String: Any],
                let raw = wrapped["entries"] as? [Any] {
        entries = raw
      } else {
        throw ImportError.unsupportedStructure
      }
    } else {
      throw ImportError.unsupportedStructure
    }
    guard entries.count <= 10_000 else { throw ImportError.tooManyEntries }

    var words = Set<String>()
    var passages = [String]()
    var passageCharacters = 0
    var omitted = 0
    for raw in entries {
      guard let entry = raw as? [String: Any] else {
        omitted += 1
        continue
      }
      let status = entry["status"] as? String ?? ""
      let spoiler = entry["spoiler"] as? Bool ?? false
      if status == "廢止"
        || (status == "尚未定案" && !options.includeDrafts)
        || (spoiler && !options.includeSpoilers) {
        omitted += 1
        continue
      }
      let names = [entry["name"] as? String].compactMap { $0 }
        + ((entry["aliases"] as? [String]) ?? [])
      for source in names {
        let word = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSafeName(word) else { continue }
        words.insert(word)
      }
      guard words.count <= 5_000 else { throw ImportError.tooManyEntries }
      if options.includeBody {
        // Only the current, authorized content of each eligible entry.
        var currentPassages = [String]()
        // A record can be approved while an individual text field is
        // provisional or retired. Honor its field-level status as well.
        let summaryStatus = entry["summaryStatus"] as? String ?? ""
        let bodyStatus = entry["bodyStatus"] as? String ?? ""
        if eligibleTextStatus(summaryStatus, options: options),
           let summary = entry["summary"] as? String {
          currentPassages.append(summary)
        }
        if eligibleTextStatus(bodyStatus, options: options),
           let body = entry["body"] as? String {
          currentPassages.append(body)
        }
        if let facts = entry["facts"] as? [[String: Any]] {
          for fact in facts where eligibleSubsection(fact, options: options) {
            if let value = fact["value"] as? String { currentPassages.append(value) }
          }
        }
        if let sections = entry["sections"] as? [[String: Any]] {
          for section in sections where eligibleSubsection(section, options: options) {
            if let content = section["content"] as? String { currentPassages.append(content) }
          }
        }
        for passage in currentPassages where !passage.isEmpty {
          passageCharacters += passage.count
          guard passageCharacters <= 2_000_000 else { throw ImportError.tooManyEntries }
          passages.append(passage)
        }
      }
    }

    let ordered = words.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    guard !ordered.isEmpty else { throw ImportError.noEligibleTerms }
    return .init(
      terms: ordered, sourceEntryCount: entries.count,
      omittedEntries: omitted, passages: passages
    )
  }

  private static func eligibleSubsection(
    _ section: [String: Any], options: Options
  ) -> Bool {
    let status = section["status"] as? String ?? ""
    let spoiler = section["spoiler"] as? Bool ?? false
    return eligibleTextStatus(status, options: options)
      && (!spoiler || options.includeSpoilers)
  }

  private static func eligibleTextStatus(_ status: String, options: Options) -> Bool {
    status != "廢止" && (status != "尚未定案" || options.includeDrafts)
  }

  struct Pair: Hashable {
    let name: String
    let readings: [String]

    var dictionaryLine: String {
      "\(name) \(readings.joined(separator: "-")) -3.0"
    }
  }

  /// A reviewer can edit the reading but not inject unknown names.
  /// Comments (starting with '#') and blank lines are ignored.
  static func validateEditedPreview(
    _ text: String, allowedNames: Set<String>
  ) -> (pairs: [Pair], problems: [String]) {
    var result = [Pair]()
    var problems = [String]()
    var seen = Set<Pair>()
    let phonetics = CharacterSet(charactersIn: "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦ")
    let tones = CharacterSet(charactersIn: "ˊˇˋ˙")
    let validScalars = phonetics.union(tones)
    func validSyllable(_ reading: String) -> Bool {
      let scalars = Array(reading.unicodeScalars)
      guard !scalars.isEmpty,
            scalars.allSatisfy(validScalars.contains),
            scalars.contains(where: phonetics.contains) else { return false }
      let tonePositions = scalars.indices.filter { tones.contains(scalars[$0]) }
      return tonePositions.isEmpty || (tonePositions.count == 1 && tonePositions[0] == scalars.count - 1)
    }
    for (index, line) in text.components(separatedBy: .newlines).enumerated() {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
      let columns = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
      guard columns.count == 2, allowedNames.contains(columns[0]) else {
        problems.append("第 \(index + 1) 行：詞語不在本次百科名單內，或格式不正確。")
        continue
      }
      let readings = columns[1].split(separator: "-", omittingEmptySubsequences: false).map(String.init)
      guard readings.count == columns[0].count,
            readings.allSatisfy(validSyllable)
      else {
        problems.append("第 \(index + 1) 行：注音必須與每個中文字一一對應。")
        continue
      }
      let pair = Pair(name: columns[0], readings: readings)
      if seen.insert(pair).inserted { result.append(pair) }
    }
    return (result, problems)
  }
}
