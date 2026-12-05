// 川源輸入法｜雪牙 R2 確定性最佳路徑與人工意圖保護測試。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private let syllables = ["ㄨㄛˇ", "ㄗㄞˋ", "ㄓㄜˋ", "ㄌㄧˇ"]

private func input(_ keys: [String] = syllables, manual: Bool = false) -> YukibaReadingInput {
  YukibaReadingInput(
    generation: 42, syllables: keys, containsManualSelection: manual
  )!
}

private func edge(
  _ id: String, _ start: Int, _ end: Int, _ text: String, _ score: Double,
  keys: [String] = syllables, origin: YukibaLexiconOrigin = .factory
) -> YukibaCandidateEdge {
  YukibaCandidateEdge(
    id: id, start: start, end: end,
    syllables: Array(keys[start..<end]), text: text,
    lexicalScore: score, origin: origin
  )!
}

private func lattice(
  _ edges: [YukibaCandidateEdge],
  keys: [String] = syllables,
  manual: Bool = false
) -> YukibaCandidateLattice {
  YukibaCandidateLattice(input: input(keys, manual: manual), edges: edges)!
}

private func ordinary() -> [YukibaCandidateEdge] {
  [
    edge("我", 0, 1, "我", -1),
    edge("在", 1, 2, "在", -2),
    edge("再", 1, 2, "再", -5),
    edge("這裡", 2, 4, "這裡", -3),
  ]
}

@Test("R2: best complete lexical path wins with no invented characters")
func bestCompletePath() {
  let graph = lattice(ordinary())
  let result = YukibaR2Decoder().decode(graph)
  #expect(result?.text == "我在這裡")
  #expect(result?.edgeIDs == ["我", "在", "這裡"])
  #expect(result?.score == -6)
  #expect(result?.generation == 42)
  #expect(result?.isComplete(on: graph) == true)
}

@Test("R2: a higher-scored long word beats weaker segmentation")
func supportsCrossWordSegmentation() {
  let graph = lattice(ordinary() + [edge("我在", 0, 2, "我在", -0.5)])
  let result = YukibaR2Decoder().decode(graph)
  #expect(result?.edgeIDs == ["我在", "這裡"])
  #expect(result?.score == -3.5)
}

@Test("R2: same syllables preserve distinct choices rather than merging homophones")
func homophoneAlternatives() {
  let graph = lattice(ordinary() + [edge("再優先", 1, 2, "再", 0)])
  let result = YukibaR2Decoder().decode(graph)
  #expect(result?.edgeIDs == ["我", "再優先", "這裡"])
  #expect(result?.text == "我再這裡")
}

@Test("R2: exact-score tie consistently selects earlier supplied edge identity")
func exactTiesAreStable() {
  let a = edge("在甲", 1, 2, "在", -2)
  let b = edge("在乙", 1, 2, "再", -2)
  let edges = [ordinary()[0], b, a, ordinary()[3]]
  let graph = lattice(edges)
  for _ in 0..<30 {
    #expect(YukibaR2Decoder().decode(graph)?.edgeIDs == ["我", "在乙", "這裡"])
  }
}

@Test("R2: earliest complete path beats a tie in segmentation and count")
func pathTieDoesNotPreferHardcodedTokenLength() {
  let graph = lattice([
    edge("首短", 0, 1, "我", -1),
    edge("中短", 1, 4, "在這裡", -2),
    edge("全詞", 0, 4, "我在這裡", -3),
  ])
  let result = YukibaR2Decoder().decode(graph)
  #expect(result?.score == -3)
  #expect(result?.edgeIDs == ["首短", "中短"])
}

@Test("R2: non-covered interior syllable returns nil, never a partial sentence")
func missingMiddleFailsClosed() {
  let graph = lattice([
    edge("首字", 0, 1, "我", -1),
    edge("後段", 2, 4, "這裡", -2),
  ])
  #expect(YukibaR2Decoder().decode(graph) == nil)
  #expect(YukibaR2Shadow.inspect(lattice: graph, mode: .experimentalShadow).route == .homa)
}

