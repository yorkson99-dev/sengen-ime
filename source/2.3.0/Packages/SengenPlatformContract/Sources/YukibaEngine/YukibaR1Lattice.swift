// 川源輸入法｜雪牙 R1 唯讀詞庫橋接資料：零 Apple／Homa 依賴。
// SPDX-License-Identifier: MulanPSL-2.0
//
// This is an OFFLINE lattice snapshot, not a decoder or an input method.
// No disk access, model calls, personal-memory writes or sentence tuning.

/// 單個現有詞庫查詢結果，不負責重新建辭典或推測破音字讀音。
public struct YukibaLexicalHit: Sendable, Equatable {
  public let text: String
  public let syllables: [String]
  public let score: Double
  public let origin: YukibaLexiconOrigin

  public init?(text: String, syllables: [String], score: Double, origin: YukibaLexiconOrigin) {
    guard !text.isEmpty, !syllables.isEmpty, score.isFinite,
      YukibaReadingInput(generation: 0, syllables: syllables) != nil
    else { return nil }
    self.text = text
    self.syllables = syllables
    self.score = score
    self.origin = origin
  }
}

/// 限量搬運既有詞庫供應器回傳值。供應器的查詢順序與來源優先權
/// 由原 LXFacade 決定；R1 只驗證讀音與音節跨度、去重後截斷。
public enum YukibaR1LatticeBuilder {
  public static let maximumInputSyllables = 16
  public static let maximumSpan = 10
  public static let maximumPerSpan = 12
  public static let maximumTotalEdges = 256

  public static func build(
    input: YukibaReadingInput,
    lookup: ([String]) -> [YukibaLexicalHit]
  ) -> YukibaCandidateLattice? {
    build(input: input) { _, _, reading in lookup(reading) }
  }

  /// Span-aware entry point for R3. Retains identical full-build ordering,
  /// limits, scoring and edge IDs as the original R1 lookup method.
  /// This does NOT make a cached reading valid: callers must check generation,
  /// cursor position, lexicon revision and complete source syllables first.
  public static func build(
    input: YukibaReadingInput,
    lookupSpan: (Int, Int, [String]) -> [YukibaLexicalHit]
  ) -> YukibaCandidateLattice? {
    let syllables = input.syllables
    guard !syllables.isEmpty, syllables.count <= maximumInputSyllables
    else { return nil }

    var edges = [YukibaCandidateEdge]()
    edges.reserveCapacity(64)
    for start in syllables.indices {
      let endLimit = Swift.min(syllables.count, start + maximumSpan)
      for end in (start + 1)...endLimit {
        let reading = Array(syllables[start..<end])
        guard let accepted = selectedEdges(
          start: start, end: end, reading: reading,
          hits: lookupSpan(start, end, reading)
        ) else { return nil }
        edges.append(contentsOf: accepted)
        // Fail closed instead of silently returning a partial lattice.
        guard edges.count <= maximumTotalEdges else { return nil }
      }
    }
    return YukibaCandidateLattice(input: input, edges: edges)
  }

  // R6: one shared selection routine for full rebuild and trusted-edge
  // reuse. Do not change tie order, per-span truncation or source weights.
  // Internal only: no public candidate-supply API or production IME path.
  static func selectedEdges(
    start: Int, end: Int, reading: [String],
    hits: [YukibaLexicalHit]
  ) -> [YukibaCandidateEdge]? {
    let supplied = hits.enumerated()
      .filter { $0.element.syllables == reading && $0.element.score.isFinite }
      .sorted {
        if $0.element.score == $1.element.score { return $0.offset < $1.offset }
        return $0.element.score > $1.element.score
      }
    var selected = [YukibaCandidateEdge]()
    selected.reserveCapacity(Swift.min(maximumPerSpan, supplied.count))
    var uniqueTexts = Set<String>()
    for item in supplied {
      let hit = item.element
      guard uniqueTexts.insert(hit.text).inserted else { continue }
      let id = "r1:\(start):\(end):\(selected.count)"
      guard let edge = YukibaCandidateEdge(
        id: id, start: start, end: end,
        syllables: hit.syllables, text: hit.text,
        lexicalScore: hit.score, origin: hit.origin
      ) else { return nil }
      selected.append(edge)
      if selected.count >= maximumPerSpan { break }
    }
    return selected
  }
}
