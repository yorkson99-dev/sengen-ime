// 川源輸入法｜雪牙 R3 增量快取、過期組字與純數值診斷。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private let a = "ㄨㄛˇ"
private let b = "ㄗㄞˋ"
private let c = "ㄓㄜˋ"
private let d = "ㄌㄧˇ"

private func input(
  _ keys: [String] = [a, b],
  generation: UInt64 = 1,
  manual: Bool = false
) -> YukibaReadingInput {
  YukibaReadingInput(
    generation: generation, syllables: keys,
    containsManualSelection: manual
  )!
}

private func lexical(_ keys: [String]) -> [YukibaLexicalHit] {
  func hit(_ word: String, score: Double = -1) -> YukibaLexicalHit {
    YukibaLexicalHit(
      text: word, syllables: keys, score: score,
      origin: .legacyMerged
    )!
  }
  switch keys {
  case [a]: return [hit("我")]
  case [b]: return [hit("在")]
  case [c]: return [hit("這")]
  case [d]: return [hit("裡")]
  case [a, b]: return [hit("我在", score: -1.5)]
  case [c, d]: return [hit("這裡", score: -1.5)]
  default: return []
  }
}

@Test("R3: Homa-only default performs zero dictionary lookups and retains no proposal")
func defaultModeDoesNotLookup() {
  var session = YukibaR3Session()
  var calls = 0
  let output = session.inspect(
    input: input(), cursorSyllableOffset: 2, lexiconRevision: 1
  ) { keys in
    calls += 1
    return lexical(keys)
  }
  #expect(calls == 0)
  #expect(output.route == .homa)
  #expect(output.proposal == nil)
  #expect(output.metrics.fallback == .homaOnly)
  #expect(output.metrics.build == .none)
  #expect(output.metrics.candidateCount == 0)
}

@Test("R3: full build returns accurate counts but no entered text in telemetry")
func fullBuildMetricsHideContent() {
  var session = YukibaR3Session()
  var calls = 0
  let result = session.inspect(
    input: input(), cursorSyllableOffset: 2,
    lexiconRevision: 8, mode: .experimentalShadow
  ) { keys in
    calls += 1
    return lexical(keys)
  }
  #expect(result.route == .shadowEligible)
  #expect(result.proposal?.text == "我在")
  #expect(result.metrics.build == .full)
  #expect(result.metrics.invalidation == .firstBuild)
  #expect(result.metrics.queriedSpanCount == 3)
  #expect(result.metrics.reusedSpanCount == 0)
  #expect(result.metrics.fallback == .none)
  #expect(result.metrics.candidateCount == 3)
  #expect(result.metrics.firstUncoveredBoundary == nil)
  #expect(calls == 3)
  let diagnosticOnly = String(reflecting: result.metrics)
  #expect(!diagnosticOnly.contains("我在"))
  #expect(!diagnosticOnly.contains(a))
}

@Test("R3: terminal append reuses all preceding spans, even empty results")
func appendReusesAllPreviousSpans() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(), cursorSyllableOffset: 2,
    lexiconRevision: 10, mode: .experimentalShadow,
    lookup: lexical
  )
  var queries = [[String]]()
  let next = session.inspect(
    input: input([a, b, c], generation: 2),
    cursorSyllableOffset: 3, lexiconRevision: 10,
    mode: .experimentalShadow
  ) { keys in
    queries.append(keys)
    return lexical(keys)
  }
  #expect(next.metrics.build == .incremental)
  #expect(next.metrics.reusedSpanCount == 3)
  #expect(next.metrics.queriedSpanCount == 3)
  #expect(queries == [[a, b, c], [b, c], [c]])
  #expect(next.route == .shadowEligible)
  #expect(next.proposal?.text == "我在這")
  #expect(next.proposal?.generation == 2)
}

@Test("R3: terminal backspace uses no dictionary queries, including negative cache")
func deletionReusesEarlierSpans() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input([a, b, c], generation: 5),
    cursorSyllableOffset: 3,
    lexiconRevision: 10, mode: .experimentalShadow,
    lookup: lexical
  )
  var calls = 0
  let result = session.inspect(
    input: input([a, b], generation: 6),
    cursorSyllableOffset: 2, lexiconRevision: 10,
    mode: .experimentalShadow
  ) { keys in
    calls += 1
    return lexical(keys)
  }
  #expect(result.metrics.build == .incremental)
  #expect(result.metrics.reusedSpanCount == 3)
  #expect(result.metrics.queriedSpanCount == 0)
  #expect(calls == 0)
  #expect(result.proposal?.text == "我在")
  #expect(result.proposal?.generation == 6)
}