@Test("R2: no candidates, empty input and long unbounded input return nil")
func zeroCoverageAndLimitFailClosed() {
  #expect(YukibaR2Decoder().decode(lattice([])) == nil)
  let emptyInput = YukibaReadingInput(generation: 1, syllables: [])!
  let empty = YukibaCandidateLattice(input: emptyInput, edges: [])!
  #expect(YukibaR2Decoder().decode(empty) == nil)
  let oversized = Array(repeating: "ㄨㄛˇ", count: 17)
  let oversizedLattice = lattice([], keys: oversized)
  #expect(YukibaR2Decoder().decode(oversizedLattice) == nil)
}

@Test("R2: explicit manual selection never produces a competing proposal")
func manualSelectionRemainsUntouched() {
  let graph = lattice(ordinary(), manual: true)
  #expect(YukibaR2Decoder().decode(graph) == nil)
  let route = YukibaR2Shadow.inspect(lattice: graph, mode: .experimentalShadow)
  #expect(route.route == .homa)
  #expect(route.proposal == nil)
}

@Test("R2: default route is always Homa even with complete valid suggestion")
func defaultNeverReplacesHoma() {
  let graph = lattice(ordinary())
  let result = YukibaR2Shadow.inspect(lattice: graph)
  #expect(result.route == .homa)
  #expect(result.proposal == nil)
}

@Test("R2: explicit shadow mode only inspects and does not commit anything")
func shadowInspectsWithoutCommit() {
  let graph = lattice(ordinary())
  let result = YukibaR2Shadow.inspect(lattice: graph, mode: .experimentalShadow)
  #expect(result.route == .shadowEligible)
  #expect(result.proposal?.text == "我在這裡")
}

@Test("R2: overflowing cumulative score cannot win or produce invalid numeric output")
func overflowBranchCannotWin() {
  let keys = ["ㄨㄛˇ", "ㄗㄞˋ"]
  let graph = lattice([
    edge("大1", 0, 1, "我", .greatestFiniteMagnitude, keys: keys),
    edge("大2", 1, 2, "在", .greatestFiniteMagnitude, keys: keys),
    edge("正常", 0, 2, "我在", 0, keys: keys),
  ], keys: keys)
  let result = YukibaR2Decoder().decode(graph)
  #expect(result?.edgeIDs == ["正常"])
  #expect(result?.score == 0)
}

@Test("R2: preserve MOE candidate score without silently promoting low-weight terms")
func moeLexicalScoreRemainsNegative() {
  let keys = ["ㄘㄜˋ", "ㄕˋ"]
  let graph = lattice([
    edge("moe", 0, 2, "測試", -10, keys: keys, origin: .moeConcised),
    edge("factory", 0, 2, "策士", -4, keys: keys),
  ], keys: keys)
  let result = YukibaR2Decoder().decode(graph)
  #expect(result?.edgeIDs == ["factory"])
  #expect(result?.score == -4)
}

@Test("R2: candidate scores cannot be NaN or infinite in input edges")
func badFloatingPointCannotEnterGraph() {
  #expect(YukibaCandidateEdge(
    id: "nan", start: 0, end: 1,
    syllables: ["ㄨㄛˇ"], text: "我",
    lexicalScore: .nan, origin: .factory
  ) == nil)
  #expect(YukibaCandidateEdge(
    id: "inf", start: 0, end: 1,
    syllables: ["ㄨㄛˇ"], text: "我",
    lexicalScore: .infinity, origin: .factory
  ) == nil)
}

@Test("R2: missing source lattice always preserves Homa")
func missingLatticeUsesHoma() {
  let result = YukibaR2Shadow.inspect(lattice: nil, mode: .experimentalShadow)
  #expect(result.route == .homa)
  #expect(result.proposal == nil)
}
