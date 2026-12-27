// 雪牙 S1：真實路徑 bigram／正負增益／詞性多假設／候選保留安全。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import YukibaEngine

private func s1Reading(_ syllables: [String], manual: Bool = false) -> YukibaReadingInput {
  YukibaReadingInput(
    generation: 101, syllables: syllables, containsManualSelection: manual
  )!
}

private func s1Hit(
  _ text: String, _ reading: [String], _ score: Double,
  origin: YukibaLexiconOrigin = .factory
) -> YukibaLexicalHit {
  YukibaLexicalHit(
    text: text, syllables: reading, score: score, origin: origin
  )!
}

private func s1Graph(
  _ syllables: [String],
  _ entries: [(Int, Int, String, Double)],
  manual: Bool = false
) -> YukibaCandidateLattice {
  let edges: [YukibaCandidateEdge] = entries.enumerated().map { i, entry in
    YukibaCandidateEdge(
      id: "s1:\(i)", start: entry.0, end: entry.1,
      syllables: Array(syllables[entry.0..<entry.1]),
      text: entry.2, lexicalScore: entry.3, origin: .factory
    )!
  }
  return YukibaCandidateLattice(
    input: s1Reading(syllables, manual: manual), edges: edges
  )!
}

private func s1Model() -> YukibaS1CountModel {
  let words = [
    "這", "碗", "晚", "湯", "的", "活動", "住", "一",
    "行使", "行駛", "權力", "道路", "慢慢", "地", "得", "走",
    "做", "好", "我", "書", "本",
  ]
  let unigrams = Dictionary(uniqueKeysWithValues: words.map { ($0, $0 == "的" ? 100 : 60) })
  let pairs: [(String, String)] = [
    ("碗", "湯"), ("晚", "的"), ("一", "晚"),
    ("行使", "權力"), ("行駛", "道路"),
    ("慢慢", "地"), ("地", "走"),
    ("做", "得"), ("得", "好"),
    ("我", "的"), ("的", "書"),
  ]
  let bigrams = Dictionary(uniqueKeysWithValues: pairs.map {
    (YukibaS1WordPair(previous: $0.0, current: $0.1), 36)
  })
  return YukibaS1CountModel(
    unigramCounts: unigrams, bigramCounts: bigrams,
    priorMass: 12, minimumContextSupport: 2
  )!
}

private func s1Decoder(
  ngram: Double = 1,
  pos: Double = 0,
  posModel: YukibaS1POSModel? = nil,
  maximumStates: Int = 64,
  maximumTransitions: Int = 8_192
) -> YukibaS1Decoder {
  YukibaS1Decoder(
    languageModel: s1Model(), posModel: posModel,
    weights: YukibaS1Weights(ngram: ngram, pos: pos)!,
    maximumStatesPerBoundary: maximumStates,
    maximumEvaluatedTransitions: maximumTransitions
  )!
}

@Test("S1: signed relative n-gram gain is positive, negative and zero")
func s1SignedDeltaAndSafeBackoff() {
  let model = s1Model()
  #expect(model.signedDelta(previous: "碗", current: "湯") > 0)
  #expect(model.signedDelta(previous: "晚", current: "湯") < 0)
  #expect(model.signedDelta(previous: nil, current: "湯") == 0)
  #expect(model.signedDelta(previous: "不存在", current: "湯") == 0)
  #expect(model.signedDelta(previous: "碗", current: "未見新詞") == 0)
  #expect(model.knownPairCount == 11)
}

@Test("S1: invalid, sparse or overflowing training-count inputs fail closed")
func s1CountValidation() {
  #expect(YukibaS1CountModel(unigramCounts: ["碗": 0], bigramCounts: [:]) == nil)
  #expect(YukibaS1CountModel(
    unigramCounts: ["碗": Int.max, "湯": Int.max], bigramCounts: [:]
  ) == nil)
  #expect(YukibaS1CountModel(
    unigramCounts: ["碗": 1, "湯": 1],
    bigramCounts: [YukibaS1WordPair(previous: "碗", current: "湯"): 2]
  ) == nil)
  #expect(YukibaS1Weights(ngram: .nan, pos: 0) == nil)
  #expect(YukibaS1POSModel(weights: [
    YukibaS1POSTransition(previous: .classifier, current: .noun): .infinity
  ]) == nil)
  let sparse = YukibaS1CountModel(
    unigramCounts: ["碗": 10, "湯": 10],
    bigramCounts: [YukibaS1WordPair(previous: "碗", current: "湯"): 1],
    minimumContextSupport: 3
  )!
  #expect(sparse.signedDelta(previous: "碗", current: "湯") == 0)
  // A real stream cannot observe more occurrences of a successor than the
  // corresponding unigram total across all previous-word contexts.
  #expect(YukibaS1CountModel(
    unigramCounts: ["這": 100, "我": 100, "的": 60],
    bigramCounts: [
      YukibaS1WordPair(previous: "這", current: "的"): 36,
      YukibaS1WordPair(previous: "我", current: "的"): 36,
    ]
  ) == nil)
}

