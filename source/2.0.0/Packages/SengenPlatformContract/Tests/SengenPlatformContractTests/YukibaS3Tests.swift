// 雪牙 S3：抽象語義搭配、同詞性歧義與有界候選的合成回歸。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s3Graph(
  _ readings: [String], _ entries: [(Int, Int, String, Double)],
  manual: Bool = false
) -> YukibaCandidateLattice {
  let input = YukibaReadingInput(
    generation: 303, syllables: readings, containsManualSelection: manual
  )!
  let edges: [YukibaCandidateEdge] = entries.enumerated().map { i, entry in
    YukibaCandidateEdge(
      id: "s3:\(i)", start: entry.0, end: entry.1,
      syllables: Array(readings[entry.0..<entry.1]),
      text: entry.2, lexicalScore: entry.3, origin: .factory
    )!
  }
  return YukibaCandidateLattice(input: input, edges: edges)!
}

private func s3Decoder(
  semantic: YukibaS3SemanticModel? = .pilot,
  syntax: YukibaS2FiniteSyntaxModel? = nil,
  maxStates: Int = 64, maxTransitions: Int = 8_192
) -> YukibaS1Decoder {
  YukibaS1Decoder(
    syntaxModel: syntax, semanticModel: semantic,
    weights: YukibaS1Weights(lexical: 1, ngram: 0, pos: 0)!,
    maximumStatesPerBoundary: maxStates,
    maximumEvaluatedTransitions: maxTransitions
  )!
}

private func s3Hit(
  _ word: String, _ reading: [String], _ score: Double,
  origin: YukibaLexiconOrigin = .factory
) -> YukibaLexicalHit {
  YukibaLexicalHit(
    text: word, syllables: reading, score: score, origin: origin
  )!
}

@Test("S3: pilot lexicon is bounded, original and unknown semantics return neutral")
func s3PilotCategoriesAreNotForcedGuesses() {
  let model = YukibaS3SemanticModel.pilot
  #expect(model.knownWordCount == 26)
  #expect(model.relationCount == 13)
  #expect(model.hypotheses(for: "行使") == [.authorityAction])
  #expect(model.hypotheses(for: "行駛") == [.vehicleMotionAction])
  #expect(model.hypotheses(for: "開").count == 2)
  #expect(model.hypotheses(for: "未知專有名詞").isEmpty)
  #expect(model.score(previous: nil, current: .roadwayObject) == 0)
  #expect(model.score(previous: .authorityAction, current: nil) == 0)
  #expect(model.score(
    previous: .authorityAction, current: .authorityObject
  ) > 0)
  #expect(model.score(
    previous: .authorityAction, current: .roadwayObject
  ) < 0)
  #expect(model.score(
    previous: .protectedInterestObject, current: .roadwayObject
  ) == 0)
}

@Test("S3: reject malformed, unbounded and contradictory semantic hypotheses")
func s3InvalidModelFailsClosed() {
  let action = YukibaS3SemanticPair(
    previous: .authorityAction, current: .authorityObject
  )
  #expect(YukibaS3SemanticModel(
    lexicon: ["行使": [.authorityAction, .authorityAction]],
    favorable: []
  ) == nil)
  #expect(YukibaS3SemanticModel(
    lexicon: ["行使": [.authorityAction]],
    favorable: [action]
  ) == nil)
  #expect(YukibaS3SemanticModel(
    lexicon: ["行使": [.authorityAction], "權力": [.authorityObject]],
    favorable: [action], unfavorable: [action]
  ) == nil)
  #expect(YukibaS3SemanticModel(
    lexicon: ["行使": [.authorityAction], "權力": [.authorityObject]],
    favorable: [action], favorableBonus: .infinity
  ) == nil)
  #expect(YukibaS3SemanticModel(
    lexicon: ["行使": [.authorityAction], "權力": [.authorityObject]],
    favorable: [action], unfavorablePenalty: -10
  ) == nil)
  let veryLarge = Dictionary(uniqueKeysWithValues: (0..<97).map {
    ("合成詞\($0)", [YukibaS3SemanticTag.authorityAction])
  })
  #expect(YukibaS3SemanticModel(
    lexicon: veryLarge, favorable: []
  ) == nil)
  let off = YukibaS3SemanticModel(
    lexicon: ["行使": [.authorityAction], "權力": [.authorityObject]],
    favorable: [action], favorableBonus: 0, unfavorablePenalty: 0
  )!
  #expect(off.isEnabled == false)
  #expect(YukibaS3SemanticModel(lexicon: ["過多假設": Array(YukibaS3SemanticTag.allCases.prefix(4))], favorable: []) == nil)
  let allTags = YukibaS3SemanticTag.allCases
  let vocabulary = Dictionary(uniqueKeysWithValues: allTags.enumerated().map { ("自編詞\($0.offset)", [$0.element]) })
  let tooManyRelations = Set(allTags.flatMap { previous in allTags.map { YukibaS3SemanticPair(previous: previous, current: $0) } }.prefix(33))
  #expect(YukibaS3SemanticModel(lexicon: vocabulary, favorable: tooManyRelations) == nil)

}

