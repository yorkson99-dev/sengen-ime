// 川源輸入法｜雪牙 R0 不接正式選字、記憶或 App 的純契約測試。
// SPDX-License-Identifier: MulanPSL-2.0

import Testing
@testable import SengenPlatformContract

private func input(
  generation: UInt64 = 5,
  manual: Bool = false
) -> YukibaReadingInput {
  YukibaReadingInput(
    generation: generation,
    syllables: ["ㄨㄛˇ", "ㄗㄞˋ", "ㄓㄜˋ", "ㄌㄧˇ"],
    containsManualSelection: manual
  )!
}

private func edges() -> [YukibaCandidateEdge] {
  [
    YukibaCandidateEdge(
      id: "factory-1", start: 0, end: 1,
      syllables: ["ㄨㄛˇ"], text: "我", lexicalScore: -1, origin: .factory
    )!,
    YukibaCandidateEdge(
      id: "factory-2", start: 1, end: 2,
      syllables: ["ㄗㄞˋ"], text: "在", lexicalScore: -2, origin: .factory
    )!,
    YukibaCandidateEdge(
      id: "factory-3", start: 2, end: 4,
      syllables: ["ㄓㄜˋ", "ㄌㄧˇ"], text: "這裡",
      lexicalScore: -3, origin: .factory
    )!,
    YukibaCandidateEdge(
      id: "factory-4", start: 1, end: 2,
      syllables: ["ㄗㄞˋ"], text: "再", lexicalScore: -5, origin: .factory
    )!,
  ]
}

private func path(
  generation: UInt64 = 5,
  ids: [String] = ["factory-1", "factory-2", "factory-3"],
  text: String = "我在這裡"
) -> YukibaDecodedPath {
  YukibaDecodedPath(generation: generation, edgeIDs: ids, text: text, score: -6)!
}

@Test("R0: empty composition and bounded syllables are valid; empty token is invalid")
func readingInputIsBounded() {
  #expect(YukibaReadingInput(generation: 0, syllables: []) != nil)
  #expect(YukibaReadingInput(generation: 0, syllables: [""]) == nil)
  #expect(YukibaReadingInput(generation: 0, syllables: Array(repeating: "ㄏㄠˇ", count: 65)) == nil)
  #expect(YukibaReadingInput(generation: 0, syllables: ["ㄏㄠˇ"]) != nil)
  #expect(YukibaReadingInput(generation: 0, syllables: ["ABC"]) == nil)
  #expect(YukibaReadingInput(generation: 0, syllables: ["ㄓˋˊ"]) == nil)
  #expect(YukibaReadingInput(generation: 0, syllables: ["ˋㄓ"]) == nil)
}

@Test("R0: overlapping alternatives retain reading and distinct identity")
func alternativesRetainIdentity() {
  let candidate = edges()
  #expect(candidate[1].text == "在")
  #expect(candidate[3].text == "再")
  #expect(candidate[1].syllables == candidate[3].syllables)
  #expect(candidate[1].id != candidate[3].id)
  let lattice = YukibaCandidateLattice(input: input(), edges: candidate)
  #expect(lattice != nil)
}

@Test("R0: reject invalid or non-finite lexicon edges")
func invalidEdgesAreRejected() {
  #expect(YukibaCandidateEdge(
    id: "bad", start: 1, end: 1, syllables: [],
    text: "甲", lexicalScore: -1, origin: .factory
  ) == nil)
  #expect(YukibaCandidateEdge(
    id: "bad", start: 0, end: 1, syllables: ["ㄨㄛˇ"],
    text: "甲", lexicalScore: .nan, origin: .factory
  ) == nil)
  #expect(YukibaCandidateEdge(
    id: "bad", start: 0, end: 1, syllables: ["ㄨㄛˇ"],
    text: "", lexicalScore: -2, origin: .factory
  ) == nil)
}

@Test("R0: MOE supplemental candidates keep source identity and low lexical score")
func moeSupplementPreservesProvenance() {
  let moe = YukibaCandidateEdge(
    id: "moe-2014-1",
    start: 0, end: 1, syllables: ["ㄨㄛˇ"],
    text: "我", lexicalScore: -10.0, origin: .moeConcised
  )!
  let factory = edges()[0]
  #expect(moe.origin == .moeConcised)
  #expect(moe.lexicalScore == -10.0)
  #expect(moe.lexicalScore < factory.lexicalScore)
  // Data-contract tests do not claim a real MOE lookup is already connected.
  let lattice = YukibaCandidateLattice(input: input(), edges: edges() + [moe])
  #expect(lattice != nil)
}

