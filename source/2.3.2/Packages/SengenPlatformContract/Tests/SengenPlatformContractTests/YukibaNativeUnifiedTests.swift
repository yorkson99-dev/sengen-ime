// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import YukibaEngine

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


@Test("T2/B: alternate witnesses retain the exact source hit, order and bounded width")
func t2RetentionWitnessSelection() throws {
  let reading = ["ㄇㄧㄢˋ"]
  func hit(_ word: String, _ score: Double, _ keys: [String] = ["ㄇㄧㄢˋ"]) throws -> YukibaLexicalHit {
    try #require(YukibaLexicalHit(text:word, syllables:keys, score:score, origin:.factory))
  }
  let face = try hit("面",0), noodle = try hit("麵",-0.1)
  let wrong = try hit("碗",10,["ㄨㄢˇ"])
  let duplicate = try hit("麵",-0.5)
  #expect(YukibaT2RetentionWitnesses.topTwo([face,wrong,duplicate,noodle],reading:reading) == [face,noodle])
  #expect(YukibaT2RetentionWitnesses.fill([face],with:[duplicate,noodle]) == [face,noodle])
  #expect(YukibaT2RetentionWitnesses.fill([face,noodle],with:[wrong]) == [face,noodle])
  #expect(YukibaT2RetentionWitnesses.fill([],with:[noodle]).isEmpty)
}

@Test("T2 A/B: same raw supply and decoder, a second viable neighbor can recover 碗 before clipping")
func t2SameSpanWitnessAB() throws {
  // Controlled synthetic source and count table, NOT a factory/IMK observation.
  // The rival glyph scores and candidate pressure are fixed in both arms.
  let readings = ["ㄨㄢˇ", "ㄇㄧㄢˋ"]
  let input = try #require(YukibaReadingInput(generation:28,syllables:readings))
  let words = ["晚","杯","瓶","盒","包","袋","罐","盤","本","冊","張","條","碗"]
  let first = try words.enumerated().map { i, word in
    try #require(YukibaLexicalHit(text:word,syllables:[readings[0]],
      score:i == 12 ? -0.25 : 0,origin:.factory))
  }
  let tail = try [("面",0.0),("麵",-0.1)].map { word,score in
    try #require(YukibaLexicalHit(text:word,syllables:[readings[1]],score:score,origin:.factory))
  }
  let model = try #require(YukibaS1CountModel(unigramCounts:["碗":100,"麵":100,"晚":100,"面":100],
    bigramCounts:[.init(previous:"碗",current:"麵"):100]))
  let glyph = try #require(YukibaS7DualDecoder(local:model,localWeight:0.5,compactContext:true))
  let weights = try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights))
  let targets = [try #require(YukibaS1Target(start:0,end:1,text:"碗")),
                 try #require(YukibaS1Target(start:1,end:2,text:"麵"))]
  let lookup: (Int,Int,[String]) -> [YukibaLexicalHit] = { start,end,_ in
    if start == 0 && end == 1 { return first }
    if start == 1 && end == 2 { return tail }
    return []
  }
  let a = YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder,targets:targets,lookupSpan:lookup)
  let b = YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder,targets:targets,
    nativeRetentionStrategy:.sameSpanAlternatives,lookupSpan:lookup)
  let ga = try #require(a.lattice), gb = try #require(b.lattice)
  #expect(a.metrics.candidatesSupplied == b.metrics.candidatesSupplied)
  #expect(a.metrics.spansQueried == b.metrics.spansQueried)
  #expect(a.targetStatuses == [.prunedAfterSupply,.retained])
  #expect(b.targetStatuses == [.retained,.retained])
  #expect(b.targetPathReachable == true)
  #expect(ga.edges.count == gb.edges.count)
  #expect(gb.edges.filter { $0.start == 0 && $0.end == 1 }.count == 12)
  #expect(gb.edges.contains { $0.text == "晚" })
  #expect(gb.edges.allSatisfy { edge in
    lookup(edge.start,edge.end,edge.syllables).contains {
      $0.text == edge.text && $0.syllables == edge.syllables &&
      $0.score == edge.lexicalScore && $0.origin == edge.origin
    }
  })
  #expect(decoder.decode(ga)?.text != "碗麵")
  #expect(decoder.decode(gb)?.text == "碗麵")
  // With no context gain, B cannot invent a preference or displace A's winner.
  let neutral = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let na = YukibaS1LatticeBuilder.prepare(input:input,decoder:neutral,lookupSpan:lookup)
  let nb = YukibaS1LatticeBuilder.prepare(input:input,decoder:neutral,
    nativeRetentionStrategy:.sameSpanAlternatives,lookupSpan:lookup)
  #expect(na.lattice == nb.lattice)
  #expect(na.failure == nb.failure)
  #expect(na.metrics.candidatesRetained == nb.metrics.candidatesRetained)
  #expect(na.metrics.nativeEvidenceEvaluations <= 2048)
  #expect(nb.metrics.nativeEvidenceEvaluations <= 2048)
}


