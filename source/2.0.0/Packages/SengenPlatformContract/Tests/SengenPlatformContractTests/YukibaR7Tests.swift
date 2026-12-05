// 川源雪牙 R7：候選格所有邊的唯讀一致性比較，不洩漏文字。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private let keys = ["ㄨㄛˇ", "ㄗㄞˋ"]

private func makeInput() -> YukibaReadingInput {
  YukibaReadingInput(generation: 1, syllables: keys)!
}

private func hit(_ text: String, _ reading: [String], _ score: Double) -> YukibaLexicalHit {
  YukibaLexicalHit(text: text, syllables: reading, score: score,
                   origin: .legacyMerged)!
}

private func makeSession(alternative: String) -> YukibaR3Session {
  var session = YukibaR3Session()
  _ = session.inspect(input: makeInput(), cursorSyllableOffset: 2,
                      lexiconRevision: 9, mode: .experimentalShadow) { reading in
    switch reading {
    case [keys[0]]: return [hit("我", reading, -1), hit(alternative, reading, -5)]
    case [keys[1]]: return [hit("在", reading, -1)]
    case keys: return [hit("我在", reading, -0.5)]
    default: return []
    }
  }
  return session
}

@Test("R7: matching full lattices agree, not just decoded winners")
func fullSnapshotEquivalence() {
  let lhs = makeSession(alternative: "沃")
  let rhs = makeSession(alternative: "沃")
  #expect(lhs.compareCachedLattice(to: rhs) == .equal)
  #expect(rhs.compareCachedLattice(to: lhs) == .equal)
}

@Test("R7: unchanged winning path does not hide another candidate's change")
func snapshotComparisonChecksAllAlternatives() {
  let lhs = makeSession(alternative: "沃")
  let rhs = makeSession(alternative: "臥")
  #expect(lhs.compareCachedLattice(to: rhs) == .different)
}

@Test("R7: unavailable snapshots are an explicit category, not false equality")
func unavailableSnapshotsAreDistinct() {
  var empty = YukibaR3Session()
  let another = YukibaR3Session()
  #expect(empty.compareCachedLattice(to: another) == .bothUnavailable)
  let actual = makeSession(alternative: "沃")
  #expect(empty.compareCachedLattice(to: actual) == .different)
  empty = actual
  empty.reset()
  #expect(empty.compareCachedLattice(to: another) == .bothUnavailable)
}
