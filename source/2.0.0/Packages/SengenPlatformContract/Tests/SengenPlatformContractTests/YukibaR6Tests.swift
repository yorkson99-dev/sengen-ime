// 雪牙 R6｜增量候選邊直接重用的全量等價、安全與上限測試。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private let tones = ["ㄨㄛˇ", "ㄗㄞˋ", "ㄕˋ", "ㄌㄧˇ", "ㄎㄢˋ"]

private func request(_ count: Int, generation: UInt64) -> YukibaReadingInput {
  YukibaReadingInput(generation: generation,
                     syllables: (0..<count).map { tones[$0 % tones.count] })!
}

private func richHits(_ keys: [String]) -> [YukibaLexicalHit] {
  guard keys.count <= 3 else { return [] }
  let score = -Double(keys.count)
  // Equal scores, a duplicate spelling with lower score, and a wrong key.
  // R1 must retain supplier order, deduplicate and ignore mismatched readings.
  let entries: [(String, Double, [String])] = [
    ("甲", score, keys),
    ("乙", score, keys),
    ("甲", score - 5, keys),
    ("錯", score + 10, ["ㄇㄚ"]),
  ]
  return entries.compactMap {
    YukibaLexicalHit(text: $0.0, syllables: $0.2,
                     score: $0.1, origin: .legacyMerged)
  }
}

private func sessionResult(
  first: YukibaReadingInput,
  next: YukibaReadingInput,
  strategy: YukibaR3IncrementalStrategy,
  lookup: ([String]) -> [YukibaLexicalHit]
) -> YukibaR3Result {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: first, cursorSyllableOffset: first.syllables.count,
    lexiconRevision: 15, mode: .experimentalShadow, lookup: lookup
  )
  return session.inspect(
    input: next, cursorSyllableOffset: next.syllables.count,
    lexiconRevision: 15, mode: .experimentalShadow, strategy: strategy,
    lookup: lookup
  )
}

@Test("R6: every append length through 16 syllables equals R1 and legacy R3")
func appendsMatchFullLattice() throws {
  for length in 1..<YukibaR1LatticeBuilder.maximumInputSyllables {
    let old = request(length, generation: 11)
    let next = request(length + 1, generation: 12)
    let source = try #require(YukibaR1LatticeBuilder.build(
      input: old, lookup: richHits
    ))
    let full = try #require(YukibaR1LatticeBuilder.build(
      input: next, lookup: richHits
    ))
    let direct = try #require(YukibaR6DirectReuse.build(
      input: next, previous: source, lookupNew: richHits
    ))
    #expect(direct.lattice == full)
    #expect(direct.reusedSpanCount > 0)
    #expect(direct.queriedSpanCount ==
            Swift.min(length + 1, YukibaR1LatticeBuilder.maximumSpan))

    let legacy = sessionResult(first: old, next: next,
                               strategy: .legacyRebuild, lookup: richHits)
    let optimized = sessionResult(first: old, next: next,
                                  strategy: .directEdgeReuse, lookup: richHits)
    #expect(legacy.route == optimized.route)
    #expect(legacy.proposal == optimized.proposal)
    #expect(legacy.metrics.candidateCount == optimized.metrics.candidateCount)
    #expect(legacy.metrics.queriedSpanCount == optimized.metrics.queriedSpanCount)
    #expect(legacy.metrics.reusedSpanCount == optimized.metrics.reusedSpanCount)
    #expect(optimized.metrics.build == .incremental)
  }
}

@Test("R6: every terminal deletion preserves old candidate order and ID")
func deletionsMatchFullLattice() throws {
  for length in 2...YukibaR1LatticeBuilder.maximumInputSyllables {
    let old = request(length, generation: 60)
    let next = request(length - 1, generation: 61)
    let source = try #require(YukibaR1LatticeBuilder.build(
      input: old, lookup: richHits
    ))
    let full = try #require(YukibaR1LatticeBuilder.build(
      input: next, lookup: richHits
    ))
    let direct = try #require(YukibaR6DirectReuse.build(
      input: next, previous: source, lookupNew: { _ in
        Issue.record("Deletion must not look up any dictionary span")
        return []
      }
    ))
    #expect(direct.lattice == full)
    #expect(direct.queriedSpanCount == 0)
    let legacy = sessionResult(first: old, next: next,
                               strategy: .legacyRebuild, lookup: richHits)
    let optimized = sessionResult(first: old, next: next,
                                  strategy: .directEdgeReuse, lookup: richHits)
    #expect(legacy.proposal == optimized.proposal)
    #expect(optimized.metrics.queriedSpanCount == 0)
    #expect(optimized.metrics.build == .incremental)
  }
}