@Test("S1: actual following word corrects 這晚 to 這碗湯")
func s1RealPathRightContextBowl() {
  let graph = s1Graph(["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "這", 0), (1, 2, "晚", 0.4),
    (1, 2, "碗", 0), (2, 3, "湯", 0),
  ])
  #expect(YukibaR2Decoder().decode(graph)?.text == "這晚湯")
  let analysis = s1Decoder().analyze(graph)
  #expect(analysis?.path.text == "這碗湯")
  #expect((analysis?.trace.signedNgram ?? 0) > 0)
  #expect(analysis?.trace.exactWithinLattice == true)
}

@Test("S1: legitimate 這晚的活動 must not become 這碗的活動")
func s1LateEveningIsPreserved() {
  let graph = s1Graph(
    ["ㄓㄜˋ", "ㄨㄢˇ", "ㄉㄜ˙", "ㄏㄨㄛˊ", "ㄉㄨㄥˋ"], [
      (0, 1, "這", 0), (1, 2, "碗", 0.4),
      (1, 2, "晚", 0), (2, 3, "的", 0),
      (3, 5, "活動", 0),
    ]
  )
  #expect(YukibaR2Decoder().decode(graph)?.text == "這碗的活動")
  #expect(s1Decoder().analyze(graph)?.path.text == "這晚的活動")
}

@Test("S1: actual earlier context allows 住一晚")
func s1StayOneNight() {
  let graph = s1Graph(["ㄓㄨˋ", "ㄧ", "ㄨㄢˇ"], [
    (0, 1, "住", 0), (1, 2, "一", 0),
    (2, 3, "碗", 0.4), (2, 3, "晚", 0),
  ])
  #expect(s1Decoder().analyze(graph)?.path.text == "住一晚")
}

@Test("S1: 行使權力 versus 行駛道路 uses the actual successor")
func s1ExerciseVersusDrive() {
  let prefix = ["ㄒㄧㄥˊ", "ㄕˇ"]
  let power = s1Graph(prefix + ["ㄑㄩㄢˊ", "ㄌㄧˋ"], [
    (0, 2, "行駛", 0.3), (0, 2, "行使", 0),
    (2, 4, "權力", 0),
  ])
  let road = s1Graph(prefix + ["ㄉㄠˋ", "ㄌㄨˋ"], [
    (0, 2, "行使", 0.3), (0, 2, "行駛", 0),
    (2, 4, "道路", 0),
  ])
  let decoder = s1Decoder()
  #expect(decoder.analyze(power)?.path.text == "行使權力")
  #expect(decoder.analyze(road)?.path.text == "行駛道路")
}

@Test("S1: 的、得、地 homophones stay context-specific")
func s1DeDeDi() {
  let suffix = ["ㄉㄜ˙"]
  let leading = ["慢慢", "做", "我"]
  let tail = ["走", "好", "書"]
  let starts: [[String]] = [["ㄇㄢˋ", "ㄇㄢˋ"], ["ㄗㄨㄛˋ"], ["ㄨㄛˇ"]]
  let ends: [[String]] = [["ㄗㄡˇ"], ["ㄏㄠˇ"], ["ㄕㄨ"]]
  let expected = ["慢慢地走", "做得好", "我的書"]
  for i in starts.indices {
    let syllables = starts[i] + suffix + ends[i]
    let middle = starts[i].count
    let graph = s1Graph(syllables, [
      (0, middle, leading[i], 0),
      (middle, middle + 1, "的", 0.2),
      (middle, middle + 1, "得", 0.1),
      (middle, middle + 1, "地", 0),
      (middle + 1, syllables.count, tail[i], 0),
    ])
    #expect(s1Decoder().analyze(graph)?.path.text == expected[i])
  }
}

@Test("S1: disabling contextual components recovers R2 lexical winner")
func s1AblationUsesSameLattice() {
  let graph = s1Graph(["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "這", 0), (1, 2, "晚", 0.4),
    (1, 2, "碗", 0), (2, 3, "湯", 0),
  ])
  let baseline = YukibaR2Decoder().decode(graph)
  let zero = s1Decoder(ngram: 0).analyze(graph)
  #expect(zero?.path == baseline)
  #expect(zero?.trace.signedNgram == 0)
  #expect(zero?.trace.posTransition == 0)
  #expect(zero?.trace.lexical == baseline?.score)
}

@Test("S1: POS multi-hypotheses preserve globally best actual tag path")
func s1POSHypothesesAreNotGreedilyMerged() {
  let model = YukibaS1POSModel(weights: [
    YukibaS1POSTransition(previous: .determiner, current: .classifier): 2,
    YukibaS1POSTransition(previous: .determiner, current: .noun): 1,
    YukibaS1POSTransition(previous: .classifier, current: .noun): 2,
    YukibaS1POSTransition(previous: .noun, current: .noun): -1,
  ])!
  let graph = s1Graph(["ㄅㄣˇ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "本", 0), (1, 2, "碗", 0), (2, 3, "湯", 0),
  ])
  let analysis = s1Decoder(ngram: 0, pos: 1, posModel: model).analyze(graph)
  #expect(analysis?.path.text == "本碗湯")
  #expect(analysis?.trace.posTransition == 4)
  #expect(analysis?.chosenPOS == [.determiner, .classifier, .noun])
}

