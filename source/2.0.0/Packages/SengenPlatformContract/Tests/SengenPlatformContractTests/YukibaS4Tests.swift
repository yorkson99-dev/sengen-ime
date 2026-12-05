// 雪牙 S4：可獨立校準的分數尺度與 S1～S3 回歸契約。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s4Graph(
  _ syllables: [String], _ items: [(Int, Int, String, Double)]
) -> YukibaCandidateLattice {
  let input = YukibaReadingInput(generation: 404, syllables: syllables)!
  let edges = items.enumerated().map { i, item in
    YukibaCandidateEdge(
      id: "s4:\(i)", start: item.0, end: item.1,
      syllables: Array(syllables[item.0..<item.1]),
      text: item.2, lexicalScore: item.3, origin: .factory
    )!
  }
  return YukibaCandidateLattice(input: input, edges: edges)!
}

private func s4Decoder(
  lexical: Double = 1, ngram: Double = 0, pos: Double = 0,
  syntax: Double = 1, semantic: Double = 1,
  syntaxModel: YukibaS2FiniteSyntaxModel? = nil,
  semanticModel: YukibaS3SemanticModel? = nil,
  lm: YukibaS1CountModel? = nil,
  posModel: YukibaS1POSModel? = nil,
  maxStates: Int = 64
) -> YukibaS1Decoder {
  YukibaS1Decoder(
    languageModel: lm, posModel: posModel, syntaxModel: syntaxModel,
    semanticModel: semanticModel,
    weights: YukibaS1Weights(
      lexical: lexical, ngram: ngram, pos: pos,
      syntax: syntax, semantic: semantic
    )!,
    maximumStatesPerBoundary: maxStates
  )!
}

@Test("S4: no explicit calibration preserves old S1/S2/S3 weight defaults")
func s4BackwardsCompatibleScales() {
  let weights = YukibaS1Weights()!
  #expect(weights.lexical == 1)
  #expect(weights.ngram == 1)
  #expect(weights.pos == 0)
  #expect(weights.syntax == 1)
  #expect(weights.semantic == 1)
  #expect(YukibaS1Weights(syntax: .nan) == nil)
  #expect(YukibaS1Weights(semantic: -.infinity) == nil)
  #expect(YukibaS1Weights(syntax: 5) == nil)
  #expect(YukibaS1Weights(semantic: -0.5) == nil)
}

@Test("S4: disabling semantic weight is exactly equivalent to absent model")
func s4SemanticOffNoExtraStates() {
  let lattice = s4Graph(["ㄎㄞ", "ㄇㄣˊ"], [
    (0, 1, "開", 0), (1, 2, "門", 0),
  ])
  let baseline = s4Decoder(semanticModel: nil, maxStates: 1).analyze(lattice)
  let zero = s4Decoder(semantic: 0, semanticModel: .pilot,
                       maxStates: 1).analyze(lattice)
  #expect(baseline?.path == zero?.path)
  #expect(baseline?.trace.total == zero?.trace.total)
  #expect(zero?.chosenSemantic.isEmpty == true)
  #expect(zero?.trace.semanticSelection == 0)
  #expect(s4Decoder(semanticModel: .pilot, maxStates: 1).analyze(lattice) == nil)
}

@Test("S4: changing semantic scale truly changes the winning path")
func s4SemanticsScaleChangesDecision() {
  let lattice = s4Graph(["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"], [
    (0, 2, "行駛", 2.0),
    (0, 2, "行使", 0),
    (2, 4, "權力", 0),
  ])
  let low = s4Decoder(semantic: 0.5, semanticModel: .pilot).analyze(lattice)
  let high = s4Decoder(semantic: 2, semanticModel: .pilot).analyze(lattice)
  #expect(low?.path.text == "行駛權力")
  #expect(high?.path.text == "行使權力")
  #expect(low?.trace.semanticSelection == -0.25)
  #expect(high?.trace.semanticSelection == 3)
  #expect(high?.trace.total == 3)
}

@Test("S4: syntax weight zero uses no grammatical state or completion")
func s4SyntaxScaleDisablesOptionalState() {
  let lattice = s4Graph(
    ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "這", 0), (1, 2, "一", 0),
     (2, 3, "碗", 0), (3, 4, "湯", 0)]
  )
  let model = YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5)!
  let off = s4Decoder(syntax: 0, syntaxModel: model).analyze(lattice)
  let absent = s4Decoder(syntaxModel: nil).analyze(lattice)
  let on = s4Decoder(syntax: 2, syntaxModel: model).analyze(lattice)
  #expect(off?.path == absent?.path)
  #expect(off?.syntaxStates.isEmpty == true)
  #expect(off?.trace.syntaxCompletion == 0)
  #expect(on?.trace.syntaxCompletion == 3)
  #expect(on?.trace.total == (off?.trace.total ?? -1) + 3)
}