@Test("R133: native aspect retention uses either actual adjacent side, not external syntax")
func nativeAspectRetentionSymmetry() throws {
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 0,
    aspectVerbBonus: 2))
  let weights = try #require(YukibaS1Weights(ngram: 0, pos: 0, semantic: 0))
  let decoder = try #require(YukibaS1Decoder(syntaxModel: syntax, nativeUnified: true,
    weights: weights))
  let disabled = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  for adverb in ["已", "已經", "曾", "曾經", "尚未", "未曾", "業已"] {
    #expect(decoder.nativeRetentionEvidence(left: "", word: adverb, right: "完成",
      leftIsExternal: true) == 2)
    #expect(decoder.nativeRetentionEvidence(left: adverb, word: "完成", right: "") == 2)
    #expect(decoder.nativeRetentionEvidence(left: adverb, word: "完成", right: "",
      leftIsExternal: true) == 0)
    #expect(decoder.nativeRetentionEvidence(left: adverb, word: "朋友", right: "") == 0)
    #expect(disabled.nativeRetentionEvidence(left: adverb, word: "完成", right: "") == 0)
  }
  #expect(decoder.nativeRetentionEvidence(left: "以", word: "完成", right: "") == 0)
  #expect(decoder.nativeRetentionEvidence(left: "", word: "以", right: "完成") == 0)
  #expect(decoder.nativeRetentionEvidence(left: "已", word: "曾經", right: "完成") == 2)
}

@Test("R133: witnessed aspect retains a supplied verb under existing span pressure")
func nativeAspectRetentionProtectsSuppliedVerb() throws {
  let readings = ["ㄧˇ", "ㄨㄢˊ", "ㄔㄥˊ"]
  let input = try #require(YukibaReadingInput(generation: 133, syllables: readings))
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 0,
    aspectVerbBonus: 2))
  let weights = try #require(YukibaS1Weights(ngram: 0, pos: 0, semantic: 0))
  let decoder = try #require(YukibaS1Decoder(syntaxModel: syntax, nativeUnified: true,
    weights: weights))
  let disabled = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  let target = try #require(YukibaS1Target(start: 1, end: 3, text: "完成"))
  // Synthetic pressure fixture: rival readings are deliberately artificial.
  // The source is fixed in both arms; this is not a natural-quality sample.
  let words = ["朋友", "同學", "家人", "爸爸", "媽媽", "父親",
    "母親", "孩子", "老師", "學生", "先生", "小姐"]
  let tail = try words.enumerated().map { i, word in
    try #require(YukibaLexicalHit(text: word, syllables: Array(readings[1...]),
      score: 0, origin: i == 1 ? .userDictionary : .factory))
  }
  let verb = try #require(YukibaLexicalHit(text: "完成", syllables: Array(readings[1...]),
    score: -0.25, origin: .factory))
  let adverb = try #require(YukibaLexicalHit(text: "已", syllables: [readings[0]],
    score: 0, origin: .factory))
  let preposition = try #require(YukibaLexicalHit(text: "以", syllables: [readings[0]],
    score: 0, origin: .factory))
  func prepare(_ d: YukibaS1Decoder, _ prefix: YukibaLexicalHit,
    supplyVerb: Bool = true) -> YukibaS1Preparation {
    YukibaS1LatticeBuilder.prepare(input: input, decoder: d, targets: [target],
      allowVerifiedPersonalMemory: true) { start, end, _ in
      if start == 0 && end == 1 { return [prefix] }
      if start == 1 && end == 3 { return supplyVerb ? tail + [verb] : tail }
      return []
    }
  }
  let baseline = prepare(disabled, adverb)
  let active = prepare(decoder, adverb)
  let before = try #require(baseline.lattice)
  let after = try #require(active.lattice)
  #expect(baseline.targetStatuses == [.prunedAfterSupply])
  #expect(active.targetStatuses == [.retained])
  #expect(active.metrics.candidatesSupplied == baseline.metrics.candidatesSupplied)
  #expect(active.metrics.scoreEvidencePromotions == 1)
  #expect(active.metrics.nativeEvidenceEvaluations <= 2048)
  #expect(after.edges.count == before.edges.count)
  #expect(after.edges.filter { $0.start == 1 && $0.end == 3 }.count == 12)
  #expect(after.edges.contains { $0.text == "朋友" })
  #expect(after.edges.contains { $0.text == "同學" && $0.origin == .userDictionary })
  let selected = try #require(decoder.analyze(after, allowVerifiedPersonalMemory: true))
  #expect(selected.path.text == "已完成")
  #expect(selected.trace.syntaxCompletion == 2)
  #expect(prepare(decoder, preposition).targetStatuses == [.prunedAfterSupply])
  #expect(prepare(decoder, adverb, supplyVerb: false).targetStatuses == [.notSupplied])
}