@Test("S1: POS state explosion abstains instead of silently pruning")
func s1POSStateBudgetFailClosed() {
  let model = YukibaS1POSModel(weights: [
    YukibaS1POSTransition(previous: .noun, current: .noun): 1,
  ])!
  let graph = s1Graph(["ㄨㄢˇ"], [(0, 1, "碗", 0)])
  #expect(s1Decoder(
    ngram: 0, pos: 1, posModel: model, maximumStates: 1
  ).analyze(graph) == nil)
  #expect(s1Decoder(
    ngram: 0, pos: 1, posModel: model, maximumTransitions: 1
  ).analyze(graph) == nil)
}

@Test("S1: no complete path or manual selection cannot become a proposal")
func s1CoverageAndManualFallback() {
  let incomplete = s1Graph(["ㄓㄜˋ", "ㄨㄢˇ"], [(0, 1, "這", 0)])
  #expect(s1Decoder().analyze(incomplete) == nil)
  let manual = s1Graph(["ㄨㄢˇ"], [(0, 1, "晚", 0)], manual: true)
  #expect(s1Decoder().analyze(manual) == nil)
  #expect(s1Decoder().analyze(s1Graph(["ㄨㄢˇ"], [(0, 1, "晚", 0)])) != nil)
}

@Test("S1: Homa-only mode never returns a proposal even if S1 would score")
func s1DefaultHomaProtection() {
  let graph = s1Graph(["ㄨㄢˇ"], [(0, 1, "晚", 0)])
  let decoder = s1Decoder()
  #expect(YukibaS1Shadow.inspect(lattice: graph, decoder: decoder).route == .homa)
  #expect(YukibaS1Shadow.inspect(lattice: graph, decoder: decoder).analysis == nil)
  #expect(YukibaS1Shadow.inspect(
    lattice: graph, decoder: decoder, mode: .experimentalShadow
  ).route == .shadowEligible)
}

@Test("S1: high-rank unknown source candidate remains available in bounded lattice")
func s1BoundedRetentionRespectsUnknown() {
  let input = s1Reading(["ㄨㄢˇ"])
  let hits = (0..<16).map {
    s1Hit("未知候選\($0)", input.syllables, Double(30 - $0))
  }
  let prepared = YukibaS1LatticeBuilder.prepare(input: input) { _, _, _ in hits }
  #expect(prepared.failure == .none)
  #expect(prepared.lattice?.edges.count == 12)
  #expect(prepared.lattice?.edges[0].text == "未知候選0")
  #expect(prepared.metrics.candidatesSuppressed == 4)
}

@Test("S1: a protected personal word beyond baseline remains reachable")
func s1ProtectedCandidateBeforeScoring() {
  let input = s1Reading(["ㄨㄢˇ"])
  let baselineSurfaces = [
    "晚", "碗", "我", "這", "還", "書", "湯",
    "活動", "住", "一", "新造專名", "本",
  ]
  var hits = baselineSurfaces.enumerated().map {
    s1Hit($0.element, input.syllables, Double(40 - $0.offset))
  }
  hits.append(s1Hit("私人詞", input.syllables, -10, origin: .userDictionary))
  let target = YukibaS1Target(start: 0, end: 1, text: "私人詞")!
  let prepared = YukibaS1LatticeBuilder.prepare(
    input: input, targets: [target]
  ) { _, _, _ in hits }
  #expect(prepared.failure == .none)
  #expect(prepared.targetStatuses == [.retained])
  #expect(prepared.metrics.explicitPersonalPromotions == 1)
  #expect(prepared.targetPathReachable == true)
  let score = s1Decoder().analyze(prepared.lattice!)
  #expect(YukibaS1Reachability.classify(
    preparation: prepared, targetIndex: 0,
    expectedPath: [target], analysis: score
  ) == .retainedButLost)
}

@Test("S1: a supplied but clipped target is distinguished from absent source")
func s1SourcePruningAttribution() {
  let input = s1Reading(["ㄨㄢˇ"])
  let hits = (0..<13).map {
    s1Hit("候選\($0)", input.syllables, Double(20 - $0))
  }
  let pruned = YukibaS1Target(start: 0, end: 1, text: "候選12")!
  let absent = YukibaS1Target(start: 0, end: 1, text: "不存在")!
  let prepared = YukibaS1LatticeBuilder.prepare(
    input: input, targets: [pruned, absent]
  ) { _, _, _ in hits }
  #expect(prepared.targetStatuses == [.prunedAfterSupply, .notSupplied])
  #expect(prepared.targetPathReachable == false)
  #expect(YukibaS1Reachability.classify(
    preparation: prepared, targetIndex: 0,
    expectedPath: [pruned, absent], analysis: nil
  ) == .pruned)
  #expect(YukibaS1Reachability.classify(
    preparation: prepared, targetIndex: 1,
    expectedPath: [pruned, absent], analysis: nil
  ) == .sourceMissing)
}

@Test("S1: mismatch in an existing word's reading is distinguished from absent")
func s1WrongReadingNotResurrected() {
  let input = s1Reading(["ㄨㄢˇ"])
  let target = YukibaS1Target(start: 0, end: 1, text: "碗")!
  let prepared = YukibaS1LatticeBuilder.prepare(
    input: input, targets: [target]
  ) { _, _, _ in [s1Hit("碗", ["ㄨㄢˋ"], 100)] }
  #expect(prepared.failure == .none)
  #expect(prepared.targetStatuses == [.wrongReading])
  #expect(prepared.lattice?.edges.isEmpty == true)
}

