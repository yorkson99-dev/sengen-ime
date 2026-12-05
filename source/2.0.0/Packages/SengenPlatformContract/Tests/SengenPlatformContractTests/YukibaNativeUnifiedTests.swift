// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

@Test func nativeUnifiedGlyphHistoryChangesSameBoundaryWinner() throws {
  let reading = try #require(YukibaReadingInput(generation: 1, syllables: ["ㄨㄢˇ","ㄊㄤ"]))
  let entries: [(Int,Int,String,Double)] = [(0,1,"晚",0.1),(0,1,"碗",0),(1,2,"湯",0)]
  let edges = try entries.enumerated().map { i, e in
    try #require(YukibaCandidateEdge(id:"u:\(i)",start:e.0,end:e.1,
      syllables:Array(reading.syllables[e.0..<e.1]),text:e.2,lexicalScore:e.3,origin:.factory))
  }
  let lattice = try #require(YukibaCandidateLattice(input:reading,edges:edges))
  let model = try #require(YukibaS1CountModel(unigramCounts:["晚":100,"碗":100,"湯":100],
    bigramCounts:[.init(previous:"碗",current:"湯"):100]))
  let glyph = try #require(YukibaS7DualDecoder(local:model,localWeight:0.5,compactContext:true))
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0,syntax:0,semantic:0))
  let unified = try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights))
  let lexical = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let result = try #require(unified.analyze(lattice))
  #expect(lexical.decode(lattice)?.text == "晚湯")
  #expect(result.path.text == "碗湯")
  #expect(result.trace.lexical == 0)
  #expect(result.trace.glyphContext > 0)
  #expect(result.trace.total == result.trace.glyphContext)
  #expect(result.path.isComplete(on:lattice))
  let limited = try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights,
    maximumStatesPerBoundary:1))
  #expect(limited.decode(lattice) == nil)
  for _ in 0..<8 { #expect(unified.analyze(lattice) == result) }
}

@Test func nativeUnifiedRejectsDuplicateWordStatistics() throws {
  let weights = try #require(YukibaS1Weights(ngram:1))
  #expect(YukibaS1Decoder(nativeUnified:true,weights:weights) == nil)
}

@Test func nativeRetentionUsesFollowingWordBeforeFirstSpanClipping() throws {
  let readings = ["ㄨㄢˇ", "ㄊㄤ"]
  let input = try #require(YukibaReadingInput(generation: 5, syllables: readings))
  let words = ["晚","杯","瓶","盒","包","袋","罐","盤","本","冊","張","條","碗"]
  let first = try words.enumerated().map { i, word in
    try #require(YukibaLexicalHit(text: word, syllables: [readings[0]],
      score: i == 12 ? -0.25 : 0, origin: .factory))
  }
  let tail = try #require(YukibaLexicalHit(text: "湯", syllables: [readings[1]],
    score: 0, origin: .factory))
  let lm = try #require(YukibaS1CountModel(unigramCounts:["碗":100,"湯":100,"晚":100],
    bigramCounts:[.init(previous:"碗",current:"湯"):100]))
  let glyph = try #require(YukibaS7DualDecoder(local:lm,localWeight:0.5,compactContext:true))
  let weights = try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights))
  let lookup: (Int,Int,[String]) -> [YukibaLexicalHit] = { start,end,_ in
    if start == 0 && end == 1 { return first }
    if start == 1 && end == 2 { return [tail] }
    return []
  }
  let baseline = try #require(YukibaR1LatticeBuilder.build(input:input,lookupSpan:lookup))
  #expect(!baseline.edges.contains { $0.text == "碗" })
  let prepared = YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder,lookupSpan:lookup)
  let lattice = try #require(prepared.lattice)
  #expect(prepared.metrics.scoreEvidencePromotions == 1)
  #expect(lattice.edges.contains { $0.text == "晚" })
  #expect(lattice.edges.contains { $0.text == "碗" })
  #expect(lattice.edges.filter { $0.start == 0 && $0.end == 1 }.count == 12)
  #expect(decoder.decode(lattice)?.text == "碗湯")
}

