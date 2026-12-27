// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import YukibaEngine

private func s87Graph(_ readings: [String], _ entries: [(Int, Int, String, Double)],
  manual: Bool = false) throws -> YukibaCandidateLattice {
  let input = try #require(YukibaReadingInput(generation: 87, syllables: readings,
    containsManualSelection: manual))
  let edges = try entries.enumerated().map { index, item in
    try #require(YukibaCandidateEdge(id: "s87:\(index)", start: item.0, end: item.1,
      syllables: Array(readings[item.0..<item.1]), text: item.2,
      lexicalScore: item.3, origin: .factory))
  }
  return try #require(YukibaCandidateLattice(input: input, edges: edges))
}

private func s87Decoder(active: Bool, semantic: Bool = false,
  syntax: Double = 1.5, states: Int = 64, transitions: Int = 8192) throws -> YukibaS1Decoder {
  try #require(YukibaS1Decoder(
    syntaxModel: YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: syntax),
    semanticModel: semantic ? .pilot : nil, classifierCompatibility: active,
    weights: YukibaS1Weights(lexical: 1, ngram: 0, pos: 0)!,
    maximumStatesPerBoundary: states, maximumEvaluatedTransitions: transitions))
}

@Test("S8.7-A: semantic families refine a real classifier hypothesis, not its other POS")
func s87Families() {
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "晚").contains(.classifier))
  #expect(YukibaS87ClassifierCompatibility.family(for: "晚", pos: .classifier) == .duration)
  #expect(YukibaS87ClassifierCompatibility.family(for: "晚", pos: .temporal) == nil)
  #expect(YukibaS87ClassifierCompatibility.family(for: "本", pos: .determiner) == nil)
  #expect(YukibaS87ClassifierCompatibility.family(for: "碗", pos: .classifier) == .container)
  #expect(YukibaS87ClassifierCompatibility.relation(classifier: .duration, head: "湯", pos: .noun) == .incompatible)
  #expect(YukibaS87ClassifierCompatibility.relation(classifier: .container, head: "飯", pos: .noun) == .compatible)
  #expect(YukibaS87ClassifierCompatibility.relation(classifier: .boundVolume, head: "書", pos: .noun) == .compatible)
  #expect(YukibaS87ClassifierCompatibility.relation(classifier: .container, head: "書", pos: .noun) == .unknown)
  #expect(YukibaS87ClassifierCompatibility.relation(classifier: .duration, head: "未標註詞", pos: .noun) == .unknown)
  #expect(YukibaS87ClassifierCompatibility.relation(classifier: .duration, head: "湯", pos: .verb) == .unknown)
}