@Test("S1: >256 raw same-span candidates or excessive full lattice fail closed")
func s1SourceAndLatticeCaps() {
  let one = s1Reading(["ㄨㄢˇ"])
  let tooMany = YukibaS1LatticeBuilder.prepare(input: one) { _, _, keys in
    (0..<257).map { s1Hit("候選\($0)", keys, Double($0)) }
  }
  #expect(tooMany.failure == .spanLimit)
  #expect(tooMany.lattice == nil)
  let long = s1Reading(Array(repeating: "ㄨㄢˇ", count: 16))
  let tooLarge = YukibaS1LatticeBuilder.prepare(input: long) { _, _, keys in
    (0..<12).map { s1Hit("詞\($0)", keys, Double($0)) }
  }
  #expect(tooLarge.failure == .globalLimit)
  #expect(tooLarge.lattice == nil)
}

@Test("S1: explicit manual choice blocks candidate generation before lookup")
func s1ManualCandidateGuard() {
  let input = s1Reading(["ㄨㄢˇ"], manual: true)
  var calls = 0
  let prepared = YukibaS1LatticeBuilder.prepare(input: input) { _, _, _ in
    calls += 1
    return []
  }
  #expect(prepared.failure == .manualSelection)
  #expect(prepared.lattice == nil)
  #expect(calls == 0)
}

@Test("S1: identical inputs and counts produce stable chosen edge IDs")
func s1Determinism() {
  let graph = s1Graph(["ㄨㄢˇ"], [
    (0, 1, "晚", 1), (0, 1, "碗", 1),
  ])
  let decoder = s1Decoder()
  for _ in 0..<80 {
    #expect(decoder.analyze(graph)?.path.edgeIDs == ["s1:0"])
  }
}


@Test("S1: signed evidence rescues an out-of-R1 candidate and then selects it by actual path")
func s1ScoringAndRetentionArePaired() {
  let keys = ["ㄓㄜˋ", "ㄨㄢˇ"]
  let input = s1Reading(keys)
  let common = [
    "晚", "本", "回", "這", "那", "我",
    "你", "個", "杯", "家", "一", "書",
  ]
  let model = YukibaS1CountModel(
    unigramCounts: ["這": 100, "碗": 36, "晚": 100],
    bigramCounts: [YukibaS1WordPair(previous: "這", current: "碗"): 36]
  )!
  let decoder = YukibaS1Decoder(
    languageModel: model, weights: YukibaS1Weights()!
  )!
  let target = YukibaS1Target(start: 1, end: 2, text: "碗")!
  let supplier: (Int, Int, [String]) -> [YukibaLexicalHit] = {
    _, _, reading in
    if reading == ["ㄓㄜˋ"] { return [s1Hit("這", reading, 0)] }
    if reading == ["ㄨㄢˇ"] {
      return common.enumerated().map {
        s1Hit($0.element, reading, 0.6 - Double($0.offset) * 0.1)
      } + [s1Hit("碗", reading, -0.6)]
    }
    return []
  }
  let baseline = YukibaS1LatticeBuilder.prepare(
    input: input, targets: [target], lookupSpan: supplier
  )
  #expect(baseline.failure == .none)
  #expect(baseline.targetStatuses == [.prunedAfterSupply])

  let promoted = YukibaS1LatticeBuilder.prepare(
    input: input, decoder: decoder, targets: [target], lookupSpan: supplier
  )
  #expect(promoted.failure == .none)
  #expect(promoted.targetStatuses == [.retained])
  #expect(promoted.metrics.scoreEvidencePromotions == 1)
  #expect(promoted.lattice?.edges.contains(where: {
    $0.start == 1 && $0.text == "晚"
  }) == true)
  let analysis = promoted.lattice.flatMap { decoder.analyze($0) }
  #expect(analysis?.path.text == "這碗")
  #expect(YukibaS1Reachability.classify(
    preparation: promoted, targetIndex: 0,
    expectedPath: [target], analysis: analysis
  ) == .chosen)
  // This is a one-segment audit, not a claim that its target list by itself
  // covers both syllables.
  #expect(promoted.targetPathReachable == false)
}

@Test("S1: score-retention evidence cannot displace unclassified rare fallbacks")
func s1DoNotSacrificeUnknownForAnOptimisticPOSCandidate() {
  let keys = ["ㄓㄜˋ", "ㄨㄢˇ"]
  let model = YukibaS1CountModel(
    unigramCounts: ["這": 50, "碗": 50], bigramCounts: [
      YukibaS1WordPair(previous: "這", current: "碗"): 30,
    ]
  )!
  let decoder = YukibaS1Decoder(
    languageModel: model, weights: YukibaS1Weights()!
  )!
  let prepared = YukibaS1LatticeBuilder.prepare(
    input: s1Reading(keys), decoder: decoder
  ) { _, _, reading in
    if reading == ["ㄓㄜˋ"] { return [s1Hit("這", reading, 0)] }
    if reading == ["ㄨㄢˇ"] {
      return (0..<12).map {
        s1Hit("新造專名\($0)", reading, 0.5 - Double($0) * 0.05)
      } + [s1Hit("碗", reading, -0.6)]
    }
    return []
  }
  #expect(prepared.failure == .none)
  #expect(prepared.metrics.scoreEvidencePromotions == 0)
  #expect(prepared.lattice?.edges.contains(where: { $0.text == "碗" }) == false)
  #expect(prepared.lattice?.edges.contains(where: { $0.text == "新造專名11" }) == true)
}