@Test("R134: quantity retention uses actual reading widths and excludes host syntax")
func nativeQuantityRetentionUsesActualWitnessWidths() throws {
  let weights = try #require(YukibaS1Weights(ngram: 0, pos: 0, semantic: 0))
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5,
    aspectVerbBonus: 2, standaloneNumeralEnabled: true))
  let decoder = try #require(YukibaS1Decoder(syntaxModel: syntax, classifierCompatibility: true,
    nativeUnified: true, weights: weights, productQuantityEnabled: true))
  let disabled = try #require(YukibaS1Decoder(syntaxModel: syntax, classifierCompatibility: true,
    nativeUnified: true, weights: weights))
  // A source-validated initial compound plus real right head can earn nominal
  // evidence even when there is no internal left neighbor. Host text cannot
  // add its action evidence. Width 0 marks the synthetic external boundary.
  #expect(decoder.nativeRetentionEvidence(left: "", word: "一碗", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 2, 1)) == 1.5)
  #expect(decoder.nativeRetentionEvidence(left: "喝", word: "一碗", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 2, 1)) == 1.5)
  #expect(decoder.nativeRetentionEvidence(left: "喝", word: "一碗", right: "湯",
    witnessWidths: (1, 2, 1)) == 2.5)
  #expect(decoder.nativeRetentionEvidence(left: "喝", word: "一晚", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 2, 1)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "喝", word: "一碗", right: "",
    leftIsExternal: true, witnessWidths: (0, 2, 0)) == 0)
  // Compound subdivision must agree with the actual candidate or neighbor
  // span, just as it does for the chosen path.
  #expect(decoder.nativeRetentionEvidence(left: "", word: "一碗", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 1, 1)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "", word: "喝", right: "一碗",
    leftIsExternal: true, witnessWidths: (0, 1, 2)) == 1)
  #expect(decoder.nativeRetentionEvidence(left: "", word: "喝", right: "一碗",
    leftIsExternal: true, witnessWidths: (0, 1, 1)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "喝了", word: "一碗", right: "湯",
    witnessWidths: (2, 2, 1)) == 2.5)
  #expect(decoder.nativeRetentionEvidence(left: "喝了", word: "一碗", right: "湯",
    witnessWidths: (1, 2, 1)) == 1.5)
  #expect(decoder.nativeRetentionEvidence(left: "", word: "一碗", right: "湯",
    leftIsExternal: true) == 0)
  #expect(disabled.nativeRetentionEvidence(left: "", word: "一碗", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 2, 1)) == 0)
}

@Test("R134: an initial quantity candidate survives fixed span pressure only with valid width")
func nativeQuantityRetentionAtInitialSpanRespectsSourceWidth() throws {
  let weights = try #require(YukibaS1Weights(ngram: 0, pos: 0, semantic: 0))
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5,
    aspectVerbBonus: 2, standaloneNumeralEnabled: true))
  let decoder = try #require(YukibaS1Decoder(syntaxModel: syntax, classifierCompatibility: true,
    nativeUnified: true, weights: weights, productQuantityEnabled: true))
  let disabled = try #require(YukibaS1Decoder(syntaxModel: syntax, classifierCompatibility: true,
    nativeUnified: true, weights: weights))
  // Deliberately synthetic competing readings; are not factory or natural
  // samples. The same bounded supplier is used before and after.
  let rivals = ["朋友", "同學", "家人", "爸爸", "媽媽", "父親",
    "母親", "孩子", "老師", "學生", "先生", "小姐"]
  func prepare(_ d: YukibaS1Decoder, width: Int, context: String? = nil,
    supplied: Bool = true) throws -> YukibaS1Preparation {
    let firstReading = width == 2 ? ["ㄧ", "ㄨㄢˇ"] : ["ㄧ"]
    let input = try #require(YukibaReadingInput(generation: 134,
      syllables: firstReading + ["ㄊㄤ"]))
    let target = try #require(YukibaS1Target(start: 0, end: width, text: "一碗"))
    let first = try rivals.enumerated().map { index, word in
      try #require(YukibaLexicalHit(text: word, syllables: firstReading,
        score: 0, origin: index == 1 ? .userDictionary : .factory))
    }
    let quantity = try #require(YukibaLexicalHit(text: "一碗", syllables: firstReading,
      score: -0.25, origin: .factory))
    let tail = try #require(YukibaLexicalHit(text: "湯", syllables: ["ㄊㄤ"],
      score: 0, origin: .factory))
    return YukibaS1LatticeBuilder.prepare(input: input, decoder: d, targets: [target],
      allowVerifiedPersonalMemory: true, precedingContext: context) { start, end, _ in
      if start == 0 && end == width { return supplied ? first + [quantity] : first }
      if start == width && end == width + 1 { return [tail] }
      return []
    }
  }
  let baseline = try prepare(disabled, width: 2)
  let active = try prepare(decoder, width: 2)
  let before = try #require(baseline.lattice)
  let after = try #require(active.lattice)
  #expect(baseline.targetStatuses == [.prunedAfterSupply])
  #expect(active.targetStatuses == [.retained])
  #expect(active.metrics.scoreEvidencePromotions == 1)
  #expect(active.metrics.candidatesSupplied == baseline.metrics.candidatesSupplied)
  #expect(active.metrics.spansQueried == baseline.metrics.spansQueried)
  #expect(active.metrics.nativeEvidenceEvaluations <= 2048)
  #expect(after.edges.count == before.edges.count)
  #expect(after.edges.filter { $0.start == 0 && $0.end == 2 }.count == 12)
  #expect(after.edges.contains { $0.text == "朋友" })
  #expect(after.edges.contains { $0.text == "同學" && $0.origin == .userDictionary })
  let selected = try #require(decoder.analyze(after, allowVerifiedPersonalMemory: true))
  #expect(selected.path.text == "一碗湯")
  #expect(selected.trace.syntaxCompletion == 1.5)
  let external = try prepare(decoder, width: 2, context: "喝")
  #expect(external.lattice == active.lattice)
  let mismatched = try prepare(decoder, width: 1, context: "喝")
  let absent = try prepare(decoder, width: 2, supplied: false)
  #expect(mismatched.targetStatuses == [.prunedAfterSupply])
  #expect(absent.targetStatuses == [.notSupplied])
}