@Test("S3: same-POS exercise authority versus drive a road")
func s3SamePOSChoicesUseTrueObjectContext() {
  let stems = ["ㄒㄧㄥˊ", "ㄕˇ"]
  // POS-only scoring cannot distinguish the two competing verbs.
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "行使").contains(.verb))
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "行駛").contains(.verb))
  let power = s3Graph(stems + ["ㄑㄩㄢˊ", "ㄌㄧˋ"], [
    (0, 2, "行駛", 0.5), (0, 2, "行使", 0),
    (2, 4, "權力", 0),
  ])
  let road = s3Graph(stems + ["ㄉㄠˋ", "ㄌㄨˋ"], [
    (0, 2, "行使", 0.5), (0, 2, "行駛", 0),
    (2, 4, "道路", 0),
  ])
  #expect(s3Decoder(semantic: nil).analyze(power)?.path.text == "行駛權力")
  #expect(s3Decoder(semantic: nil).analyze(road)?.path.text == "行使道路")
  let powerAnalysis = s3Decoder().analyze(power)
  let roadAnalysis = s3Decoder().analyze(road)
  #expect(powerAnalysis?.path.text == "行使權力")
  #expect(roadAnalysis?.path.text == "行駛道路")
  #expect((powerAnalysis?.trace.semanticSelection ?? 0) > 0)
  #expect((roadAnalysis?.trace.semanticSelection ?? 0) > 0)
  #expect(powerAnalysis?.chosenSemantic.first == .authorityAction)
  #expect(roadAnalysis?.chosenSemantic.first == .vehicleMotionAction)
  #expect(powerAnalysis?.trace.posTransition == 0)
  #expect(roadAnalysis?.trace.posTransition == 0)
}

@Test("S3: category-based preference generalizes to other manually annotated objects")
func s3ClassRelationNotFixedWordPair() {
  let model = YukibaS3SemanticModel.pilot
  #expect(model.score(
    previous: model.hypotheses(for: "行使").first,
    current: model.hypotheses(for: "職權").first
  ) == 1.5)
  #expect(model.score(
    previous: model.hypotheses(for: "行駛").first,
    current: model.hypotheses(for: "公路").first
  ) == 1.5)
  #expect(model.score(
    previous: model.hypotheses(for: "保障").first,
    current: model.hypotheses(for: "權益").first
  ) == 1.5)
  #expect(model.score(
    previous: model.hypotheses(for: "飲用").first,
    current: model.hypotheses(for: "茶").first
  ) == 1.5)
  #expect(model.score(
    previous: model.hypotheses(for: "本").first,
    current: model.hypotheses(for: "書").first
  ) == 1.5)
  #expect(model.score(
    previous: model.hypotheses(for: "杯").first,
    current: model.hypotheses(for: "水").first
  ) == 1.5)
}