@Test("R6: ties, duplicate spellings, negative spans and final truncation remain exact")
func equalScoreAndNegativeSpanRetention() throws {
  let first = request(3, generation: 1)
  let next = request(4, generation: 2)
  func hits(_ keys: [String]) -> [YukibaLexicalHit] {
    guard keys.count <= 2 else { return [] }
    return (0..<15).compactMap { rank in
      YukibaLexicalHit(
        text: rank == 14 ? "乙" : "字\(rank)",
        syllables: keys,
        score: rank < 12 ? -1 : -3,
        origin: .factory
      )
    }
  }
  let old = try #require(YukibaR1LatticeBuilder.build(input: first, lookup: hits))
  let fresh = try #require(YukibaR1LatticeBuilder.build(input: next, lookup: hits))
  let direct = try #require(
    YukibaR6DirectReuse.build(input: next, previous: old, lookupNew: hits)
  )
  #expect(direct.lattice == fresh)
  #expect(fresh.edges.allSatisfy { $0.lexicalScore == -1 })
  // Every valid two- or one-syllable span keeps the same 12 bounded entries.
  let chosen = fresh.edges.filter { $0.start == 0 && $0.end == 1 }
  #expect(chosen.count == 12)
  #expect(chosen.map(\.id) == (0..<12).map { "r1:0:1:\($0)" })
}

@Test("R6: oversized total candidate lattice fails closed like full build")
func appendOverflowMatchesFullFailure() throws {
  func heavy(_ keys: [String]) -> [YukibaLexicalHit] {
    ["甲", "乙", "丙"].compactMap {
      YukibaLexicalHit(text: $0, syllables: keys, score: -1,
                       origin: .factory)
    }
  }
  let first = request(13, generation: 31)
  let next = request(14, generation: 32)
  let source = try #require(
    YukibaR1LatticeBuilder.build(input: first, lookup: heavy)
  )
  #expect(source.edges.count == 255)
  #expect(YukibaR1LatticeBuilder.build(input: next, lookup: heavy) == nil)
  let direct = try #require(
    YukibaR6DirectReuse.build(input: next, previous: source, lookupNew: heavy)
  )
  #expect(direct.lattice == nil)
  let legacy = sessionResult(first: first, next: next,
                             strategy: .legacyRebuild, lookup: heavy)
  let optimized = sessionResult(first: first, next: next,
                                strategy: .directEdgeReuse, lookup: heavy)
  #expect(legacy.metrics.fallback == .latticeUnavailable)
  #expect(optimized.metrics.fallback == .latticeUnavailable)
  #expect(optimized.proposal == nil)
}

@Test("R6: invalid edit / generation cannot call the trusted-delta helper")
func refusesUnexpectedSourceDelta() throws {
  let first = request(3, generation: 4)
  let snapshot = try #require(
    YukibaR1LatticeBuilder.build(input: first, lookup: richHits)
  )
  let skipped = request(4, generation: 9)
  #expect(YukibaR6DirectReuse.build(
    input: skipped, previous: snapshot, lookupNew: richHits
  ) == nil)
  let changed = YukibaReadingInput(
    generation: 5, syllables: ["ㄨㄛˇ", "ㄨㄛˇ", "ㄕˋ", "ㄌㄧˇ"]
  )!
  #expect(YukibaR6DirectReuse.build(
    input: changed, previous: snapshot, lookupNew: richHits
  ) == nil)
}

@Test("R6: manual selection and source change still prevent any direct reuse")
func directStrategyDoesNotBypassHomaSafetyGate() throws {
  var session = YukibaR3Session()
  let first = request(2, generation: 100)
  let next = request(3, generation: 101)
  _ = session.inspect(input: first, cursorSyllableOffset: 2,
                      lexiconRevision: 20, mode: .experimentalShadow,
                      strategy: .directEdgeReuse, lookup: richHits)
  let changed = session.inspect(
    input: next, cursorSyllableOffset: 3, lexiconRevision: 21,
    mode: .experimentalShadow, strategy: .directEdgeReuse, lookup: richHits
  )
  #expect(changed.metrics.build == .full)
  #expect(changed.metrics.invalidation == .lexiconChanged)

  let manual = YukibaReadingInput(
    generation: 102, syllables: next.syllables, containsManualSelection: true
  )!
  var calls = 0
  let blocked = session.inspect(
    input: manual, cursorSyllableOffset: 3, lexiconRevision: 21,
    mode: .experimentalShadow, strategy: .directEdgeReuse
  ) { _ in calls += 1; return [] }
  #expect(blocked.route == .homa)
  #expect(blocked.proposal == nil)
  #expect(blocked.metrics.fallback == .manualSelection)
  #expect(calls == 0)
}