@Test("S8.7-A: same coarse POS does not entitle 晚 to the same syntax reward as 碗")
func s87CorrectBowlWithoutStatisticsOrMemory() throws {
  let graph = try s87Graph(["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],
    [(0,1,"這",0),(1,2,"晚",0.75),(1,2,"碗",0),(2,3,"湯",0)])
  let old = try #require(s87Decoder(active:false).analyze(graph))
  let new = try #require(s87Decoder(active:true).analyze(graph))
  #expect(old.path.text == "這晚湯")
  #expect(old.trace.syntaxCompletion == 1.5)
  #expect(new.path.text == "這碗湯")
  #expect(new.trace.syntaxCompletion == 1.5)
  #expect(new.chosenPOS == [.determiner,.classifier,.noun])
  #expect(new.path.isComplete(on:graph))
  // S3 already rewards vessel+drinkable; do not double-count.
  let combined = try #require(s87Decoder(active:true,semantic:true).analyze(graph))
  #expect(combined.path.text == "這碗湯")
  #expect(combined.trace.syntaxCompletion == 1.5)
  #expect(combined.trace.semanticSelection == 1.5)
}

@Test("S8.7-A: duration sense is not forbidden; only the incompatible reward is removed")
func s87NoHardBan() throws {
  let decoder = try s87Decoder(active:true)
  for (readings, entries, expected, bonus) in [
    (["ㄓㄨˋ","ㄌㄜ˙","ㄙㄢ","ㄨㄢˇ"],
      [(0,1,"住",0.0),(1,2,"了",0.0),(2,3,"三",0.0),(3,4,"晚",0.0),(3,4,"碗",-0.75)],"住了三晚",0.0),
    (["ㄐㄧㄣ","ㄊㄧㄢ","ㄨㄢˇ","ㄕㄤˋ"],
      [(0,2,"今天",0.0),(2,4,"晚上",0.0),(2,3,"碗",-0.75),(3,4,"上",0.0)],"今天晚上",0.0),
    (["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],
      [(0,1,"這",0.0),(1,2,"晚",0.0),(2,3,"湯",0.0)],"這晚湯",0.0),
    (["ㄓㄜˋ","ㄧ","ㄨㄢˇ","ㄊㄤ"],
      [(0,1,"這",0.0),(1,2,"一",0.0),(2,3,"碗",0.0),(3,4,"湯",0.0)],"這一碗湯",1.5),
    (["ㄋㄚˋ","ㄅㄟ","ㄕㄨㄟˇ"],
      [(0,1,"那",0.0),(1,2,"杯",0.0),(2,3,"水",0.0)],"那杯水",1.5),
    (["ㄓㄜˋ","ㄏㄜˊ","ㄕㄨ"],
      [(0,1,"這",0.0),(1,2,"盒",0.0),(2,3,"書",0.0)],"這盒書",1.5),
  ] {
    let graph = try s87Graph(readings,entries)
    let a = try #require(decoder.analyze(graph))
    #expect(a.path.text == expected)
    #expect(a.trace.syntaxCompletion == bonus)
  }
}

@Test("S8.7-A: explicit opt-in and zero syntax ablation preserve old exact results")
func s87Ablation() throws {
  let graph = try s87Graph(["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],
    [(0,1,"這",0),(1,2,"晚",0.75),(1,2,"碗",0),(2,3,"湯",0)])
  let a = try s87Decoder(active:true,syntax:0).analyze(graph)
  let b = try s87Decoder(active:false,syntax:0).analyze(graph)
  #expect(a == b)
  let d = try s87Decoder(active:true)
  let manual = try s87Graph(["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],
    [(0,1,"這",0),(1,2,"碗",0),(2,3,"湯",0)],manual:true)
  #expect(d.analyze(manual) == nil)
  #expect(try s87Decoder(active:true,transitions:1).analyze(graph) == nil)
}

@Test("S8.7-A: classifier family survives a shared boundary only until the head")
func s87StateAndReset() throws {
  let graph = try s87Graph(["ㄓㄜˋ","ㄧ","ㄨㄢˇ","ㄊㄤ"],
    [(0,1,"這",0),(1,2,"一",0),(2,3,"晚",1),(2,3,"碗",0),(3,4,"湯",0)])
  let d = try s87Decoder(active:true)
  let a = try #require(d.analyze(graph))
  #expect(a.path.text == "這一碗湯")
  #expect(a.trace.maximumBoundaryStates <= 64)
  #expect(a.trace.transitionsEvaluated <= 8192)
  #expect(a.syntaxStates.last == .neutral)
  for _ in 0..<20 { #expect(d.analyze(graph) == a) }
  let model = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5))
  let step = model.advance(from:.awaitingNominalHead,currentPOS:.determiner)
  let r = YukibaS87ClassifierCompatibility.refine(baseStep:step,
    previousState:.awaitingNominalHead,previousFamily:.duration,currentPOS:.determiner,surface:"那")
  #expect(r.pendingFamily == nil)
  #expect(r.step.next == .followingDeterminer)
}

@Test("S8.7-A: fixed-path replays agree with the actual classifier-aware decoder")
func s87FixedPathScores() throws {
  let g = try s87Graph(["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],
    [(0,1,"這",0),(1,2,"晚",0.75),(1,2,"碗",0),(2,3,"湯",0)])
  let d = try s87Decoder(active:true)
  let baseline = try #require(YukibaR2Decoder().decode(g))
  let corrected = try #require(d.analyze(g))
  let old = try #require(d.scoreExistingPath(baseline,on:g))
  let new = try #require(d.scoreExistingPath(corrected.path,on:g))
  #expect(old.path.text == "這晚湯")
  #expect(old.trace.syntaxCompletion == 0)
  #expect(new.trace.total == corrected.trace.total)
  #expect(new.trace.syntaxCompletion == 1.5)
}

@Test("T2-0: bare numerals share nominal completion across classifier families")
func t2StandaloneNumeralCompletion() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let legacy = try #require(YukibaS1Decoder(
    syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    classifierCompatibility:true,nativeUnified:true,weights:weights))
  let active = try #require(YukibaS1Decoder(
    syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5,standaloneNumeralEnabled:true),
    classifierCompatibility:true,nativeUnified:true,weights:weights))
  for (numeral,reading) in [("一","ㄧ"),("十","ㄕˊ"),("三","ㄙㄢ"),("兩","ㄌㄧㄤˇ")] {
    for (head,headReading) in [("湯","ㄊㄤ"),("粥","ㄓㄡ"),("飯","ㄈㄢˋ")] {
      let g=try s87Graph([reading,"ㄨㄢˇ",headReading],
        [(0,1,numeral,0),(1,2,"晚",0.75),(1,2,"碗",0),(2,3,head,0)])
      #expect(legacy.analyze(g)?.path.text == numeral+"晚"+head)
      let result=try #require(active.analyze(g))
      #expect(result.path.text == numeral+"碗"+head)
      #expect(result.trace.syntaxCompletion == 1.5)
    }
  }
  let ten=try s87Graph(["ㄕˊ","ㄨㄢˇ","ㄊㄤ"],
    [(0,1,"時",0.75),(0,1,"十",0),(1,2,"碗",0),(2,3,"湯",0)])
  #expect(active.analyze(ten)?.path.text == "十碗湯")
  let book=try s87Graph(["ㄙㄢ","ㄅㄣˇ","ㄕㄨ"],
    [(0,1,"三",0),(1,2,"本",0),(2,3,"書",0)])
  #expect(active.analyze(book)?.trace.syntaxCompletion == 1.5)
  let tea=try s87Graph(["ㄌㄧㄤˇ","ㄅㄟ","ㄔㄚˊ"],
    [(0,1,"兩",0),(1,2,"杯",0),(2,3,"茶",0)])
  #expect(active.analyze(tea)?.trace.syntaxCompletion == 1.5)
  let duration=try s87Graph(["ㄧ","ㄨㄢˇ"],
    [(0,1,"一",0),(1,2,"晚",0)])
  #expect(active.analyze(duration)?.path.text == "一晚")
  #expect(active.analyze(duration)?.trace.syntaxCompletion == 0)
  #expect(active.nativeRetentionEvidence(left:"十",word:"碗",right:"湯") == 1.5)
  #expect(active.nativeRetentionEvidence(left:"十",word:"晚",right:"湯") == 0)
  #expect(active.nativeRetentionEvidence(left:"十",word:"碗",right:"湯",leftIsExternal:true) == 0)
  #expect(legacy.nativeRetentionEvidence(left:"十",word:"碗",right:"湯") == 0)
}

