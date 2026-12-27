// 川源輸入法｜雪牙 S1：實際路徑詞級 bigram／可選 POS 多假設的有界 DP。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Detached, pure Swift research decoder. No live Homa/IMK writes, timers,
// private corpus access or P1 memory changes. A nil analysis means abstain
// and preserve the caller's Homa output.

public struct YukibaS1ScoreTrace: Sendable, Equatable {
  public let lexical: Double
  public let signedNgram: Double
  public let posTransition: Double
  /// S2 optional finite syntax completion (zero without explicit opt-in).
  public let syntaxCompletion: Double
  /// S3 optional same-POS category selection preference (off by default).
  public let semanticSelection: Double
  public let glyphContext: Double
  /// Native append-only soft adjustment, separate from lexical probability.
  public let stabilityAdjustment: Double
  public let total: Double
  public let transitionsEvaluated: Int
  public let maximumBoundaryStates: Int
  /// Total retained DP keys over all boundaries, including the initial key.
  public let retainedStates: Int
  /// Exact only WITHIN the supplied (possibly already pruned) lattice.
  public let exactWithinLattice: Bool
}

public struct YukibaS1Analysis: Sendable, Equatable {
  public let path: YukibaDecodedPath
  /// Retain the selected POS hypothesis sequence when POS transitions matter.
  public let chosenPOS: [YukibaS0POS?]
  /// S2 transparent finite state per chosen edge, neutral when disabled.
  public let syntaxStates: [YukibaS2SyntaxState]
  /// S3 semantic hypothesis per chosen edge; empty if not enabled.
  public let chosenSemantic: [YukibaS3SemanticTag?]
  public let trace: YukibaS1ScoreTrace
}

/// Only predecessor features used for *future* scores may be part of a state.
/// With bigrams: previous word. When POS transition scores are enabled, the
/// prior POS must also survive; merging all tags of one word is not exact.
public struct YukibaS1Decoder: YukibaDecoding, Sendable {
  private struct Key: Hashable {
    let previousWord: String?
    let previousPOS: YukibaS0POS?
    /// Only distinguished if finite syntax can influence future scoring.
    let syntaxState: YukibaS2SyntaxState
    /// Only carried while awaiting the immediate nominal head, and only
    /// under the S8.7 opt-in. No lexical identity in the state.
    let pendingClassifier: YukibaS87ClassifierFamily?
    /// A preceding semantic category is distinguished only when enabled.
    let previousSemantic: YukibaS3SemanticTag?
    let glyph: YukibaS7DualDecoder.Context
    // Zero for ordinary routes; nonzero only for active prefix evidence.
    var rejectionState:Int = 0
    var hscmState = YukibaT2PathState()
    var quantityState = YukibaS2QuantityEvidence.State.idle
  }

  public typealias PrefixMemoryTransition = @Sendable (Int,Int,Int,String)->(state:Int,penalty:Double)

  private struct Node {
    let total: Double
    let lexical: Double
    let ngram: Double
    let pos: Double
    let syntax: Double
    let semantic: Double
    let glyph: Double
    let stability: Double
    let edgeIndices: [Int]
    let chosenPOS: [YukibaS0POS?]
    let syntaxStates: [YukibaS2SyntaxState]
    let chosenSemantic: [YukibaS3SemanticTag?]
  }

  private struct PrefixCache {
    let readings:[String]
    let edges:[YukibaCandidateEdge]
    let adjustments:[Double]
    let context:String
    let tables:[[Key:Node]]
    let transitionsByEnd:[Int]
  }

  /// One immutable decoder per short-lived on-device composition scope.
  /// The caller must clear this on focus/source/model/privacy changes.
  /// No retained personal dictionary, manual selection or exact memory.
  public final class NativeIncrementalSession {
    public let decoder:YukibaS1Decoder
    private var cache:PrefixCache?
    public private(set) var reusedTransitions=0
    public init?(decoder:YukibaS1Decoder) {
      guard decoder.nativeUnified else {return nil}
      self.decoder=decoder
    }
    public func clear() {cache=nil;reusedTransitions=0}
    public func analyze(_ lattice:YukibaCandidateLattice, precedingContext:String?=nil,
      appendPrefix:String?=nil) -> YukibaS1Analysis? {
      reusedTransitions=0
      guard !lattice.edges.contains(where:{$0.origin == .userDictionary || $0.origin == .legacyMerged}),
        !lattice.input.containsManualSelection else {clear();return nil}
      return decoder.analyzeImpl(lattice,allowVerifiedPersonalMemory:false,
        precedingContext:precedingContext,appendPrefix:appendPrefix,
        cache:&cache,reused:&reusedTransitions,retainPrefix:true)
    }
  }

  private let languageModel: YukibaS1CountModel?
  private let posModel: YukibaS1POSModel?
  /// S2 remains off unless an explicit finite model is supplied.
  private let syntaxModel: YukibaS2FiniteSyntaxModel?
  /// S3 only acts when the caller explicitly supplies an enabled model.
  private let semanticModel: YukibaS3SemanticModel?
  private let classifierCompatibility: Bool
  private let weights: YukibaS1Weights
  public let hscmWeight: Double
  private let preserveLegacyAspect: Bool
  private let productQuantityEnabled: Bool
  private let glyphDecoder: YukibaS7DualDecoder?
  public let nativeUnified: Bool
  public let maximumStatesPerBoundary: Int
  public let maximumEvaluatedTransitions: Int