@Test("T2: split and merged determiner quantities preserve the same base syntax evidence")
func nativeDeterminerQuantitySegmentationPreservesSyntax() throws {
  let input = try #require(YukibaReadingInput(generation: 141,
    syllables: ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"]))
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5,
    aspectVerbBonus: 2, standaloneNumeralEnabled: true))
  let weights = try #require(YukibaS1Weights(lexical: 1, ngram: 0, pos: 0))
  let decoder = try #require(YukibaS1Decoder(syntaxModel: syntax, semanticModel: .pilot,
    classifierCompatibility: true, nativeUnified: true, weights: weights,
    maximumStatesPerBoundary: 16, maximumEvaluatedTransitions: 2048, productQuantityEnabled: true))

  func trace(_ spans: [(Int, Int, String)]) throws -> YukibaS1Analysis {
    let edges = try spans.enumerated().map { index, span in
      try #require(YukibaCandidateEdge(id: "q:\(index)", start: span.0, end: span.1,
        syllables: Array(input.syllables[span.0..<span.1]), text: span.2, lexicalScore: 0, origin: .factory))
    }
    let lattice = try #require(YukibaCandidateLattice(input: input, edges: edges))
    return try #require(decoder.analyze(lattice))
  }

  // Fix the reading span and all lexical scores. Vary only edge segmentation.
  let split = try trace([(0, 1, "這"), (1, 2, "一"), (2, 3, "碗"), (3, 4, "湯")])
  let prefixMerged = try trace([(0, 3, "這一碗"), (3, 4, "湯")])
  let allMerged = try trace([(0, 4, "這一碗湯")])
  #expect(split.path.text == "這一碗湯")
  #expect(prefixMerged.path.text == split.path.text)
  #expect(allMerged.path.text == split.path.text)
  #expect(split.trace.syntaxCompletion == 1.5)
  #expect(prefixMerged.trace.syntaxCompletion == split.trace.syntaxCompletion)
  #expect(allMerged.trace.syntaxCompletion == split.trace.syntaxCompletion)
  #expect(try trace([(0, 3, "這一晚"), (3, 4, "湯")]).trace.syntaxCompletion == 0)
  #expect(try trace([(0, 2, "這一碗"), (2, 4, "湯")]).trace.syntaxCompletion == 0)
  #expect(decoder.nativeRetentionEvidence(left: "", word: "這一碗", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 3, 1)) == 1.5)
  #expect(decoder.nativeRetentionEvidence(left: "", word: "這一晚", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 3, 1)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "", word: "這一碗", right: "湯",
    leftIsExternal: true, witnessWidths: (0, 2, 1)) == 0)
}

@Test("T2: an implicit numeral in a determiner phrase survives compound boundaries")
func nativeDeterminerWithOmittedNumeralPreservesSyntax() throws {
  let input = try #require(YukibaReadingInput(generation: 142,
    syllables: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"]))
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5,
    aspectVerbBonus: 2, standaloneNumeralEnabled: true))
  let weights = try #require(YukibaS1Weights(lexical: 1, ngram: 0, pos: 0))
  let decoder = try #require(YukibaS1Decoder(syntaxModel: syntax, semanticModel: .pilot,
    classifierCompatibility: true, nativeUnified: true, weights: weights,
    maximumStatesPerBoundary: 16, maximumEvaluatedTransitions: 2048, productQuantityEnabled: true))

  func trace(_ spans: [(Int, Int, String)]) throws -> YukibaS1Analysis {
    let edges = try spans.enumerated().map { index, span in
      try #require(YukibaCandidateEdge(id: "z:\(index)", start: span.0, end: span.1,
        syllables: Array(input.syllables[span.0..<span.1]), text: span.2, lexicalScore: 0, origin: .factory))
    }
    let lattice = try #require(YukibaCandidateLattice(input: input, edges: edges))
    return try #require(decoder.analyze(lattice))
  }
  let split = try trace([(0, 1, "這"), (1, 2, "碗"), (2, 3, "湯")])
  let merged = try trace([(0, 2, "這碗"), (2, 3, "湯")])
  let single = try trace([(0, 3, "這碗湯")])
  #expect(split.path.text == "這碗湯")
  #expect(merged.path.text == split.path.text)
  #expect(single.path.text == split.path.text)
  #expect(split.trace.syntaxCompletion == 1.5)
  #expect(merged.trace.syntaxCompletion == split.trace.syntaxCompletion)
  #expect(single.trace.syntaxCompletion == split.trace.syntaxCompletion)
  #expect(try trace([(0, 2, "這晚"), (2, 3, "湯")]).trace.syntaxCompletion == 0)
  #expect(try trace([(0, 2, "這杯"), (2, 3, "書")]).trace.syntaxCompletion == 0)
  #expect(try trace([(0, 1, "這碗"), (1, 3, "湯")]).trace.syntaxCompletion == 0)
}

