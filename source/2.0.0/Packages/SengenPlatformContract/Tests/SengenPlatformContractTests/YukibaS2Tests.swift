// 雪牙 S2：有限句法狀態必要性、軟規則、解碼等價與拒判測試。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s2Graph(
  _ readings: [String], _ tuples: [(Int, Int, String, Double)],
  manual: Bool = false
) -> YukibaCandidateLattice {
  let input = YukibaReadingInput(
    generation: 202, syllables: readings, containsManualSelection: manual
  )!
  let edges: [YukibaCandidateEdge] = tuples.enumerated().map { index, item in
    YukibaCandidateEdge(
      id: "s2:\(index)", start: item.0, end: item.1,
      syllables: Array(readings[item.0..<item.1]),
      text: item.2, lexicalScore: item.3, origin: .factory
    )!
  }
  return YukibaCandidateLattice(input: input, edges: edges)!
}

private func s2Decoder(
  bonus: Double? = 1.5, keepPreviousPOS: Bool = false,
  maximumStates: Int = 64, maximumTransitions: Int = 8_192
) -> YukibaS1Decoder {
  let optionalPOS: YukibaS1POSModel? = keepPreviousPOS
    ? YukibaS1POSModel(weights: [
        YukibaS1POSTransition(previous: .classifier, current: .numeral): 0
      ])!
    : nil
  return YukibaS1Decoder(
    posModel: optionalPOS,
    syntaxModel: bonus.flatMap {
      YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: $0)
    },
    weights: YukibaS1Weights(lexical: 1, ngram: 0,
                            pos: keepPreviousPOS ? 1 : 0)!,
    maximumStatesPerBoundary: maximumStates,
    maximumEvaluatedTransitions: maximumTransitions
  )!
}

@Test("S2: four bounded states validate their soft completion and reset")
func s2FiniteStateRules() {
  let model = YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5)!
  let d = model.advance(from: .neutral, currentPOS: .determiner)
  #expect(d.next == .followingDeterminer)
  #expect(d.score == 0)
  let num = model.advance(from: d.next, currentPOS: .numeral)
  #expect(num.next == .followingDeterminerNumeral)
  let classifier = model.advance(from: num.next, currentPOS: .classifier)
  #expect(classifier.next == .awaitingNominalHead)
  let head = model.advance(from: classifier.next, currentPOS: .noun)
  #expect(head.next == .neutral)
  #expect(head.score == 1.5)
  let noHead = model.advance(from: classifier.next, currentPOS: .verb)
  #expect(noHead.score == 0)
  #expect(noHead.next == .neutral)
  #expect(model.advance(from: d.next, currentPOS: .classifier).next ==
    .awaitingNominalHead)
  #expect(model.advance(from: .neutral, currentPOS: nil).score == 0)
  #expect(YukibaS2SyntaxState.allCases.count == 5)
  #expect(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: .nan) == nil)
  #expect(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 4) == nil)
  #expect(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 0)?.isEnabled == false)
}

@Test("S2: actual 這一碗湯 gains only after the nominal head")
func s2NaturalNominalFrame() {
  let graph = s2Graph(
    ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "這", 0), (1, 2, "一", 0),
     (2, 3, "碗", 0), (3, 4, "湯", 0)]
  )
  let plain = s2Decoder(bonus: nil).analyze(graph)
  let syntax = s2Decoder().analyze(graph)
  #expect(plain?.path.text == "這一碗湯")
  #expect(plain?.trace.syntaxCompletion == 0)
  #expect(plain?.syntaxStates.isEmpty == true)
  #expect(syntax?.path.text == "這一碗湯")
  #expect(syntax?.trace.syntaxCompletion == 1.5)
  #expect(syntax?.trace.total == (plain?.trace.total ?? -1) + 1.5)
  #expect(syntax?.chosenPOS == [.determiner, .numeral, .classifier, .noun])
  #expect(syntax?.syntaxStates == [
    .followingDeterminer, .followingDeterminerNumeral,
    .awaitingNominalHead, .neutral,
  ])
}