  public init?(
    languageModel: YukibaS1CountModel? = nil,
    posModel: YukibaS1POSModel? = nil,
    syntaxModel: YukibaS2FiniteSyntaxModel? = nil,
    semanticModel: YukibaS3SemanticModel? = nil,
    classifierCompatibility: Bool = false,
    nativeUnified: Bool = false,
    glyphDecoder: YukibaS7DualDecoder? = nil,
    weights: YukibaS1Weights,
    maximumStatesPerBoundary: Int = 64,
    maximumEvaluatedTransitions: Int = 8_192,
    hscmWeight: Double = 0,
    preserveLegacyAspect: Bool = false,
    productQuantityEnabled: Bool = false
  ) {
    guard hscmWeight.isFinite, (0...1).contains(hscmWeight),
      (1...512).contains(maximumStatesPerBoundary),
      (1...65_536).contains(maximumEvaluatedTransitions),
      glyphDecoder == nil || (nativeUnified && glyphDecoder?.eligibleForNativeUnified == true),
      !nativeUnified || (weights.lexical == 1 && weights.ngram == 0 &&
        maximumStatesPerBoundary <= 64 && maximumEvaluatedTransitions <= 8192)
    else { return nil }
    self.languageModel = languageModel
    self.posModel = posModel
    self.syntaxModel = syntaxModel
    self.semanticModel = semanticModel
    self.classifierCompatibility = classifierCompatibility
    self.weights = weights
    self.hscmWeight = hscmWeight
    self.preserveLegacyAspect = preserveLegacyAspect
    self.productQuantityEnabled = productQuantityEnabled && nativeUnified && hscmWeight == 0
    self.nativeUnified = nativeUnified
    self.glyphDecoder = glyphDecoder
    self.maximumStatesPerBoundary = maximumStatesPerBoundary
    self.maximumEvaluatedTransitions = maximumEvaluatedTransitions
  }

  private var usesPOS: Bool {
    hscmWeight == 0 && weights.pos > 0 && posModel?.isEnabled == true
  }

  private var usesNgram: Bool { weights.ngram > 0 && languageModel != nil }

  // Explicit research arm: retain only the old, non-overlapping aspect
  // evidence. The existing caller and the replacement arm stay unchanged.
  private var usesAspectOnly: Bool {
    hscmWeight > 0 && preserveLegacyAspect && (syntaxModel?.aspectVerbBonus ?? 0) > 0
  }
  private var usesSyntax: Bool {
    (hscmWeight == 0 || usesAspectOnly) && weights.syntax > 0 && syntaxModel?.isEnabled == true
  }

  private var usesClassifierCompatibility: Bool { hscmWeight == 0 && classifierCompatibility && usesSyntax }

  /// Same scale as the actual syntax trace. No second semantic bonus.
  var classifierRetentionBonus: Double {
    usesClassifierCompatibility && isS8RuleLane
      ? weights.syntax * (syntaxModel?.completedNominalPhraseBonus ?? 0) : 0
  }

  /// Known negative-to-positive S3 transition only. All available old
  /// hypotheses must be unfavorable; unknown or mixed evidence is neutral.
  var supportsSemanticCorrection: Bool { usesClassifierCompatibility && usesSemantic && isS8RuleLane }
  func semanticCorrectionEvidence(oldLeft: String, oldRight: String,
    newLeft: String, newRight: String) -> Double {
    guard supportsSemanticCorrection, let model = semanticModel else { return 0 }
    func tags(_ word: String) -> [YukibaS3SemanticTag] {
      let pos = YukibaS0Lexicon.partsOfSpeech(for: word)
      return model.hypotheses(for: word).filter { pos.isEmpty || pos.contains($0.expectedPOS) }
    }
    let old = tags(oldLeft).flatMap { a in tags(oldRight).map { model.score(previous:a,current:$0) } }
    let new = tags(newLeft).flatMap { a in tags(newRight).map { model.score(previous:a,current:$0) } }
    guard let oldBest = old.max(), oldBest < 0, let newWorst = new.min(), newWorst > 0
    else { return 0 }
    return weights.semantic * (newWorst - oldBest)
  }

  private var usesSemantic: Bool {
    hscmWeight == 0 && weights.semantic > 0 && semanticModel?.isEnabled == true
  }

  /// Shared lexical scale for retention bounds and actual path scoring.
  public func lexicalContribution(for score: Double) -> Double {
    weights.lexical * score
  }

