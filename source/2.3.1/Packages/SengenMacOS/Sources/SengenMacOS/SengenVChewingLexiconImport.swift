// 川源輸入法：唯音 userdata-cht.txt 合併匯入工具。
// SPDX-License-Identifier: MulanPSL-2.0
import Foundation

/// 匯入唯音的「字詞 注音-注音 [權重] [#覆寫標記]」文字檔。
/// 不改寫原檔、不匯入註解／無效行、不把私人詞庫放入內建全域辭典。
enum SengenVChewingLexiconImport {
  struct Preview {
    let mergedDocument: SengenPhraseDocument
    let addedCount: Int
    let duplicateCount: Int
    let invalidCount: Int
  }

  static func preview(source: String, into existing: SengenPhraseDocument) -> Preview {
    var merged = existing
    var seen = Set(existing.records.map { $0.word + "\u{1F}" + $0.reading })
    var added = 0
    var duplicates = 0
    var invalid = 0
    let normalized = source.hasPrefix("\u{FEFF}") ? String(source.dropFirst()) : source
    for (index, line) in normalized.components(separatedBy: .newlines).enumerated() {
      guard let first = line.first else { continue }
      if first == "#" || first.isWhitespace { continue }
      guard let candidate = SengenPhraseRecord(line: line, lineIndex: index),
        validate(candidate) else {
        invalid += 1
        continue
      }
      let key = candidate.word + "\u{1F}" + candidate.reading
      guard seen.insert(key).inserted else {
        duplicates += 1
        continue
      }
      // 先留下完整原始現有詞庫（含 comments/pragma），只追加新條目。
      _ = merged.upsert(
        SengenPhraseRecord(
          lineIndex: -1,
          word: candidate.word,
          reading: candidate.reading,
          weight: candidate.weight,
          notes: candidate.notes
        ),
        replacing: nil
      )
      added += 1
    }
    return .init(
      mergedDocument: merged, addedCount: added,
      duplicateCount: duplicates, invalidCount: invalid
    )
  }

  static func validate(_ record: SengenPhraseRecord) -> Bool {
    guard !record.word.isEmpty, record.word.count <= 40,
      !record.word.contains(where: { $0.isWhitespace }),
      record.word.first != "#",
      !record.notes.contains("\n"), !record.notes.contains("\r") else { return false }

    // 語意上可能有異讀（例如「什麼」），尊重使用者詞表；
    // 但每個漢字仍需一個合法注音音節，避免不可解析的鍵寫進檔案。
    let syllables = record.reading.split(separator: "-", omittingEmptySubsequences: false)
    guard syllables.count == record.word.count else { return false }
    let legal = "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙"
    let allowed = Set(legal)
    guard syllables.allSatisfy({ !$0.isEmpty && $0.allSatisfy { allowed.contains($0) } }) else {
      return false
    }
    if !record.weight.isEmpty {
      guard let score = Double(record.weight), score.isFinite, score <= 0 else { return false }
    }
    return true
  }
}