@Test("S4: candidate retention bound and path use same scaled semantic model")
func s4ScaledRetentionNeverLeaksUpperBoundIntoDP() {
  let model = YukibaS3SemanticModel.pilot
  let low = s4Decoder(semantic: 0, semanticModel: model)
  let high = s4Decoder(semantic: 2, semanticModel: model)
  #expect(low.positiveRetentionEvidence(
    for: "權力", reachablePreviousWords: ["行使"]
  ) == 0)
  #expect(high.positiveRetentionEvidence(
    for: "權力", reachablePreviousWords: ["行使"]
  ) == 3)
  let lattice = s4Graph(["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"], [
    (0, 2, "行駛", 10), (0, 2, "行使", 0),
    (2, 4, "權力", 0),
  ])
  let chosen = high.analyze(lattice)
  #expect(chosen?.path.text == "行駛權力")
  #expect(chosen?.trace.semanticSelection == -1)
  #expect(chosen?.trace.total == 9)
}

@Test("S4: S2 and S3 independent scales preserve other score components")
func s4IndependentTwoFeatureAblation() {
  let lattice = s4Graph(
    ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "這", 0), (1, 2, "一", 0),
     (2, 3, "碗", 0), (3, 4, "湯", 0)]
  )
  let syntaxModel = YukibaS2FiniteSyntaxModel(
    completedNominalPhraseBonus: 1.5
  )!
  let a = s4Decoder(syntax: 0, semantic: 1,
                     syntaxModel: syntaxModel,
                     semanticModel: .pilot).analyze(lattice)
  let b = s4Decoder(syntax: 1, semantic: 0,
                     syntaxModel: syntaxModel,
                     semanticModel: .pilot).analyze(lattice)
  let both = s4Decoder(syntax: 1, semantic: 1,
                        syntaxModel: syntaxModel,
                        semanticModel: .pilot).analyze(lattice)
  #expect(a?.trace.syntaxCompletion == 0)
  #expect(a?.trace.semanticSelection == 1.5)
  #expect(b?.trace.syntaxCompletion == 1.5)
  #expect(b?.trace.semanticSelection == 0)
  #expect(both?.trace.syntaxCompletion == 1.5)
  #expect(both?.trace.semanticSelection == 1.5)
  #expect(both?.trace.total == 3)
}

@Test("S4: fractional five-way weights equal actual selected path components")
func s4FractionalFiveWayScores() {
  let graph = s4Graph(["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "這", -0.25), (1, 2, "一", -0.25),
    (2, 3, "碗", -0.25), (3, 4, "湯", -0.25)])
  let lm = YukibaS1CountModel(unigramCounts: ["這": 20, "一": 20, "碗": 20, "湯": 20],
    bigramCounts: [.init(previous: "這", current: "一"): 5,
                   .init(previous: "一", current: "碗"): 5,
                   .init(previous: "碗", current: "湯"): 5])!
  let pos = YukibaS1POSModel(weights: [.init(previous: .determiner, current: .numeral): 0.5,
    .init(previous: .numeral, current: .classifier): 0.25,
    .init(previous: .classifier, current: .noun): -0.5])!
  let result = s4Decoder(lexical: 0.5, ngram: 1.5, pos: 2, syntax: 0.25, semantic: 0.75,
    syntaxModel: .init(completedNominalPhraseBonus: 1.5), semanticModel: .pilot, lm: lm, posModel: pos).analyze(graph)
  let expectedNgram = 1.5 * (lm.signedDelta(previous: "這", current: "一") + lm.signedDelta(previous: "一", current: "碗") + lm.signedDelta(previous: "碗", current: "湯"))
  #expect(result?.path.text == "這一碗湯")
  #expect(result?.chosenPOS == [.determiner, .numeral, .classifier, .noun])
  #expect(result?.trace.lexical == -0.5)
  #expect(abs((result?.trace.signedNgram ?? -999) - expectedNgram) < 1e-9)
  #expect(result?.trace.posTransition == 0.5)
  #expect(result?.trace.syntaxCompletion == 0.375)
  #expect(result?.trace.semanticSelection == 1.125)
  #expect(abs((result?.trace.total ?? -999) - (expectedNgram + 1.5)) < 1e-9)
}
