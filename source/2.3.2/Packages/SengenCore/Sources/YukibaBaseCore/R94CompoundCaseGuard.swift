// SPDX-License-Identifier: LGPL-3.0-or-later
// R94 detached research only. No live caller, lexical mutation or gold lookup.
extension YukibaBaseDecoder {
  public struct R94SplitEvidence: Sendable, Equatable {
    public let wholeID: Int
    public let stemID: Int
    public let suffixID: Int
    // Caller must derive this from independent context, never the target/gold.
    public init(wholeID: Int, stemID: Int, suffixID: Int) {
      self.wholeID = wholeID; self.stemID = stemID; self.suffixID = suffixID
    }
  }

  /// Veto only the R92 event-local bonus for the three R93 cases. Evidence
  /// must be independently obtained; absent evidence is not a veto. This is
  /// a research adapter, NOT a contextual classifier or a live fallback.
  public static func researchR94CaseGuard(length: Int, baseline: [Edge],
    proposed: [Edge], surfaces: [Int: String], splitEvidence: [R94SplitEvidence]) -> [Edge]? {
    guard (1...256).contains(length), baseline.count <= 8192,
      baseline.count == proposed.count, splitEvidence.count <= 256,
      let original = decode(length: length, edges: baseline),
      let proposedPlan = decode(length: length, edges: proposed) else { return nil }
    let byID = Dictionary(uniqueKeysWithValues: baseline.map { ($0.id, $0) })
    for (a, b) in zip(baseline, proposed) {
      guard a.id == b.id, a.start == b.start, a.end == b.end,
        b.score >= a.score, b.score - a.score <= 2 else { return nil }
    }
    let pairs = Set(zip(original.edgeIDs, original.edgeIDs.dropFirst()).map { [$0.0, $0.1] })
    var veto = Set<Int>()
    for proof in splitEvidence {
      guard let whole = byID[proof.wholeID], let stem = byID[proof.stemID],
        let suffix = byID[proof.suffixID],
        whole.end - whole.start == 3, stem.end - stem.start == 2,
        suffix.end - suffix.start == 1, whole.start == stem.start,
        stem.end == suffix.start, suffix.end == whole.end,
        pairs.contains([stem.id, suffix.id]) else { continue }
      switch (surfaces[whole.id], surfaces[stem.id], surfaces[suffix.id]) {
      case ("研究室", "研究", "是"), ("信賴感", "信賴", "敢"), ("家族史", "家族", "使"):
        veto.insert(whole.id)
      default: continue
      }
    }
    veto = Set(proposed.filter { veto.contains($0.id) && $0.score > byID[$0.id]!.score }.map(\.id))
    guard !veto.isEmpty else { return proposed }
    let adjusted = proposed.map { veto.contains($0.id) ? byID[$0.id]! : $0 }
    guard let guardedPlan = decode(length: length, edges: adjusted) else { return nil }
    let spans = veto.compactMap { byID[$0] }.map { $0.start..<$0.end }
    // Reject the trial if either winning path crosses the scope boundary or
    // changes any selected edge outside the affected spans.
    func outside(_ plan: Plan) -> [Int]? {
      var result = [Int]()
      for id in plan.edgeIDs {
        guard let edge = byID[id] else { return nil }
        let overlaps = spans.filter { $0.overlaps(edge.start..<edge.end) }
        if overlaps.isEmpty { result.append(id) }
        else if !overlaps.allSatisfy({ $0.lowerBound <= edge.start && edge.end <= $0.upperBound }) { return nil }
      }
      return result
    }
    guard let before = outside(proposedPlan), let after = outside(guardedPlan),
      before == after else { return nil }
    return adjusted
  }
}