@Test("S1: targets must cover the full contiguous input to claim path reachability")
func s1RequiresCompleteTargetSegmentsForReachability() {
  let input = s1Reading(["ㄓㄜˋ", "ㄨㄢˇ"])
  let first = YukibaS1Target(start: 0, end: 1, text: "這")!
  let last = YukibaS1Target(start: 1, end: 2, text: "晚")!
  let prepared = YukibaS1LatticeBuilder.prepare(
    input: input, targets: [first, last]
  ) { _, _, reading in
    if reading == ["ㄓㄜˋ"] { return [s1Hit("這", reading, 0)] }
    if reading == ["ㄨㄢˇ"] { return [s1Hit("晚", reading, 0)] }
    return []
  }
  #expect(prepared.failure == .none)
  #expect(prepared.targetSegmentsFormCompletePath)
  #expect(prepared.targetPathReachable == true)
  let partial = YukibaS1LatticeBuilder.prepare(
    input: input, targets: [last]
  ) { _, _, reading in
    if reading == ["ㄨㄢˇ"] { return [s1Hit("晚", reading, 0)] }
    return []
  }
  #expect(partial.targetStatuses == [.retained])
  #expect(!partial.targetSegmentsFormCompletePath)
  #expect(partial.targetPathReachable == false)
}

@Test("S1: DP matches an independent exhaustive reference on a small multi-segmentation lattice")
func s1ExactWithinLatticeMatchesExhaustiveReference() {
  let graph = s1Graph(["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "這", 0),
    (1, 2, "晚", 0.4),
    (1, 2, "碗", 0),
    (2, 3, "湯", 0),
    (0, 2, "這碗", -0.5),
  ])
  let lm = s1Model()
  let decoder = s1Decoder()
  let analysis = decoder.analyze(graph)
  var bestScore = -Double.infinity
  var bestIndices = [Int]()
  var exploredPaths = 0

  func search(
    _ boundary: Int, _ previous: String?,
    _ score: Double, _ indices: [Int]
  ) {
    if boundary == graph.input.syllables.count {
      exploredPaths += 1
      if score > bestScore || (score == bestScore &&
        indices.lexicographicallyPrecedes(bestIndices)) {
        bestScore = score
        bestIndices = indices
      }
      return
    }
    for (index, edge) in graph.edges.enumerated() where edge.start == boundary {
      let contribution = lm.signedDelta(previous: previous, current: edge.text)
      search(
        edge.end, edge.text,
        score + edge.lexicalScore + contribution,
        indices + [index]
      )
    }
  }
  search(0, nil, 0, [])
  #expect(exploredPaths == 3)
  #expect(analysis?.path.edgeIDs == bestIndices.map { graph.edges[$0].id })
  #expect(abs((analysis?.path.score ?? -1_000_000) - bestScore) < 1e-9)
}

@Test("S1: a lexically tied positive/negative candidate remains deterministic")
func s1SignedAblationNeverChangesSourceTieOrder() {
  let graph = s1Graph(["ㄨㄢˇ"], [
    (0, 1, "晚", 0), (0, 1, "碗", 0),
  ])
  let decoder = s1Decoder()
  for _ in 0..<20 {
    #expect(decoder.analyze(graph)?.path.edgeIDs == ["s1:0"])
  }
  let bare = s1Decoder(ngram: 0).analyze(graph)
  #expect(bare?.path.edgeIDs == ["s1:0"])
}


@Test("S1: opt-in POS model can rescue a candidate without n-gram training counts")
func s1POSOnlyEvidenceRetainsAndScoresCandidate() {
  let model = YukibaS1POSModel(weights: [
    YukibaS1POSTransition(previous: .determiner, current: .classifier): 2.5
  ])!
  let decoder = YukibaS1Decoder(
    posModel: model, weights: YukibaS1Weights(ngram: 0, pos: 1)!
  )!
  let reading = ["ㄓㄜˋ", "ㄨㄢˇ"]
  let initialWords = [
    "吃", "喝", "看", "聽", "說", "講",
    "問", "答", "讀", "寫", "畫", "唱",
  ]
  let target = YukibaS1Target(start: 1, end: 2, text: "碗")!
  let lookup: (Int, Int, [String]) -> [YukibaLexicalHit] = {
    _, _, keys in
    switch keys {
    case ["ㄓㄜˋ"]:
      return [s1Hit("這", keys, 0)]
    case ["ㄨㄢˇ"]:
      return initialWords.enumerated().map {
        s1Hit($0.element, keys, 0.6 - Double($0.offset) * 0.1)
      } + [s1Hit("碗", keys, -0.6)]
    default:
      return []
    }
  }
  let original = YukibaS1LatticeBuilder.prepare(
    input: s1Reading(reading), targets: [target], lookupSpan: lookup
  )
  #expect(original.targetStatuses == [.prunedAfterSupply])
  let promoted = YukibaS1LatticeBuilder.prepare(
    input: s1Reading(reading), decoder: decoder,
    targets: [target], lookupSpan: lookup
  )
  #expect(promoted.failure == .none)
  #expect(promoted.targetStatuses == [.retained])
  #expect(promoted.metrics.scoreEvidencePromotions == 1)
  let analysis = promoted.lattice.flatMap { decoder.analyze($0) }
  #expect(analysis?.path.text == "這碗")
  #expect((analysis?.trace.posTransition ?? 0) > 0)
  #expect(analysis?.trace.signedNgram == 0)
}