@Test("S3: one ambiguous surface keeps separate semantic states until object arrives")
func s3MultipleWordSensesRemainDistinctInDP() {
  let door = s3Graph(["ㄎㄞ", "ㄇㄣˊ"], [
    (0, 1, "開", 0), (1, 2, "門", 0),
  ])
  let light = s3Graph(["ㄎㄞ", "ㄉㄥ"], [
    (0, 1, "開", 0), (1, 2, "燈", 0),
  ])
  let doorAnalysis = s3Decoder().analyze(door)
  let lightAnalysis = s3Decoder().analyze(light)
  #expect(doorAnalysis?.chosenSemantic == [.openingAction, .doorObject])
  #expect(lightAnalysis?.chosenSemantic == [.activatingAction, .deviceObject])
  #expect(doorAnalysis?.trace.semanticSelection == 1.5)
  #expect(lightAnalysis?.trace.semanticSelection == 1.5)
  #expect(s3Decoder(maxStates: 1).analyze(door) == nil)
  #expect(s3Decoder(semantic: nil, maxStates: 1).analyze(door) != nil)
}

@Test("S3: unknown semantics and one-word input do not force a replacement")
func s3UnknownWordAndManualSelectionFallBack() {
  let graph = s3Graph(["ㄇㄧㄥˊ", "ㄘˊ"], [
    (0, 2, "未知專有名詞", 0.1),
  ])
  let evaluated = s3Decoder().analyze(graph)
  #expect(evaluated?.path.text == "未知專有名詞")
  #expect(evaluated?.trace.semanticSelection == 0)
  #expect(evaluated?.chosenSemantic == [nil])
  let manual = s3Graph(["ㄎㄞ"], [(0, 1, "開", 0)], manual: true)
  #expect(s3Decoder().analyze(manual) == nil)
  #expect(YukibaS1Shadow.inspect(
    lattice: graph, decoder: s3Decoder()
  ).route == .homa)
}

@Test("S3: nil and disabled model preserve original S1/S2 scoring and tie order")
func s3OptInAblation() {
  let graph = s3Graph(["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "這", 0), (1, 2, "一", 0),
    (2, 3, "碗", 0), (3, 4, "湯", 0),
    (0, 2, "這一", 0.2),
  ])
  let noSemantic = s3Decoder(semantic: nil,
    syntax: YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5)!)
  let disabled = YukibaS3SemanticModel(
    lexicon: ["碗": [.vesselMeasure], "湯": [.drinkableObject]],
    favorable: [.init(previous: .vesselMeasure, current: .drinkableObject)],
    favorableBonus: 0, unfavorablePenalty: 0
  )!
  let noEffect = s3Decoder(semantic: disabled,
    syntax: YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5)!)
  let original = noSemantic.analyze(graph)
  let zero = noEffect.analyze(graph)
  #expect(original?.path == zero?.path)
  #expect(original?.chosenPOS == zero?.chosenPOS)
  #expect(original?.syntaxStates == zero?.syntaxStates)
  #expect(original?.trace.total == zero?.trace.total)
  #expect(original?.trace.semanticSelection == 0)
  #expect(zero?.chosenSemantic.isEmpty == true)
}

