// SPDX-License-Identifier: MulanPSL-2.0
// T2/B: bounded, stable alternate witnesses from the same viable raw span.
// No gold targets, lexical score changes, new candidate identities or DP states.
enum YukibaT2RetentionWitnesses {
  static func topTwo(_ hits: [YukibaLexicalHit], reading: [String]) -> [YukibaLexicalHit] {
    typealias Ranked = (offset: Int, hit: YukibaLexicalHit)
    var best = [Ranked]()
    best.reserveCapacity(2)
    func precedes(_ a: Ranked, _ b: Ranked) -> Bool {
      a.hit.score == b.hit.score ? a.offset < b.offset : a.hit.score > b.hit.score
    }
    for (offset, hit) in hits.enumerated() where hit.syllables == reading && hit.score.isFinite {
      if let i = best.firstIndex(where: { $0.hit.text == hit.text }) {
        guard hit.score > best[i].hit.score else { continue }
        best.remove(at: i)
      }
      let item: Ranked = (offset, hit)
      if let i = best.firstIndex(where: { precedes(item, $0) }) {
        best.insert(item, at: i)
      } else if best.count < 2 {
        best.append(item)
      }
      if best.count > 2 { best.removeLast() }
    }
    return best.map(\.hit)
  }

  /// A keeps the best distinct surfaces across viable spans. B preserves
  /// those witnesses verbatim and fills only an unused second slot.
  static func fill(_ baseline: [YukibaLexicalHit], with alternatives: [YukibaLexicalHit]) -> [YukibaLexicalHit] {
    guard baseline.count == 1, let leader = baseline.first else { return baseline }
    var best: YukibaLexicalHit?
    for candidate in alternatives where candidate.text != leader.text && candidate.score.isFinite {
      if best == nil || candidate.score > best!.score { best = candidate }
    }
    return best.map { baseline + [$0] } ?? baseline
  }
}