@Test("S1: a weaker later promotion cannot evict stronger retained evidence")
func s1PromotionsDoNotEvictEachOther() {
  let keys = ["ㄓㄜˋ", "ㄨㄢˇ"]
  let model = YukibaS1CountModel(
    unigramCounts: ["這": 100, "碗": 30, "湯": 20, "晚": 100],
    bigramCounts: [.init(previous: "這", current: "碗"): 30,
                  .init(previous: "這", current: "湯"): 20])!
  let decoder = YukibaS1Decoder(languageModel: model, weights: YukibaS1Weights()!)!
  let common = ["晚", "本", "回", "這", "那", "我", "你", "個", "杯", "家", "一", "書"]
  let result = YukibaS1LatticeBuilder.prepare(input: s1Reading(keys), decoder: decoder) { _, _, reading in
    if reading == [keys[0]] { return [s1Hit("這", reading, 0)] }
    if reading == [keys[1]] {
      return common.enumerated().map { s1Hit($0.element, reading, 0.6 - Double($0.offset)*0.1) }
        + [s1Hit("碗", reading, -0.6), s1Hit("湯", reading, -0.7)]
    }
    return []
  }
  #expect(result.failure == .none)
  #expect(result.metrics.scoreEvidencePromotions == 2)
  #expect(result.lattice?.edges.filter { $0.start == 1 && ["碗", "湯"].contains($0.text) }.count == 2)
}

@Test("S1: lexical scale can be independently ablated and shares the retention scale")
func s1LexicalAblation() {
  let graph = s1Graph(["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "這", 0), (1, 2, "晚", 10), (1, 2, "碗", 0), (2, 3, "湯", 0)])
  let zero = YukibaS1Decoder(languageModel: s1Model(),
                            weights: YukibaS1Weights(lexical: 0)!)!
  #expect(s1Decoder().decode(graph)?.text == "這晚湯")
  #expect(zero.decode(graph)?.text == "這碗湯")
  #expect(zero.analyze(graph)?.trace.lexical == 0)
  #expect(zero.lexicalContribution(for: -10) == 0)
  #expect(YukibaS1Weights(lexical: .nan) == nil)
  #expect(YukibaS1Weights(lexical: -1) == nil)
  #expect(YukibaS1Weights(lexical: 4.1) == nil)
}

@Test("S1: any reachable numeric overflow abstains rather than dropping a path as exact")
func s1OverflowCannotBeHiddenByAnAlternative() {
  let graph = s1Graph(["ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "工作", .greatestFiniteMagnitude), (1, 2, "希望", .greatestFiniteMagnitude),
    (0, 2, "未知詞", 0)])
  #expect(s1Decoder().analyze(graph) == nil)
}

@Test("S1: retention's optimistic predecessor is never used as actual path score")
func s1OptimismIsNotActualPathScore() {
  let model = YukibaS1CountModel(unigramCounts: ["這": 100, "我": 100, "碗": 40, "晚": 100],
    bigramCounts: [.init(previous: "我", current: "碗"): 40])!
  let decoder = YukibaS1Decoder(languageModel: model, weights: YukibaS1Weights()!)!
  #expect(decoder.positiveRetentionEvidence(for: "碗", reachablePreviousWords: ["這", "我"]) > 0)
  let graph = s1Graph(["ㄓㄜˋ", "ㄨㄢˇ"], [
    (0, 1, "這", 10), (0, 1, "我", 0), (1, 2, "晚", 1), (1, 2, "碗", 0)])
  let result = decoder.analyze(graph)
  #expect(result?.path.text == "這晚")
  #expect(result?.trace.signedNgram == 0)
  #expect(result?.path.score == 11)
}

@Test("S1: excessive audit targets reject before source access")
func s1TargetBudget() {
  let target = YukibaS1Target(start: 0, end: 1, text: "晚")!
  var queried = 0
  let result = YukibaS1LatticeBuilder.prepare(input: s1Reading(["ㄨㄢˇ"]),
    targets: Array(repeating: target, count: 257)) { _, _, _ in queried += 1; return [] }
  #expect(result.failure == .targetLimit)
  #expect(result.targetStatuses.isEmpty)
  #expect(queried == 0)
}

@Test("S1: attribution refuses changed audit targets and foreign decoded paths")
func s1AttributionRequiresMatchingEvidence() {
  let input = s1Reading(["ㄨㄢˇ"])
  let target = YukibaS1Target(start: 0, end: 1, text: "晚")!
  let other = YukibaS1Target(start: 0, end: 1, text: "碗")!
  let prepared = YukibaS1LatticeBuilder.prepare(input: input, targets: [target]) {
    _, _, reading in [s1Hit("晚", reading, 1)]
  }
  let foreign = YukibaS1LatticeBuilder.prepare(input: input) {
    _, _, reading in [s1Hit("碗", reading, 1)]
  }
  #expect(YukibaS1Reachability.classify(preparation: prepared, targetIndex: 0,
    expectedPath: [target], analysis: s1Decoder().analyze(foreign.lattice!)) == .decoderAbstained)
  #expect(YukibaS1Reachability.classify(preparation: prepared, targetIndex: 0,
    expectedPath: [other], analysis: s1Decoder().analyze(prepared.lattice!)) == .decoderAbstained)
}

