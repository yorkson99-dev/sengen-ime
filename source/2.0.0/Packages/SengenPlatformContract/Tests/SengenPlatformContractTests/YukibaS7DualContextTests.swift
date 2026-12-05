// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func dualGraph(_ specs: [(Int,Int,String,Double)], manual: Bool=false,
  merged: Bool=false, userDictionary: Bool=false) -> YukibaCandidateLattice {
  let keys=Array(repeating:"ㄧˇ",count:specs.map{$0.1}.max()!)
  let input=YukibaReadingInput(generation:7,syllables:keys,containsManualSelection:manual)!
  return YukibaCandidateLattice(input:input,edges:specs.enumerated().map { i,s in
    YukibaCandidateEdge(id:"e\(i)",start:s.0,end:s.1,syllables:Array(keys[s.0..<s.1]),
      text:s.2,lexicalScore:s.3,origin:userDictionary ? .userDictionary : (merged ? .legacyMerged : .factory))!
  })!
}
private func fictionModel() -> YukibaS7FictionModel {
  YukibaS7FictionModel(unigrams:["甲":40,"乙":80,"丙":40,"丁":40],
    bigrams:["甲乙":40,"乙丙":40,"乙丁":40],
    trigrams:["甲乙丙":40])!
}
@Test func dualWeightsBounded() {
  #expect(YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.6)==nil)
  #expect(YukibaS7DualDecoder(fictionWeight:0.5)==nil)
  #expect(YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:.nan)==nil)
}
@Test func dualDisabledMatchesBaseline() {
  let g=dualGraph([(0,1,"甲",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01)])
  #expect(YukibaS7DualDecoder()!.decode(g)==YukibaR2Decoder().decode(g))
}
@Test func dualTrigramDisambiguation() {
  let g=dualGraph([(0,1,"甲",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01)])
  let d=YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5)!
  #expect(d.decode(g)?.text=="甲乙丙")
  #expect(d.decode(g)?.isComplete(on:g)==true)
}
@Test func dualMissingContextAndPunctuation() {
  let m=fictionModel()
  #expect(m.gain(older:"戊",previous:"乙",current:"丙")==m.gain(older:nil,previous:"乙",current:"丙"))
  #expect(m.gain(older:"甲",previous:"乙",current:"戊")==0)
  let g=dualGraph([(0,1,"甲。",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01)])
  #expect(YukibaS7DualDecoder(fiction:m,fictionWeight:0.5)!.decode(g)?.text=="甲。乙丁")
}
@Test func dualManualAndMergedProtection() {
  let s:[(Int,Int,String,Double)]=[(0,1,"甲",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01)]
  let d=YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5)!
  #expect(d.decode(dualGraph(s,manual:true))==nil)
  let g=dualGraph(s,merged:true)
  #expect(d.analyze(g)?.reason=="protected")
  #expect(d.decode(g)==YukibaR2Decoder().decode(g))
  #expect(YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5,diagnosticMerged:true)!.decode(g)?.text=="甲乙丙")
}
@Test func dualLexicalLossFallback() {
  let g=dualGraph([(0,1,"甲",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.6)])
  #expect(YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5)!.decode(g)?.text=="甲乙丁")
}
@Test func dualRejectImpossibleCounts() {
  #expect(YukibaS7FictionModel(unigrams:["甲":4,"乙":4],bigrams:["甲乙":4],trigrams:["甲乙甲":4])==nil)
  #expect(YukibaS7FictionModel(unigrams:["甲":4],bigrams:[:],trigrams:["甲甲甲":1])==nil)
}
@Test func dualStableAndSegmentInvariant() {
  let a=dualGraph([(0,3,"甲乙丙",0),(0,3,"甲乙丁",0)])
  let b=dualGraph([(0,1,"甲",0),(1,2,"乙",0),(2,3,"丙",0),(2,3,"丁",0)])
  let d=YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5)!
  #expect(d.decode(a)?.text==d.decode(b)?.text)
  let baseline = d.decode(a)
  for _ in 0..<20 { #expect(d.decode(a)==baseline) }
}

@Test func dualStateBudgetKeepsCompleteBaseline() {
  let first = ["甲","乙","丙","丁","戊","己","庚","辛","壬"]
  let second = ["子","丑","寅","卯","辰","巳","午","未","申"]
  let g = dualGraph(first.map { (0,1,$0,0.0) } + second.map { (1,2,$0,0.0) })
  let d = YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5,
    diagnosticMerged:true)!
  let firstResult = d.analyze(g)
  for _ in 0..<20 {
    let result = d.analyze(g)
    #expect(result?.reason=="budget")
    #expect(result?.states==64)
    #expect(result?.transitions==firstResult?.transitions)
    #expect(result?.path==YukibaR2Decoder().decode(g))
    #expect(result?.path.isComplete(on:g)==true)
  }
}

@Test func dualExplicitUserDictionaryProtectedEvenInDiagnostics() {
  let g = dualGraph([(0,1,"甲",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01)],
    userDictionary:true)
  let d = YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5,
    diagnosticMerged:true)!
  #expect(d.analyze(g)?.reason=="protected")
  #expect(d.decode(g)==YukibaR2Decoder().decode(g))
}

