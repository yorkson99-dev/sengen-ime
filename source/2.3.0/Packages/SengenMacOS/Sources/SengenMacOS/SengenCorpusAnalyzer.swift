// Sengen IME — offline word and bigram statistics from user-selected text.
// © 2026 川源文部院. SPDX-License-Identifier: MulanPSL-2.0
//
// Apple NaturalLanguage segmentation runs on-device. No inference APIs,
// tokens purchased, usage logs, or background scans.

import Foundation
import NaturalLanguage

enum SengenCorpusAnalyzer {
  struct TermCount {
    let value: String
    let count: Int
  }

  struct BigramCount {
    let previous: String
    let value: String
    let count: Int
  }

  struct Statistics {
    let terms: [TermCount]
    let bigrams: [BigramCount]
    let examinedCharacters: Int
  }

  private struct Pair: Hashable {
    let first: String
    let second: String
  }

  private static let stopWords: Set<String> = [
    "我們", "你們", "他們", "她們", "這個", "那個", "一個", "這些", "那些",
    "但是", "所以", "因為", "如果", "不是", "就是", "沒有", "可以", "應該",
    "自己", "什麼", "怎麼", "一些", "一種", "已經", "現在", "剛剛", "正在",
    "而且", "並且", "可能", "不過", "只是", "如此", "這樣", "那樣", "以及",
    "因此", "或者", "還是", "其中", "部分", "之前", "之後", "起來",
  ]

  private static let punctuation = CharacterSet.punctuationCharacters
    .union(.symbols)
    .union(.newlines)

  /// Limit work before tokenization (the UI has already bounded the file size).
  /// A one-word observation is insufficient to enter the built-in user model.
  static func analyze(_ passages: [String]) -> Statistics {
    var counts = [String: Int]()
    var neighborCounts = [Pair: Int]()
    var characters = 0
    let tokenizer = NLTokenizer(unit: .word)

    for passage in passages {
      if characters >= 2_000_000 { break }
      let capped = String(passage.prefix(2_000_000 - characters))
      characters += capped.count
      tokenizer.string = capped
      var preceding: (word: String, end: String.Index)?
      tokenizer.enumerateTokens(in: capped.startIndex..<capped.endIndex) { range, _ in
        let word = String(capped[range])
        guard isUsableWord(word) else {
          preceding = nil
          return true
        }
        counts[word, default: 0] += 1
        if let previous = preceding {
          let between = String(capped[previous.end..<range.lowerBound])
          if between.rangeOfCharacter(from: punctuation) == nil
            && between.count <= 1 {
            neighborCounts[Pair(first: previous.word, second: word), default: 0] += 1
          }
        }
        preceding = (word, range.upperBound)
        return true
      }
    }

    let terms = counts.compactMap { (word, count) -> TermCount? in
      guard count >= 2, !stopWords.contains(word) else { return nil }
      return .init(value: word, count: count)
    }.sorted { a, b in
      a.count == b.count ? a.value < b.value : a.count > b.count
    }

    let allowed = Set(terms.prefix(600).map(\.value))
    let bigrams = neighborCounts.compactMap { (pair, count) -> BigramCount? in
      guard count >= 2, allowed.contains(pair.first),
            allowed.contains(pair.second) else { return nil }
      return .init(previous: pair.first, value: pair.second, count: count)
    }.sorted { a, b in
      a.count == b.count
        ? a.previous + a.value < b.previous + b.value
        : a.count > b.count
    }

    return .init(
      terms: Array(terms.prefix(600)),
      bigrams: Array(bigrams.prefix(1_200)),
      examinedCharacters: characters
    )
  }

  private static func isUsableWord(_ word: String) -> Bool {
    guard (2...8).contains(word.count) else { return false }
    return word.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
  }
}