@Test func nativeRetentionRejectsUnresolvedRawSourceEvenWhenItWouldBePruned() throws {
  let input = try #require(YukibaReadingInput(generation: 5, syllables: ["ㄨㄢˇ"]))
  let decoder = try #require(YukibaS1Decoder(nativeUnified:true,
    weights: YukibaS1Weights(ngram:0)!))
  let hit = try #require(YukibaLexicalHit(text:"碗",syllables:input.syllables,
    score:-100,origin:.legacyMerged))
  let result = YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder) { _,_,_ in [hit] }
  #expect(result.lattice == nil)
}

@Test func nativePrecedingContextSeedsOnlyGlyphState() throws {
  let reading=try #require(YukibaReadingInput(generation:1,syllables:["ㄨㄢˇ"]))
  let edges=try [("晚",0.1),("碗",0.0)].enumerated().map { i,e in
    try #require(YukibaCandidateEdge(id:"p:\(i)",start:0,end:1,syllables:reading.syllables,
      text:e.0,lexicalScore:e.1,origin:.factory))
  }
  let lattice=try #require(YukibaCandidateLattice(input:reading,edges:edges))
  let lm=try #require(YukibaS1CountModel(unigramCounts:["這":100,"晚":100,"碗":100],
    bigramCounts:[.init(previous:"這",current:"碗"):100]))
  let glyph=try #require(YukibaS7DualDecoder(local:lm,localWeight:0.5,compactContext:true))
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights))
  #expect(decoder.decode(lattice)?.text=="晚")
  let contextual=try #require(decoder.analyze(lattice,allowVerifiedPersonalMemory:false,precedingContext:"這"))
  #expect(contextual.path.text=="碗")
  #expect(contextual.trace.total==contextual.trace.glyphContext)
  #expect(contextual.trace.posTransition==0 && contextual.trace.syntaxCompletion==0 && contextual.trace.semanticSelection==0)
  #expect(decoder.analyze(lattice,allowVerifiedPersonalMemory:false,precedingContext:"這。")?.path.text=="晚")
}

private func convergenceLattice(_ n:Int, _ items:[(Int,Int,String,Double)],
  generation:UInt64=1) throws -> YukibaCandidateLattice {
  let input=try #require(YukibaReadingInput(generation:generation,syllables:Array(repeating:"ㄊㄤ",count:n)))
  let edges=try items.enumerated().map { index,item in
    try #require(YukibaCandidateEdge(id:"c:\(index)",start:item.0,end:item.1,
      syllables:Array(input.syllables[item.0..<item.1]),text:item.2,lexicalScore:item.3,origin:.factory))
  }
  return try #require(YukibaCandidateLattice(input:input,edges:edges))
}

@Test func nativePrefixReuseMatchesFullDPAndRecomputesCrossingWord() throws {
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,
    weights:YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0)!))
  let session=try #require(YukibaS1Decoder.NativeIncrementalSession(decoder:decoder))
  let base:[(Int,Int,String,Double)]=[(0,1,"甲",0),(1,2,"乙",0),(2,3,"丙",0)]
  let first=try convergenceLattice(3,base)
  #expect(session.analyze(first)==decoder.analyze(first))
  let longer=try convergenceLattice(4,base+[(2,4,"丙戊",1),(3,4,"丁",0)],generation:2)
  let result=try #require(session.analyze(longer))
  #expect(result==decoder.analyze(longer))
  #expect(session.reusedTransitions==2)
  #expect(result.path.text=="甲乙丙戊")
  // A changed retained score invalidates that boundary and all following.
  let changed=try convergenceLattice(4,[(0,1,"甲",-1),(1,2,"乙",0),(2,3,"丙",0),
    (2,4,"丙戊",1),(3,4,"丁",0)],generation:3)
  #expect(session.analyze(changed)==decoder.analyze(changed))
  #expect(session.reusedTransitions==0)
  let shortened=try convergenceLattice(3,base,generation:4)
  #expect(session.analyze(shortened)==decoder.analyze(shortened))
  #expect(session.reusedTransitions==0)
  session.clear()
  #expect(session.reusedTransitions==0)
}