@Test("S2: S1 previous-POS memory merges necessary syntactic hypotheses")
func s2ProofOfNeedAcrossSameSurface() {
  // The first surface 本 has both DET and CLF hypotheses; after the shared
  // NUM and CLF edges, S1's previous-POS-only key cannot remember which
  // earlier 本 hypothesis it chose. This is a *synthetic state-equivalence*
  // counterexample, not a claim that 本一本書 is idiomatic.
  let graph = s2Graph(
    ["ㄅㄣˇ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "本", 0), (1, 2, "一", 0),
     (2, 3, "碗", 0), (3, 4, "湯", 0)]
  )
  let s1 = s2Decoder(bonus: nil, keepPreviousPOS: true).analyze(graph)
  let s2 = s2Decoder(keepPreviousPOS: true).analyze(graph)
  #expect(s1?.path.text == s2?.path.text)
  #expect(s1?.chosenPOS.first == .classifier)
  #expect(s2?.chosenPOS.first == .determiner)
  #expect(s1?.trace.syntaxCompletion == 0)
  #expect(s2?.trace.syntaxCompletion == 1.5)
  #expect(s2?.trace.total == (s1?.trace.total ?? -1) + 1.5)
}

@Test("S2: grammatical completion is soft and optional, not a constraint")
func s2ColloquialUnknownDoesNotReject() {
  let graph = s2Graph(
    ["ㄓㄜˋ", "ㄕㄣˊ", "ㄇㄜ˙", "ㄊㄤ"],
    [(0, 1, "這", 0), (1, 3, "什麼", 0), (3, 4, "湯", 0)]
  )
  let analysis = s2Decoder().analyze(graph)
  #expect(analysis?.path.text == "這什麼湯")
  #expect(analysis?.trace.syntaxCompletion == 0)
  #expect(analysis?.path.isComplete(on: graph) == true)
  let direct = s2Graph(
    ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "這", 0), (1, 2, "碗", 0), (2, 3, "湯", 0)]
  )
  #expect(s2Decoder().analyze(direct)?.trace.syntaxCompletion == 1.5)
}

@Test("S2: disabling finite model leaves S1 score and decision unchanged")
func s2AblationIsExact() {
  let graph = s2Graph(
    ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "這", 0), (1, 2, "一", 0),
     (2, 3, "碗", 0), (3, 4, "湯", 0),
     (0, 2, "這一", 0.2)]
  )
  let baseline = s2Decoder(bonus: nil).analyze(graph)
  let zero = s2Decoder(bonus: 0).analyze(graph)
  #expect(baseline?.path == zero?.path)
  #expect(baseline?.trace.total == zero?.trace.total)
  #expect(baseline?.syntaxStates.isEmpty == true)
  #expect(zero?.syntaxStates.isEmpty == true)
  #expect(baseline?.path.text == "這一碗湯")
  #expect(baseline?.trace.syntaxCompletion == 0)
  let active = s2Decoder().analyze(graph)
  #expect(active?.trace.syntaxCompletion == 1.5)
  #expect(active?.path.edgeIDs != baseline?.path.edgeIDs)
}

@Test("S2: necessary finite states fail closed at state and transition bounds")
func s2StateLimitNeverSilentlyPrunes() {
  let graph = s2Graph(["ㄅㄣˇ"], [(0, 1, "本", 0)])
  #expect(s2Decoder(bonus: nil, maximumStates: 1).analyze(graph) != nil)
  #expect(s2Decoder(maximumStates: 1).analyze(graph) == nil)
  #expect(s2Decoder(maximumTransitions: 1).analyze(graph) == nil)
}

@Test("S2: manual selection and incomplete paths remain protected")
func s2NeverOverridesManualOrPartialText() {
  let graph = s2Graph(
    ["ㄓㄜˋ", "ㄧ"], [(0, 1, "這", 0)],
    manual: true
  )
  #expect(s2Decoder().analyze(graph) == nil)
  let incomplete = s2Graph(
    ["ㄓㄜˋ", "ㄧ"], [(0, 1, "這", 0)]
  )
  #expect(s2Decoder().analyze(incomplete) == nil)
  #expect(YukibaS1Shadow.inspect(
    lattice: incomplete, decoder: s2Decoder()
  ).route == .homa)
}