@Test("T2: semantic selection is conditioned on actual lexical sense")
func t2B4SemanticRoles() {
  let c = YukibaT2Compatibility.self
  #expect(c.measureSurfaceCount == 81)
  #expect(c.measureAssignmentCount == 82)
  #expect(c.headSurfaceCount == 231)
  #expect(c.headAssignmentCount == 232)
  #expect(c.actionSurfaceCount == 52)
  #expect(c.actionAssignmentCount == 54)
  #expect(c.measureHypotheses("碗",pos:.classifier) == [.vessel])
  #expect(c.measureHypotheses("碗",pos:.noun).isEmpty)
  #expect(c.headHypotheses("魚",pos:.noun) == [.animal,.solidFood])
  #expect(c.actionHypotheses("讀",pos:.verb) == [.ongoing,.reading])
  #expect(c.actionHypotheses("讀",pos:.noun).isEmpty)
  #expect(c.nominalRelation(measure:.vessel,head:.liquidFood) == .compatible)
  #expect(c.nominalRelation(measure:.duration,head:.liquidFood) == .lowCompatibility)
  #expect(c.nominalRelation(measure:.package,head:.written) == .conditional)
  #expect(c.nominalRelation(measure:.animal,head:.animal) == .compatible)
  #expect(c.actionRelation(action:.resting,measure:.duration) == .compatible)
  #expect(c.actionRelation(action:.resting,measure:.vessel) == .lowCompatibility)
  #expect(c.actionRelation(action:.drinking,measure:.duration) == .conditional)
  #expect(c.actionRelation(action:nil,measure:.vessel) == .neutral)
  #expect(c.hasManner("迅速",pos:.adjective))
  #expect(!c.hasManner("迅速",pos:.noun))
  #expect(c.hasDegree("非常",pos:.adverb))
  #expect(!c.hasDegree("非常",pos:.verb))
}

@Test("T2: structural role preferences for 的地得 and 在再")
func t2B4MarkerRelations() {
  let c = YukibaT2Compatibility.self
  for (left,right,winner) in [
    (YukibaT2LocalRole.nominalModifier,.nominalHead,"的"),
    (.predicate,.nominalHead,"的"),
    (.mannerModifier,.predicate,"地"),
    (.predicate,.complement,"得")
  ] as [(YukibaT2LocalRole,YukibaT2LocalRole,String)] {
    for word in ["的","地","得"] {
      let relation = c.markerRelation(surface:word,pos:.particle,left:left,right:right)
      #expect((relation == .compatible) == (word == winner))
    }
  }
  #expect(c.markerRelation(surface:"的",pos:.particle,left:.mannerModifier,right:.predicate) == .conditional)
  #expect(c.markerRelation(surface:"得",pos:.auxiliary,left:nil,right:.predicate) == .neutral)
  #expect(c.markerRelation(surface:"地",pos:.noun,left:.predicate,right:.nominalHead) == .neutral)
  #expect(c.markerRelation(surface:"在",pos:.preposition,left:nil,right:.place) == .compatible)
  #expect(c.markerRelation(surface:"在",pos:.preposition,left:nil,right:.timePoint) == .compatible)
  for word in ["在","再"] {
    #expect(c.markerRelation(surface:word,pos:.adverb,left:nil,right:.predicate) == .conditional)
  }
  #expect(c.markerRelation(surface:"再",pos:.adverb,left:.sequenceLead,right:.predicate) == .compatible)
  #expect(c.markerRelation(surface:"再",pos:.adverb,left:nil,right:.countedAction) == .compatible)
  #expect(c.markerRelation(surface:"再",pos:.adverb,left:nil,right:.scalarDegree) == .compatible)
  #expect(c.markerRelation(surface:"在",pos:.adverb,left:nil,right:.scalarDegree) == .lowCompatibility)
  #expect(c.markerRelation(surface:"的",pos:.particle,left:.predicate,right:nil) == .conditional)
  #expect(c.markerRelation(surface:"未知",pos:.particle,left:.predicate,right:.complement) == .neutral)
}

@Test("T2 B.5: lexical root and inherited senses preserve source coverage")
func t2B5HierarchyAndSourceCoverage() throws {
  let k = YukibaT2LanguageKnowledge.self
  let source = Set(YukibaS0Lexicon.t2Surfaces).union(YukibaS3SemanticModel.pilot.t2KnownSurfaces)
  #expect(k.surfaceCount == source.count)
  #expect(k.surfaceCount == 9074)
  #expect(k.hypothesisCount == 9489)
  #expect(k.senseAssignmentCount == 3014)
  for word in source {
    let hs = k.hypotheses(for:word)
    let poses = Set(YukibaS0Lexicon.t2PartsOfSpeech(for:word)).union(YukibaS3SemanticModel.pilot.hypotheses(for:word).map(\.expectedPOS))
    #expect(Set(hs.map(\.pos)) == poses)
    #expect(Set(hs.flatMap(\.functions)) == Set(YukibaS0Lexicon.t2Functions(for:word)))
    #expect(hs.allSatisfy { $0.surface == word && $0.pos != .temporal && Set($0.senses).count == $0.senses.count })
  }
  let noun = try #require(k.hypotheses(for:"碗").first { $0.pos == .noun })
  let clf = try #require(k.hypotheses(for:"碗").first { $0.pos == .classifier })
  #expect(noun.hasCategory(.container) && noun.hasCategory(.object))
  #expect(!noun.hasCategory(.measure))
  #expect(clf.hasCategory(.vesselMeasure) && clf.hasCategory(.containmentMeasure))
  #expect(!clf.hasCategory(.object))
  #expect(Set(k.hypotheses(for:"魚").first { $0.pos == .noun }!.senses) == [.animal,.solidFood])
  #expect(k.hypotheses(for:"無").first { $0.pos == .verb }!.functions.contains(.negation))
  #expect(k.hypotheses(for:"得").first { $0.pos == .auxiliary }!.rootPOS == .verb)
  #expect(k.hypotheses(for:"地").first { $0.pos == .noun }!.functions.isEmpty)
  #expect(k.hypotheses(for:"𠀀未標註").isEmpty)
  #expect(YukibaS0Lexicon.wordCount == 646)
  for node in YukibaT2Category.allCases {
    #expect(node.isA(node))
    for parent in YukibaT2Category.allCases where node.isA(parent) {
      #expect(parent.rawValue <= node.rawValue)
      for ancestor in YukibaT2Category.allCases where parent.isA(ancestor) {
        #expect(node.isA(ancestor))
      }
    }
  }
  #expect(YukibaT2Category.liquidFood.isA(.food))
  #expect(YukibaT2Category.liquidFood.isA(.liquid))
  #expect(YukibaT2Category.liquidFood.isA(.substance))
  #expect(!YukibaT2Category.liquidFood.isA(.animal))
}

