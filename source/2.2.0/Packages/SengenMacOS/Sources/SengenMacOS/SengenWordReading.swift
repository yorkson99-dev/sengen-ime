// 川源輸入法｜只在建詞／匯入時計算讀音。SPDX-License-Identifier: MulanPSL-2.0
import Foundation

@MainActor
enum SengenWordReading {
  enum ReadingError: LocalizedError {
    case invalidWord, unknownReading
    var errorDescription: String? {
      switch self {
      case .invalidWord: return "請輸入 1 至 20 個中文字；不接受空白、標點或英數。"
      case .unknownReading: return "無法可靠判斷這個詞的讀音，尚未新增。請先確認字詞，或在打字時用 Shift＋方向鍵建詞，保留你輸入的正確讀音。"
      }
    }
  }

  private static func dictionaryReadings(_ word: String) -> [String] {
    (LXAssembly.LXFacade.getFactoryReverseLookupData(with: word) ?? [])
      + SengenMoeLexicon.readings(for: word).map { $0.joined(separator: "-") }
  }

  static func corpusReadings(
    for word: String, lookup: @MainActor (String) -> [String] = dictionaryReadings
  ) throws -> [[String]] {
    let primary = try infer(word, lookup: lookup)
    var results = [primary]
    let allowed = CharacterSet(charactersIn: "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙")
    func valid(_ keys: [String], count: Int) -> Bool {
      keys.count == count && keys.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }
    let whole = lookup(word).map { $0.components(separatedBy: "-") }
      .filter { valid($0, count: primary.count) }
    if !whole.isEmpty {
      for reading in whole where !results.contains(reading) {
        results.append(reading)
        if results.count == 4 { break }
      }
      return results
    }
    // For unknown names, change at most one syllable per alternate. Never
    // multiply every possible character reading into a Cartesian product.
    for (index, character) in word.enumerated() {
      for reading in lookup(String(character)) where valid([reading], count: 1) {
        var alternate = primary
        alternate[index] = reading
        guard !results.contains(alternate) else { continue }
        results.append(alternate)
        if results.count == 4 { return results }
      }
    }
    return results
  }

  static func infer(_ word: String, lookup: @MainActor (String) -> [String] = dictionaryReadings) throws -> [String] {
    guard (1...20).contains(word.count), word.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }) else {
      throw ReadingError.invalidWord
    }
    let allowed = CharacterSet(charactersIn: "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙")
    func valid(_ keys: [String], count: Int) -> Bool {
      keys.count == count && keys.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }
    // Prefer whole-word dictionary readings over a polyphonic character's first entry.
    if word.count > 1, let found = lookup(word).map({ $0.components(separatedBy: "-") }).first(where: { valid($0, count: word.count) }) {
      return found
    }
    guard let latin = word.applyingTransform(.mandarinToLatin, reverse: false),
          let bpmf = latin.applyingTransform(StringTransform("Latin-Bopomofo"), reverse: false) else {
      throw ReadingError.unknownReading
    }
    var keys = bpmf.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    guard valid(keys, count: word.count) else { throw ReadingError.unknownReading }
    // Reuse known multi-character words inside an unfamiliar longer proper name.
    let chars = Array(word)
    var cursor = 0
    while cursor < chars.count {
      var matched = false
      if chars.count - cursor >= 2 {
        for length in stride(from: chars.count - cursor, through: 2, by: -1) {
          let part = String(chars[cursor..<(cursor + length)])
          if let found = lookup(part).map({ $0.components(separatedBy: "-") }).first(where: { valid($0, count: length) }) {
            keys.replaceSubrange(cursor..<(cursor + length), with: found)
            cursor += length
            matched = true
            break
          }
        }
      }
      if !matched { cursor += 1 }
    }
    return keys
  }
}