@Test("S3: actual semantic support can rescue a candidate beyond R1's clipped 12")
func s3SemanticRetentionSharesRealDPScore() {
  let input = YukibaReadingInput(
    generation: 11, syllables: ["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"]
  )!
  let common = [
    "晚", "本", "回", "這", "那", "我",
    "你", "個", "杯", "家", "一", "書",
  ]
  let target = YukibaS1Target(start: 2, end: 4, text: "權力")!
  let lookup: (Int, Int, [String]) -> [YukibaLexicalHit] = {
    _, _, reading in
    if reading == ["ㄒㄧㄥˊ", "ㄕˇ"] {
      return [s3Hit("行使", reading, 0)]
    }
    if reading == ["ㄑㄩㄢˊ", "ㄌㄧˋ"] {
      return common.enumerated().map {
        s3Hit($0.element, reading, 0.6 - Double($0.offset) * 0.1)
      } + [s3Hit("權力", reading, -0.6)]
    }
    return []
  }
  let baseline = YukibaS1LatticeBuilder.prepare(
    input: input, targets: [target], lookupSpan: lookup
  )
  #expect(baseline.failure == .none)
  #expect(baseline.targetStatuses == [.prunedAfterSupply])
  let decoder = s3Decoder()
  let prepared = YukibaS1LatticeBuilder.prepare(
    input: input, decoder: decoder, targets: [target], lookupSpan: lookup
  )
  #expect(prepared.failure == .none)
  #expect(prepared.targetStatuses == [.retained])
  #expect(prepared.metrics.scoreEvidencePromotions == 1)
  let selected = prepared.lattice.flatMap { decoder.analyze($0) }
  #expect(selected?.path.text == "行使權力")
  #expect(selected?.trace.semanticSelection == 1.5)
  #expect(YukibaS1Reachability.classify(
    preparation: prepared, targetIndex: 0,
    expectedPath: [target], analysis: selected
  ) == .chosen)
}

@Test("S3: required untagged rare candidates cannot be evicted for semantics")
func s3ProtectionOverSemanticPromotion() {
  let input = YukibaReadingInput(
    generation: 13, syllables: ["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"]
  )!
  let prepared = YukibaS1LatticeBuilder.prepare(
    input: input, decoder: s3Decoder()
  ) { _, _, reading in
    if reading == ["ㄒㄧㄥˊ", "ㄕˇ"] {
      return [s3Hit("行使", reading, 0)]
    }
    if reading == ["ㄑㄩㄢˊ", "ㄌㄧˋ"] {
      return (0..<12).map {
        s3Hit("未知專名\($0)", reading, 0.5 - Double($0) * 0.01)
      } + [s3Hit("權力", reading, -0.6)]
    }
    return []
  }
  #expect(prepared.failure == .none)
  #expect(prepared.metrics.scoreEvidencePromotions == 0)
  #expect(prepared.lattice?.edges.contains(where: {
    $0.text == "未知專名11"
  }) == true)
  #expect(prepared.lattice?.edges.contains(where: {
    $0.text == "權力"
  }) == false)
}

@Test("S3: independent exhaustive semantic hypotheses choose same edge and sense")
func s3IndependentExhaustiveReference() {
  let graph = s3Graph(["ㄎㄞ", "ㄇㄣˊ"], [
    (0, 1, "開", 0),
    (1, 2, "門", 0),
    (0, 2, "未知合成詞", 0.4),
  ])
  let model = YukibaS3SemanticModel.pilot
  var best: (score: Double, indices: [Int], tags: [YukibaS3SemanticTag?])?
  var paths = 0
  func better(
    _ score: Double, _ indices: [Int], _ tags: [YukibaS3SemanticTag?]
  ) -> Bool {
    guard let existing = best else { return true }
    if score != existing.score { return score > existing.score }
    if indices != existing.indices {
      return indices.lexicographicallyPrecedes(existing.indices)
    }
    return tags.map { $0?.rawValue ?? "" }
      .lexicographicallyPrecedes(existing.tags.map { $0?.rawValue ?? "" })
  }
  func visit(
    _ offset: Int, _ preceding: YukibaS3SemanticTag?,
    _ score: Double, _ indices: [Int],
    _ tags: [YukibaS3SemanticTag?]
  ) {
    if offset == graph.input.syllables.count {
      paths += 1
      if better(score, indices, tags) {
        best = (score: score, indices: indices, tags: tags)
      }
      return
    }
    for (i, edge) in graph.edges.enumerated() where edge.start == offset {
      let candidates = model.hypotheses(for: edge.text)
      let hypotheses: [YukibaS3SemanticTag?] = candidates.isEmpty
        ? [nil] : candidates.map { Optional($0) }
      for tag in hypotheses {
        visit(
          edge.end, tag,
          score + edge.lexicalScore +
            model.score(previous: preceding, current: tag),
          indices + [i], tags + [tag]
        )
      }
    }
  }
  visit(0, nil, 0, [], [])
  let decoded = s3Decoder().analyze(graph)
  #expect(paths == 3)
  #expect(decoded?.path.edgeIDs == best?.indices.map { graph.edges[$0].id })
  #expect(decoded?.chosenSemantic == best?.tags)
  #expect(abs((decoded?.path.score ?? -100) - (best?.score ?? -500)) < 1e-9)
}

