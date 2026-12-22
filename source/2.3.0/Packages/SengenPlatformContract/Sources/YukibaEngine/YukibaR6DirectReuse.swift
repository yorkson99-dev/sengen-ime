// 川源雪牙 R6｜只在離線研究中重用 R1 已驗證候選邊。
// SPDX-License-Identifier: MulanPSL-2.0
//
// No external dictionary, persistence, InputMethodKit or user-memory writes.
// This internal builder only accepts exact terminal edits in an unchanged
// lexicon generation. R3 is responsible for cursor/revision/manual gating.

enum YukibaR6DirectReuse {
  struct Outcome {
    let lattice: YukibaCandidateLattice?
    let queriedSpanCount: Int
    let reusedSpanCount: Int
  }

  private static func spanCount(_ syllables: Int) -> Int {
    (0..<syllables).reduce(0) {
      $0 + Swift.min(YukibaR1LatticeBuilder.maximumSpan, syllables - $1)
    }
  }

  /// Assumes `previous` came from the R1 bounded lattice builder, not an
  /// externally supplied arbitrary lattice. Reuse preserves already selected
  /// lexical score, order, IDs and negative (empty) spans unchanged.
  static func build(
    input: YukibaReadingInput,
    previous: YukibaCandidateLattice,
    lookupNew: ([String]) -> [YukibaLexicalHit]
  ) -> Outcome? {
    let old = previous.input.syllables
    let fresh = input.syllables
    let oldCount = old.count
    let newCount = fresh.count
    let budget = YukibaR1LatticeBuilder.maximumTotalEdges
    guard !previous.input.containsManualSelection, !input.containsManualSelection,
      previous.input.generation < UInt64.max,
      input.generation == previous.input.generation + 1,
      (1...YukibaR1LatticeBuilder.maximumInputSyllables).contains(newCount),
      (1...YukibaR1LatticeBuilder.maximumInputSyllables).contains(oldCount),
      previous.edges.count <= budget
    else { return nil }

    if newCount == oldCount - 1 {
      guard Array(old.dropLast()) == fresh else { return nil }
      // Removing the last syllable only removes spans ending past newCount.
      // The surviving R1 edge IDs and their ordering remain identical.
      let reused = spanCount(newCount)
      let retained = previous.edges.filter { $0.end <= newCount }
      return Outcome(
        lattice: YukibaCandidateLattice(input: input, edges: retained),
        queriedSpanCount: 0, reusedSpanCount: reused
      )
    }
    guard newCount == oldCount + 1,
      Array(fresh.dropLast()) == old else { return nil }

    let reused = spanCount(oldCount)
    var queried = 0
    var resultEdges = [YukibaCandidateEdge]()
    resultEdges.reserveCapacity(Swift.min(budget, previous.edges.count + 24))
    var oldIndex = 0
    // Full R1 order is: start ascending, then end ascending, then supplied
    // score/tie order. New spans are exactly those ending at newCount.
    // Interleave the one new span *after* each start's existing edges.
    for start in 0..<newCount {
      while oldIndex < previous.edges.count,
        previous.edges[oldIndex].start == start {
        resultEdges.append(previous.edges[oldIndex])
        oldIndex += 1
      }
      guard newCount - start <= YukibaR1LatticeBuilder.maximumSpan else {
        continue
      }
      queried += 1
      let reading = Array(fresh[start..<newCount])
      guard let accepted = YukibaR1LatticeBuilder.selectedEdges(
        start: start, end: newCount, reading: reading,
        hits: lookupNew(reading)
      ) else {
        return Outcome(lattice: nil, queriedSpanCount: queried,
                       reusedSpanCount: reused)
      }
      resultEdges.append(contentsOf: accepted)
      guard resultEdges.count <= budget else {
        return Outcome(lattice: nil, queriedSpanCount: queried,
                       reusedSpanCount: reused)
      }
    }
    // The trusted R1 lattice should have been consumed completely. If the
    // source invariant ever changes, reject instead of silently losing edges.
    guard oldIndex == previous.edges.count else { return nil }
    return Outcome(
      lattice: YukibaCandidateLattice(input: input, edges: resultEdges),
      queriedSpanCount: queried, reusedSpanCount: reused
    )
  }
}