@Test("S1: independent exhaustive word/POS search matches DP in 192 short ablations")
func s1ExhaustivePOSAndSegmentationReference() {
  let pos = YukibaS1POSModel(weights: [
    .init(previous: .noun, current: .verb): 2,
    .init(previous: .verb, current: .noun): -1,
    .init(previous: .determiner, current: .classifier): 3,
    .init(previous: .noun, current: .classifier): -2])!
  let lm = s1Model()
  for seed in 0..<24 {
    let values = ["工作", "希望", "這", "碗", "工作", "未知詞", "希望", "湯"]
    let spans = [(0,1),(0,1),(0,1),(1,2),(1,2),(1,2),(0,2),(2,3)]
    let graph = s1Graph(["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"], values.indices.map {
      (spans[$0].0, spans[$0].1, values[$0], Double(($0*(seed+3)) % 7 - 3)/4)
    })
    for lex in [0.0, 1.0] { for ng in [0.0, 1.0] { for pw in [0.0, 1.0] {
      let decoder = YukibaS1Decoder(languageModel: lm, posModel: pos,
        weights: YukibaS1Weights(lexical: lex, ngram: ng, pos: pw)!)!
      var best = -Double.infinity, bestIndices = [Int](), bestPOS = [String]()
      func visit(_ boundary: Int, _ previous: String?, _ previousPOS: YukibaS0POS?,
                 _ lexical: Double, _ ngram: Double, _ tags: Double,
                 _ indices: [Int], _ posNames: [String]) {
        if boundary == 3 {
          let total = lexical + ngram + tags
          if total > best || (total == best && (indices.lexicographicallyPrecedes(bestIndices) ||
            (indices == bestIndices && posNames.lexicographicallyPrecedes(bestPOS)))) {
            best = total; bestIndices = indices; bestPOS = posNames
          }
          return
        }
        for (i, edge) in graph.edges.enumerated() where edge.start == boundary {
          let labels = pw > 0 ? YukibaS0Lexicon.partsOfSpeech(for: edge.text) : []
          let alternatives: [YukibaS0POS?] = labels.isEmpty ? [nil] : labels.map(Optional.some)
          for label in alternatives {
            visit(edge.end, edge.text, label,
              lexical + lex*edge.lexicalScore,
              ngram + ng*lm.signedDelta(previous: previous, current: edge.text),
              tags + pw*pos.score(previous: previousPOS, current: label),
              indices + [i], posNames + [label?.rawValue ?? ""])
          }
        }
      }
      visit(0, nil, nil, 0, 0, 0, [], [])
      let actual = decoder.analyze(graph)
      #expect(actual?.path.edgeIDs == bestIndices.map { graph.edges[$0].id })
      #expect(actual?.chosenPOS.map { $0?.rawValue ?? "" } == bestPOS)
      #expect(abs((actual?.path.score ?? -1e6) - best) < 1e-9)
    } } }
  }
}

@Test("S1: retention uses the same lexical coefficient as actual DP")
func s1RetentionAndPathShareLexicalScale() {
  let model = YukibaS1CountModel(unigramCounts: ["這": 100, "碗": 10, "晚": 100],
    bigramCounts: [.init(previous: "這", current: "碗"): 2])!
  let common = ["晚", "本", "回", "這", "那", "我", "你", "個", "杯", "家", "一", "書"]
  for scale in [1.0, 4.0] {
    let decoder = YukibaS1Decoder(languageModel: model,
      weights: YukibaS1Weights(lexical: scale)!)!
    let result = YukibaS1LatticeBuilder.prepare(input: s1Reading(["ㄓㄜˋ", "ㄨㄢˇ"]),
      decoder: decoder) { _, _, reading in
      if reading == ["ㄓㄜˋ"] { return [s1Hit("這", reading, 0)] }
      if reading == ["ㄨㄢˇ"] {
        return common.enumerated().map { s1Hit($0.element, reading, 0.6 - Double($0.offset)*0.1) }
          + [s1Hit("碗", reading, -0.6)]
      }
      return []
    }
    #expect(result.failure == .none)
    #expect(result.metrics.scoreEvidencePromotions == (scale == 1 ? 1 : 0))
  }
}

