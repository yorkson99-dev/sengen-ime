// 川源輸入法｜雪牙 R2：可重現、無模型的唯讀最佳完整路徑解碼器。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Separate pure-Swift package. NOT linked to macOS Release; no IMK writes,
// network calls, timers, disk access, B0 gold, or P1 memory modifications.

/// A deliberately simple *baseline*, not an optimized semantic decoder.
///
/// The winner maximizes the sum of existing lexical scores. On an exact
/// score tie, preserve lexicographically earlier source-edge order in the
/// supplied lattice. There is no artificial word-count bonus or hardcoded
/// Chinese grammar correction. Missing coverage always returns nil so the
/// caller can keep the existing Homa output.
public struct YukibaR2Decoder: YukibaDecoding, Sendable {
  public init() {}

  private struct BestPath {
    let score: Double
    /// Original edge indices, retained so equal-score ties are deterministic.
    let edgeIndices: [Int]
  }

  public func decode(_ lattice: YukibaCandidateLattice) -> YukibaDecodedPath? {
    let input = lattice.input
    let count = input.syllables.count

    // Stronger than the R0 route gate: an explicit manual choice is never
    // converted into a competing proposal, even in an offline test.
    guard !input.containsManualSelection,
      (1...YukibaR1LatticeBuilder.maximumInputSyllables).contains(count),
      lattice.edges.count <= YukibaR1LatticeBuilder.maximumTotalEdges
    else { return nil }

    // No index sorting / dictionary enumeration dependence. Preserve source
    // supplier order inside each starting position.
    var outgoing = Array(repeating: [Int](), count: count)
    for (index, edge) in lattice.edges.enumerated() {
      guard edge.start < count, edge.end <= count,
        edge.end > edge.start, edge.lexicalScore.isFinite
      else { return nil }
      outgoing[edge.start].append(index)
    }

    // Acyclic DAG: edges always move forward in syllable offsets.
    // O(syllables + edges * maximumSyllables), bounded by R1 budgets.
    var best = Array<BestPath?>(repeating: nil, count: count + 1)
    best[0] = BestPath(score: 0, edgeIndices: [])

    for start in 0..<count {
      guard let prefix = best[start] else { continue }
      for index in outgoing[start] {
        let edge = lattice.edges[index]
        let score = prefix.score + edge.lexicalScore
        // Two individually finite doubles can still overflow when added.
        guard score.isFinite else { continue }
        let proposed = BestPath(
          score: score, edgeIndices: prefix.edgeIndices + [index]
        )
        if let old = best[edge.end] {
          if proposed.score > old.score ||
            (proposed.score == old.score &&
              proposed.edgeIndices.lexicographicallyPrecedes(old.edgeIndices)) {
            best[edge.end] = proposed
          }
        } else {
          best[edge.end] = proposed
        }
      }
    }

    guard let winner = best[count], !winner.edgeIndices.isEmpty else {
      return nil  // Cannot fully cover every syllable with actual candidates.
    }
    let edges = winner.edgeIndices.map { lattice.edges[$0] }
    let result = YukibaDecodedPath(
      generation: input.generation,
      edgeIDs: edges.map(\.id),
      text: edges.map(\.text).joined(),
      score: winner.score
    )
    // Do not return a partial path, even if a future caller constructs a
    // non-standard lattice or the score representation is changed.
    guard let result, result.isComplete(on: lattice) else { return nil }
    return result
  }
}

/// R2 never promotes a generated proposal into the user's active composition.
/// This helper reports eligibility only; the platform continues to commit
/// Homa's result until a future, independently gated rollout is approved.
public enum YukibaR2Shadow {
  public static func inspect(
    lattice: YukibaCandidateLattice?,
    mode: YukibaR0Mode = .homaOnly,
    decoder: YukibaR2Decoder = .init()
  ) -> (route: YukibaR0Route, proposal: YukibaDecodedPath?) {
    guard let lattice, mode == .experimentalShadow,
      !lattice.input.containsManualSelection,
      let proposal = decoder.decode(lattice)
    else { return (.homa, nil) }
    let route = YukibaR0Router.route(
      input: lattice.input, lattice: lattice, proposed: proposal, mode: mode
    )
    return route == .shadowEligible ? (route, proposal) : (.homa, nil)
  }
}