private func quantityBoundaryDecoder() throws -> YukibaS1Decoder {
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5,
    aspectVerbBonus: 2, standaloneNumeralEnabled: true))
  let weights = try #require(YukibaS1Weights(lexical: 1, ngram: 0, pos: 0, semantic: 0))
  return try #require(YukibaS1Decoder(syntaxModel: syntax, semanticModel: .pilot,
    classifierCompatibility: true, nativeUnified: true, weights: weights,
    maximumStatesPerBoundary: 16, maximumEvaluatedTransitions: 2048, productQuantityEnabled: true))
}

// A set bit is a boundary after a character. Every partition has the same
// syllables and lexical score; this is not a claim that the supplier has every edge.
private func quantityPartition(_ surface: String, readings: [String], mask: Int) throws -> YukibaS1Analysis {
  let chars = Array(surface)
  let input = try #require(YukibaReadingInput(generation: 143, syllables: readings))
  try #require(chars.count == input.syllables.count)
  try #require((0..<(1 << (chars.count - 1))).contains(mask))
  var edges = [YukibaCandidateEdge]()
  var start = 0
  for end in 1...chars.count where end == chars.count || mask & (1 << (end - 1)) != 0 {
    edges.append(try #require(YukibaCandidateEdge(id: "bound:\(start):\(end)", start: start, end: end,
      syllables: Array(input.syllables[start..<end]), text: String(chars[start..<end]),
      lexicalScore: 0, origin: .factory)))
    start = end
  }
  let lattice = try #require(YukibaCandidateLattice(input: input, edges: edges))
  let result = try #require(try quantityBoundaryDecoder().analyze(lattice))
  #expect(result.path.text == surface)
  #expect(result.path.isComplete(on: lattice))
  return result
}

@Test("T2: every contiguous partition of an explicit determiner quantity", arguments: 0..<8)
func nativeQuantityAllExplicitPartitions(mask: Int) throws {
  let surface = "這一碗湯"
  let readings = ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"]
  #expect(try quantityPartition(surface, readings: readings, mask: mask).trace.syntaxCompletion == 1.5)
  // Different determiner, numeral, measure family and nominal head.
  #expect(try quantityPartition("那三本書", readings: ["ㄋㄚˋ", "ㄙㄢ", "ㄅㄣˇ", "ㄕㄨ"],
    mask: mask).trace.syntaxCompletion == 1.5)
}

@Test("T2: an omitted numeral uses the same roles for every partition", arguments: 0..<4)
func nativeQuantityAllImplicitPartitions(mask: Int) throws {
  #expect(try quantityPartition("這碗湯", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"],
    mask: mask).trace.syntaxCompletion == 1.5)
  #expect(try quantityPartition("每杯茶", readings: ["ㄇㄟˇ", "ㄅㄟ", "ㄔㄚˊ"],
    mask: mask).trace.syntaxCompletion == 1.5)
  // Temporal homophone is legal, but lacks compatible completion evidence.
  #expect(try quantityPartition("這晚湯", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"],
    mask: mask).trace.syntaxCompletion == 0)
}

@Test("T2: ellipsis, constituent extensions and repeated completion stay bounded")
func nativeQuantityBoundaryGuardrails() throws {
  for mask in 0..<4 {
    #expect(try quantityPartition("這一碗", readings: ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ"],
      mask: mask).trace.syntaxCompletion == 0)
  }
  let readings = ["ㄏㄜ", "ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ", "ㄅㄚ˙"]
  for mask in [0b1111, 0b1001, 0b1011] {
    #expect(try quantityPartition("喝這碗湯吧", readings: readings,
      mask: mask).trace.syntaxCompletion == 1.5)
  }
  // A recognized multi-syllable nominal head works as an edge or inside a quantity.
  for mask in [0, 0b0001, 0b0010, 0b0011] {
    #expect(try quantityPartition("每杯牛奶", readings: ["ㄇㄟˇ", "ㄅㄟ", "ㄋㄧㄡˊ", "ㄋㄞˇ"],
      mask: mask).trace.syntaxCompletion == 1.5)
  }
  #expect(try quantityPartition("這碗湯湯", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ", "ㄊㄤ"],
    mask: 0b0111).trace.syntaxCompletion == 1.5)
  #expect(try quantityPartition("這碗湯那杯茶", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ", "ㄋㄚˋ", "ㄅㄟ", "ㄔㄚˊ"],
    mask: 0b00100).trace.syntaxCompletion == 3)
  let decoder = try quantityBoundaryDecoder()
  #expect(decoder.nativeRetentionEvidence(left: "這", word: "碗湯", right: "",
    leftIsExternal: false, witnessWidths: (1, 2, 0)) == 1.5)
  #expect(decoder.nativeRetentionEvidence(left: "這", word: "碗湯", right: "",
    leftIsExternal: true, witnessWidths: (1, 2, 0)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "這", word: "碗湯", right: "",
    leftIsExternal: false, witnessWidths: (1, 1, 0)) == 0)
}

