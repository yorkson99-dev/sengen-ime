// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import SengenComposition

// MARK: - SengenComposition.Gram Compatibility Shims

/// Compatibility extensions bridging the legacy Megrez.Unigram field names
/// (`value`, `score`) to SengenComposition.Gram field names (`current`, `probability`).
/// This keeps LexiconAssembly internal code changes minimal during the
/// Megrez → Homa engine migration.
extension SengenComposition.Gram {
  /// Convenience initialiser matching the old Megrez.Unigram signature.
  @inlinable
  public init(
    keyArray: [String] = [],
    value: String = "",
    score: Double = 0,
    id: FIUUID = .init(),
    previous: String? = nil,
    anterior: String? = nil
  ) {
    self.init(
      keyArray: keyArray, current: value,
      previous: previous, anterior: anterior,
      probability: score, backoff: 0, id: id
    )
  }
}

// MARK: - Array<SengenComposition.Gram> Compatibility

extension Array where Element == SengenComposition.Gram {
  /// Given a filter set, deduplicate and filter the gram array in-place.
  /// Ported from legacy `Array<Megrez.Unigram>.consolidate(filter:)`.
  ///
  /// 去重身分自 Phase 324 起含「前驗詞鏈」：同一個詞值在前文不同時的 bigram／trigram
  /// 條目是真實不同的統計資料，若仍以詞值去重，TextMap 內的 multigram 會在進入組句
  /// 引擎之前被靜默丟棄。
  public mutating func consolidate(filter theFilter: Set<String> = .init()) {
    var inserted: [String: Double] = [:]
    var insertedArray: [SengenComposition.Gram] = []
    for neta in self {
      if theFilter.contains(neta.current) { continue }
      let identity = "\(neta.current)\u{1}\(neta.previous ?? "")\u{1}\(neta.anterior ?? "")"
      if inserted.keys.contains(identity) { continue }
      inserted[identity] = neta.probability
      insertedArray.append(neta)
    }
    self = insertedArray
  }
}

// MARK: - SengenComposition.CandidatePair Compatibility Shims

/// Compatibility extensions bridging `Megrez.KeyValuePaired` patterns
/// (e.g. `joinedKey`, `toNGramKey`) to `SengenComposition.CandidatePair`.
extension SengenComposition.CandidatePair {
  /// Join keyArray into a single string with the given separator.
  @inlinable
  public func joinedKey(by separator: String = "-") -> String {
    keyArray.joined(separator: separator)
  }

  /// Produce the ngram key representation used by perception override.
  @inlinable
  public var toNGramKey: String {
    let isValid = !keyArray.joined().isEmpty && !value.isEmpty
    return !isValid ? "()" : "(\(joinedKey()),\(value))"
  }
}

// MARK: - SengenComposition.Assembler Separator Shim

extension SengenComposition.Assembler {
  /// The reading separator, hardcoded to "-". Matches the old `Megrez.Compositor.separator`.
  @inlinable
  public var separator: String { Self.theSeparator }

  /// The reading separator, hardcoded to "-". Matches the old `Megrez.Compositor.separator`.
  @inlinable
  public static var theSeparator: String { "-" }
}