@Test("T2 B.5: specificity replaces parent evidence and legacy roles remain distinct")
func t2B5HierarchicalRelations() {
  let k = YukibaT2LanguageKnowledge.self
  #expect(k.relationCount == 133)
  #expect(k.relation(.nominalQuantity,left:.containmentMeasure,right:.food) == .conditional)
  #expect(k.relation(.nominalQuantity,left:.vesselMeasure,right:.liquidFood) == .compatible)
  #expect(k.relation(.nominalQuantity,left:.durationMeasure,right:.liquidFood) == .lowCompatibility)
  #expect(k.relation(.nominalQuantity,left:.packageMeasure,right:.liquidFood) == .conditional)
  #expect(k.relation(.predicateQuantity,left:.durativeAction,right:.durationMeasure) == .conditional)
  #expect(k.relation(.predicateQuantity,left:.resting,right:.durationMeasure) == .compatible)
  #expect(k.relation(.predicateQuantity,left:.reading,right:.durationMeasure) == .conditional)
  #expect(k.relation(.predicateQuantity,left:.vehicleMotion,right:.lengthMeasure) == .compatible)
  #expect(k.relation(.predicateObject,left:.authorityAction,right:.authorityObject) == .compatible)
  #expect(k.relation(.predicateObject,left:.authorityAction,right:.roadway) == .lowCompatibility)
  #expect(k.relation(.predicateObject,left:.ingestion,right:.food) == .conditional)
  #expect(k.relation(.predicateObject,left:.drinking,right:.liquidFood) == .compatible)
  for kind in YukibaT2RelationKind.allCases {
    for node in YukibaT2Category.allCases {
      #expect(k.relation(kind,left:node,right:nil) == .neutral)
      #expect(k.relation(kind,left:nil,right:node) == .neutral)
    }
  }
}

@Test("T2 B.5: actual units support bidirectional composition and marker evidence")
func t2B5BoundedComposition() throws {
  typealias U = YukibaT2Unit
  func atom(_ word:String, _ pos:YukibaS0POS, _ kind:U.Kind, _ sense:YukibaT2Category? = nil, _ width:Int = 1) throws -> U {
    let h = try #require(YukibaT2LanguageKnowledge.hypotheses(for:word).first { $0.pos == pos })
    return try #require(U.atom(h,sense:sense,kind:kind,syllables:width))
  }
  let one = try atom("一",.numeral,.numeral)
  let bowl = try atom("碗",.classifier,.classifier,.vesselMeasure)
  let night = try atom("晚",.classifier,.classifier,.durationMeasure)
  let soup = try atom("湯",.noun,.nominal,.liquidFood)
  let drink = try atom("喝",.verb,.predicate,.drinking)
  let sleep = try atom("睡",.verb,.predicate,.resting)
  let qp = try #require(U.compose(one,bowl)).unit
  let tp = try #require(U.compose(one,night)).unit
  #expect(qp.kind == .quantity && qp.syllables == 2)
  #expect(U.compose(qp,soup)?.relation == .compatible)
  #expect(U.compose(tp,soup)?.relation == .lowCompatibility)
  #expect(U.compose(drink,qp)?.relation == .compatible)
  #expect(U.compose(drink,tp)?.relation == .conditional)
  #expect(U.compose(sleep,tp)?.relation == .compatible)
  #expect(U.compose(sleep,qp)?.relation == .lowCompatibility)
  let det = try atom("這",.determiner,.determiner)
  let dn = try #require(U.compose(det,one)).unit
  #expect(U.compose(det,qp)?.unit == U.compose(dn,bowl)?.unit)
  let aspect = try atom("了",.particle,.aspect)
  let vp = try #require(U.compose(drink,aspect)).unit
  #expect(U.compose(vp,qp)?.relation == .compatible)
  let manner = try atom("迅速",.adjective,.manner,.manner,2)
  let eat = try atom("吃",.verb,.predicate,.eating)
  let di = try atom("地",.particle,.marker)
  let de = try atom("的",.particle,.marker)
  let dei = try atom("得",.particle,.marker)
  #expect(U.markerRelation(left:manner,marker:di,right:eat) == .compatible)
  #expect(U.markerRelation(left:manner,marker:de,right:eat) == .conditional)
  #expect(U.markerRelation(left:manner,marker:dei,right:eat) == .lowCompatibility)
  let city = try atom("城市",.noun,.nominal,.place,2)
  let pretty = try atom("漂亮",.adjective,.modifier,nil,2)
  #expect(U.markerRelation(left:pretty,marker:de,right:city) == .compatible)
  let zai = try atom("在",.preposition,.marker)
  let zaiAdv = try atom("在",.adverb,.marker)
  let again = try atom("再",.adverb,.marker)
  #expect(U.markerRelation(left:nil,marker:zai,right:city) == .compatible)
  #expect(U.markerRelation(left:nil,marker:zaiAdv,right:drink) == .conditional)
  #expect(U.markerRelation(left:nil,marker:again,right:drink) == .conditional)
  let lead = try atom("先",.adverb,.sequencePrefix)
  let sequence = try #require(U.compose(lead,drink)).unit
  #expect(U.markerRelation(left:sequence,marker:again,right:eat) == .compatible)
  #expect(U.markerRelation(left:lead,marker:again,right:eat) == .conditional)
  let high = try atom("高",.adjective,.predicate)
  let very = try atom("很",.adverb,.degree,.degree)
  let scalar = try #require(U.compose(very,high)).unit
  #expect(U.markerRelation(left:drink,marker:dei,right:scalar,rightIsComplement:true) == .compatible)
  let long = try atom("一",.numeral,.numeral,nil,32)
  #expect(U.compose(long,bowl) == nil)
  #expect(U.compose(one,drink) == nil)
}