@Test("T2: a known compound noun can end a supported quantity without adding new live POS")
func nativeQuantityKnownCompoundHeads() throws {
  let cases: [(String, [String])] = [
    ("每杯熱茶", ["ㄇㄟˇ", "ㄅㄟ", "ㄖㄜˋ", "ㄔㄚˊ"]),
    ("這碗濃湯", ["ㄓㄜˋ", "ㄨㄢˇ", "ㄋㄨㄥˊ", "ㄊㄤ"]),
  ]
  for (surface, readings) in cases {
    for mask in [0, 1, 2, 3] {
      #expect(try quantityPartition(surface, readings: readings,
        mask: mask).trace.syntaxCompletion == 1.5)
    }
  }
  for mask in [0, 1, 2, 3] {
    #expect(try quantityPartition("這晚濃湯", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄋㄨㄥˊ", "ㄊㄤ"],
      mask: mask).trace.syntaxCompletion == 0)
    #expect(try quantityPartition("這碗熱書", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄖㄜˋ", "ㄕㄨ"],
      mask: mask).trace.syntaxCompletion == 0)
  }
  let decoder = try quantityBoundaryDecoder()
  let actual = decoder.nativeRetentionEvidence(left: "每杯", word: "熱茶", right: "",
    leftIsExternal: false, witnessWidths: (2, 2, 0))
  #expect(actual == 1.5)
  #expect(decoder.nativeRetentionEvidence(left: "每杯", word: "熱茶", right: "",
    leftIsExternal: true, witnessWidths: (2, 2, 0)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "每杯", word: "熱茶", right: "",
    leftIsExternal: false, witnessWidths: (2, 1, 0)) == 0)
}

@Test("T2: one source-tagged adjective preserves compatible quantity evidence on every boundary", arguments: 0..<8)
func nativeQuantitySingleAdjectivePartitions(mask: Int) throws {
  #expect(try quantityPartition("這碗熱湯", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄖㄜˋ", "ㄊㄤ"],
    mask: mask).trace.syntaxCompletion == 1.5)
  #expect(try quantityPartition("那本新書", readings: ["ㄋㄚˋ", "ㄅㄣˇ", "ㄒㄧㄣ", "ㄕㄨ"],
    mask: mask).trace.syntaxCompletion == 1.5)
}
@Test("T2: splits do not reward repetition, an incompatible head or an isolated modifier")
func nativeQuantitySingleAdjectiveGuardrails() throws {
  for mask in 0..<16 {
    #expect(try quantityPartition("這碗熱冷湯", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄖㄜˋ", "ㄌㄥˇ", "ㄊㄤ"],
      mask: mask).trace.syntaxCompletion == 0)
  }
  for mask in 0..<8 {
    #expect(try quantityPartition("這晚熱湯", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄖㄜˋ", "ㄊㄤ"],
      mask: mask).trace.syntaxCompletion == 0)
    #expect(try quantityPartition("這碗熱書", readings: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄖㄜˋ", "ㄕㄨ"],
      mask: mask).trace.syntaxCompletion == 0)
  }
  let decoder = try quantityBoundaryDecoder()
  #expect(decoder.nativeRetentionEvidence(left: "這碗", word: "熱", right: "湯",
    leftIsExternal: false, witnessWidths: (2, 1, 1)) == 1.5)
  #expect(decoder.nativeRetentionEvidence(left: "這碗", word: "熱", right: "湯",
    leftIsExternal: true, witnessWidths: (2, 1, 1)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "這碗", word: "熱湯", right: "",
    leftIsExternal: false, witnessWidths: (2, 1, 0)) == 0)
}

// Fixed lattice replay of boundary shapes observed in the R91 probe.
// This fixture does not load R91 or assert that other suppliers have those edges.
@Test("T2: R91-observed extension, ellipsis and intact head boundaries")
func nativeQuantityObservedBoundaryShapes() throws {
  let extended = ["ㄏㄜ", "ㄓㄜˋ", "ㄨㄢˇ", "ㄖㄜˋ", "ㄊㄤ", "ㄅㄚ˙"]
  for mask in [23, 31] { // 喝|這|碗|熱湯|吧 and 喝|這|碗|熱|湯|吧.
    #expect(try quantityPartition("喝這碗熱湯吧", readings: extended, mask: mask).trace.syntaxCompletion == 1.5)
    #expect(try quantityPartition("喝這晚熱湯吧", readings: extended, mask: mask).trace.syntaxCompletion == 0)
  }
  for mask in [7, 15] { // Both the merged and split modifier/head are licensed.
    #expect(try quantityPartition("那三本新書", readings: ["ㄋㄚˋ", "ㄙㄢ", "ㄅㄣˇ", "ㄒㄧㄣ", "ㄕㄨ"],
      mask: mask).trace.syntaxCompletion == 1.5)
  }
  for mask in [3, 5, 7] {
    #expect(try quantityPartition("喝這一碗", readings: ["ㄏㄜ", "ㄓㄜˋ", "ㄧ", "ㄨㄢˇ"],
      mask: mask).trace.syntaxCompletion == 0)
  }
  let milk = ["ㄇㄟˇ", "ㄅㄟ", "ㄋㄧㄡˊ", "ㄋㄞˇ"]
  for mask in [2, 3] {
    #expect(try quantityPartition("每杯牛奶", readings: milk, mask: mask).trace.syntaxCompletion == 1.5)
  }
  for mask in [6, 7] {
    // 牛|奶 is a reachable spelling, not evidence of an intact nominal head.
    #expect(try quantityPartition("每杯牛奶", readings: milk, mask: mask).trace.syntaxCompletion == 0)
  }
}