@Test func nativeAppendStabilityIsSoftAndTailRemainsFree() throws {
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,
    weights:YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0)!))
  let tail:[(Int,Int,String,Double)]=[(1,2,"乙",0),(2,3,"丙",0),(2,3,"戊",0.01),
    (3,4,"丁",0),(4,5,"湯",0)]
  let weak=try convergenceLattice(5,[(0,1,"甲",0),(0,1,"假",0.04)]+tail)
  #expect(decoder.decode(weak)?.text=="假乙戊丁湯")
  let stable=try #require(decoder.analyze(weak,allowVerifiedPersonalMemory:false,appendPrefix:"甲乙丙丁"))
  #expect(stable.path.text=="甲乙戊丁湯")
  let strong=try convergenceLattice(5,[(0,1,"甲",0),(0,1,"假",0.2)]+tail)
  let changed=try #require(decoder.analyze(strong,allowVerifiedPersonalMemory:false,appendPrefix:"甲乙丙丁"))
  #expect(changed.path.text=="假乙戊丁湯")
  #expect(changed.trace.stabilityAdjustment == -0.08)
  #expect(abs(changed.trace.total-(changed.trace.lexical+changed.trace.stabilityAdjustment))<1e-12)
}

@Test func nativePrefixReuseStillEnforcesFullTransitionBudget() throws {
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,
    weights:YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0)!,maximumEvaluatedTransitions:3))
  let session=try #require(YukibaS1Decoder.NativeIncrementalSession(decoder:decoder))
  let base:[(Int,Int,String,Double)]=[(0,1,"甲",0),(1,2,"乙",0),(2,3,"丙",0)]
  #expect(session.analyze(try convergenceLattice(3,base)) != nil)
  let longer=try convergenceLattice(4,base+[(3,4,"丁",0)])
  #expect(session.analyze(longer)==nil)
  #expect(decoder.analyze(longer)==nil)
  #expect(session.analyze(try convergenceLattice(3,base)) != nil)
  #expect(session.reusedTransitions==0)
}

@Test func nativeRetentionUnknownPOSCanCompeteButKeepsPersonalAndLeader() throws {
  let readings=["ㄨㄢˇ","ㄊㄤ"]
  let input=try #require(YukibaReadingInput(generation:8,syllables:readings))
  // Artificial glyph fixture, not a claimed real pronunciation dataset.
  let words=["甲","乙","丙","丁","戊","己","庚","辛","壬","癸","子","丑","碗"]
  let first=try words.enumerated().map { i,word in
    try #require(YukibaLexicalHit(text:word,syllables:[readings[0]],
      score:i==12 ? -0.1 : 0,origin:i==1 ? .userDictionary : .factory))
  }
  let tail=try #require(YukibaLexicalHit(text:"湯",syllables:[readings[1]],score:0,origin:.factory))
  let lm=try #require(YukibaS1CountModel(unigramCounts:["碗":100,"湯":100,"甲":100],
    bigramCounts:[.init(previous:"碗",current:"湯"):100]))
  let glyph=try #require(YukibaS7DualDecoder(local:lm,localWeight:0.5,compactContext:true))
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights))
  let prepared=YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder,
    allowVerifiedPersonalMemory:true) { start,end,_ in
      if start==0 && end==1 {return first}
      if start==1 && end==2 {return [tail]}
      return []
    }
  let lattice=try #require(prepared.lattice)
  #expect(lattice.edges.contains{$0.text=="甲"})
  #expect(lattice.edges.contains{$0.text=="乙" && $0.origin == .userDictionary})
  #expect(lattice.edges.contains{$0.text=="碗"})
  #expect(lattice.edges.filter{$0.start==0 && $0.end==1}.count==12)
  #expect(decoder.analyze(lattice,allowVerifiedPersonalMemory:true)?.path.text=="碗湯")
}