@Test("T2 C: HSCM explicit trial changes the winning path on the same supplied lattice")
func t2HSCMFirstPathTrial() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let baseline = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let trial = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let replacement = try #require(YukibaS1Decoder(
    syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5,standaloneNumeralEnabled:true),
    semanticModel:.pilot,classifierCompatibility:true,nativeUnified:true,weights:weights,hscmWeight:1))
  let cases:[([String],String,String)] = [
    (["ㄧ","ㄨㄢˇ","ㄊㄤ"],"一碗湯","一晚湯"),
    (["ㄕㄨㄟˋ","ㄌㄜ˙","ㄧ","ㄨㄢˇ"],"睡了一晚","睡了一碗"),
    (["ㄏㄜ","ㄌㄜ˙","ㄧ","ㄨㄢˇ"],"喝了一碗","喝了一晚"),
    (["ㄕˊ","ㄨㄢˇ","ㄊㄤ"],"十碗湯","時碗湯"),
    (["ㄒㄩㄣˋ","ㄙㄨˋ","ㄉㄜ˙","ㄔ"],"迅速地吃","迅速的吃"),
    (["ㄗˇ","ㄒㄧˋ","ㄉㄜ˙","ㄎㄢˋ"],"仔細地看","仔細得看"),
    (["ㄔ","ㄉㄜ˙","ㄏㄣˇ","ㄎㄨㄞˋ"],"吃得很快","吃的很快"),
    (["ㄇㄞˇ","ㄉㄜ˙","ㄕㄨ"],"買的書","買得書"),
    (["ㄗㄞˋ","ㄈㄤˊ","ㄐㄧㄢ"],"在房間","再房間"),
    (["ㄒㄧㄢ","ㄏㄜ","ㄗㄞˋ","ㄔ"],"先喝再吃","先喝在吃")
  ]
  for (readings,preferred,other) in cases {
    let graph = try s87Graph(readings,[(0,readings.count,preferred,0),(0,readings.count,other,0.25)])
    #expect(baseline.analyze(graph)?.path.text == other)
    let result = try #require(trial.analyze(graph))
    #expect(result.path.text == preferred)
    #expect(result.path.isComplete(on:graph))
    #expect(result.trace.posTransition == 0 && result.trace.semanticSelection == 0)
    #expect(replacement.analyze(graph) == result)
    let onlyOther = try s87Graph(readings,[(0,readings.count,other,0.25)])
    #expect(trial.analyze(onlyOther)?.path.text == other)
    let manual = try s87Graph(readings,[(0,readings.count,preferred,0)],manual:true)
    #expect(trial.analyze(manual) == nil)
    let limited = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,
      maximumEvaluatedTransitions:1,hscmWeight:1))
    #expect(limited.analyze(graph) == nil)
  }
  #expect(YukibaS1Decoder(weights:weights,hscmWeight:-1) == nil)
  #expect(YukibaS1Decoder(weights:weights,hscmWeight:1.01) == nil)
  #expect(YukibaS1Decoder(weights:weights,hscmWeight:.nan) == nil)
}

@Test("T2 C: selected split/merged structures share evidence, unresolved choices stay neutral")
func t2HSCMSplitMergeAndNeutral() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let trial = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let baseline = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let samples:[([String],[String])] = [
    (["ㄧ","ㄨㄢˇ","ㄊㄤ"],["一","碗","湯"]),
    (["ㄙㄢ","ㄅㄣˇ","ㄕㄨ"],["三","本","書"]),
    (["ㄕㄨㄟˋ","ㄌㄜ˙","ㄧ","ㄨㄢˇ"],["睡","了","一","晚"]),
    (["ㄒㄩㄣˋ","ㄙㄨˋ","ㄉㄜ˙","ㄔ"],["迅速","地","吃"]),
    (["ㄔ","ㄉㄜ˙","ㄏㄣˇ","ㄎㄨㄞˋ"],["吃","得","很","快"]),
    (["ㄗㄞˋ","ㄈㄤˊ","ㄐㄧㄢ"],["在","房間"]),
    (["ㄒㄧㄢ","ㄏㄜ","ㄗㄞˋ","ㄔ"],["先","喝","再","吃"])
  ]
  for (readings,words) in samples {
    var start=0
    let entries:[(Int,Int,String,Double)] = words.map { word in
      defer { start += word.count }
      return (start,start+word.count,word,0)
    }
    let split=try s87Graph(readings,entries)
    let merged=try s87Graph(readings,[(0,readings.count,words.joined(),0)])
    let a=try #require(trial.analyze(split)), b=try #require(trial.analyze(merged))
    #expect(a.path.text == b.path.text)
    #expect(a.trace.syntaxCompletion == b.trace.syntaxCompletion)
    #expect(a.trace.syntaxCompletion > 0)
  }
  for (readings,a,b) in [
    (["ㄗㄞˋ","ㄔ"],"在吃","再吃"),
    (["ㄧ","ㄨㄢˇ"],"一碗","一晚"),
    (["ㄨㄛˇ","ㄉㄟˇ","ㄑㄩˋ"],"我得去","我得去")
  ] {
    let graph=try s87Graph(readings,[(0,readings.count,a,0),(0,readings.count,b,0.25)])
    #expect(trial.analyze(graph)?.path.text == baseline.analyze(graph)?.path.text)
  }
}

