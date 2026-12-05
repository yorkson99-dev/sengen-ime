// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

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