@Test("S1: balanced supported counts have zero relative gain and extreme deltas are bounded")
func s1BalancedCountsAndBoundedShrinkage() {
  let balanced = YukibaS1CountModel(unigramCounts: ["甲": 30, "乙": 30],
    bigramCounts: [.init(previous: "甲", current: "甲"): 10,
                  .init(previous: "甲", current: "乙"): 10])!
  #expect(abs(balanced.signedDelta(previous: "甲", current: "乙")) < 1e-12)
  let sparse = YukibaS1CountModel(unigramCounts: ["甲": 1_000_000, "乙": 2, "丙": 1_000_000],
    bigramCounts: [.init(previous: "甲", current: "乙"): 2], maxMagnitude: 0.5)!
  #expect((0...0.5).contains(sparse.signedDelta(previous: "甲", current: "乙")))
  #expect((-0.5...0).contains(sparse.signedDelta(previous: "甲", current: "丙")))
}

@Test("S1: fully ablated context does not spend states on irrelevant previous words")
func s1AblatedStateUsesOnlyRelevantFeatures() {
  let graph = s1Graph(["ㄨㄢˇ"], [(0, 1, "晚", 2), (0, 1, "碗", 1)])
  let decoder = YukibaS1Decoder(languageModel: s1Model(),
    weights: YukibaS1Weights(ngram: 0, pos: 0)!, maximumStatesPerBoundary: 1)!
  #expect(decoder.decode(graph)?.edgeIDs == YukibaR2Decoder().decode(graph)?.edgeIDs)
  #expect(decoder.analyze(graph)?.trace.maximumBoundaryStates == 1)
}

@Test("S1: full signed short-memory rejection remains a valid soft transition")
func s1FullShortMemoryRejection() {
  let graph = s1Graph(["ㄑㄩㄢˊ", "ㄓㄨㄥˋ"], [
    (0, 2, "全中", 0), (0, 2, "權重", -1),
  ])
  let decoder = s1Decoder(ngram: 0)
  #expect(decoder.analyze(graph)?.path.text == "全中")
  for penalty in [-2.0, -4.0] {
    let result = decoder.analyze(graph, allowVerifiedPersonalMemory: true, prefixMemoryTransition: { _, _, _, surface in
      (state: 0, penalty: surface == "全中" ? penalty : 0)
    })
    #expect(result?.path.text == "權重")
  }
  for penalty in [-4.001, Double.nan, Double.infinity, 0.01] {
    #expect(decoder.analyze(graph, allowVerifiedPersonalMemory: true, prefixMemoryTransition: { _, _, _, _ in
      (state: 0, penalty: penalty)
    }) == nil)
  }
}

@Test("T2: directed qualitative matrix is bounded and unknown remains neutral")
func t2POSMatrixIsExplicitAndOptional() throws {
  let zero = try #require(YukibaS1POSModel.t2DraftModel(compatibleWeight: 0))
  let model = try #require(YukibaS1POSModel.t2DraftModel(compatibleWeight: 0.5))
  #expect(!zero.isEnabled)
  #expect(model.isEnabled)
  #expect(YukibaS1POSModel.t2DraftModel(compatibleWeight: -.infinity) == nil)
  #expect(YukibaS1POSModel.t2DraftModel(compatibleWeight: 1.01) == nil)
  #expect(YukibaS1POSModel.t2ExplicitRelationCount == 106)
  var high = 0, conditional = 0
  let tags = YukibaS0POS.allCases.map { Optional($0) } + [nil]
  for previous in tags {
    for current in tags {
      let relation = YukibaS1POSModel.t2Relation(previous: previous, current: current)
      if relation == .compatible { high += 1 }
      if relation == .conditional { conditional += 1 }
      #expect(zero.score(previous: previous, current: current) == 0)
      #expect(model.score(previous: previous, current: current) == (relation == .compatible ? 0.5 : 0))
      if previous == nil || current == nil || previous == .temporal || current == .temporal {
        #expect(relation == .neutral)
      }
    }
  }
  #expect(high == 20)
  #expect(conditional == 86)
  #expect(YukibaS1POSModel.t2Relation(previous: .numeral, current: .classifier) == .compatible)
  #expect(YukibaS1POSModel.t2Relation(previous: .classifier, current: .numeral) == .conditional)
  #expect(YukibaS1POSModel.t2Relation(previous: .verb, current: .particle) == .conditional)
  #expect(YukibaS1POSModel.t2Relation(previous: .particle, current: .verb) == .conditional)
}


@Test func t2NativeSingleReadingOverflowPreparationIsOptInAndBounded() throws {
  let keys = ["ㄧˋ"]
  let input = try #require(YukibaReadingInput(generation:1,syllables:keys))
  let weights = try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let hits = try (0..<768).map { index in
    try #require(YukibaLexicalHit(text:String(UnicodeScalar(0x4E00+index)!),syllables:keys,
      score: -Double(index),origin:.factory))
  }
  let old = YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder) { _,_,_ in hits }
  #expect(old.lattice == nil)
  let new = YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder,
    allowsNativeSingleReadingOverflow:true) { _,_,_ in hits }
  #expect(new.lattice?.edges.count == YukibaR1LatticeBuilder.maximumPerSpan)
  #expect(new.lattice?.edges.contains { $0.text == hits[0].text } == true)
  let excess = YukibaS1LatticeBuilder.prepare(input:input,decoder:decoder,
    allowsNativeSingleReadingOverflow:true) { _,_,_ in hits+[hits[0]] }
  #expect(excess.lattice == nil)
}