@Test("T2 C: generic adjective manner and deferred event-count evidence")
func t2HSCMGeneralizedRoles() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let trial = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let off = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let cases: [([String],[String],[String])] = [
    (["ㄎㄞ","ㄒㄧㄣ","ㄉㄜ˙","ㄔㄤˋ"],["開心","地","唱"],["開心","的","唱"]),
    (["ㄗˋ","ㄖㄢˊ","ㄉㄜ˙","ㄏㄨㄟˊ","ㄉㄚˊ"],["自然","地","回答"],["自然","的","回答"]),
    (["ㄒㄧㄢ","ㄒㄧㄡ","ㄒㄧˊ","ㄗㄞˋ","ㄍㄨㄥ","ㄗㄨㄛˋ"],["先","休息","再","工作"],["先","休息","在","工作"]),
    (["ㄗㄞˋ","ㄉㄨˊ","ㄙㄢ","ㄅㄧㄢˋ"],["再","讀","三","遍"],["在","讀","三","遍"]),
    (["ㄗㄞˋ","ㄎㄢˋ","ㄌㄧㄤˇ","ㄅㄧㄢˋ"],["再","看","兩","遍"],["在","看","兩","遍"]),
    (["ㄗㄞˋ","ㄐㄧㄢˇ","ㄔㄚˊ","ㄌㄧㄤˇ","ㄘˋ"],["再","檢查","兩","次"],["在","檢查","兩","次"]),
    // Former unknown-POS control, now explicitly annotated in AI batch 1.
    (["ㄗㄞˋ","ㄕˋ","ㄌㄧㄤˇ","ㄘˋ"],["再","試","兩","次"],["在","試","兩","次"])
  ]
  for (reading,preferred,alternative) in cases {
    let gold = preferred.joined(), other = alternative.joined()
    let merged = try s87Graph(reading,[(0,reading.count,gold,0),(0,reading.count,other,0.25)])
    #expect(off.analyze(merged)?.path.text == other)
    let answer = try #require(trial.analyze(merged))
    #expect(answer.path.text == gold && answer.path.isComplete(on:merged))
    var edges: [(Int,Int,String,Double)] = []
    var offset = 0
    for (a,b) in zip(preferred,alternative) {
      let end = offset+a.count
      #expect(a.count == b.count)
      edges.append((offset,end,a,0))
      if a != b { edges.append((offset,end,b,0.25)) }
      offset = end
    }
    let split = try s87Graph(reading,edges)
    let separated = try #require(trial.analyze(split))
    #expect(separated.path.text == gold)
    #expect(separated.trace.syntaxCompletion == answer.trace.syntaxCompletion)
    let onlyOther = try s87Graph(reading,[(0,reading.count,other,0)])
    #expect(trial.analyze(onlyOther)?.path.text == other)
  }
}

@Test("T2 C: alternate result complement, unknown and incomplete repeat remain eligible")
func t2HSCMGeneralizationControls() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let trial = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let off = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let cases:[([String],String,String)] = [
    (["ㄍㄠ","ㄒㄧㄥˋ","ㄉㄜ˙","ㄒㄧㄠˋ"],"高興地笑","高興得笑"),
    (["ㄨㄛˇ","ㄗㄞˋ","ㄉㄨˊ"],"我在讀","我再讀"),
    // A genuinely unannotated low-frequency manner word remains neutral.
    (["ㄓˊ","ㄓㄨˊ","ㄉㄜ˙","ㄗㄡˇ"],"躑躅地走","躑躅的走")
  ]
  for (r,a,b) in cases {
    let graph = try s87Graph(r,[(0,r.count,a,0),(0,r.count,b,0.25)])
    #expect(trial.analyze(graph)?.path.text == off.analyze(graph)?.path.text)
  }
  let count = ["ㄗㄞˋ","ㄊㄧㄥ","ㄧ","ㄘˋ","ㄧㄡˋ","ㄧ","ㄘˋ"]
  let only = try s87Graph(count,[(0,count.count,"在聽一次又一次",0)])
  #expect(trial.analyze(only)?.path.text == "在聽一次又一次")
  let manual = try s87Graph(count,[(0,count.count,"在聽一次又一次",0)],manual:true)
  #expect(trial.analyze(manual) == nil)
}