@Test func dualTransitionBudgetKeepsCompleteBaseline() {
  let glyphs = ["甲","乙","丙","丁","戊","己","庚","辛"]
  let specs = (0..<16).flatMap { position in
    (0..<12).map { i in (position,position+1,glyphs[i % glyphs.count],-Double(i)) }
  }
  let g = dualGraph(specs)
  let d = YukibaS7DualDecoder(fiction:fictionModel(),fictionWeight:0.5)!
  let result = d.analyze(g)
  #expect(result?.reason=="budget")
  #expect(result?.states==64)
  #expect(result?.transitions==8192)
  #expect(result?.path==YukibaR2Decoder().decode(g))
  #expect(result?.path.isComplete(on:g)==true)
}

@Test func contextResearchComparesTheSameSurfaceAcrossWordBoundaries() throws {
  let grid = dualGraph([(0,1,"甲",0),(1,2,"乙",0),(0,2,"甲乙",0)])
  let glyph = try #require(YukibaS7DualDecoder(fiction: fictionModel(), fictionWeight: 0.5))
  let rescored = try #require(YukibaS88ContextResearch.cohesion(grid, glyph: glyph))
  #expect(rescored.edges.map(\.id) == grid.edges.map(\.id))
  #expect(Array(rescored.edges.prefix(2)) == Array(grid.edges.prefix(2)))
  #expect(rescored.edges[2].lexicalScore > 0)
  #expect(rescored.edges[2].lexicalScore <= 0.25)
  #expect(YukibaR2Decoder().decode(rescored)?.edgeIDs == ["e2"])
  #expect(YukibaS88ContextResearch.cohesion(dualGraph([(0,1,"甲",0)],manual:true), glyph:glyph) == nil)
  #expect(YukibaS88ContextResearch.exchange(grid, raw: dualGraph([(0,1,"甲",0)],merged:true).edges,
    glyph:glyph) == nil)
  #expect(YukibaS88ContextResearch.exchange(grid, raw: [], glyph:glyph) == grid)
}

@Test func contextResearchSeedsCommittedHistorySeparatelyFromComposition() throws {
  let glyph = try #require(YukibaS7DualDecoder(fiction: fictionModel(), fictionWeight: 0.5))
  let decoder = try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,
    weights: YukibaS1Weights(ngram:0)!))
  let tail = dualGraph([(0,1,"丁",0),(0,1,"丙",-0.01)])
  let whole = dualGraph([(0,1,"甲",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01)])
  #expect(decoder.analyze(tail)?.path.text == "丁")
  let result = try #require(decoder.analyze(tail, allowVerifiedPersonalMemory:false,precedingContext:"甲乙"))
  #expect(result.path.text == "丙")
  #expect(result.path.isComplete(on: tail))
  #expect(decoder.analyze(whole)?.path.text == "甲乙丙")
  #expect(decoder.analyze(tail,allowVerifiedPersonalMemory:false,precedingContext:"甲。")?.path.text == "丁")
}

@Test func contextResearchUsesSignedWordGainOnIndependentTokenFixture() throws {
  let counts = try #require(YukibaS1CountModel(
    unigramCounts: ["晨間":64,"散步":64,"散佈":64],
    bigramCounts: [.init(previous:"晨間",current:"散步"):64]))
  #expect(counts.signedDelta(previous:"晨間",current:"散步") > 0)
  #expect(counts.signedDelta(previous:"晨間",current:"散佈") < 0)
  #expect(counts.signedDelta(previous:"未知",current:"散步") == 0)
  let grid = dualGraph([(0,2,"晨間",0),(2,4,"散佈",0),(2,4,"散步",-0.1)])
  let model = try #require(YukibaS1Decoder(languageModel:counts,weights:YukibaS1Weights()!))
  #expect(YukibaR2Decoder().decode(grid)?.text == "晨間散佈")
  #expect(model.analyze(grid)?.path.text == "晨間散步")
}

@Test func contextResearchExchangeKeepsBudgetAndLexicalWinner() throws {
  let grid = dualGraph([(0,1,"這",0),(1,2,"完",0),(1,2,"晚",-0.1)])
  let raw = dualGraph([(1,2,"碗",-0.11)]).edges
  let model = try #require(YukibaS7FictionModel(
    unigrams: ["這":100,"碗":100,"晚":100,"完":100], bigrams:["這碗":100], trigrams:[:]))
  let glyph = try #require(YukibaS7DualDecoder(fiction:model, fictionWeight:0.5))
  let exchanged = try #require(YukibaS88ContextResearch.exchange(grid,raw:raw,glyph:glyph))
  #expect(exchanged.edges.count == grid.edges.count)
  #expect(exchanged.edges.prefix(2).elementsEqual(grid.edges.prefix(2)))
  #expect(exchanged.edges.last?.text == "碗")
  #expect(exchanged.edges.last?.lexicalScore == raw[0].lexicalScore)
  #expect(YukibaS88ContextResearch.exchange(grid,raw:raw,glyph:glyph) == exchanged)
}