@Test("S3: deterministic ties, no extra semantic states for missing model")
func s3DeterminismAndCapacity() {
  let graph = s3Graph(["ㄎㄞ", "ㄇㄣˊ"], [
    (0, 1, "開", 0), (1, 2, "門", 0),
  ])
  let decoder = s3Decoder()
  let first = decoder.analyze(graph)
  for _ in 0..<50 {
    #expect(decoder.analyze(graph)?.path == first?.path)
    #expect(decoder.analyze(graph)?.chosenSemantic == first?.chosenSemantic)
  }
  #expect(s3Decoder(maxTransitions: 1).analyze(graph) == nil)
  #expect(s3Decoder(semantic: nil, maxStates: 1).analyze(graph) != nil)
}


@Test("S3: 本 as DET cannot inherit the semantic bonus reserved for CLF")
func s3SemanticMeaningMustMatchChosenPOS() {
  let graph = s3Graph(["ㄅㄣˇ", "ㄕㄨ"], [
    (0, 1, "本", 0), (1, 2, "書", 0)
  ])
  let pos = YukibaS1POSModel(weights: [
    YukibaS1POSTransition(previous: .determiner, current: .noun): 2
  ])!
  let decoder = YukibaS1Decoder(
    posModel: pos, semanticModel: .pilot,
    weights: YukibaS1Weights(lexical: 1, ngram: 0, pos: 1)!
  )!
  let analysis = decoder.analyze(graph)
  #expect(analysis?.path.text == "本書")
  #expect(analysis?.chosenPOS == [.determiner, .noun])
  #expect(analysis?.chosenSemantic == [nil, .writtenObject])
  #expect(analysis?.trace.posTransition == 2)
  #expect(analysis?.trace.semanticSelection == 0)

  // If both words truly take CLF/N, the semantic preference can apply.
  let onlySemantic = s3Decoder().analyze(graph)
  #expect(onlySemantic?.chosenPOS == [.classifier, .noun])
  #expect(onlySemantic?.chosenSemantic == [.bookMeasure, .writtenObject])
  #expect(onlySemantic?.trace.semanticSelection == 1.5)
}

@Test("S3: future-equivalent and terminal-only meanings merge without exhausting budget")
func s3EquivalentSemanticStates() {
  let terminal = YukibaS3SemanticModel(
    lexicon: ["未知甲": [.authorityObject, .roadwayObject], "動作": [.authorityAction]],
    favorable: [.init(previous: .authorityAction, current: .authorityObject)])!
  let graph = s3Graph(["ㄐㄧㄚˇ"], [(0, 1, "未知甲", 0)])
  let result = s3Decoder(semantic: terminal, maxStates: 1).analyze(graph)
  #expect(result?.path.text == "未知甲")
  #expect(result?.chosenSemantic == [.authorityObject])
  #expect(result?.trace.maximumBoundaryStates == 1)
  let equivalent = YukibaS3SemanticModel(
    lexicon: ["開": [.openingAction, .activatingAction], "門": [.doorObject]],
    favorable: [.init(previous: .openingAction, current: .doorObject),
                .init(previous: .activatingAction, current: .doorObject)])!
  let two = s3Graph(["ㄎㄞ", "ㄇㄣˊ"], [(0, 1, "開", 0), (1, 2, "門", 0)])
  #expect(s3Decoder(semantic: equivalent, maxStates: 1).analyze(two)?.trace.semanticSelection == 1.5)
  let pilot = YukibaS3SemanticModel.pilot
  for before in YukibaS3SemanticTag.allCases {
    for current in YukibaS3SemanticTag.allCases {
      #expect(pilot.score(previous: before, current: current) == pilot.score(previous: pilot.futureState(for: before), current: current))
    }
  }
  // Pilot opening/activating have different future rows: those MUST stay distinct.
  #expect(s3Decoder(maxStates: 1).analyze(two) == nil)
}

