// 川源輸入法｜雪牙 R1 詞庫搬運的純 Swift 單元測試。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func input(_ keys: [String] = ["ㄘㄜˋ", "ㄕˋ"], manual: Bool = false) -> YukibaReadingInput {
  YukibaReadingInput(
    generation: 12, syllables: keys, containsManualSelection: manual
  )!
}

private func hit(
  _ word: String, _ keys: [String], _ score: Double, _ origin: YukibaLexiconOrigin
) -> YukibaLexicalHit {
  YukibaLexicalHit(text: word, syllables: keys, score: score, origin: origin)!
}

@Test("R1: existing MOE lexical entries retain their exact reading and low score")
func moeEntriesAreReadOnlyCandidates() {
  let lattice = YukibaR1LatticeBuilder.build(input: input()) { keys in
    keys == ["ㄘㄜˋ", "ㄕˋ"]
      ? [hit("測試", keys, -10.0, .moeConcised)]
      : []
  }
  #expect(lattice?.edges.count == 1)
  let edge = lattice!.edges[0]
  #expect(edge.start == 0 && edge.end == 2)
  #expect(edge.syllables == ["ㄘㄜˋ", "ㄕˋ"])
  #expect(edge.text == "測試")
  #expect(edge.lexicalScore == -10.0)
  #expect(edge.origin == .moeConcised)
}

@Test("R1: merged factory or personal entries keep effective score and identity")
func mergedEntriesRetainEffectiveWeight() {
  let lattice = YukibaR1LatticeBuilder.build(input: input()) { keys in
    keys == ["ㄘㄜˋ", "ㄕˋ"] ? [
      hit("測試", keys, -10.0, .moeConcised),
      hit("測試", keys, -3.0, .legacyMerged),
      hit("策士", keys, -4.0, .legacyMerged),
    ] : []
  }!
  #expect(lattice.edges.count == 2)
  #expect(lattice.edges[0].text == "測試")
  #expect(lattice.edges[0].lexicalScore == -3.0)
  #expect(lattice.edges[0].origin == .legacyMerged)
  #expect(lattice.edges[1].text == "策士")
}

@Test("R1: cannot insert a candidate with the wrong phonetic sequence")
func wrongReadingIsDiscarded() {
  let lattice = YukibaR1LatticeBuilder.build(input: input()) { keys in
    keys == ["ㄘㄜˋ", "ㄕˋ"]
      ? [hit("測試", ["ㄘㄜˋ", "ㄕˇ"], -10, .moeConcised)]
      : []
  }
  #expect(lattice?.edges.isEmpty == true)
}

@Test("R1: candidate queries use only bounded contiguous spans")
func readsOnlyBoundedSpans() {
  var queried = [[String]]()
  let lattice = YukibaR1LatticeBuilder.build(input: input()) { keys in
    queried.append(keys)
    return []
  }
  #expect(lattice != nil)
  #expect(queried == [["ㄘㄜˋ"], ["ㄘㄜˋ", "ㄕˋ"], ["ㄕˋ"]])
}

@Test("R1: per-span candidate limit is deterministic and respects descending score")
func boundedCandidatesFavorEffectiveScores() {
  let lattice = YukibaR1LatticeBuilder.build(input: input(["ㄘㄜˋ"])) { keys in
    (0..<30).map { i in
      hit("詞\(i)", keys, Double(i - 30), .legacyMerged)
    }
  }!
  #expect(lattice.edges.count == YukibaR1LatticeBuilder.maximumPerSpan)
  #expect(lattice.edges.first?.text == "詞29")
  #expect(lattice.edges.last?.text == "詞18")
}

@Test("R1: input size limit rejects expensive snapshots without querying")
func lengthyInputFailsClosed() {
  var queried = false
  let longInput = input(Array(repeating: "ㄘㄜˋ", count: 17))
  let lattice = YukibaR1LatticeBuilder.build(input: longInput) { _ in
    queried = true
    return []
  }
  #expect(lattice == nil)
  #expect(!queried)
}

@Test("R1: global graph budget fails closed rather than creating a partial path")
func globalEdgeLimitRejectsPartialLattices() {
  let lattice = YukibaR1LatticeBuilder.build(
    input: input(Array(repeating: "ㄘㄜˋ", count: 16))
  ) { keys in
    (0..<12).map { i in hit("候選\(i)", keys, Double(-i), .legacyMerged) }
  }
  #expect(lattice == nil)
}

@Test("R1: fake lexicon content cannot be promoted into manual memory or hot-path output")
func snapshotStillUsesHoma() {
  let original = input(manual: true)
  let lattice = YukibaR1LatticeBuilder.build(input: original) { keys in
    keys == ["ㄘㄜˋ", "ㄕˋ"]
      ? [hit("測試", keys, -10, .moeConcised)]
      : []
  }
  #expect(lattice != nil)
  let path = YukibaDecodedPath(generation: 12, edgeIDs: ["r1:0:2:0"], text: "測試", score: -10)!
  #expect(YukibaR0Router.route(
    input: original, lattice: lattice, proposed: path, mode: .experimentalShadow
  ) == .homa)
}
