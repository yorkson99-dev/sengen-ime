// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s6Graph(_ keys: [String], _ specs: [(Int, Int, String, Double)], manual: Bool = false) -> YukibaCandidateLattice {
  let input = YukibaReadingInput(generation: 6, syllables: keys, containsManualSelection: manual)!
  return YukibaCandidateLattice(input: input, edges: specs.enumerated().map { i, s in
    YukibaCandidateEdge(id: "e\(i)", start: s.0, end: s.1,
      syllables: Array(keys[s.0..<s.1]), text: s.2, lexicalScore: s.3, origin: .factory)!
  })!
}

private func s6Model() -> YukibaS1CountModel {
  YukibaS6GlyphCounts.count(Array(repeating: "甲乙。丙丁。甲乙。丙丁。", count: 40))!.model()!
}

@Test func s6ExactProjectionMultipleReadings() {
  let a = s6Graph(["ㄕㄣˊ","ㄇㄜ˙"], [(0,2,"什麼",0)])
  let b = s6Graph(["ㄕㄜ","ㄇㄛ"], [(0,1,"什",0),(1,2,"麼",0)])
  #expect(YukibaS6Projection.reachable("什麼", on: a) == true)
  #expect(YukibaS6Projection.reachable("什麼", on: b) == true)
  #expect(YukibaS6Projection.reachable("甚麼", on: a) == false)
  // Synthetic routes only: fixture does not certify actual alias availability.
}

@Test func s6ProjectionRejectsMissingAndIncomplete() {
  let keys = ["ㄐㄧㄚˇ","ㄧˇ","ㄅㄧㄥˇ"]
  let graph = s6Graph(keys, [(0,1,"甲",0),(2,3,"丙",0)])
  #expect(YukibaS6Projection.reachable("甲丙", on: graph) == false)
  #expect(YukibaS6Decoder(model: s6Model(), weight: 1)!.decode(graph) == nil)
}

@Test func s6PreservesTaiVariantsAndDigits() {
  let graph = s6Graph(["ㄊㄞˊ","ㄅㄟˇ"], [(0,2,"臺北",0),(0,2,"台北",0)])
  #expect(YukibaS6Projection.reachable("臺北", on: graph) == true)
  #expect(YukibaS6Projection.reachable("台北", on: graph) == true)
  #expect(YukibaS6Projection.reachable("台北1", on: graph) == false)
}

@Test func s6TextOnlyCountBoundaries() {
  let counts = YukibaS6GlyphCounts.count(["甲乙。丙", "丁甲1乙", "臺台"])!
  #expect(counts.unigrams["甲"] == 2)
  #expect(counts.bigrams[.init(previous:"甲",current:"乙")] == 1)
  #expect(counts.bigrams[.init(previous:"乙",current:"丙")] == nil)
  #expect(counts.bigrams[.init(previous:"丙",current:"丁")] == nil)
  #expect(counts.bigrams[.init(previous:"臺",current:"台")] == 1)
  #expect(counts.unigrams["1"] == nil)
  #expect(counts.model() != nil)
  #expect(YukibaS6GlyphCounts.count(["。123"]) == nil)
}

@Test func s6ZeroWeightMatchesR2() {
  let graph = s6Graph(["ㄐㄧㄚˇ","ㄧˇ"], [(0,1,"甲",0),(1,2,"丁",0),(1,2,"乙",-0.1)])
  #expect(YukibaS6Decoder(model: s6Model(), weight: 0)!.decode(graph) == YukibaR2Decoder().decode(graph))
}

@Test func s6ContextChangesOnlyExistingWinner() {
  let graph = s6Graph(["ㄐㄧㄚˇ","ㄧˇ"], [(0,1,"甲",0),(1,2,"丁",0),(1,2,"乙",-0.1)])
  let got = YukibaS6Decoder(model: s6Model(), weight: 1)!.analyze(graph)!
  #expect(YukibaR2Decoder().decode(graph)?.text == "甲丁")
  #expect(got.path.text == "甲乙")
  #expect(got.path.isComplete(on: graph))
  #expect(got.path.edgeIDs == ["e0","e2"])
  #expect(got.glyphGain > 0)
}

@Test func s6SegmentInvariantEvidence() {
  let keys = ["ㄐㄧㄚˇ","ㄧˇ"]
  let full = s6Graph(keys, [(0,2,"甲乙",0)])
  let parts = s6Graph(keys, [(0,1,"甲",0),(1,2,"乙",0)])
  let decoder = YukibaS6Decoder(model:s6Model(), weight:1)!
  #expect(abs(decoder.analyze(full)!.glyphGain - decoder.analyze(parts)!.glyphGain) < 1e-12)
}

@Test func s6PrecedingContextAndPunctuation() {
  let graph = s6Graph(["ㄧˇ"], [(0,1,"丁",0),(0,1,"乙",-0.1)])
  let decoder = YukibaS6Decoder(model:s6Model(), weight:1)!
  #expect(decoder.analyze(graph, preceding:"甲")?.path.text == "乙")
  #expect(decoder.analyze(graph, preceding:"。")?.path.text == "丁")
}

@Test func s6ManualAndBudgetAbstain() {
  let manual = s6Graph(["ㄧˇ"], [(0,1,"乙",0)], manual:true)
  #expect(YukibaS6Projection.reachable("乙", on:manual) == nil)
  #expect(YukibaS6Decoder(model:s6Model(),weight:1)!.decode(manual) == nil)
  let many = s6Graph(["ㄧˇ"], (0..<13).map { (0,1,"乙\($0)",0.0) })
  #expect(YukibaS6Projection.reachable("乙0", on:many) == nil)
  #expect(YukibaS6Decoder(model:s6Model(),weight:1)!.decode(many) == nil)
}

@Test func s6StableTiesAndNoFabricatedScore() {
  let graph = s6Graph(["ㄧˇ"], [(0,1,"戊",0),(0,1,"己",0)])
  let decoder = YukibaS6Decoder(model:s6Model(),weight:1)!
  for _ in 0..<20 {
    #expect(decoder.decode(graph)?.edgeIDs == ["e0"])
    #expect(decoder.analyze(graph)?.glyphGain == 0)
  }
  #expect(YukibaS6Decoder(model:s6Model(),weight:.nan) == nil)
}

@Test func s6ExactPathAgainstSmallEnumeration() {
  let model = s6Model()
  let chars = ["甲","乙","丙","丁"]
  for shift in 0..<16 {
    var specs: [(Int, Int, String, Double)] = []
    for pos in 0..<3 {
      for j in 0..<2 {
        let index = (shift + pos + j) % chars.count
        specs.append((pos, pos + 1, chars[index], Double(j) * -0.2))
      }
    }
    let graph = s6Graph(["ㄧˇ","ㄧˇ","ㄧˇ"], specs)
    var best: (indices:[Int], score:Double)?
    for a in 0..<2 { for b in 2..<4 { for c in 4..<6 {
      let ids = [a,b,c], edges = ids.map { graph.edges[$0] }
      let lex = edges.reduce(0.0) { $0 + $1.lexicalScore }
      let gain = model.signedDelta(previous:edges[0].text,current:edges[1].text)
        + model.signedDelta(previous:edges[1].text,current:edges[2].text)
      let score = lex + gain
      if best == nil || score > best!.score ||
        (score == best!.score && ids.lexicographicallyPrecedes(best!.indices)) { best = (ids,score) }
    }}}
    let got = YukibaS6Decoder(model:model,weight:1)!.decode(graph)!
    #expect(got.edgeIDs == best!.indices.map { "e\($0)" })
    #expect(abs(got.score-best!.score) < 1e-12)
  }
}