@Test("S3: retention cannot use a meaning impossible under every known POS")
func s3RetentionRequiresPossiblePOS() {
  let incompatible = YukibaS3SemanticModel(
    lexicon: ["行使": [.bookMeasure], "權力": [.writtenObject]],
    favorable: [.init(previous: .bookMeasure, current: .writtenObject)])!
  let decoder = s3Decoder(semantic: incompatible)
  #expect(decoder.positiveRetentionEvidence(for: "權力", reachablePreviousWords: ["行使"]) == 0)
  let graph = s3Graph(["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"],
    [(0, 2, "行使", 0), (2, 4, "權力", 0)])
  #expect(decoder.analyze(graph)?.trace.semanticSelection == 0)
  let wrongCurrent = YukibaS3SemanticModel(lexicon: ["行使": [.authorityAction], "權力": [.bookMeasure], "自編量詞": [.bookMeasure]],
    favorable: [.init(previous: .authorityAction, current: .bookMeasure)])!
  let currentDecoder = s3Decoder(semantic: wrongCurrent)
  #expect(currentDecoder.positiveRetentionEvidence(for: "權力", reachablePreviousWords: ["行使"]) == 0)
  #expect(currentDecoder.positiveRetentionEvidence(for: "自編量詞", reachablePreviousWords: ["行使"]) == 1.5)
}