  /// Optimistic positive evidence for retaining a candidate, NOT the
  /// decoded path score. Evaluate N-gram and optional POS contributions
  /// together for each *reachable predecessor word*. A POS multi-hypothesis
  /// may be impossible on the ultimately chosen earlier path; the bound is
  /// intentionally optimistic. The actual DP MUST rescore the chosen path.
  /// Unknown/unclassified words remain eligible for lexical fallback.
  public func positiveRetentionEvidence(
    for word: String, reachablePreviousWords: [String]
  ) -> Double {
    guard (weights.ngram > 0 && languageModel != nil) || usesPOS || usesSemantic || glyphDecoder != nil else {
      return 0
    }
    let currentTags = usesPOS
      ? YukibaS0Lexicon.partsOfSpeech(for: word) : []
    func possibleMeanings(_ surface: String) -> [YukibaS3SemanticTag] {
      guard usesSemantic else { return [] }
      let tags = YukibaS0Lexicon.partsOfSpeech(for: surface)
      return semanticModel!.hypotheses(for: surface).filter {
        tags.isEmpty || tags.contains($0.expectedPOS)
      }
    }
    let currentMeanings = possibleMeanings(word)
    var best = 0.0
    for previous in reachablePreviousWords {
      let ngramEvidence = weights.ngram *
        (languageModel?.signedDelta(previous: previous, current: word) ?? 0)
      var posUpper = 0.0
      if usesPOS && !currentTags.isEmpty {
        for priorTag in YukibaS0Lexicon.partsOfSpeech(for: previous) {
          for tag in currentTags {
            posUpper = max(
              posUpper,
              weights.pos * (posModel?.score(previous: priorTag, current: tag) ?? 0)
            )
          }
        }
      }
      var semanticUpper = 0.0
      if usesSemantic && !currentMeanings.isEmpty {
        for priorMeaning in possibleMeanings(previous) {
          for meaning in currentMeanings {
            semanticUpper = max(
              semanticUpper,
              weights.semantic * semanticModel!.score(previous: priorMeaning, current: meaning)
            )
          }
        }
      }
      // Local predecessor evidence is a retention heuristic, not a full-path bound.
      let glyphUpper = max(0, glyphDecoder?.retentionGain(prefix: previous,
        candidate: word, following: "") ?? 0)
      best = max(best, ngramEvidence + posUpper + semanticUpper + glyphUpper)
    }
    return best
  }

  /// Native retention uses only actual adjacent, source-validated words.
  /// This is a local ranking heuristic, not an exact full-path score or bound.
  /// No gold target, Homa result, or preliminary R2 route is consulted.
  func nativeRetentionEvidence(left: String, word: String, right: String,
    leftIsExternal: Bool = false,
    witnessWidths: (left: Int, candidate: Int, right: Int)? = nil,
    hscmAtoms: (left: [YukibaT2PathState.Atom], candidate: [YukibaT2PathState.Atom], right: [YukibaT2PathState.Atom])? = nil) -> Double? {
    guard nativeUnified, (1...64).contains(word.unicodeScalars.count),
      left.unicodeScalars.count <= 64, right.unicodeScalars.count <= 64
    else { return nil }
    let glyph = glyphDecoder?.retentionGain(prefix: left, candidate: word,
      following: String(right.unicodeScalars.prefix(2))) ?? 0
    if hscmWeight > 0 {
      // The native builder supplies only source-validated adjacent witnesses,
      // with actual syllable widths. External text never becomes HSCM evidence.
      let local = hscmAtoms.map {
        YukibaT2PathState.retentionEvidence(left: leftIsExternal ? [] : $0.left,
          candidate: $0.candidate, right: $0.right)
      } ?? 0
      let aspect = usesAspectOnly && usesSyntax &&
        YukibaS2FiniteSyntaxModel.aspectAdverbs.contains(word) &&
        YukibaS0Lexicon.partsOfSpeech(for: right).contains(.verb)
        ? weights.syntax * (syntaxModel?.aspectVerbBonus ?? 0) : 0
      let score = glyph + hscmWeight * local + aspect
      return score.isFinite ? score : nil
    }
    func tags(_ s: String) -> [YukibaS0POS] {
      YukibaS0Lexicon.partsOfSpeech(for: s)
    }
    func pair(_ a: String, _ b: String) -> Double {
      let ap = tags(a), bp = tags(b)
      let pos = usesPOS ? (ap.flatMap { x in bp.map { y in
        weights.pos * (posModel?.score(previous: x, current: y) ?? 0)
      }}.max() ?? 0) : 0
      guard usesSemantic, let model = semanticModel else { return pos }
      let am = model.hypotheses(for: a).filter { ap.isEmpty || ap.contains($0.expectedPOS) }
      let bm = model.hypotheses(for: b).filter { bp.isEmpty || bp.contains($0.expectedPOS) }
      let semantic = am.flatMap { x in bm.map { y in
        weights.semantic * model.score(previous: x, current: y)
      }}.max() ?? 0
      return pos + semantic
    }
    var leftScore = leftIsExternal ? 0 : pair(left, word)
    var rightScore = pair(word, right)
    if usesSyntax, let syntax = syntaxModel, syntax.aspectVerbBonus > 0 {
      // Match the existing final-path aspect transition in either direction.
      // Only real adjacent lattice witnesses count; host text never seeds
      // syntax. A local hypothesis earns at most one aspect completion.
      if YukibaS2FiniteSyntaxModel.aspectAdverbs.contains(word),
        tags(word).contains(.adverb), tags(right).contains(.verb) {
        rightScore += weights.syntax * syntax.aspectVerbBonus
      } else if !leftIsExternal, YukibaS2FiniteSyntaxModel.aspectAdverbs.contains(left),
        tags(left).contains(.adverb), tags(word).contains(.verb) {
        leftScore += weights.syntax * syntax.aspectVerbBonus
      }
    }
    // Only a witnessed DET/NUM CLF N frame earns this syntax signal.
    // Keep external or guessed prefixes out of this local retention evidence.
    if !leftIsExternal, usesClassifierCompatibility,
      tags(left).contains(where: { tag in
        tag == .determiner || (tag == .numeral && syntaxModel?.standaloneNumeralEnabled == true)
      }),
      tags(word).contains(.classifier), tags(right).contains(.noun),
      let family = YukibaS87ClassifierCompatibility.family(for: word, pos: .classifier),
      YukibaS87ClassifierCompatibility.relation(classifier: family, head: right, pos: .noun) == .compatible {
      let syntax = weights.syntax * (syntaxModel?.completedNominalPhraseBonus ?? 0)
      // Alternative evidence, not a second positive semantic reward.
      rightScore = max(rightScore, syntax)
    }
    // Retention uses the same quantity transition and actual edge widths
    // as final scoring. At boundary zero discard only the external left
    // witness, not the source-validated candidate/right pair.
    // Never infer a syllable width from a word's written length.
    let quantity: Double
    if productQuantityEnabled, let widths = witnessWidths {
      quantity = weights.syntax * YukibaS2QuantityEvidence.retention(
        left: (leftIsExternal ? "" : left, leftIsExternal ? 0 : widths.left),
        word: (word, widths.candidate), right: (right, widths.right))
    } else {
      quantity = 0
    }
    // Avoid adding the same nominal bonus twice; the final DP still scores
    // only the chosen path and retains all normal lexical/manual guarantees.
    let base = leftScore + rightScore
    let score = glyph + (quantity > 0 ? max(base, quantity) : base)
    return score.isFinite ? score : nil
  }