@Test("R3: incremental result must equal fresh R1 lattice and R2 decode")
func incrementalEqualsFullRebuild() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input([a, b], generation: 20),
    cursorSyllableOffset: 2,
    lexiconRevision: 2, mode: .experimentalShadow,
    lookup: lexical
  )
  let nextInput = input([a, b, c, d], generation: 22)
  // A generation jump requires full rebuild.
  let full = session.inspect(
    input: nextInput, cursorSyllableOffset: 4,
    lexiconRevision: 2, mode: .experimentalShadow,
    lookup: lexical
  )
  let lattice = YukibaR1LatticeBuilder.build(input: nextInput, lookup: lexical)!
  let expected = YukibaR2Decoder().decode(lattice)
  #expect(full.metrics.build == .full)
  #expect(full.metrics.invalidation == .skippedGeneration)
  #expect(full.proposal == expected)

  // Now test one-key deletion to demonstrate actual incremental equivalence.
  let downInput = input([a, b, c], generation: 23)
  let incremental = session.inspect(
    input: downInput, cursorSyllableOffset: 3,
    lexiconRevision: 2, mode: .experimentalShadow, lookup: lexical
  )
  let rebuilt = YukibaR1LatticeBuilder.build(input: downInput, lookup: lexical)!
  #expect(incremental.metrics.build == .incremental)
  #expect(incremental.proposal == YukibaR2Decoder().decode(rebuilt))
}

@Test("R3: modifying a middle syllable invalidates cache and performs full lookup")
func editsInsideTextCannotReuseOldSpans() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input([a, b, c], generation: 1),
    cursorSyllableOffset: 3,
    lexiconRevision: 4, mode: .experimentalShadow,
    lookup: lexical
  )
  var queries = 0
  let result = session.inspect(
    input: input([a, c, c], generation: 2),
    cursorSyllableOffset: 3,
    lexiconRevision: 4, mode: .experimentalShadow
  ) { keys in
    queries += 1
    return lexical(keys)
  }
  #expect(result.metrics.build == .full)
  #expect(result.metrics.invalidation == .unsupportedEdit)
  #expect(result.metrics.reusedSpanCount == 0)
  #expect(queries == 6)
}

@Test("R3: lexicon revision invalidates formerly reused word scores")
func dictionaryChangesForceFullSnapshot() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(), cursorSyllableOffset: 2,
    lexiconRevision: 10, mode: .experimentalShadow, lookup: lexical
  )
  let changed = session.inspect(
    input: input([a, b, c], generation: 2), cursorSyllableOffset: 3,
    lexiconRevision: 11, mode: .experimentalShadow, lookup: lexical
  )
  #expect(changed.metrics.build == .full)
  #expect(changed.metrics.invalidation == .lexiconChanged)
  #expect(changed.metrics.reusedSpanCount == 0)
  #expect(changed.metrics.queriedSpanCount == 6)
}

@Test("R3: stale generation is rejected without contaminating newer cache")
func staleResultsNeverPoisonSession() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(generation: 40), cursorSyllableOffset: 2,
    lexiconRevision: 10, mode: .experimentalShadow, lookup: lexical
  )
  var queries = 0
  let stale = session.inspect(
    input: input(generation: 39), cursorSyllableOffset: 2,
    lexiconRevision: 10, mode: .experimentalShadow
  ) { keys in
    queries += 1
    return lexical(keys)
  }
  #expect(stale.route == .homa)
  #expect(stale.metrics.fallback == .staleGeneration)
  #expect(stale.metrics.queriedSpanCount == 0)
  #expect(queries == 0)

  let following = session.inspect(
    input: input([a, b, c], generation: 41), cursorSyllableOffset: 3,
    lexiconRevision: 10, mode: .experimentalShadow, lookup: lexical
  )
  #expect(following.metrics.build == .incremental)
  #expect(following.metrics.reusedSpanCount == 3)
}

@Test("R3: cursor movement discards cache and does not query dictionary")
func cursorChangeInvalidatesSnapshot() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(), cursorSyllableOffset: 2,
    lexiconRevision: 1, mode: .experimentalShadow, lookup: lexical
  )
  var queries = 0
  let moved = session.inspect(
    input: input(generation: 2), cursorSyllableOffset: 1,
    lexiconRevision: 1, mode: .experimentalShadow
  ) { _ in
    queries += 1
    return []
  }
  #expect(moved.route == .homa)
  #expect(moved.metrics.fallback == .cursorNotAtEnd)
  #expect(queries == 0)

  let returned = session.inspect(
    input: input([a, b, c], generation: 3),
    cursorSyllableOffset: 3, lexiconRevision: 1,
    mode: .experimentalShadow, lookup: lexical
  )
  #expect(returned.metrics.build == .full)
  #expect(returned.metrics.reusedSpanCount == 0)
}

