// 川源輸入法｜教育部簡編本原始詞音的唯讀補充索引。
// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import SengenComposition

@MainActor
public enum SengenMoeLexicon {
  public private(set) static var generation = 0
  public private(set) static var entryCount = 0
  private static var index = [String: [String]]()
  private static var reverse = [String: [[String]]]()

  public enum IndexError: Error { case malformed, tooLarge }

  /// Initialize once outside the key event path. Validate the entire replacement before publishing it.
  public static func load(data: Data) throws {
    guard data.count <= 4 * 1_024 * 1_024 else { throw IndexError.tooLarge }
    guard let text = String(data: data, encoding: .utf8) else { throw IndexError.malformed }
    let allowed = Set("ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙")
    var next = [String: [String]]()
    var seen = Set<String>()
    var nextReverse = [String: [[String]]]()
    for line in text.split(separator: "\n") {
      let cells = line.split(separator: "\t", omittingEmptySubsequences: false)
      guard cells.count == 2 else { throw IndexError.malformed }
      let key = String(cells[0]), word = String(cells[1])
      let syllables = key.split(separator: "-", omittingEmptySubsequences: false)
      guard (1...10).contains(word.count), word.count == syllables.count,
        word.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }),
        syllables.allSatisfy({ !$0.isEmpty && $0.allSatisfy { allowed.contains($0) } }) else {
        throw IndexError.malformed
      }
      guard seen.insert(key + "\t" + word).inserted else { continue }
      guard seen.count <= 50_000 else { throw IndexError.tooLarge }
      next[key, default: []].append(word)
      nextReverse[word, default: []].append(syllables.map(String.init))
    }
    reverse = nextReverse
    index = next
    entryCount = seen.count
    generation &+= 1
  }

  public static func readings(for word: String) -> [[String]] { reverse[word] ?? [] }

  public static func hasEntry(readings: [String]) -> Bool {
    index[readings.joined(separator: "-")] != nil
  }

  public static func unigrams(readings: [String]) -> [SengenComposition.Gram] {
    (index[readings.joined(separator: "-")] ?? []).map {
      .init(keyArray: readings, current: $0, probability: -10.0)
    }
  }
}
