// SPDX-License-Identifier: MulanPSL-2.0
// Offline research: bounded raw-lattice path competition, no runtime wiring.
public enum YukibaS88PathResearch {
  public struct Result: Sendable, Equatable {
    public let paths: [YukibaDecodedPath]
    public let expansions: Int
    public let discarded: Int
    public let budgetExhausted: Bool
  }

  // The score closure returns the TOTAL contextual score of a prefix, not
  // an incremental delta. Distinct segmentations remain distinct paths.
  // All raw edges compete before any lexical per-span truncation. This is
  // an approximate beam, not an exact oracle, and may lose future winners.
  public static func search(
    _ lattice: YukibaCandidateLattice,
    width: Int = 16,
    expansionLimit: Int = 8192,
    contextualScore: ([YukibaCandidateEdge]) -> Double
  ) -> Result? {
    searchTotal(lattice, width: width, expansionLimit: expansionLimit) { edges in
      edges.reduce(0) { $0 + $1.lexicalScore } + contextualScore(edges)
    }
  }

  // Exact total score supplied by the comparison model. No separate
  // lexical addition: prevents double counting or scale mismatches.
  public static func searchTotal(
    _ lattice: YukibaCandidateLattice,
    width: Int = 16,
    expansionLimit: Int = 8192,
    totalScore: ([YukibaCandidateEdge]) -> Double?
  ) -> Result? {
    let n = lattice.input.syllables.count
    guard (1...32).contains(n), (1...32).contains(width),
      (1...32768).contains(expansionLimit), lattice.edges.count <= 4096,
      !lattice.input.containsManualSelection,
      lattice.edges.allSatisfy({ $0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental }),
      lattice.edges.allSatisfy({ $0.end - $0.start <= 10 && $0.text.count == $0.end - $0.start })
    else { return nil }
    struct Node {
      let edges: [YukibaCandidateEdge]
      let total: Double
    }
    func better(_ a: Node, _ b: Node) -> Bool {
      if a.total != b.total { return a.total > b.total }
      return a.edges.map(\.id).lexicographicallyPrecedes(b.edges.map(\.id))
    }
    var outgoing = Array(repeating: [YukibaCandidateEdge](), count: n)
    for edge in lattice.edges { outgoing[edge.start].append(edge) }
    for i in outgoing.indices { outgoing[i].sort { $0.id < $1.id } }
    var tables = Array(repeating: [Node](), count: n + 1)
    tables[0] = [Node(edges: [], total: 0)]
    var expansions = 0, discarded = 0
    for start in 0..<n {
      for prefix in tables[start] {
        for edge in outgoing[start] {
          guard expansions < expansionLimit else {
            return Result(paths: [], expansions: expansions, discarded: discarded, budgetExhausted: true)
          }
          expansions += 1
          let path = prefix.edges + [edge]
          guard let total = totalScore(path), total.isFinite else { return nil }
          let node = Node(edges: path, total: total)
          tables[edge.end].append(node)
          tables[edge.end].sort(by: better)
          if tables[edge.end].count > width {
            tables[edge.end].removeLast()
            discarded += 1
          }
        }
      }
    }
    var results = [YukibaDecodedPath]()
    for node in tables[n] {
      guard let path = YukibaDecodedPath(generation: lattice.input.generation,
        edgeIDs: node.edges.map(\.id), text: node.edges.map(\.text).joined(), score: node.total),
        path.isComplete(on: lattice) else { return nil }
      results.append(path)
    }
    return Result(paths: results, expansions: expansions, discarded: discarded, budgetExhausted: false)
  }

  // Small-grid exact comparator under the identical whole-path scorer.
  // Exhaustion or unavailable scoring invalidates the oracle, never a partial answer.
  public static func exhaustiveSmall(
    _ lattice: YukibaCandidateLattice,
    expansionLimit: Int = 4096,
    totalScore: ([YukibaCandidateEdge]) -> Double?
  ) -> Result? {
    let n = lattice.input.syllables.count
    guard (1...8).contains(n), lattice.edges.count <= 32,
      (1...4096).contains(expansionLimit), !lattice.input.containsManualSelection,
      lattice.edges.allSatisfy({ ($0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental) &&
        $0.text.count == $0.end - $0.start }) else { return nil }
    var outgoing = Array(repeating: [YukibaCandidateEdge](), count: n)
    for edge in lattice.edges { outgoing[edge.start].append(edge) }
    for i in outgoing.indices { outgoing[i].sort { $0.id < $1.id } }
    var expansions = 0, exhausted = false, invalid = false
    var best: YukibaDecodedPath?
    func visit(_ position: Int, _ edges: [YukibaCandidateEdge]) {
      if exhausted || invalid { return }
      if position == n {
        guard let score = totalScore(edges), score.isFinite,
          let path = YukibaDecodedPath(generation: lattice.input.generation,
            edgeIDs: edges.map(\.id), text: edges.map(\.text).joined(), score: score),
          path.isComplete(on: lattice) else { invalid = true; return }
        if let old = best {
          if path.score > old.score ||
            (path.score == old.score && path.edgeIDs.lexicographicallyPrecedes(old.edgeIDs)) {
            best = path
          }
        } else { best = path }
        return
      }
      for edge in outgoing[position] {
        if exhausted || invalid { return }
        guard expansions < expansionLimit else { exhausted = true; return }
        expansions += 1
        visit(edge.end, edges + [edge])
      }
    }
    visit(0, [])
    guard !invalid else { return nil }
    return Result(paths: exhausted ? [] : best.map { [$0] } ?? [],
      expansions: expansions, discarded: 0, budgetExhausted: exhausted)
  }
}