@Test("R3: manual selection invalidates cache, preserving P1 memory ownership")
func manualChoiceDisablesShadowAndClearsCache() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(), cursorSyllableOffset: 2, lexiconRevision: 3,
    mode: .experimentalShadow, lookup: lexical
  )
  var calls = 0
  let manual = session.inspect(
    input: input(generation: 2, manual: true),
    cursorSyllableOffset: 2, lexiconRevision: 3,
    mode: .experimentalShadow
  ) { _ in
    calls += 1
    return []
  }
  #expect(manual.metrics.fallback == .manualSelection)
  #expect(manual.route == .homa)
  #expect(manual.proposal == nil)
  #expect(calls == 0)

  let next = session.inspect(
    input: input([a, b, c], generation: 3),
    cursorSyllableOffset: 3, lexiconRevision: 3,
    mode: .experimentalShadow, lookup: lexical
  )
  #expect(next.metrics.build == .full)
}

@Test("R3: disabling shadow drops prior cache and prevents any background lookup")
func togglingOffClearsCache() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(), cursorSyllableOffset: 2, lexiconRevision: 3,
    mode: .experimentalShadow, lookup: lexical
  )
  let off = session.inspect(
    input: input(generation: 2), cursorSyllableOffset: 2,
    lexiconRevision: 3, lookup: lexical
  )
  #expect(off.metrics.fallback == .homaOnly)
  #expect(off.metrics.build == .none)
  let next = session.inspect(
    input: input([a, b, c], generation: 3), cursorSyllableOffset: 3,
    lexiconRevision: 3, mode: .experimentalShadow, lookup: lexical
  )
  #expect(next.metrics.build == .full)
}

@Test("R3: missing word coverage reports only numeric gap boundary")
func reportsFirstUncoveredBoundary() {
  var session = YukibaR3Session()
  let result = session.inspect(
    input: input(), cursorSyllableOffset: 2,
    lexiconRevision: 1, mode: .experimentalShadow
  ) { keys in
    keys == [a] ? lexical(keys) : []
  }
  #expect(result.metrics.fallback == .noCompletePath)
  #expect(result.metrics.firstUncoveredBoundary == 1)
  #expect(result.metrics.candidateCount == 1)
  #expect(result.route == .homa)
  #expect(result.proposal == nil)
}

@Test("R3: one two-syllable edge covers interior even if no single-syllable edge")
func gapMetricRespectsLongEdges() {
  var session = YukibaR3Session()
  let result = session.inspect(
    input: input(), cursorSyllableOffset: 2, lexiconRevision: 1,
    mode: .experimentalShadow
  ) { keys in
    keys == [a, b] ? lexical(keys) : []
  }
  #expect(result.metrics.firstUncoveredBoundary == nil)
  #expect(result.route == .shadowEligible)
}

@Test("R3: oversized and empty inputs never query source or return a stale proposal")
func emptyOrOverBudgetFailsClosed() {
  var session = YukibaR3Session()
  var calls = 0
  for keys in [[String](), Array(repeating: a, count: 17)] {
    let next = session.inspect(
      input: input(keys), cursorSyllableOffset: keys.count,
      lexiconRevision: 1, mode: .experimentalShadow
    ) { _ in
      calls += 1
      return []
    }
    #expect(next.metrics.fallback == .emptyOrTooLong)
    #expect(next.route == .homa)
  }
  #expect(calls == 0)
}

@Test("R3: explicit reset forces a fresh full build, not stale reuse")
func explicitResetPreventsReuse() {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(), cursorSyllableOffset: 2,
    lexiconRevision: 7, mode: .experimentalShadow, lookup: lexical
  )
  session.reset()
  let after = session.inspect(
    input: input([a, b, c], generation: 2), cursorSyllableOffset: 3,
    lexiconRevision: 7, mode: .experimentalShadow, lookup: lexical
  )
  #expect(after.metrics.build == .full)
  #expect(after.metrics.invalidation == .firstBuild)
}

@Test("R3: duplicate query keys in distinct spans remain independent")
func repeatedSyllablesDoNotConfuseCachePositions() {
  let triple = [a, a, a]
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input([a, a], generation: 1),
    cursorSyllableOffset: 2, lexiconRevision: 2,
    mode: .experimentalShadow, lookup: lexical
  )
  let more = session.inspect(
    input: input(triple, generation: 2),
    cursorSyllableOffset: 3, lexiconRevision: 2,
    mode: .experimentalShadow, lookup: lexical
  )
  #expect(more.metrics.build == .incremental)
  #expect(more.metrics.reusedSpanCount == 3)
  #expect(more.metrics.queriedSpanCount == 3)
  #expect(more.proposal?.text == "我我我")
}