  /// S8 coordination only combines decisions, not incomparable scores.
  /// Exclude word n-gram so the rule lane does not double count S7 statistics.
  var isS8RuleLane: Bool {
    !nativeUnified && weights.lexical == 1 && !usesNgram && (usesPOS || usesSyntax || usesSemantic) &&
      maximumStatesPerBoundary <= 64 && maximumEvaluatedTransitions <= 8192
  }

  /// Re-evaluate one existing complete path with the SAME rule hypotheses
  /// and weights. Fixing the edges does not fix POS/semantic hypotheses.
  func scoreExistingPath(_ path: YukibaDecodedPath,
    on lattice: YukibaCandidateLattice) -> YukibaS1Analysis? {
    guard isS8RuleLane, path.isComplete(on:lattice) else { return nil }
    let byID=Dictionary(uniqueKeysWithValues:lattice.edges.map{($0.id,$0)})
    let edges=path.edgeIDs.compactMap{byID[$0]}
    guard edges.count==path.edgeIDs.count,
      let fixed=YukibaCandidateLattice(input:lattice.input,edges:edges),
      let result=analyze(fixed),result.path.edgeIDs==path.edgeIDs else { return nil }
    return result
  }

  public func decode(_ lattice: YukibaCandidateLattice) -> YukibaDecodedPath? {
    analyze(lattice)?.path
  }

  /// Stable, source-edge-first ties; POS tags break only the otherwise
  /// identical edge sequence. Dictionary iteration order cannot change ties.
  private static func isBetter(_ candidate: Node, than old: Node) -> Bool {
    if candidate.total != old.total { return candidate.total > old.total }
    if candidate.edgeIndices != old.edgeIndices {
      return candidate.edgeIndices.lexicographicallyPrecedes(old.edgeIndices)
    }
    if candidate.chosenPOS != old.chosenPOS {
      return candidate.chosenPOS.map { $0?.rawValue ?? "" }
        .lexicographicallyPrecedes(old.chosenPOS.map { $0?.rawValue ?? "" })
    }
    if candidate.syntaxStates != old.syntaxStates {
      return candidate.syntaxStates.map(\.rawValue)
        .lexicographicallyPrecedes(old.syntaxStates.map(\.rawValue))
    }
    return candidate.chosenSemantic.map { $0?.rawValue ?? "" }
      .lexicographicallyPrecedes(old.chosenSemantic.map { $0?.rawValue ?? "" })
  }

  public func analyze(_ lattice: YukibaCandidateLattice) -> YukibaS1Analysis? {
    analyze(lattice,allowVerifiedPersonalMemory:false)
  }

  // Soft, segmentation-independent display stability. Leave the previous
  // final two syllables completely free; stronger new language evidence
  // can change any older unconfirmed character. No candidate is fabricated.
  private static func appendAdjustment(edge:YukibaCandidateEdge, prefix:[Character]) -> Double {
    let protectedEnd=max(0,prefix.count-2)
    guard edge.start<protectedEnd,edge.text.count==edge.end-edge.start else {return 0}
    let chars=Array(edge.text)
    var changed=0
    for pos in edge.start..<min(edge.end,protectedEnd) where chars[pos-edge.start] != prefix[pos] {
      changed+=1
    }
    return -0.08 * Double(changed)
  }