@Test("S2: independent exhaustive cut-and-tag search agrees with bounded DP")
func s2IndependentExactReference() {
  let model = YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5)!
  let graph = s2Graph(
    ["ㄓㄜˋ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "這", 0), (1, 2, "一", 0), (2, 3, "碗", 0),
     (3, 4, "湯", 0), (0, 2, "這一", 0.2), (2, 4, "碗湯", 0.2)]
  )
  var best: (Double, [Int], [YukibaS0POS?])?
  var referencePaths = 0
  func isBetter(_ score: Double, _ ids: [Int], _ tags: [YukibaS0POS?]) -> Bool {
    guard let known = best else { return true }
    if score != known.0 { return score > known.0 }
    if ids != known.1 { return ids.lexicographicallyPrecedes(known.1) }
    return tags.map { $0?.rawValue ?? "" }
      .lexicographicallyPrecedes(known.2.map { $0?.rawValue ?? "" })
  }
  func enumerate(
    _ offset: Int, _ state: YukibaS2SyntaxState, _ score: Double,
    _ indices: [Int], _ tags: [YukibaS0POS?]
  ) {
    if offset == graph.input.syllables.count {
      referencePaths += 1
      if isBetter(score, indices, tags) { best = (score, indices, tags) }
      return
    }
    for (index, edge) in graph.edges.enumerated() where edge.start == offset {
      let classes = YukibaS0Lexicon.partsOfSpeech(for: edge.text)
      let alternatives: [YukibaS0POS?] = classes.isEmpty
        ? [nil] : classes.map { Optional($0) }
      for tag in alternatives {
        let step = s2ReferenceStep(state, tag, model.completedNominalPhraseBonus)
        enumerate(
          edge.end, step.next,
          score + edge.lexicalScore + step.score,
          indices + [index], tags + [tag]
        )
      }
    }
  }
  enumerate(0, .neutral, 0, [], [])
  let actual = s2Decoder().analyze(graph)
  #expect(referencePaths >= 4)
  #expect(actual?.path.edgeIDs == best?.1.map { graph.edges[$0].id })
  #expect(actual?.chosenPOS == best?.2)
  #expect(abs((actual?.trace.total ?? -99) - (best?.0 ?? -999)) < 1e-9)
}

@Test("S2: equal-input replay is deterministic without source ordering leaks")
func s2Determinism() {
  let graph = s2Graph(
    ["ㄅㄣˇ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"],
    [(0, 1, "本", 0), (1, 2, "一", 0),
     (2, 3, "碗", 0), (3, 4, "湯", 0)]
  )
  let decoder = s2Decoder()
  let first = decoder.analyze(graph)
  for _ in 0..<60 {
    let next = decoder.analyze(graph)
    #expect(next?.path == first?.path)
    #expect(next?.chosenPOS == first?.chosenPOS)
    #expect(next?.syntaxStates == first?.syntaxStates)
  }
}

// Independent specification table: never calls the production transition.
private func s2ReferenceStep(_ state: YukibaS2SyntaxState, _ tag: YukibaS0POS?,
                             _ bonus: Double) -> YukibaS2SyntaxStep {
  let next: YukibaS2SyntaxState
  switch (state, tag) {
  case (_, .determiner): next = .followingDeterminer
  case (.followingDeterminer, .numeral): next = .followingDeterminerNumeral
  case (.followingDeterminer, .classifier),
       (.followingDeterminerNumeral, .classifier): next = .awaitingNominalHead
  default: next = .neutral
  }
  return YukibaS2SyntaxStep(next: next,
    score: state == .awaitingNominalHead && tag == .noun ? bonus : 0)
}

@Test("S2: all transition cells and four future-distinguishable states")
func s2IndependentTransitionTable() {
  let model = YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5)!
  let tags: [YukibaS0POS?] = YukibaS0POS.allCases.map { Optional($0) } + [nil]
  for state in YukibaS2SyntaxState.allCases {
    for tag in tags {
      #expect(model.advance(from: state, currentPOS: tag) == s2ReferenceStep(state, tag, 1.5))
    }
  }
  // Only the four nominal states are reachable when aspect scoring is disabled.
  let suffixes: [[YukibaS0POS]] = [[.noun], [.classifier, .noun],
                                  [.numeral, .classifier, .noun]]
  func reward(_ start: YukibaS2SyntaxState, _ suffix: [YukibaS0POS]) -> Double {
    var state = start, total = 0.0
    for tag in suffix {
      let step = s2ReferenceStep(state, tag, 1.5)
      state = step.next; total += step.score
    }
    return total
  }
  let states = YukibaS2SyntaxState.allCases.filter { $0 != .awaitingAspectVerb }
  for a in states.indices { for b in states.indices where a < b {
    #expect(suffixes.contains { reward(states[a], $0) != reward(states[b], $0) })
  }}
}