@Test("T2 D: native HSCM retention recovers only actually supplied candidates within the old cap")
func t2HSCMNativeRetention() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let off = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let on = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let readings = ["ㄧ","ㄨㄢˇ","ㄊㄤ"]
  let input = try #require(YukibaReadingInput(generation:13,syllables:readings))
  let target = try #require(YukibaS1Target(start:1,end:2,text:"碗"))
  // Explicit artificial supplier scores, not a claim about dictionary frequency.
  let rivals = ["晚","婉","挽","宛","惋","皖","綰","琬","菀","脘","畹","椀"]
  for gap in [0.25,0.75,1.25,1.75,2.25] {
    let supplied = try rivals.enumerated().map { i,word in
      try #require(YukibaLexicalHit(text:word,syllables:["ㄨㄢˇ"],score:gap+Double(11-i)*0.001,origin:.factory))
    }
    let gold = try #require(YukibaLexicalHit(text:"碗",syllables:["ㄨㄢˇ"],score:0,origin:.factory))
    let lookup: (Int,Int,[String]) -> [YukibaLexicalHit] = { start,end,rd in
      if start == 0 && end == 1 { return [YukibaLexicalHit(text:"一",syllables:rd,score:0,origin:.factory)!] }
      if start == 1 && end == 2 { return supplied+[gold] }
      if start == 2 && end == 3 { return [YukibaLexicalHit(text:"湯",syllables:rd,score:0,origin:.factory)!] }
      return []
    }
    let before = YukibaS1LatticeBuilder.prepare(input:input,decoder:off,targets:[target],lookupSpan:lookup)
    let after = YukibaS1LatticeBuilder.prepare(input:input,decoder:on,targets:[target],lookupSpan:lookup)
    #expect(before.failure == .none && after.failure == .none)
    #expect(before.targetStatuses == [.prunedAfterSupply])
    #expect(after.targetStatuses == [gap < 2 ? .retained : .prunedAfterSupply])
    let lattice = try #require(after.lattice)
    #expect(lattice.edges.filter { $0.start == 1 && $0.end == 2 }.count == 12)
    #expect(lattice.edges.contains { $0.text == "晚" })
    #expect(lattice.edges.contains { $0.text == "婉" })
    #expect(after.metrics.scoreEvidencePromotions <= 2)
    let path = try #require(on.analyze(lattice))
    #expect(path.path.isComplete(on:lattice))
    if gap < 2 { #expect(path.path.text == "一碗湯") }
  }
  let missing = YukibaS1LatticeBuilder.prepare(input:input,decoder:on,targets:[target]) { start,end,rd in
    guard end == start+1 else { return [] }
    return [YukibaLexicalHit(text:["一","晚","湯"][start],syllables:rd,score:0,origin:.factory)!]
  }
  #expect(missing.targetStatuses == [.notSupplied])
  let manual = try #require(YukibaReadingInput(generation:13,syllables:readings,containsManualSelection:true))
  #expect(YukibaS1LatticeBuilder.prepare(input:manual,decoder:on,lookupSpan:{_,_,_ in []}).failure == .manualSelection)
}

@Test("T2 D: local retention uses real widths and excludes external prefix and unrelated rewards")
func t2HSCMRetentionLocalEvidence() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let left = YukibaT2PathState.atoms("一",width:1)
  let bowl = YukibaT2PathState.atoms("碗",width:1)
  let right = YukibaT2PathState.atoms("湯",width:1)
  #expect(decoder.nativeRetentionEvidence(left:"一",word:"碗",right:"湯",hscmAtoms:(left,bowl,right)) == 2)
  #expect(decoder.nativeRetentionEvidence(left:"一",word:"碗",right:"湯",leftIsExternal:true,hscmAtoms:(left,bowl,right)) == 0)
  #expect(YukibaT2PathState.retentionEvidence(left:left,candidate:YukibaT2PathState.atoms("碗",width:2),right:right) == 0)
  #expect(YukibaT2PathState.retentionEvidence(left:[],candidate:YukibaT2PathState.atoms("𠀀",width:1),right:YukibaT2PathState.atoms("一碗湯",width:3)) == 0)
}

@Test("T2 C: expanded semantics and noun/verb alternatives enter actual role competition")
func t2AIBatch2PathEvidence() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let trial = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let cases: [([String],[String],[String])] = [
    (["ㄒㄩˊ","ㄒㄩˊ","ㄉㄜ˙","ㄗㄡˇ"],["徐徐","地","走"],["徐徐","的","走"]),
    (["ㄗㄞˋ","ㄧㄡˊ","ㄐㄩˊ"],["在","郵局"],["再","郵局"]),
    (["ㄧ","ㄨㄢˇ","ㄉㄡˋ","ㄏㄨㄚ"],["一","碗","豆花"],["一","晚","豆花"])
  ]
  let ambiguous: [([String],[String],[String])] = [
    (["ㄖㄣˋ","ㄓㄣ","ㄉㄜ˙","ㄐㄧㄢˇ","ㄔㄚˊ"],["認真","地","檢查"],["認真","的","檢查"]),
    (["ㄐㄧˋ","ㄙㄨㄥˋ","ㄉㄜ˙","ㄅㄠ","ㄍㄨㄛˇ"],["寄送","的","包裹"],["寄送","得","包裹"]),
    (["ㄗㄞˋ","ㄕㄣˇ","ㄔㄚˊ","ㄙㄢ","ㄘˋ"],["再","審查","三","次"],["在","審查","三","次"]),
    (["ㄒㄧㄢ","ㄆㄧㄥˊ","ㄍㄨ","ㄗㄞˋ","ㄕㄜˋ","ㄐㄧˋ"],["先","評估","再","設計"],["先","評估","在","設計"])
  ]
  for (readings,a,b) in cases + ambiguous {
    let gold = a.joined(), other = b.joined()
    let merged = try s87Graph(readings,[(0,readings.count,gold,0),(0,readings.count,other,0.25)])
    let result = try #require(trial.analyze(merged))
    #expect(result.path.text == gold)
    var edges: [(Int,Int,String,Double)] = []
    var offset = 0
    for (x,y) in zip(a,b) {
      let end = offset+x.count
      edges.append((offset,end,x,0))
      if x != y { edges.append((offset,end,y,0.25)) }
      offset = end
    }
    let split = try s87Graph(readings,edges)
    let separated = try #require(trial.analyze(split))
    #expect(separated.path.text == gold)
    #expect(separated.trace.syntaxCompletion == result.trace.syntaxCompletion)
    let legal = try s87Graph(readings,[(0,readings.count,other,0)])
    #expect(trial.analyze(legal)?.path.text == other)
  }
}