  public func analyze(_ lattice: YukibaCandidateLattice, allowVerifiedPersonalMemory: Bool,
    precedingContext: String? = nil, appendPrefix: String? = nil,
    prefixMemoryTransition:PrefixMemoryTransition?=nil) -> YukibaS1Analysis? {
    var cache:PrefixCache?
    var reused=0
    return analyzeImpl(lattice,allowVerifiedPersonalMemory:allowVerifiedPersonalMemory,
      precedingContext:precedingContext,appendPrefix:appendPrefix,cache:&cache,reused:&reused,retainPrefix:false,
      prefixMemoryTransition:prefixMemoryTransition)
  }

  private struct EdgeOption {
    let tag: YukibaS0POS?
    let meanings: [YukibaS3SemanticTag?]
  }

  private func edgeOptions(_ edge: YukibaCandidateEdge) -> [EdgeOption] {
    let possiblePOS: [YukibaS0POS?] = (usesPOS || usesSyntax || usesSemantic)
      ? {
          let tags = YukibaS0Lexicon.partsOfSpeech(for: edge.text)
          return tags.isEmpty ? [nil] : tags.map { Optional($0) }
        }()
      : [nil]

    let semanticMeanings = usesSemantic
      ? semanticModel!.hypotheses(for: edge.text) : []

    return possiblePOS.map { tag in
      // Do not attach a classifier meaning to a determiner (本) or
      // a noun meaning to a verb hypothesis of the same surface.
      // The coarse POS is still optional for an unannotated word.
      let compatibleMeanings = semanticMeanings.filter {
        tag == nil || $0.expectedPOS == tag
      }
      let possibleSemantic: [YukibaS3SemanticTag?] = usesSemantic
        ? (compatibleMeanings.isEmpty
            ? [nil] : compatibleMeanings.map { Optional($0) })
        : [nil]

      return EdgeOption(tag: tag, meanings: possibleSemantic)
    }
  }

  // One scoring kernel for exact DP and bounded research search. The caller
  // owns budget accounting and state retention; no reference label enters it.
  private func expandTransition(key: Key, prefix: Node, edge: YukibaCandidateEdge,
    index: Int, options: [EdgeOption]? = nil, adjustment: Double,hscmAtoms:[YukibaT2PathState.Atom]?=nil,
    prefixMemoryTransition:PrefixMemoryTransition?=nil, consume: () -> Bool,
    emit: (Key, Node) -> Bool) -> Bool {
    let rejection = prefixMemoryTransition?(key.rejectionState,edge.start,edge.end,edge.text) ?? (state:0,penalty:0)
    // Match the product's signed short-memory unit (4); a prefix charges only the incremental penalty.
    guard rejection.penalty.isFinite,rejection.penalty<=0,rejection.penalty>=(-4) else {return false}
    let glyphStep = glyphDecoder?.step(edge.text, key.glyph)
    let glyph = prefix.glyph + (glyphStep?.1 ?? 0)
    let hscm = hscmAtoms.map { key.hscmState.advancing($0) }
    // Lexical and n-gram components are defined in the same additive
    // score space, with the signed delta from the ACTUAL prior word.
    let lmContribution = usesNgram ? weights.ngram *
      (languageModel?.signedDelta(previous: key.previousWord, current: edge.text) ?? 0) : 0
    for option in options ?? edgeOptions(edge) {
      let tag = option.tag
      let posContribution = usesPOS
        ? weights.pos * (posModel?.score(previous: key.previousPOS, current: tag) ?? 0)
        : 0
      let originalStep = usesSyntax
        ? syntaxModel!.advance(from: key.syntaxState, currentPOS: tag,surface:edge.text)
        : YukibaS2SyntaxStep(next: .neutral, score: 0)
      // Only the non-overlapping old aspect transition survives in this arm.
      // Do not carry nominal-prefix states or duplicate their completion score.
      let baseStep = usesAspectOnly && originalStep.next != .awaitingAspectVerb
        ? YukibaS2SyntaxStep(next: .neutral,
            score: key.syntaxState == .awaitingAspectVerb ? originalStep.score : 0)
        : originalStep
      let step: YukibaS2SyntaxStep
      let pendingClassifier: YukibaS87ClassifierFamily?
      if usesClassifierCompatibility {
        let result = YukibaS87ClassifierCompatibility.refine(
          baseStep: baseStep, previousState: key.syntaxState,
          previousFamily: key.pendingClassifier, currentPOS: tag,
          surface: edge.text
        )
        step = result.step
        pendingClassifier = result.pendingFamily
      } else {
        step = baseStep
        pendingClassifier = nil
      }

      let quantity:YukibaS2QuantityEvidence.Step = productQuantityEnabled
        ? YukibaS2QuantityEvidence.advance(key.quantityState,surface:edge.text,tag:tag,width:edge.end-edge.start)
        : .init(state:.idle,action:0,nominal:0)
      for meaning in option.meanings {
        guard consume() else { return false }

        // Only the ACTUAL predecessor semantic hypothesis can affect
        // this edge. Candidate-retention optimism never leaks here.
        let semanticContribution = usesSemantic
          ? weights.semantic * semanticModel!.score(
              previous: key.previousSemantic, current: meaning
            ) : 0
        let lexical = prefix.lexical + lexicalContribution(for: edge.lexicalScore+rejection.penalty)
        let ngram = prefix.ngram + lmContribution
        let pos = prefix.pos + posContribution
        // HSCM replaces the old POS/S2/S3 lane in explicit trials except
        // optional non-overlapping aspect evidence; both report in syntaxCompletion.
        let syntax = prefix.syntax + weights.syntax * (max(step.score,quantity.nominal)+quantity.action) + hscmWeight * (hscm?.score ?? 0)
        // Avoid rewarding the same positive classifier/head evidence twice.
        let overlap = nativeUnified && ((key.pendingClassifier != nil && step.score > 0) || quantity.nominal > 0)
        let semantic = prefix.semantic + (overlap ? min(0, semanticContribution) : semanticContribution)
        let stability=prefix.stability+adjustment
        let total = lexical + ngram + pos + syntax + semantic + glyph + stability
        // Overflow of ANY reachable path fails the entire analysis;
        // silently skipping it would break exact-within-lattice claims.
        guard lexical.isFinite && ngram.isFinite && pos.isFinite &&
          syntax.isFinite && semantic.isFinite && glyph.isFinite && total.isFinite else {
          return false
        }

        let nextKey = Key(
          previousWord: usesNgram ? edge.text : nil,
          previousPOS: usesPOS ? tag : nil,
          syntaxState: usesSyntax ? step.next : .neutral,
          pendingClassifier: pendingClassifier,
          previousSemantic: usesSemantic ? semanticModel!.futureState(for: meaning) : nil,
          glyph: glyphStep?.0 ?? .init(),
          rejectionState:rejection.state,
          hscmState:hscm?.state ?? .init(),
          quantityState:quantity.state
        )
        let candidate = Node(
          total: total, lexical: lexical, ngram: ngram, pos: pos,
          syntax: syntax, semantic: semantic, glyph: glyph, stability:stability,
          edgeIndices: prefix.edgeIndices + [index],
          chosenPOS: prefix.chosenPOS + [(usesPOS || usesSyntax || usesSemantic) ? tag : nil],
          syntaxStates: usesSyntax
            ? prefix.syntaxStates + [step.next] : [],
          chosenSemantic: usesSemantic
            ? prefix.chosenSemantic + [meaning] : []
        )
        guard emit(nextKey, candidate) else { return false }
      }
    }
    return true
  }