@Test("T2: a generic ongoing reading must not upgrade a specific conditional duration")
func nativeQuantitySpecificActionPrecedence() throws {
  for mask in [2, 3, 6, 7] { // Same sentence, merged and split predicate and quantity.
    let offset = ["ㄌㄜ˙", "ㄧ", "ㄧㄝˋ"]
    #expect(try quantityPartition("看了一夜", readings: ["ㄎㄢˋ"] + offset, mask: mask).trace.syntaxCompletion == 0)
    #expect(try quantityPartition("看了一頁", readings: ["ㄎㄢˋ"] + offset, mask: mask).trace.syntaxCompletion == 0)
    #expect(try quantityPartition("讀了一夜", readings: ["ㄉㄨˊ"] + offset, mask: mask).trace.syntaxCompletion == 0)
    #expect(try quantityPartition("睡了一夜", readings: ["ㄕㄨㄟˋ"] + offset, mask: mask).trace.syntaxCompletion == 1)
    #expect(try quantityPartition("看了一本", readings: ["ㄎㄢˋ", "ㄌㄜ˙", "ㄧ", "ㄅㄣˇ"],
      mask: mask).trace.syntaxCompletion == 1)
  }
  for mask in [3, 7] {
    #expect(try quantityPartition("等了一晚", readings: ["ㄉㄥˇ", "ㄌㄜ˙", "ㄧ", "ㄨㄢˇ"],
      mask: mask).trace.syntaxCompletion == 1)
  }
  for mask in [6, 7] {
    #expect(try quantityPartition("一晚沒看", readings: ["ㄧ", "ㄨㄢˇ", "ㄇㄟˊ", "ㄎㄢˋ"],
      mask: mask).trace.syntaxCompletion == 0)
    #expect(try quantityPartition("一晚沒睡", readings: ["ㄧ", "ㄨㄢˇ", "ㄇㄟˊ", "ㄕㄨㄟˋ"],
      mask: mask).trace.syntaxCompletion == 1)
  }
  let decoder = try quantityBoundaryDecoder()
  #expect(decoder.nativeRetentionEvidence(left: "看了", word: "一夜", right: "",
    leftIsExternal: false, witnessWidths: (2, 2, 0)) == 0)
  #expect(decoder.nativeRetentionEvidence(left: "睡了", word: "一夜", right: "",
    leftIsExternal: false, witnessWidths: (2, 2, 0)) == 1)
  #expect(decoder.nativeRetentionEvidence(left: "睡了", word: "一夜", right: "",
    leftIsExternal: true, witnessWidths: (2, 2, 0)) == 0)
}

// The supplied words below are synthetic pressure, not new lexicon or quality data.
private func boundedNativeHit(_ serial: Int, reading: [String]) throws -> YukibaLexicalHit {
  let ideograph = try #require(Unicode.Scalar(0x4E00 + serial))
  return try #require(YukibaLexicalHit(text: String(ideograph), syllables: reading,
    score: -Double(serial), origin: .factory))
}

@Test("T2-0D: native single-reading supply boundary never changes retained width",
      arguments: [256, 257, 768, 769], [false, true])
func nativeSearchSingleReadingBoundary(count: Int, overflow: Bool) throws {
  let reading = ["ㄨㄢˇ"]
  let input = try #require(YukibaReadingInput(generation: 200, syllables: reading))
  let weights = try #require(YukibaS1Weights(ngram: 0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  var hits = try (0..<(count-1)).map { try boundedNativeHit($0, reading: reading) }
  // The same surface at a foreign reading must not become an apparent hit,
  // even with a score higher than every valid source candidate.
  hits.append(try #require(YukibaLexicalHit(text: "𠀀", syllables: ["ㄨㄢˊ"],
    score: 1000, origin: .factory)))
  let foreign = try #require(YukibaS1Target(start: 0, end: 1, text: "𠀀"))
  var queries = 0
  let prepared = YukibaS1LatticeBuilder.prepare(input: input, decoder: decoder, targets: [foreign],
    allowsNativeSingleReadingOverflow: overflow) { _, _, _ in
      queries += 1
      return hits
    }
  #expect(queries == 1)
  if count > (overflow ? 768 : 256) {
    #expect(prepared.failure == .nativeRetentionBudget)
    #expect(prepared.lattice == nil)
    #expect(prepared.targetStatuses == [.preparationRejected])
  } else {
    #expect(prepared.failure == .none)
    let lattice = try #require(prepared.lattice)
    #expect(lattice.edges.count == 12)
    #expect(prepared.metrics.candidatesSupplied == count)
    #expect(prepared.targetStatuses == [.wrongReading])
    #expect(decoder.decode(lattice)?.text == hits[0].text)
  }
}

@Test("T2-0D: 32-syllable source snapshots stop at fixed aggregate and width limits",
      arguments: [31, 32, 33], [false, true])