@Test("T2 C: later repeated event count retracts only the earlier repeat preference")
func t2HSCMRepeatedEventTail() throws {
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let trial = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let off = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  for (readings, gold, other) in [
    (["ㄗㄞˋ","ㄊㄧㄥ","ㄧ","ㄘˋ","ㄧㄡˋ","ㄧ","ㄘˋ"],"在聽一次又一次","再聽一次又一次"),
    (["ㄗㄞˋ","ㄔㄤˋ","ㄧ","ㄘˋ","ㄧㄡˋ","ㄧ","ㄘˋ"],"在唱一次又一次","再唱一次又一次")
  ] {
    let graph = try s87Graph(readings,[(0,readings.count,gold,0.25),(0,readings.count,other,0)])
    #expect(trial.analyze(graph)?.path.text == gold)
    let reverse = try s87Graph(readings,[(0,readings.count,gold,0),(0,readings.count,other,0.25)])
    #expect(trial.analyze(reverse)?.path.text == other)
    #expect(trial.analyze(reverse)?.path.text == off.analyze(reverse)?.path.text)
  }
  let r = ["ㄗㄞˋ","ㄉㄨˊ","ㄌㄧㄤˇ","ㄅㄧㄢˋ"]
  let normal = try s87Graph(r,[(0,r.count,"再讀兩遍",0),(0,r.count,"在讀兩遍",0.25)])
  #expect(trial.analyze(normal)?.path.text == "再讀兩遍")
  #expect(trial.analyze(normal)?.path.isComplete(on:normal) == true)
}


@Test("T2 C: partial whole-edge analysis preserves known runs but never bridges unknowns")
func t2HSCMPartialKnownRuns() {
  typealias P = YukibaT2PathState
  let unknown = "𠀀"
  #expect(YukibaT2LanguageKnowledge.hypotheses(for:unknown).isEmpty)
  for words in [[unknown,"迅速","地","吃"],["迅速","地","吃",unknown],["迅速",unknown,"地","吃"]] {
    let joined = words.joined()
    let split = P().advancing(words.flatMap { P.atoms($0,width:$0.count) })
    let merged = P().advancing(surface:joined,width:joined.count)
    #expect(split.score == merged.score)
    #expect(merged.score == (words[1] == unknown ? 0 : 1))
    #expect(P().advancing(surface:joined,width:joined.count+1).score == 0)
  }
}

@Test("T2 C: bounded nominal prefixes and actual localizers support locative choice")
func t2HSCMNominalLocalizer() throws {
  typealias P = YukibaT2PathState
  for parts in [["這","間","房間"],["桌子","上"],["床","下"],["他","旁"]] {
    let a = ["在"]+parts, b = ["再"]+parts
    let left = P().advancing(a.flatMap { P.atoms($0,width:$0.count) })
    let right = P().advancing(b.flatMap { P.atoms($0,width:$0.count) })
    #expect(left.score > right.score)
    #expect(P().advancing(surface:a.joined(),width:a.joined().count).score == left.score)
  }
  let blocked = ["在","桌子","𠀀","上"]
  #expect(P().advancing(blocked.flatMap { P.atoms($0,width:$0.count) }).score == 0)
  let r = ["ㄗㄞˋ","ㄓㄜˋ","ㄐㄧㄢ","ㄈㄤˊ","ㄐㄧㄢ"]
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let trial = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights,hscmWeight:1))
  let g = try s87Graph(r,[(0,r.count,"在這間房間",0),(0,r.count,"再這間房間",0.25)])
  #expect(trial.analyze(g)?.path.text == "在這間房間")
  let onlyOther = try s87Graph(r,[(0,r.count,"再這間房間",0)])
  #expect(trial.analyze(onlyOther)?.path.text == "再這間房間")
}

@Test("T2 HSCM: optional legacy aspect evidence without duplicated nominal or semantic score")
func t2HSCMLegacyAspectCoexistence() throws {
  let syntax = try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5,
    aspectVerbBonus:2,standaloneNumeralEnabled:true))
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let base = try #require(YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
    classifierCompatibility:true,nativeUnified:true,weights:weights))
  let replace = try #require(YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
    classifierCompatibility:true,nativeUnified:true,weights:weights,hscmWeight:1))
  let coexist = try #require(YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
    classifierCompatibility:true,nativeUnified:true,weights:weights,hscmWeight:1,preserveLegacyAspect:true))
  let g = try s87Graph(["ㄧˇ","ㄌㄞˊ"],[(0,1,"已",0),(0,1,"以",0.25),(1,2,"來",0)])
  #expect(base.analyze(g)?.path.text == "已來")
  #expect(replace.analyze(g)?.path.text == "以來")
  let result = try #require(coexist.analyze(g))
  #expect(result.path.text == "已來" && result.path.isComplete(on:g))
  #expect(result.trace.syntaxCompletion == 2)
  #expect(result.syntaxStates.allSatisfy { $0 == .neutral || $0 == .awaitingAspectVerb })
  let q = try s87Graph(["ㄧ","ㄨㄢˇ","ㄊㄤ"],[(0,1,"一",0),(1,2,"碗",0),(2,3,"湯",0)])
  #expect(coexist.analyze(q)?.trace.syntaxCompletion == replace.analyze(q)?.trace.syntaxCompletion)
  #expect(coexist.analyze(q)?.trace.semanticSelection == 0)
  let atoms = (left:[YukibaT2PathState.Atom](),candidate:YukibaT2PathState.atoms("已",width:1),
    right:YukibaT2PathState.atoms("來",width:1))
  let r = try #require(replace.nativeRetentionEvidence(left:"",word:"已",right:"來",hscmAtoms:atoms))
  let c = try #require(coexist.nativeRetentionEvidence(left:"",word:"已",right:"來",hscmAtoms:atoms))
  #expect(c-r == 2)
  let unknown = try s87Graph(["ㄧˇ","ㄏㄜ","ㄌㄞˊ"],[(0,1,"已",0),(1,2,"𠀀",0),(2,3,"來",0)])
  #expect(coexist.analyze(unknown)?.trace.syntaxCompletion == replace.analyze(unknown)?.trace.syntaxCompletion)
}