  #if !SENGEN_MINIMAL_PUBLIC_ENGINE
  /// Research only: incremental state search on an audited public raw or
  /// retained lattice. Reuses the exact scoring kernel, not prefix replays.
  /// Default retains one best path per future-equivalent state. Diversity
  /// mode retains up to two distinct edge paths per state; neither is a
  /// general neural N-best list.
  public struct ResearchStateResult: Sendable, Equatable {
    public let paths: [YukibaDecodedPath]
    public let transitions: Int
    public let merged: Int
    public let pruned: Int
    public let budgetPruned: Int
    public let peakStates: Int
    public let budgetExhausted: Bool
  }

  public func researchStateBeam(_ lattice: YukibaCandidateLattice,
    width: Int = 16, transitionLimit: Int = 8192, diversity: Bool = false,
    precedingContext: String? = nil, appendPrefix: String? = nil) -> ResearchStateResult? {
    let n = lattice.input.syllables.count
    guard nativeUnified, (1...32).contains(n), !lattice.input.containsManualSelection,
      lattice.edges.count <= 4096, lattice.edges.allSatisfy({
        ($0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental) &&
        $0.end - $0.start <= 10 && $0.text.count == $0.end - $0.start &&
        $0.text.unicodeScalars.count <= 64
      }) else { return nil }
    let previous = (appendPrefix?.count ?? 0) < n ? Array(appendPrefix ?? "") : []
    let adjustments = lattice.edges.map { Self.appendAdjustment(edge:$0,prefix:previous) }
    let hscmAtoms = hscmWeight > 0 ? lattice.edges.map { YukibaT2PathState.atoms($0.text,width:$0.end-$0.start) } : []
    let empty = Node(total:0,lexical:0,ngram:0,pos:0,syntax:0,semantic:0,glyph:0,stability:0,
      edgeIndices:[],chosenPOS:[],syntaxStates:[],chosenSemantic:[])
    let key = Key(previousWord:nil,previousPOS:nil,syntaxState:.neutral,pendingClassifier:nil,
      previousSemantic:nil,glyph:glyphDecoder?.step(
        String((precedingContext ?? "").unicodeScalars.suffix(2)),.init()).0 ?? .init())
    let spans = lattice.edges.map { (start:$0.start,end:$0.end) }
    let advance: (Key,Node,Int,Int) -> YukibaS88StateBeam.Expansion<Key,Node> = {
      state,prefix,index,remaining in
        var candidates = [(Key,Node)]()
        var consumed = 0
        var exhausted = false
        let ok = expandTransition(key:state,prefix:prefix,edge:lattice.edges[index],index:index,
          adjustment:adjustments[index],hscmAtoms:hscmWeight > 0 ? hscmAtoms[index] : nil,consume:{
            guard consumed < remaining else { exhausted = true; return false }
            consumed += 1
            return true
          },emit:{ next,node in
            candidates.append((next,node))
            return true
          })
        guard ok else { return exhausted ? .budget : .invalid }
        return .states(candidates)

    }
    let winners: [Node]
    let transitions: Int, merged: Int, pruned: Int, budgetPruned: Int, peakStates: Int
    let exhausted: Bool
    if diversity {
      guard let result = YukibaS88DiverseBeam.search(length:n,spans:spans,
        width:width,limit:transitionLimit,initial:(key,empty),better:Self.isBetter,
        path:{ $0.edgeIndices },surface:{
          $0.edgeIndices.map { lattice.edges[$0].text }.joined()
        },advance:advance) else { return nil }
      (winners,transitions,merged,pruned,budgetPruned,peakStates,exhausted) =
        (result.winners,result.transitions,result.merged,result.pruned,result.budgetPruned,
         result.peakStates,result.budgetExhausted)
    } else {
      guard let result = YukibaS88StateBeam.search(length:n,spans:spans,
        width:width,limit:transitionLimit,initial:(key,empty),better:Self.isBetter,
        advance:advance) else { return nil }
      (winners,transitions,merged,pruned,budgetPruned,peakStates,exhausted) =
        (result.winners,result.transitions,result.merged,result.pruned,0,
         result.peakStates,result.budgetExhausted)
    }
    var paths = [YukibaDecodedPath]()
    for winner in winners {
      let edges = winner.edgeIndices.map { lattice.edges[$0] }
      guard let path = YukibaDecodedPath(generation:lattice.input.generation,
        edgeIDs:edges.map(\.id),text:edges.map(\.text).joined(),score:winner.total),
        path.isComplete(on:lattice) else { return nil }
      paths.append(path)
    }
    return ResearchStateResult(paths:paths,transitions:transitions,merged:merged,
      pruned:pruned,budgetPruned:budgetPruned,peakStates:peakStates,budgetExhausted:exhausted)
  }

