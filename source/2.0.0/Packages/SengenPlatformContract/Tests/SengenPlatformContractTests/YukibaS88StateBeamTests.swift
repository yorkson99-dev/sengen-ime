// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

struct YukibaS88StateBeamTests {
  private func grid(manual: Bool = false, personal: Bool = false) throws -> YukibaCandidateLattice {
    let keys = ["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
    let input = try #require(YukibaReadingInput(generation: 88, syllables: keys,
      containsManualSelection: manual))
    let specs: [(Int,Int,String,Double)] = [
      (0,1,"這",0),(1,2,"晚",0.75),(1,2,"碗",0),(2,3,"湯",0),(1,3,"碗湯",-2)
    ]
    let edges = try specs.enumerated().map { i,s in
      try #require(YukibaCandidateEdge(id:"e\(i)",start:s.0,end:s.1,
        syllables:Array(keys[s.0..<s.1]),text:s.2,lexicalScore:s.3,
        origin:personal && i == 2 ? .userDictionary : .factory))
    }
    return try #require(YukibaCandidateLattice(input:input,edges:edges))
  }

  private func decoder() throws -> YukibaS1Decoder {
    let fiction = try #require(YukibaS7FictionModel(
      unigrams:["這":60,"碗":60,"晚":60,"湯":60],
      bigrams:["這碗":20,"碗湯":20,"這晚":10],trigrams:["這碗湯":15]))
    let glyph = try #require(YukibaS7DualDecoder(fiction:fiction,fictionWeight:0.25))
    return try #require(YukibaS1Decoder(
      syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
      semanticModel:.pilot,classifierCompatibility:true,nativeUnified:true,
      glyphDecoder:glyph,weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!))
  }

  @Test func exactDPAndStateBeamParityWithoutPruning() throws {
    let lattice = try grid(), model = try decoder()
    let dp = try #require(model.analyze(lattice))
    let beam = try #require(model.researchStateBeam(lattice,width:64))
    #expect(!beam.budgetExhausted)
    #expect(beam.pruned == 0)
    #expect(beam.paths.first == dp.path)
    #expect(beam.transitions == dp.trace.transitionsEvaluated)
    #expect(beam.paths.allSatisfy { $0.isComplete(on:lattice) })
    let oracle = try #require(YukibaS88PathResearch.exhaustiveSmall(lattice) { edges in
      guard let fixed = YukibaCandidateLattice(input:lattice.input,edges:edges) else { return nil }
      return model.analyze(fixed)?.trace.total
    })
    #expect(!oracle.budgetExhausted)
    #expect(oracle.paths.first?.score == beam.paths.first?.score)
    for _ in 0..<20 { #expect(model.researchStateBeam(lattice,width:64) == beam) }
  }

  @Test func precedingContextAndAppendStability() throws {
    let base = try grid(), model = try decoder()
    let input = try #require(YukibaReadingInput(generation:88,syllables:base.input.syllables+["ㄅㄚ˙"]))
    let tail = try #require(YukibaCandidateEdge(id:"tail",start:3,end:4,syllables:["ㄅㄚ˙"],
      text:"吧",lexicalScore:0,origin:.factory))
    let lattice = try #require(YukibaCandidateLattice(input:input,edges:base.edges+[tail]))
    let dp = try #require(model.analyze(lattice,allowVerifiedPersonalMemory:false,
      precedingContext:"今天",appendPrefix:"那碗湯"))
    let beam = try #require(model.researchStateBeam(lattice,width:64,
      precedingContext:"今天",appendPrefix:"那碗湯"))
    #expect(dp.trace.stabilityAdjustment == -0.08)
    #expect(beam.pruned == 0)
    #expect(beam.paths.first == dp.path)
  }

  @Test func budgetAndProtection() throws {
    let model = try decoder(), lattice = try grid()
    let limited = try #require(model.researchStateBeam(lattice,transitionLimit:1))
    #expect(limited.budgetExhausted)
    #expect(limited.paths.isEmpty)
    #expect(limited.transitions == 1)
    #expect(model.researchStateBeam(try grid(manual:true)) == nil)
    #expect(model.researchStateBeam(try grid(personal:true)) == nil)
    #expect(model.researchStateBeam(lattice,width:0) == nil)
  }

  @Test func diverseBeamUsesSameScorerAndPreservesProtection() throws {
    let lattice = try grid(), model = try decoder()
    let dp = try #require(model.analyze(lattice))
    let result = try #require(model.researchStateBeam(lattice,width:64,diversity:true))
    #expect(!result.budgetExhausted)
    #expect(result.paths.first == dp.path)
    #expect(result.paths.allSatisfy { $0.isComplete(on:lattice) })
    #expect(result.peakStates <= 64)
    let limited = try #require(model.researchStateBeam(lattice,transitionLimit:1,diversity:true))
    #expect(limited.budgetExhausted && limited.paths.isEmpty)
    #expect(model.researchStateBeam(try grid(manual:true),diversity:true) == nil)
    #expect(model.researchStateBeam(try grid(personal:true),diversity:true) == nil)
  }
}