@Test("R0: lattice rejects invented readings, duplicate IDs and out-of-bound edges")
func latticeValidatesReadingsAndIDs() {
  let good = edges()
  #expect(YukibaCandidateLattice(input: input(), edges: good) != nil)
  #expect(YukibaCandidateLattice(input: input(), edges: good + [good[0]]) == nil)
  let mismatch = YukibaCandidateEdge(
    id: "mismatch", start: 1, end: 2,
    syllables: ["ㄗㄞˇ"], text: "再", lexicalScore: -2,
    origin: .factory
  )!
  #expect(YukibaCandidateLattice(input: input(), edges: good + [mismatch]) == nil)
  let excessive = YukibaCandidateEdge(
    id: "excess", start: 3, end: 5,
    syllables: ["ㄌㄧˇ", "ㄙˋ"], text: "裡事",
    lexicalScore: -2, origin: .factory
  )!
  #expect(YukibaCandidateLattice(input: input(), edges: [excessive]) == nil)
}

@Test("R0: candidate path must cover complete syllables in order")
func decoderCannotSkipOrReorder() {
  let lattice = YukibaCandidateLattice(input: input(), edges: edges())!
  #expect(path().isComplete(on: lattice))
  #expect(!path(ids: ["factory-1", "factory-3"], text: "我這裡").isComplete(on: lattice))
  #expect(!path(ids: ["factory-2", "factory-1", "factory-3"], text: "在我這裡").isComplete(on: lattice))
  #expect(!path(ids: ["factory-1", "factory-2", "factory-3"], text: "我再這裡").isComplete(on: lattice))
}

@Test("R0: path generation must match to avoid stale output")
func decoderRejectsStaleGeneration() {
  let lattice = YukibaCandidateLattice(input: input(), edges: edges())!
  #expect(!path(generation: 6).isComplete(on: lattice))
  #expect(!path(ids: ["factory-1", "factory-4", "factory-3"], text: "我在這裡").isComplete(on: lattice))
}

@Test("R0: Homa remains default regardless of valid shadow suggestion")
func homaIsOnlyDefault() {
  let session = input()
  let lattice = YukibaCandidateLattice(input: session, edges: edges())!
  #expect(YukibaR0Router.route(input: session, lattice: lattice, proposed: path()) == .homa)
  #expect(YukibaR0Router.route(
    input: session, lattice: lattice, proposed: path(),
    mode: .experimentalShadow
  ) == .shadowEligible)
}

@Test("R0: manual selection and stale snapshots always force Homa")
func manualAndStalePreserveHoma() {
  let session = input(manual: true)
  let lattice = YukibaCandidateLattice(input: session, edges: edges())!
  #expect(YukibaR0Router.route(
    input: session, lattice: lattice, proposed: path(),
    mode: .experimentalShadow
  ) == .homa)
  #expect(YukibaR0Router.route(
    input: input(generation: 9), lattice: lattice, proposed: path(),
    mode: .experimentalShadow
  ) == .homa)
}

@Test("R0: trial route fails closed on missing or invalid proposals")
func missingTrialUsesHoma() {
  let session = input()
  let lattice = YukibaCandidateLattice(input: session, edges: edges())!
  #expect(YukibaR0Router.route(
    input: session, lattice: nil, proposed: path(),
    mode: .experimentalShadow
  ) == .homa)
  #expect(YukibaR0Router.route(
    input: session, lattice: lattice, proposed: nil,
    mode: .experimentalShadow
  ) == .homa)
  #expect(YukibaR0Router.route(
    input: session, lattice: lattice,
    proposed: path(ids: ["factory-1", "factory-3"], text: "我這裡"),
    mode: .experimentalShadow
  ) == .homa)
}

@Test("R0: empty composition does not invent Chinese text")
func emptyInputPath() {
  let session = YukibaReadingInput(generation: 0, syllables: [])!
  let lattice = YukibaCandidateLattice(input: session, edges: [])!
  let empty = YukibaDecodedPath(generation: 0, edgeIDs: [], text: "", score: 0)!
  let forged = YukibaDecodedPath(generation: 0, edgeIDs: [], text: "甲", score: 0)!
  #expect(empty.isComplete(on: lattice))
  #expect(!forged.isComplete(on: lattice))
  #expect(YukibaR0Router.route(
    input: session, lattice: lattice, proposed: empty,
    mode: .experimentalShadow
  ) == .homa)
}