@Test("S3: independent mixed ngram POS syntax and semantic DFS agrees in 256 ablations")
func s3IndependentMixedReference() {
  // Hand-written relation and FSM oracles; neither invokes production scoring
  // or the DP's state canonicalization. Exhaust every cut, POS and sense.
  func semanticScore(_ before: YukibaS3SemanticTag?, _ now: YukibaS3SemanticTag?) -> Double {
    switch (before, now) {
    case (.openingAction, .doorObject), (.activatingAction, .deviceObject),
         (.bookMeasure, .writtenObject), (.vesselMeasure, .drinkableObject): return 1.5
    case (.bookMeasure, .drinkableObject), (.vesselMeasure, .writtenObject): return -0.5
    default: return 0
    }
  }
  func syntaxStep(_ before: YukibaS2SyntaxState, _ now: YukibaS0POS?) -> YukibaS2SyntaxStep {
    let next: YukibaS2SyntaxState
    switch (before, now) {
    case (_, .determiner): next = .followingDeterminer
    case (.followingDeterminer, .numeral): next = .followingDeterminerNumeral
    case (.followingDeterminer, .classifier), (.followingDeterminerNumeral, .classifier): next = .awaitingNominalHead
    default: next = .neutral
    }
    return .init(next: next, score: before == .awaitingNominalHead && now == .noun ? 1.5 : 0)
  }
  let words = ["本", "開", "一", "碗", "湯", "門", "書", "燈", "未知合成"]
  let lm = YukibaS1CountModel(unigramCounts: Dictionary(uniqueKeysWithValues: words.map { ($0, 100) }),
    bigramCounts: [.init(previous: "本", current: "一"): 12, .init(previous: "碗", current: "湯"): 12])!
  let pm = YukibaS1POSModel(weights: [.init(previous: .classifier, current: .noun): 0.25,
                                     .init(previous: .determiner, current: .noun): -0.25])!
  struct Ref {
    var ids: [Int] = []; var pos: [YukibaS0POS?] = []
    var meanings: [YukibaS3SemanticTag?] = []; var states: [YukibaS2SyntaxState] = []
    var lex = 0.0, ng = 0.0, ps = 0.0, sy = 0.0, se = 0.0
    var total: Double { lex + ng + ps + sy + se }
  }
  func better(_ a: Ref, _ b: Ref) -> Bool {
    if a.total != b.total { return a.total > b.total }
    if a.ids != b.ids { return a.ids.lexicographicallyPrecedes(b.ids) }
    let ap = a.pos.map { $0?.rawValue ?? "" }, bp = b.pos.map { $0?.rawValue ?? "" }
    if ap != bp { return ap.lexicographicallyPrecedes(bp) }
    let ast = a.states.map(\.rawValue), bst = b.states.map(\.rawValue)
    if ast != bst { return ast.lexicographicallyPrecedes(bst) }
    return a.meanings.map { $0?.rawValue ?? "" }.lexicographicallyPrecedes(b.meanings.map { $0?.rawValue ?? "" })
  }
  for variant in 0..<8 { for mask in 0..<32 {
    let semanticOn = mask & 16 != 0, syntaxOn = mask & 8 != 0, posOn = mask & 4 != 0
    let weights = YukibaS1Weights(lexical: mask & 1 != 0 ? 1 : 0, ngram: mask & 2 != 0 ? 1 : 0, pos: posOn ? 1 : 0)!
    let graph = s3Graph(["ㄅㄣˇ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"], [
      (0, 1, "本", Double(variant % 3) * 0.25), (0, 1, "開", 0.25),
      (1, 2, "一", 0), (2, 3, "碗", 0), (3, 4, "湯", -0.25),
      (1, 4, "門", 0), (1, 4, "燈", Double(variant % 4) * 0.25),
      (1, 4, "書", 0), (0, 4, "未知合成", 0.5)])
    let decoder = YukibaS1Decoder(languageModel: lm, posModel: pm,
      syntaxModel: syntaxOn ? .init(completedNominalPhraseBonus: 1.5) : nil,
      semanticModel: semanticOn ? .pilot : nil, weights: weights)!
    var best: Ref?
    func visit(_ offset: Int, _ prefix: Ref) {
      if offset == 4 {
        if best == nil || better(prefix, best!) { best = prefix }
        return
      }
      for (i, edge) in graph.edges.enumerated() where edge.start == offset {
        let tags = YukibaS0Lexicon.partsOfSpeech(for: edge.text)
        let poses: [YukibaS0POS?] = posOn || syntaxOn || semanticOn ? (tags.isEmpty ? [nil] : tags.map { Optional($0) }) : [nil]
        for tag in poses {
          let meanings = semanticOn ? YukibaS3SemanticModel.pilot.hypotheses(for: edge.text).filter { tag == nil || tag == $0.expectedPOS } : []
          let senses: [YukibaS3SemanticTag?] = meanings.isEmpty ? [nil] : meanings.map { Optional($0) }
          for sense in senses {
            var next = prefix
            next.lex += weights.lexical * edge.lexicalScore
            next.ng += weights.ngram * lm.signedDelta(previous: prefix.ids.last.map { graph.edges[$0].text }, current: edge.text)
            next.ps += posOn ? pm.score(previous: prefix.pos.last ?? nil, current: tag) : 0
            let step = syntaxOn ? syntaxStep(prefix.states.last ?? .neutral, tag) : .init(next: .neutral, score: 0)
            next.sy += step.score
            next.se += semanticOn ? semanticScore(prefix.meanings.last ?? nil, sense) : 0
            next.ids.append(i); next.pos.append(tag)
            if syntaxOn { next.states.append(step.next) }
            if semanticOn { next.meanings.append(sense) }
            visit(edge.end, next)
          }
        }
      }
    }
    visit(0, Ref())
    let actual = decoder.analyze(graph)
    #expect(actual != nil && best != nil)
    #expect(actual?.path.edgeIDs == best?.ids.map { graph.edges[$0].id })
    #expect(actual?.chosenPOS == best?.pos)
    #expect(actual?.chosenSemantic == best?.meanings)
    #expect(actual?.syntaxStates == best?.states)
    #expect(abs((actual?.trace.lexical ?? -999) - best!.lex) < 1e-9)
    #expect(abs((actual?.trace.signedNgram ?? -999) - best!.ng) < 1e-9)
    #expect(abs((actual?.trace.posTransition ?? -999) - best!.ps) < 1e-9)
    #expect(actual?.trace.syntaxCompletion == best?.sy)
    #expect(actual?.trace.semanticSelection == best?.se)
    #expect(abs((actual?.trace.total ?? -999) - best!.total) < 1e-9)
  }}
}

