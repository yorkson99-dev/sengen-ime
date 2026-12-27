// SPDX-License-Identifier: MulanPSL-2.0

/// Offline experiments over already audited lattices. Cannot supply a
/// missing reading, alter a manual selection, or perform a runtime adoption.
public enum YukibaS88ContextResearch {
  private static func eligible(_ input: YukibaReadingInput, edges: [YukibaCandidateEdge]) -> Bool {
    !input.containsManualSelection && edges.allSatisfy {
      ($0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental)
        && $0.end - $0.start <= YukibaR1LatticeBuilder.maximumSpan
    }
  }

  /// Apply a bounded within-word bonus from existing signed glyph statistics.
  /// Starting each edge with an empty history makes this a boundary-sensitive
  /// hypothesis, distinct from normal character-stream scoring.
  public static func cohesion(_ lattice: YukibaCandidateLattice,
                              glyph: YukibaS7DualDecoder) -> YukibaCandidateLattice? {
    guard eligible(lattice.input, edges: lattice.edges),
      lattice.edges.count <= YukibaR1LatticeBuilder.maximumTotalEdges else { return nil }
    let edges = lattice.edges.compactMap { edge -> YukibaCandidateEdge? in
      guard edge.end - edge.start > 1, edge.text.count == edge.end - edge.start else { return edge }
      let gain = glyph.retentionGain(prefix: "", candidate: edge.text, following: "") ?? 0
      return .init(id: edge.id, start: edge.start, end: edge.end, syllables: edge.syllables,
        text: edge.text, lexicalScore: edge.lexicalScore + 0.25 * max(-1, min(1, gain)), origin: edge.origin)
    }
    guard edges.count == lattice.edges.count else { return nil }
    return .init(input: lattice.input, edges: edges)
  }

  private struct Span: Hashable {
    let start: Int
    let end: Int
    init(_ edge: YukibaCandidateEdge) { start = edge.start; end = edge.end }
  }

  /// Try one equal-budget exchange per eligible span. Preserve the lexical
  /// winner, unclassified items and source tier; admit only an audited edge
  /// beating the tagged victim with bounded adjacent glyph evidence.
  public static func exchange(_ retained: YukibaCandidateLattice, raw: [YukibaCandidateEdge],
                              glyph: YukibaS7DualDecoder) -> YukibaCandidateLattice? {
    guard eligible(retained.input, edges: retained.edges), eligible(retained.input, edges: raw),
      raw.count <= 4096, retained.edges.count <= YukibaR1LatticeBuilder.maximumTotalEdges,
      YukibaCandidateLattice(input: retained.input, edges: raw) != nil else { return nil }
    let indexed = Dictionary(grouping: retained.edges.indices) { Span(retained.edges[$0]) }
    let pool = Dictionary(grouping: raw, by: Span.init)
    let lexical = YukibaS1Decoder(weights: YukibaS1Weights(ngram: 0)!)?.analyze(retained)
    guard let lexical, lexical.path.text.count == retained.input.syllables.count else { return nil }
    let chars = Array(lexical.path.text)
    var edges = retained.edges
    var changes = 0
    for span in indexed.keys.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
      guard changes < 4, let indices = indexed[span], indices.count > 1,
        indices.count <= YukibaR1LatticeBuilder.maximumPerSpan, let supply = pool[span] else { continue }
      let winner = indices.max {
        let a = edges[$0].lexicalScore, b = edges[$1].lexicalScore
        return a == b ? $0 > $1 : a < b
      }
      guard let victim = indices.reversed().first(where: {
        $0 != winner && !YukibaS0Lexicon.partsOfSpeech(for: edges[$0].text).isEmpty
      }) else { continue }
      let prefix = String(chars[max(0, span.start - 2)..<span.start])
      let suffix = String(chars[span.end..<min(chars.count, span.end + 2)])
      func score(_ edge: YukibaCandidateEdge) -> Double {
        let gain = glyph.retentionGain(prefix: prefix, candidate: edge.text, following: suffix) ?? 0
        return edge.lexicalScore + max(-1, min(1, gain))
      }
      let seen = Set(indices.map { edges[$0].text })
      let unused = supply.filter { $0.origin == edges[victim].origin && !seen.contains($0.text) }
      guard let fresh = unused.enumerated().max(by: {
        let a = score($0.element), b = score($1.element)
        return a == b ? $0.offset > $1.offset : a < b
      })?.element, score(fresh) > score(edges[victim]),
        let replacement = YukibaCandidateEdge(id: edges[victim].id, start: fresh.start, end: fresh.end,
          syllables: fresh.syllables, text: fresh.text, lexicalScore: fresh.lexicalScore, origin: fresh.origin)
      else { continue }
      edges[victim] = replacement
      changes += 1
    }
    return .init(input: retained.input, edges: edges)
  }
}