  #endif

  private func analyzeImpl(_ lattice:YukibaCandidateLattice, allowVerifiedPersonalMemory:Bool,
    precedingContext:String?, appendPrefix:String?,cache:inout PrefixCache?,
    reused:inout Int,retainPrefix:Bool,prefixMemoryTransition:PrefixMemoryTransition?=nil) -> YukibaS1Analysis? {
    let prior=cache
    cache=nil
    reused=0
    let n = lattice.input.syllables.count
    guard !lattice.input.containsManualSelection,
      (1...(nativeUnified ? YukibaS1LatticeBuilder.maximumNativeInputSyllables : YukibaR1LatticeBuilder.maximumInputSyllables)).contains(n),
      lattice.edges.count <= YukibaR1LatticeBuilder.maximumTotalEdges,
      !nativeUnified || !lattice.edges.contains(where: {
        ($0.origin == .userDictionary && !allowVerifiedPersonalMemory) || $0.origin == .legacyMerged || $0.text.unicodeScalars.count > 64
      })
    else { return nil }

    var outgoing = Array(repeating: [Int](), count: n)
    for (index, edge) in lattice.edges.enumerated() {
      guard edge.start < n, edge.end <= n, edge.end > edge.start,
        edge.lexicalScore.isFinite else { return nil }
      outgoing[edge.start].append(index)
    }
    let previous = nativeUnified && (appendPrefix?.count ?? 0) < n ? Array(appendPrefix ?? "") : []
    let adjustments=lattice.edges.map{Self.appendAdjustment(edge:$0,prefix:previous)}
    let hscmAtoms = hscmWeight > 0 ? lattice.edges.map { YukibaT2PathState.atoms($0.text,width:$0.end-$0.start) } : []
    let context=String((precedingContext ?? "").unicodeScalars.suffix(2))
    let empty = Node(
      total: 0, lexical: 0, ngram: 0, pos: 0, syntax: 0, semantic: 0, glyph: 0, stability:0,
      edgeIndices: [], chosenPOS: [], syntaxStates: [], chosenSemantic: []
    )
    var tables = Array(repeating: [Key: Node](), count: n + 1)
    tables[0][Key(
      previousWord: nil, previousPOS: nil, syntaxState: .neutral,
      pendingClassifier: nil, previousSemantic: nil,
      glyph: nativeUnified ? (glyphDecoder?.step(String((precedingContext ?? "").unicodeScalars.suffix(2)),.init()).0 ?? .init()) : .init()
    )] = empty

    var transitions = 0
    var peakStates = 1
    var byEnd=Array(repeating:0,count:n+1)
    var cut=0
    func ordered(_ edges:[YukibaCandidateEdge])->Bool {
      zip(edges,edges.dropFirst()).allSatisfy{$0.0.start <= $0.1.start}
    }
    if retainPrefix,prefixMemoryTransition==nil,let prior,prior.context.unicodeScalars.elementsEqual(context.unicodeScalars),
      lattice.input.syllables.starts(with:prior.readings),
      ordered(prior.edges),ordered(lattice.edges) {
      // Only byte-equivalent retained edges at the same index, including
      // their soft adjustment, may contribute to a reusable boundary.
      var common=0
      while common<min(prior.edges.count,lattice.edges.count),
        prior.edges[common]==lattice.edges[common],
        prior.edges[common].text.unicodeScalars.elementsEqual(lattice.edges[common].text.unicodeScalars),
        prior.adjustments[common]==adjustments[common] {common+=1}
      cut=min(prior.readings.count,n)
      if common<prior.edges.count {cut=min(cut,prior.edges[common].start)}
      if common<lattice.edges.count {cut=min(cut,lattice.edges[common].start)}
      if cut>0 {
        for boundary in 0...cut {
          tables[boundary]=prior.tables[boundary]
          byEnd[boundary]=prior.transitionsByEnd[boundary]
          peakStates=max(peakStates,tables[boundary].count)
        }
        transitions=byEnd.reduce(0,+)
        reused=transitions
      }
    }

    for start in 0..<n {
      // Share only edge-local hypotheses across prefixes at this boundary.
      // Syntax, quantity and semantic scores still depend on the predecessor.
      let shared: [[EdgeOption]] = tables[start].count > 1 ? outgoing[start].map { index in
        let edge = lattice.edges[index]
        return edge.end > cut ? edgeOptions(edge) : []
      } : []
      for (key, prefix) in tables[start] {
        for (offset, index) in outgoing[start].enumerated() {
          let edge = lattice.edges[index]
          // Prefix tables already contain ALL paths ending within cut.
          // Recompute every crossing edge, including those starting before
          // cut, so newly legal multi-syllable words are never hard locked.
          if edge.end<=cut {continue}
          guard expandTransition(key:key, prefix:prefix, edge:edge, index:index,
            options: shared.isEmpty ? nil : shared[offset],
            adjustment:adjustments[index],hscmAtoms:hscmWeight > 0 ? hscmAtoms[index] : nil,
            prefixMemoryTransition:prefixMemoryTransition, consume: {
              transitions += 1
              byEnd[edge.end] += 1
              return transitions <= maximumEvaluatedTransitions
            }, emit: { nextKey, candidate in
              if let old = tables[edge.end][nextKey] {
                if Self.isBetter(candidate, than: old) {
                  tables[edge.end][nextKey] = candidate
                }
              } else {
                // No silent beam-pruning of future-unequal semantic states.
                guard tables[edge.end].count < maximumStatesPerBoundary else {
                  return false
                }
                tables[edge.end][nextKey] = candidate
                peakStates = max(peakStates, tables[edge.end].count)
              }
              return true
            }) else { return nil }
        }
      }
    }

    guard let winner = tables[n].values.reduce(nil as Node?, { best, item in
      guard let best else { return item }
      return Self.isBetter(item, than: best) ? item : best
    }), !winner.edgeIndices.isEmpty else { return nil }

    let pathEdges = winner.edgeIndices.map { lattice.edges[$0] }
    guard let path = YukibaDecodedPath(
      generation: lattice.input.generation,
      edgeIDs: pathEdges.map(\.id),
      text: pathEdges.map(\.text).joined(),
      score: winner.total
    ), path.isComplete(on: lattice) else { return nil }

    // Bound the additional checkpoint memory; never relax the full DP caps.
    if retainPrefix,prefixMemoryTransition==nil,tables.reduce(0,{$0+$1.count})<=512 {
      cache=PrefixCache(readings:lattice.input.syllables,edges:lattice.edges,adjustments:adjustments,
        context:context,tables:tables,transitionsByEnd:byEnd)
    }
    return YukibaS1Analysis(
      path: path,
      chosenPOS: winner.chosenPOS,
      syntaxStates: winner.syntaxStates,
      chosenSemantic: winner.chosenSemantic,
      trace: YukibaS1ScoreTrace(
        lexical: winner.lexical,
        signedNgram: winner.ngram,
        posTransition: winner.pos,
        syntaxCompletion: winner.syntax,
        semanticSelection: winner.semantic,
        glyphContext: winner.glyph,
        stabilityAdjustment: winner.stability,
        total: winner.total,
        transitionsEvaluated: transitions,
        maximumBoundaryStates: peakStates,
        retainedStates: tables.reduce(0) { $0 + $1.count },
        exactWithinLattice: true
      )
    )
  }
}

/// Only an explicit research switch may return a proposal. The default
/// returns Homa without even evaluating the candidate lattice.
public enum YukibaS1Shadow {
  public static func inspect(
    lattice: YukibaCandidateLattice?,
    decoder: YukibaS1Decoder,
    mode: YukibaR0Mode = .homaOnly
  ) -> (route: YukibaR0Route, analysis: YukibaS1Analysis?) {
    guard mode == .experimentalShadow, let lattice,
      !lattice.input.containsManualSelection,
      let analysis = decoder.analyze(lattice)
    else { return (.homa, nil) }
    let route = YukibaR0Router.route(
      input: lattice.input, lattice: lattice,
      proposed: analysis.path, mode: mode
    )
    return route == .shadowEligible
      ? (.shadowEligible, analysis) : (.homa, nil)
  }
}