@Test("S2: exhaustive mixed-score paths, POS and state traces in 128 ablations")
func s2MixedScoreReference() {
  let words = ["本", "我", "一", "碗", "湯", "這一", "碗湯"]
  let lm = YukibaS1CountModel(unigramCounts: Dictionary(uniqueKeysWithValues: words.map { ($0, 100) }),
    bigramCounts: [YukibaS1WordPair(previous: "本", current: "一"): 10,
                   YukibaS1WordPair(previous: "一", current: "碗"): 10])!
  let pos = YukibaS1POSModel(weights: [
    YukibaS1POSTransition(previous: .classifier, current: .numeral): 0.25,
    YukibaS1POSTransition(previous: .noun, current: .noun): -0.25])!
  for variant in 0..<16 { for mask in 0..<8 {
    let graph = s2Graph(["ㄅㄣˇ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"], [
      (0, 1, "本", Double(variant % 3) * 0.25), (0, 1, "我", 0.5),
      (1, 2, "一", 0), (2, 3, "碗", -0.25), (3, 4, "湯", 0),
      (0, 2, "這一", Double(variant % 4) * 0.25), (2, 4, "碗湯", 0.25)])
    let weights = YukibaS1Weights(lexical: mask & 1 == 0 ? 0 : 1,
      ngram: mask & 2 == 0 ? 0 : 1, pos: mask & 4 == 0 ? 0 : 1)!
    let decoder = YukibaS1Decoder(languageModel: lm, posModel: pos,
      syntaxModel: YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5), weights: weights)!
    struct Result {
      var ids: [Int]; var tags: [YukibaS0POS?]; var states: [YukibaS2SyntaxState]
      var lex: Double; var ng: Double; var pos: Double; var syntax: Double
      var total: Double { lex + ng + pos + syntax }
    }
    var best: Result?
    func visit(_ offset: Int, _ prefix: Result) {
      if offset == 4 {
        if let old = best {
          let wins = prefix.total != old.total ? prefix.total > old.total :
            (prefix.ids != old.ids ? prefix.ids.lexicographicallyPrecedes(old.ids) :
              prefix.tags.map { $0?.rawValue ?? "" }.lexicographicallyPrecedes(old.tags.map { $0?.rawValue ?? "" }))
          if !wins { return }
        }
        best = prefix; return
      }
      for (i, edge) in graph.edges.enumerated() where edge.start == offset {
        let tags = YukibaS0Lexicon.partsOfSpeech(for: edge.text)
        for tag in tags.isEmpty ? [nil] : tags.map({ Optional($0) }) {
          let step = s2ReferenceStep(prefix.states.last ?? .neutral, tag, 1.5)
          var next = prefix
          next.lex += weights.lexical * edge.lexicalScore
          next.ng += weights.ngram * lm.signedDelta(previous: prefix.ids.last.map { graph.edges[$0].text }, current: edge.text)
          next.pos += weights.pos * pos.score(previous: prefix.tags.last ?? nil, current: tag)
          next.syntax += step.score
          next.ids.append(i); next.tags.append(tag); next.states.append(step.next)
          visit(edge.end, next)
        }
      }
    }
    visit(0, Result(ids: [], tags: [], states: [], lex: 0, ng: 0, pos: 0, syntax: 0))
    let actual = decoder.analyze(graph)
    #expect(actual != nil && best != nil)
    #expect(actual?.path.edgeIDs == best?.ids.map { graph.edges[$0].id })
    #expect(actual?.chosenPOS == best?.tags)
    #expect(actual?.syntaxStates == best?.states)
    #expect(abs((actual?.trace.lexical ?? -999) - best!.lex) < 1e-9)
    #expect(abs((actual?.trace.signedNgram ?? -999) - best!.ng) < 1e-9)
    #expect(abs((actual?.trace.posTransition ?? -999) - best!.pos) < 1e-9)
    #expect(actual?.trace.syntaxCompletion == best?.syntax)
    #expect(abs((actual?.trace.total ?? -999) - best!.total) < 1e-9)
  }}
}

@Test("S2: merging equal future states is safe but word-POS-only history loses a winner")
func s2HistoryMergeCounterexample() {
  // At boundary 2 both paths end in 一/NUM, but only 本/DET enables completion.
  let graph = s2Graph(["ㄅㄣˇ", "ㄧ", "ㄨㄢˇ", "ㄊㄤ"], [
    (0, 1, "本", 0), (0, 1, "我", 0.5), (1, 2, "一", 0),
    (2, 3, "碗", 0), (3, 4, "湯", 0)])
  #expect(s2Decoder().analyze(graph)?.path.edgeIDs == ["s2:0", "s2:2", "s2:3", "s2:4"])
  #expect(s2Decoder().analyze(graph)?.trace.total == 1.5)
  // A word/POS-only merge at 一 keeps 我's higher 0.5 prefix; its future reward is 0.
  #expect(s2Decoder(bonus: nil).analyze(graph)?.trace.total == 0.5)
  let equivalent = s2Graph(["ㄧ", "ㄊㄤ"], [(0, 1, "我", 0), (0, 1, "你", 1), (1, 2, "湯", 0)])
  let merged = s2Decoder(maximumStates: 1).analyze(equivalent)
  #expect(merged?.path.text == "你湯")
  #expect(merged?.trace.maximumBoundaryStates == 1)
}

