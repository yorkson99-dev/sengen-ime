// 川源輸入法｜雪牙 R1：只讀取已存在的 LXFacade／教育部詞庫。
// SPDX-License-Identifier: MulanPSL-2.0
import SengenComposition
import LexiconAssembly
import YukibaEngine

/// Explicitly-constructed offline bridge; the macOS IME does not depend on
/// this package. It does NOT instantiate another factory or load MOE assets.
/// Callers must provide the already-configured and initialized LXFacade.
@MainActor
public struct YukibaExistingLexiconBridge {
  private let facade: LXAssembly.LXFacade

  public init(facade: LXAssembly.LXFacade) {
    self.facade = facade
  }

  /// Capture existing candidate readings with their effective scores.
  /// R0/R1 never re-rank the P1 memory, write back to the user dictionary,
  /// or generate unknown heteronym pronunciations.
  /// Pure diagnostic mode: no lookup at all in the default Homa-only mode.
  /// The caller receives a *proposal*, never committed text or a P1 memory
  /// update. Inactive/invalid/manual-selection requests fail closed to Homa.
  public func inspect(
    for input: YukibaReadingInput,
    mode: YukibaR0Mode = .homaOnly
  ) -> (route: YukibaR0Route, proposal: YukibaDecodedPath?) {
    guard mode == .experimentalShadow,
      !input.containsManualSelection, !input.syllables.isEmpty
    else { return (.homa, nil) }
    return YukibaR2Shadow.inspect(lattice: snapshot(for: input), mode: mode)
  }

  /// R4 supplies the lexicon revision from the *same* LXFacade used by the
  /// live candidate query, never from an external guessed counter.
  /// Async data loading or an active P4 trial context blocks reuse entirely.
  /// Only offline diagnostics; no input-client commit or P1 memory writes.
  public func inspectIncrementally(
    session: inout YukibaR3Session,
    input: YukibaReadingInput,
    cursorSyllableOffset: Int,
    mode: YukibaR0Mode = .homaOnly,
    strategy: YukibaR3IncrementalStrategy = .legacyRebuild
  ) -> YukibaR3Result {
    guard facade.sengenYukibaAllowsIncrementalResearch else {
      session.reset()
      return session.inspect(
        input: input, cursorSyllableOffset: cursorSyllableOffset,
        lexiconRevision: 0, mode: .homaOnly
      ) { _ in [] }
    }
    let revision = facade.sengenYukibaReadOnlyRevision
    let candidate = session.inspect(
      input: input,
      cursorSyllableOffset: cursorSyllableOffset,
      lexiconRevision: revision,
      mode: mode, strategy: strategy
    ) { syllables in
      lexicalHits(for: syllables)
    }
    // Defensive safeguard: no proposal can outlive a source revision change
    // that happened during the candidate snapshot.
    guard facade.sengenYukibaAllowsIncrementalResearch,
      facade.sengenYukibaReadOnlyRevision == revision else {
      session.reset()
      return session.inspect(
        input: input, cursorSyllableOffset: cursorSyllableOffset,
        lexiconRevision: 0, mode: .homaOnly
      ) { _ in [] }
    }
    return candidate
  }

  public func snapshot(for input: YukibaReadingInput) -> YukibaCandidateLattice? {
    YukibaR1LatticeBuilder.build(input: input) { syllables in
      lexicalHits(for: syllables)
    }
  }

  /// S0: optionally annotate already-validated R1 candidates using the
  /// original compact project POS inventory. Research-only, never alters
  /// candidate weights/order, R2 decisions, Homa or the input client.
  public func annotatedS0Snapshot(
    for input: YukibaReadingInput
  ) -> [YukibaS0AnnotatedEdge]? {
    guard !input.containsManualSelection, facade.sengenYukibaAllowsIncrementalResearch
    else { return nil }
    let revision = facade.sengenYukibaReadOnlyRevision
    guard let lattice = snapshot(for: input), facade.sengenYukibaAllowsIncrementalResearch,
      facade.sengenYukibaReadOnlyRevision == revision else { return nil }
    return YukibaS0Lexicon.annotate(lattice)
  }

  /// S1: paired candidate retention and actual-path scoring on the SAME
  /// isolated supplier snapshot. Only an explicit experimental request
  /// performs lookup; the default remains Homa with zero research work.
  /// Never commits a proposal or writes P1 personal learning.
  public func inspectS1(
    for input: YukibaReadingInput,
    decoder: YukibaS1Decoder,
    mode: YukibaR0Mode = .homaOnly
  ) -> (
    route: YukibaR0Route,
    analysis: YukibaS1Analysis?,
    metrics: YukibaS1PreparationMetrics?
  ) {
    guard mode == .experimentalShadow,
      !input.containsManualSelection,
      facade.sengenYukibaAllowsIncrementalResearch else {
      return (.homa, nil, nil)
    }
    let revision = facade.sengenYukibaReadOnlyRevision
    let prepared = YukibaS1LatticeBuilder.prepare(input: input, decoder: decoder) {
      _, _, syllables in lexicalHits(for: syllables)
    }
    // Even valid scores from a previous lexicon revision must not escape.
    guard facade.sengenYukibaAllowsIncrementalResearch,
      facade.sengenYukibaReadOnlyRevision == revision,
      prepared.failure == .none, let lattice = prepared.lattice else {
      return (.homa, nil, prepared.metrics)
    }
    let inspected = YukibaS1Shadow.inspect(
      lattice: lattice, decoder: decoder, mode: mode
    )
    return (inspected.route, inspected.analysis, prepared.metrics)
  }