@Test("S3: actual negative and neutral paths are legal and reachable overflow refuses")
func s3SignedActualPathAndOverflow() {
  let negative = s3Graph(["ㄧㄣˇ", "ㄩㄥˋ", "ㄕㄨ"], [(0, 2, "飲用", 0), (2, 3, "書", 0)])
  let result = s3Decoder().analyze(negative)
  #expect(result?.path.text == "飲用書")
  #expect(result?.trace.semanticSelection == -0.5)
  #expect(result?.trace.total == -0.5)
  let competing = s3Graph(["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"],
    [(0, 2, "行使", 0), (0, 2, "行駛", 10), (2, 4, "權力", 0)])
  #expect(s3Decoder().positiveRetentionEvidence(for: "權力", reachablePreviousWords: ["行使", "行駛"]) == 1.5)
  let chosen = s3Decoder().analyze(competing)
  #expect(chosen?.path.text == "行駛權力")
  #expect(chosen?.trace.semanticSelection == -0.5)
  #expect(chosen?.trace.total == 9.5)

  let rare = s3Graph(["ㄒㄧㄥˊ", "ㄕˇ", "ㄧㄤˊ"], [(0, 2, "行使", 0), (2, 3, "霷", 0)])
  #expect(s3Decoder().analyze(rare)?.trace.semanticSelection == 0)
  #expect(s3Decoder().analyze(rare)?.path.text == "行使霷")
  let huge = s3Graph(["ㄎㄞ", "ㄇㄣˊ"], [(0, 1, "開", .greatestFiniteMagnitude), (1, 2, "門", .greatestFiniteMagnitude)])
  #expect(s3Decoder().analyze(huge) == nil)
}

@Test("S3: semantic promotion preserves explicit personal, leading and rare fallback candidates")
func s3PersonalAndSourceBoundaries() {
  let input = YukibaReadingInput(generation: 308, syllables: ["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"])!
  let target = YukibaS1Target(start: 2, end: 4, text: "個人保護")!
  let prepared = YukibaS1LatticeBuilder.prepare(input: input, decoder: s3Decoder(), targets: [target]) { start, end, reading in
    if start == 0 && end == 2 { return [s3Hit("行使", reading, 0)] }
    if start == 2 && end == 4 {
      let base = ["晚", "本", "回", "這", "那", "我", "你", "個", "杯", "家", "一", "霷"]
      return base.enumerated().map { s3Hit($0.element, reading, 0.6 - Double($0.offset) * 0.05) } +
        [s3Hit("權力", reading, -0.6), s3Hit("個人保護", reading, -1, origin: .userDictionary)]
    }
    return []
  }
  #expect(prepared.failure == .none)
  #expect(prepared.targetStatuses == [.retained])
  #expect(prepared.metrics.explicitPersonalPromotions == 1)
  #expect(prepared.lattice?.edges.contains { $0.text == "晚" } == true)
  #expect(prepared.lattice?.edges.contains { $0.text == "霷" } == true)
  #expect(prepared.lattice?.edges.contains { $0.text == "個人保護" } == true)
  #expect(prepared.lattice.flatMap { s3Decoder().analyze($0) }?.path.text == "行使權力")
  let manual = YukibaReadingInput(generation: 309, syllables: input.syllables, containsManualSelection: true)!
  var queried = false
  let blocked = YukibaS1LatticeBuilder.prepare(input: manual, decoder: s3Decoder()) { _, _, _ in queried = true; return [] }
  #expect(blocked.failure == .manualSelection)
  #expect(!queried)
}