func nativeSearchLongSnapshotBoundary(length: Int, overflowBudget: Bool) throws {
  let reading = ["ㄨㄢˇ"]
  let input = try #require(YukibaReadingInput(generation: 201,
    syllables: Array(repeating: reading[0], count: length)))
  let weights = try #require(YukibaS1Weights(ngram: 0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  let spanSupply = try (0..<768).map { try boundedNativeHit($0, reading: reading) }
  let target = try #require(YukibaS1Target(start: length-1, end: length, text: spanSupply[0].text))
  let remainder = 4096 - 5*768 - (length-6) + (overflowBudget ? 1 : 0)
  var spans = Set<Range<Int>>()
  var queryCalls = 0
  let prepared = YukibaS1LatticeBuilder.prepare(input: input, decoder: decoder, targets: [target],
    allowsNativeSingleReadingOverflow: true) { start, end, _ in
      spans.insert(start..<end)
      queryCalls += 1
      guard end == start+1 else { return [] }
      if start < 5 { return spanSupply }
      if start == 5 { return Array(spanSupply.prefix(remainder)) }
      return [spanSupply[0]]
    }
  #expect(queryCalls == spans.count)
  if length == 33 {
    #expect(queryCalls == 0)
    #expect(prepared.failure == .unsupportedLength)
    #expect(prepared.lattice == nil)
  } else {
    #expect(queryCalls == 10*length-45)
    #expect(spans.allSatisfy { $0.count <= 10 })
    if overflowBudget {
      #expect(prepared.failure == .nativeRetentionBudget)
      #expect(prepared.lattice == nil)
      #expect(prepared.targetStatuses == [.preparationRejected])
    } else {
      #expect(prepared.failure == .none)
      let lattice = try #require(prepared.lattice)
      #expect(prepared.metrics.candidatesSupplied == 4096)
      #expect(prepared.metrics.nativeEvidenceEvaluations == 2048)
      #expect(prepared.metrics.scoreEvidencePromotions <= 16)
      #expect(prepared.targetStatuses == [.retained])
      #expect(lattice.edges.count == 6*12+length-6)
      #expect(decoder.decode(lattice)?.text == String(repeating: spanSupply[0].text, count: length))
    }
  }
}

@Test("T2-0D: enabling single-reading overflow does not increase multi-reading supply")
func nativeSearchMultiReadingNeverUsesOverflow() throws {
  let reading = ["ㄨㄢˇ","ㄊㄤ"]
  let input = try #require(YukibaReadingInput(generation: 202, syllables: reading))
  let weights = try #require(YukibaS1Weights(ngram: 0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  let hits = try (0..<257).map { try boundedNativeHit($0, reading: reading) }
  let result = YukibaS1LatticeBuilder.prepare(input: input, decoder: decoder,
    allowsNativeSingleReadingOverflow: true) { start, end, _ in
      start == 0 && end == 2 ? hits : []
    }
  #expect(result.failure == .nativeRetentionBudget)
  #expect(result.lattice == nil)
}

@Test("T2-0D: 256 retained edges still decode; 257 do not return a partial path", arguments: [4, 5])
func nativeSearchRetainedEdgeBoundary(lastWidth: Int) throws {
  let reading = ["ㄨㄢˇ"]
  let input = try #require(YukibaReadingInput(generation: 203,
    syllables: Array(repeating: reading[0], count: 22)))
  let weights = try #require(YukibaS1Weights(ngram: 0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  let hits = try (0..<12).map { try boundedNativeHit($0, reading: reading) }
  let result = YukibaS1LatticeBuilder.prepare(input: input, decoder: decoder) { start, end, _ in
    guard end == start+1 else { return [] }
    return start == 21 ? Array(hits.prefix(lastWidth)) : hits
  }
  if lastWidth == 4 {
    let lattice = try #require(result.lattice)
    #expect(result.failure == .none)
    #expect(lattice.edges.count == 256)
    #expect(decoder.decode(lattice)?.text == String(repeating: hits[0].text, count: 22))
  } else {
    #expect(result.failure == .globalLimit)
    #expect(result.lattice == nil)
  }
}

@Test func nativeSharedEdgeKeepsDistinctQuantityHistories() throws {
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5,
    aspectVerbBonus: 2, standaloneNumeralEnabled: true))
  let weights = try #require(YukibaS1Weights(lexical: 1, ngram: 0, pos: 0, syntax: 1, semantic: 1))
  let decoder = try #require(YukibaS1Decoder(syntaxModel: syntax, semanticModel: .pilot,
    classifierCompatibility: true, nativeUnified: true, weights: weights, productQuantityEnabled: true))
  let lattice = try convergenceLattice(3, [(0,1,"衣",0.1),(0,1,"一",0.2),
    (1,2,"晚",0.1),(1,2,"碗",0),(2,3,"湯",0)])
  let result = try #require(decoder.analyze(lattice))
  // Build 69 baseline with competing prefixes at the same boundary.
  #expect(result.path.text == "一碗湯")
  #expect(result.trace.syntaxCompletion == 1.5)
  #expect(result.trace.total == 1.7)
  #expect(result.trace.transitionsEvaluated == 18)
  #expect(result.trace.maximumBoundaryStates == 4)
  #expect(result.trace.retainedStates == 8)
}