@Test("S2: reachable overflow refuses while unknown and personal edges remain legal")
func s2OverflowAndSourceSafety() {
  let huge = s2Graph(["ㄧ", "ㄧ"], [(0, 1, "這", Double.greatestFiniteMagnitude),
                                    (1, 2, "碗", Double.greatestFiniteMagnitude)])
  #expect(s2Decoder().analyze(huge) == nil)
  let unknown = s2Graph(["ㄧ"], [(0, 1, "霷", 0)])
  #expect(s2Decoder().analyze(unknown)?.path.text == "霷")
  #expect(s2Decoder().analyze(unknown)?.trace.syntaxCompletion == 0)
}

@Test("S2: syntax cannot resurrect unsupplied or pre-pruned candidates; personal source survives")
func s2RetentionBoundary() {
  let input = YukibaReadingInput(generation: 202, syllables: ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"])!
  let target = YukibaS1Target(start: 1, end: 2, text: "碗")!
  let alternatives = ["高", "低", "長", "短", "快", "慢", "新", "舊", "多", "少", "遠", "近"]
  func prepare(_ supply: Bool, _ personal: Bool) -> YukibaS1Preparation {
    YukibaS1LatticeBuilder.prepare(input: input, decoder: s2Decoder(), targets: [target]) { start, end, reading in
      guard end == start + 1 else { return [] }
      if start == 0 { return [YukibaLexicalHit(text: "這", syllables: reading, score: 0, origin: .factory)!] }
      if start == 2 { return [YukibaLexicalHit(text: "湯", syllables: reading, score: 0, origin: .factory)!] }
      var hits = alternatives.map { YukibaLexicalHit(text: $0, syllables: reading, score: 0.5, origin: .factory)! }
      if supply { hits.append(YukibaLexicalHit(text: "碗", syllables: reading, score: 0, origin: personal ? .userDictionary : .factory)!) }
      return hits
    }
  }
  let absent = prepare(false, false), pruned = prepare(true, false), personal = prepare(true, true)
  #expect(absent.targetStatuses == [.notSupplied])
  #expect(pruned.targetStatuses == [.prunedAfterSupply])
  #expect(pruned.lattice?.edges.contains { $0.text == "碗" } == false)
  #expect(pruned.lattice.flatMap { s2Decoder().analyze($0) }?.trace.syntaxCompletion == 0)
  #expect(personal.targetStatuses == [.retained])
  #expect(personal.lattice.flatMap { s2Decoder().analyze($0) }?.path.text == "這碗湯")
  #expect(personal.metrics.explicitPersonalPromotions == 1)
  let raw = s2Graph(input.syllables, [(0, 1, "這", 0), (1, 2, "高", 0.5), (1, 2, "碗", 0), (2, 3, "湯", 0)])
  #expect(s2Decoder().analyze(raw)?.path.text == "這碗湯")
}

@Test func aspectAdverbAndVerbUseSoftSyntaxNotLiteralBans() throws {
  let graph=s2Graph(["ㄧˇ","ㄍㄥ","ㄒㄧㄣ"],[(0,1,"以",0),(0,1,"已",-1),(1,3,"更新",0)])
  let syntax=try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5,aspectVerbBonus:2))
  let weights = try #require(YukibaS1Weights(lexical: 1, ngram: 0, pos: 0))
  let d = try #require(YukibaS1Decoder(syntaxModel: syntax, nativeUnified: true, weights: weights))
  #expect(d.analyze(graph)?.path.text=="已更新")
  let legal=s2Graph(["ㄧˇ","ㄍㄥ","ㄒㄧㄣ"],[(0,1,"以",0),(1,3,"更新",0)])
  #expect(d.analyze(legal)?.path.text=="以更新")
  #expect(syntax.advance(from:.neutral,currentPOS:.adverb,surface:"已").next == .awaitingAspectVerb)
  #expect(syntax.advance(from:.awaitingAspectVerb,currentPOS:.noun,surface:"資料").score==0)
}