  /// S8: a single audited raw-supplier snapshot for independent shadow
  /// decoders. Default Homa-only mode performs no candidate lookup.
  /// No proposal is applied to Homa, IMK, or selection memory here.
  public func inspectS8(
    for input: YukibaReadingInput, mode: YukibaR0Mode = .homaOnly,
    syntaxSemantic: YukibaS1Decoder? = nil, glyph: YukibaS7DualDecoder? = nil,
    diagnosticTarget: String? = nil, classifierRuleLed: Bool = false
  ) -> YukibaS8Inspection? {
    guard mode == .experimentalShadow, !input.containsManualSelection,
      facade.sengenYukibaAllowsIncrementalResearch,
      !facade.config.fetchSuggestionsFromPerceptionOverrideModel else { return nil }
    let revision = facade.sengenYukibaReadOnlyRevision
    let result = YukibaS8Inspector.inspect(input:input,mode:mode,
      syntaxSemantic:syntaxSemantic,glyph:glyph,diagnosticTarget:diagnosticTarget,
      classifierRuleLed:classifierRuleLed) { readings in
      auditedHits(for:readings)
    }
    guard facade.sengenYukibaAllowsIncrementalResearch,
      facade.sengenYukibaReadOnlyRevision==revision else { return nil }
    return result
  }

  /// Cross-edit reuse is restricted to stable, explicitly nonpersonal sources.
  /// Other eligible sources are rebuilt each request; dynamic POM is rejected.
  public func inspectS8Incrementally(session: inout YukibaS8RawSession,
    input: YukibaReadingInput, cursor: Int, mode: YukibaR0Mode = .homaOnly,
    syntaxSemantic: YukibaS1Decoder? = nil, glyph: YukibaS7DualDecoder? = nil
  ) -> YukibaS8CacheResult? {
    guard mode == .experimentalShadow, facade.sengenYukibaAllowsIncrementalResearch,
      !facade.config.fetchSuggestionsFromPerceptionOverrideModel else {
      session.reset(); return nil
    }
    let revision=facade.sengenYukibaReadOnlyRevision
    let reuse=facade.config.bypassUserPhrasesData &&
      facade.lxQuerier.mountedGramSuppliers.isEmpty
    let result=session.inspect(input:input,cursor:cursor,revision:revision,
      mode:mode,reuseAllowed:reuse,syntaxSemantic:syntaxSemantic,glyph:glyph) {
      auditedHits(for:$0)
    }
    guard facade.sengenYukibaAllowsIncrementalResearch,
      facade.sengenYukibaReadOnlyRevision==revision else { session.reset(); return nil }
    return result
  }

  #if SENGEN_YUKIBA_RUNTIME
  /// Main-actor live trial capture only. The App copies one bounded span
  /// at a time after marked-text delivery; no facade is sent to a worker.
  public func captureS8LiveSpan(_ readings:[String]) -> [YukibaLexicalHit]? {
    guard facade.sengenYukibaAllowsLiveShadow else {return nil}
    return auditedHits(for:readings,liveShadow:true)
  }
  /// Convert only a batch proven public by the ordinary Homa supplier.
  /// Same conversion and candidate validation as independent audit.
  public func convertS8SharedPublic(_ audited:[(gram:SengenComposition.Gram,origin:SengenYukibaAuditedOrigin)],
    readings:[String]) -> [YukibaLexicalHit]? {
    guard facade.sengenYukibaAllowsLiveShadow,
      audited.allSatisfy({ $0.origin == .factory || $0.origin == .moe || $0.origin == .supplemental })
    else { return nil }
    return auditedHits(audited, readings: readings)
  }
  #endif

  private func auditedHits(for readings:[String],liveShadow:Bool=false) -> [YukibaLexicalHit]? {
    guard let audited=facade.sengenYukibaAuditedCandidates(readings:readings,liveShadow:liveShadow) else { return nil }
    return auditedHits(audited, readings: readings)
  }

  private func auditedHits(_ audited:[(gram:SengenComposition.Gram,origin:SengenYukibaAuditedOrigin)],
    readings:[String]) -> [YukibaLexicalHit]? {
      var hits=[YukibaLexicalHit]()
      for item in audited where item.gram.keyArray == readings {
        let origin: YukibaLexiconOrigin
        switch item.origin {
        case .factory: origin = .factory
        case .moe: origin = .moeConcised
        case .supplemental: origin = .supplemental
        case .personal: origin = .userDictionary
        case .unresolved: origin = .legacyMerged
        }
        guard let hit=YukibaLexicalHit(text:item.gram.current,syllables:item.gram.keyArray,
          score:item.gram.probability,origin:origin) else { return nil }
        hits.append(hit)
      }
      return hits
  }

  /// The same source translation is used for both full and incremental
  /// queries; no duplication or alternative dictionary parsing.
  private func lexicalHits(for syllables: [String]) -> [YukibaLexicalHit] {
    let moe = SengenMoeLexicon.unigrams(readings: syllables)
    return facade.sengenYukibaReadOnlyCandidates(readings: syllables).compactMap { gram in
      guard gram.keyArray == syllables, gram.probability.isFinite else { return nil }
      let matchesMoe = moe.contains {
        $0.keyArray == syllables && $0.current == gram.current
          && $0.probability == gram.probability
      }
      // When another source overrides this exact word/reading pair, the
      // origin must be reported as merged rather than falsely claiming MOE.
      let origin: YukibaLexiconOrigin = matchesMoe ? .moeConcised : .legacyMerged
      return YukibaLexicalHit(
        text: gram.current, syllables: gram.keyArray,
        score: gram.probability, origin: origin
      )
    }
  }
}
