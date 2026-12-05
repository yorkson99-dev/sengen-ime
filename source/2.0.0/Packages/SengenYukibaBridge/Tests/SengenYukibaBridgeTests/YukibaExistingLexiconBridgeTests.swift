// 川源輸入法｜雪牙 R1 實際 LXFacade／教育部候選橋接測試。
// SPDX-License-Identifier: MulanPSL-2.0
import Foundation
import LexiconAssembly
import SengenPlatformContract
import Testing
@testable import SengenYukibaBridge

@MainActor
@Suite(.serialized)
struct YukibaExistingLexiconBridgeTests {
  @Test("R1 uses existing MOE index and retains genuine low-weight source")
  func matchesExistingMOEWithoutImportingOrTraining() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let originalGeneration = SengenMoeLexicon.generation
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let input = try #require(
      YukibaReadingInput(generation: 7, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let lattice = try #require(
      YukibaExistingLexiconBridge(facade: facade).snapshot(for: input)
    )
    let candidate = try #require(
      lattice.edges.first { $0.text == "測試" && $0.origin == .moeConcised }
    )
    #expect(candidate.syllables == input.syllables)
    #expect(candidate.lexicalScore == -10.0)
    #expect(candidate.start == 0 && candidate.end == 2)
    #expect(SengenMoeLexicon.generation == originalGeneration)
  }

  @Test("S0: real read-only MOE candidate receives POS without changing source reading")
  func s0AnnotationsUseExistingMOEReading() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄍㄨㄥ-ㄗㄨㄛˋ\t工作\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let input = try #require(YukibaReadingInput(generation: 71, syllables: ["ㄍㄨㄥ", "ㄗㄨㄛˋ"]))
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    let snapshot = try #require(bridge.snapshot(for: input))
    let annotated = try #require(bridge.annotatedS0Snapshot(for: input))
    #expect(annotated.map(\.edge) == snapshot.edges)
    let word = try #require(annotated.first { $0.edge.text == "工作" })
    #expect(word.edge.origin == .moeConcised)
    #expect(word.edge.lexicalScore == -10)
    #expect(word.edge.syllables == ["ㄍㄨㄥ", "ㄗㄨㄛˋ"])
    #expect(word.posHypotheses.contains(.noun))
    #expect(word.posHypotheses.contains(.verb))
    let manual = try #require(YukibaReadingInput(
      generation: 72, syllables: ["ㄍㄨㄥ", "ㄗㄨㄛˋ"], containsManualSelection: true
    ))
    #expect(bridge.annotatedS0Snapshot(for: manual) == nil)
  }

  @Test("S0: annotations cannot recover candidates already pruned by R1")
  func s0ReportsExistingR1ReachabilityLimit() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄨㄢˇ\t碗\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let supplied = facade.sengenYukibaReadOnlyCandidates(readings: ["ㄨㄢˇ"])
    let rank = try #require(supplied.firstIndex { $0.current == "碗" })
    #expect(rank >= YukibaR1LatticeBuilder.maximumPerSpan)
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    let input = try #require(YukibaReadingInput(generation: 1, syllables: ["ㄨㄢˇ"]))
    let snapshot = try #require(bridge.snapshot(for: input))
    #expect(!snapshot.edges.contains { $0.text == "碗" })
    #expect(try #require(bridge.annotatedS0Snapshot(for: input)).map(\.edge) == snapshot.edges)
  }

  @Test("S0: asynchronous sources fail closed until a stable snapshot is available")
  func s0RejectsUnstableSources() throws {
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: .init())
    facade.asyncLoadingUserData = true
    let input = try #require(YukibaReadingInput(generation: 1, syllables: ["ㄨㄢˇ"]))
    #expect(YukibaExistingLexiconBridge(facade: facade).annotatedS0Snapshot(for: input) == nil)
  }

  @Test("S1: live LXFacade/MOE read-only candidate and signed DP share one source snapshot")
  func s1ExistingMOEBridgeIsResearchOnly() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄍㄨㄥ-ㄗㄨㄛˋ\t工作\n".utf8))
    let facade = LXAssembly.LXFacade(
      isCHS: false, locator: DisabledUserDataLocator(), factory: .init()
    )
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let input = try #require(YukibaReadingInput(
      generation: 901, syllables: ["ㄍㄨㄥ", "ㄗㄨㄛˋ"]
    ))
    let countModel = try #require(YukibaS1CountModel(
      unigramCounts: ["工作": 20], bigramCounts: [:]
    ))
    let decoder = try #require(YukibaS1Decoder(
      languageModel: countModel, weights: YukibaS1Weights()!
    ))
    let bridge = YukibaExistingLexiconBridge(facade: facade)

    let defaultResult = bridge.inspectS1(for: input, decoder: decoder)
    #expect(defaultResult.route == .homa)
    #expect(defaultResult.analysis == nil)
    #expect(defaultResult.metrics == nil)

    let inspected = bridge.inspectS1(
      for: input, decoder: decoder, mode: .experimentalShadow
    )
    #expect(inspected.metrics?.spansQueried == 3)
    #expect((inspected.metrics?.candidatesRetained ?? 0) > 0)
    #expect(inspected.route == .shadowEligible)
    #expect(inspected.analysis?.path.generation == 901)
    #expect(inspected.analysis?.trace.exactWithinLattice == true)
    let manual = try #require(YukibaReadingInput(
      generation: 902, syllables: ["ㄍㄨㄥ", "ㄗㄨㄛˋ"],
      containsManualSelection: true
    ))
    let rejected = bridge.inspectS1(
      for: manual, decoder: decoder, mode: .experimentalShadow
    )
    #expect(rejected.route == .homa)
    #expect(rejected.analysis == nil)
  }

  @Test("S2: explicit finite syntax through isolated MOE preserves default, manual and revision gates")
  func s2IsolatedFiniteSyntaxBridge() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄓㄜˋ-ㄍㄜ˙\t這個\nㄧ-ㄅㄞˇ\t一百\nㄍㄨㄥ-ㄐㄧㄣ\t公斤\nㄍㄨㄥ-ㄗㄨㄛˋ\t工作\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    let decoder = YukibaS1Decoder(syntaxModel: YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5),
      weights: YukibaS1Weights(lexical: 1, ngram: 0, pos: 0)!)!
    let input = YukibaReadingInput(generation: 904, syllables: ["ㄓㄜˋ", "ㄍㄜ˙", "ㄧ", "ㄅㄞˇ", "ㄍㄨㄥ", "ㄐㄧㄣ", "ㄍㄨㄥ", "ㄗㄨㄛˋ"])!
    #expect(bridge.inspectS1(for: input, decoder: decoder).analysis == nil)
    let revision = facade.sengenYukibaReadOnlyRevision
    let active = bridge.inspectS1(for: input, decoder: decoder, mode: .experimentalShadow)
    #expect(active.route == .shadowEligible)
    #expect(active.analysis?.path.text == "這個一百公斤工作")
    #expect(active.analysis?.trace.syntaxCompletion == 1.5)
    #expect(facade.sengenYukibaReadOnlyRevision == revision)
    let manual = YukibaReadingInput(generation: 905, syllables: input.syllables, containsManualSelection: true)!
    #expect(bridge.inspectS1(for: manual, decoder: decoder, mode: .experimentalShadow).analysis == nil)
    try SengenMoeLexicon.load(data: Data())
    #expect(facade.sengenYukibaReadOnlyRevision != revision)
    let revised = try #require(bridge.snapshot(for: input))
    #expect(!revised.edges.contains { $0.origin == .moeConcised })
    #expect(bridge.inspectS1(for: input, decoder: decoder, mode: .experimentalShadow).analysis?.path == decoder.analyze(revised)?.path)
    facade.asyncLoadingUserData = true
    #expect(bridge.inspectS1(for: input, decoder: decoder, mode: .experimentalShadow).metrics == nil)
  }

  @Test("S3: explicit semantic scoring through isolated MOE preserves default, manual and revision gates")
  func s3IsolatedSemanticBridge() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄒㄧㄥˊ-ㄕˇ\t行使\nㄑㄩㄢˊ-ㄌㄧˋ\t權力\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    let decoder = YukibaS1Decoder(semanticModel: .pilot,
      weights: YukibaS1Weights(lexical: 1, ngram: 0, pos: 0)!)!
    let input = YukibaReadingInput(generation: 906, syllables: ["ㄒㄧㄥˊ", "ㄕˇ", "ㄑㄩㄢˊ", "ㄌㄧˋ"])!
    #expect(bridge.inspectS1(for: input, decoder: decoder).analysis == nil)
    let revision = facade.sengenYukibaReadOnlyRevision
    let active = bridge.inspectS1(for: input, decoder: decoder, mode: .experimentalShadow)
    #expect(active.route == .shadowEligible)
    #expect(active.analysis?.path.text == "行使權力")
    #expect(active.analysis?.trace.semanticSelection == 1.5)
    #expect(facade.sengenYukibaReadOnlyRevision == revision)
    let manual = YukibaReadingInput(generation: 907, syllables: input.syllables, containsManualSelection: true)!
    #expect(bridge.inspectS1(for: manual, decoder: decoder, mode: .experimentalShadow).analysis == nil)
    try SengenMoeLexicon.load(data: Data())
    #expect(facade.sengenYukibaReadOnlyRevision != revision)
    let revised = try #require(bridge.snapshot(for: input))
    #expect(!revised.edges.contains { $0.origin == .moeConcised })
    #expect(bridge.inspectS1(for: input, decoder: decoder, mode: .experimentalShadow).analysis?.path == decoder.analyze(revised)?.path)
    facade.asyncLoadingUserData = true
    #expect(bridge.inspectS1(for: input, decoder: decoder, mode: .experimentalShadow).metrics == nil)
  }

  @Test("S1: unavailable asynchronous dictionary source refuses research scoring")
  func s1UnstableSourceFallsBack() throws {
    let facade = LXAssembly.LXFacade(
      isCHS: false, locator: DisabledUserDataLocator(), factory: .init()
    )
    facade.asyncLoadingUserData = true
    let input = try #require(YukibaReadingInput(
      generation: 903, syllables: ["ㄍㄨㄥ", "ㄗㄨㄛˋ"]
    ))
    let decoder = try #require(YukibaS1Decoder(
      weights: YukibaS1Weights()!
    ))
    let result = YukibaExistingLexiconBridge(facade: facade).inspectS1(
      for: input, decoder: decoder, mode: .experimentalShadow
    )
    #expect(result.route == .homa)
    #expect(result.analysis == nil)
    #expect(result.metrics == nil)
  }

  @Test("R1 cannot claim MOE source on Chinese-simplified LXFacade")
  func refusesSimplifiedFacade() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let simplified = LXAssembly.LXFacade(isCHS: true, factory: .init())
    let input = try #require(
      YukibaReadingInput(generation: 1, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let lattice = YukibaExistingLexiconBridge(facade: simplified).snapshot(for: input)
    #expect(lattice?.edges.isEmpty == true)
  }

  @Test("R1 manual selection is never a shadow recommendation")
  func manualAlwaysUsesHoma() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let input = try #require(
      YukibaReadingInput(generation: 7, syllables: ["ㄘㄜˋ", "ㄕˋ"],
                         containsManualSelection: true)
    )
    let lattice = try #require(
      YukibaExistingLexiconBridge(facade: facade).snapshot(for: input)
    )
    let matched = try #require(lattice.edges.first { $0.text == "測試" })
    let proposal = try #require(YukibaDecodedPath(
      generation: 7, edgeIDs: [matched.id],
      text: matched.text, score: matched.lexicalScore
    ))
    #expect(YukibaR0Router.route(
      input: input, lattice: lattice, proposed: proposal,
      mode: .experimentalShadow
    ) == .homa)
  }
  @Test("R2 bridge: default Homa route never asks for experimental output")
  func defaultModePreservesHoma() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let input = try #require(
      YukibaReadingInput(generation: 14, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let inspected = YukibaExistingLexiconBridge(facade: facade).inspect(for: input)
    #expect(inspected.route == .homa)
    #expect(inspected.proposal == nil)
  }

  @Test("R2 bridge: explicit shadow can decode existing MOE candidate without commit")
  func shadowUsesRealMoeCandidate() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let input = try #require(
      YukibaReadingInput(generation: 15, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let inspected = YukibaExistingLexiconBridge(facade: facade).inspect(
      for: input, mode: .experimentalShadow
    )
    #expect(inspected.route == .shadowEligible)
    #expect(inspected.proposal?.text == "測試")
    #expect(inspected.proposal?.score == -10)
    #expect(inspected.proposal?.generation == input.generation)
  }

  @Test("R3: detached real-MOE bridge defaults to Homa and does not return text")
  func incrementalBridgeDefaultsToHoma() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    var session = YukibaR3Session()
    let input = try #require(
      YukibaReadingInput(generation: 100, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let result = YukibaExistingLexiconBridge(facade: facade)
      .inspectIncrementally(
        session: &session, input: input,
        cursorSyllableOffset: 2
      )
    #expect(result.route == .homa)
    #expect(result.proposal == nil)
    #expect(result.metrics.queriedSpanCount == 0)
    #expect(result.metrics.build == .none)
  }

  @Test("R3: real-MOE tail append reuses exact spans with opt-in shadow only")
  func incrementalMoeTailAppend() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    let source = "ㄘㄜˋ-ㄕˋ\t測試\nㄘㄜˋ-ㄕˋ-ㄐㄧㄢˋ\t測試件\nㄐㄧㄢˋ\t件\n"
    try SengenMoeLexicon.load(data: Data(source.utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    var session = YukibaR3Session()
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    let first = try #require(
      YukibaReadingInput(generation: 1, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let initial = bridge.inspectIncrementally(
      session: &session, input: first,
      cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    #expect(initial.route == .shadowEligible)
    let second = try #require(
      YukibaReadingInput(generation: 2, syllables: ["ㄘㄜˋ", "ㄕˋ", "ㄐㄧㄢˋ"])
    )
    let next = bridge.inspectIncrementally(
      session: &session, input: second,
      cursorSyllableOffset: 3,
      mode: .experimentalShadow
    )
    #expect(next.metrics.build == .incremental)
    #expect(next.metrics.reusedSpanCount == 3)
    #expect(next.metrics.queriedSpanCount == 3)
    #expect(next.route == .shadowEligible)
    #expect(next.proposal?.generation == 2)
  }

  @Test("R3: a changed MOE source revision triggers full candidate reconstruction")
  func moeRevisionInvalidatesCache() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    var session = YukibaR3Session()
    let original = try #require(
      YukibaReadingInput(generation: 1, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    _ = bridge.inspectIncrementally(
      session: &session, input: original,
      cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t策士\n".utf8))
    let updated = try #require(
      YukibaReadingInput(generation: 2, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let result = bridge.inspectIncrementally(
      session: &session, input: updated,
      cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    #expect(result.metrics.build == .full)
    #expect(result.metrics.invalidation == .lexiconChanged)
    #expect(result.metrics.reusedSpanCount == 0)
  }

  @Test("R4: MOE index reload updates automatic in-process revision")
  func moeGenerationAdvancesBridgeRevision() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    let before = facade.sengenYukibaReadOnlyRevision
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let after = facade.sengenYukibaReadOnlyRevision
    #expect(after != before)
    #expect(facade.sengenYukibaReadOnlyRevision == after)
  }

  @Test("R4: current user dictionary refresh advances source revision")
  func userDataReplacementChangesRevision() {
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    let original = facade.sengenYukibaReadOnlyRevision
    facade.replaceData(textData: "", for: .thePhrases, save: false)
    #expect(facade.sengenYukibaReadOnlyRevision != original)
  }

  @Test("R4: source settings changes invalidate incremental snapshot fingerprint")
  func facadeCandidateConfigChangesRevision() {
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    let before = facade.sengenYukibaReadOnlyRevision
    facade.setOptions { $0.bypassUserPhrasesData.toggle() }
    #expect(facade.sengenYukibaReadOnlyRevision != before)
  }

  @Test("R4: async user-data source loading fails closed before research cache")
  func asyncSourceStateDisablesR4Cache() throws {
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = true
    var session = YukibaR3Session()
    let input = try #require(
      YukibaReadingInput(generation: 1, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let result = YukibaExistingLexiconBridge(facade: facade).inspectIncrementally(
      session: &session, input: input, cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    #expect(result.route == .homa)
    #expect(result.proposal == nil)
    #expect(result.metrics.queriedSpanCount == 0)
  }


  // R5 safety regressions remain inside the original serialized bridge
  // suite because SengenMoeLexicon is a process-wide in-memory index.

  @Test("R5: unrelated facades cannot share a live R3 snapshot")
  func distinctFacadesDoNotShareResearchCache() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    func makeFacade() -> LXAssembly.LXFacade {
      let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
      facade.asyncLoadingUserData = false
      facade.setOptions {
        $0.isCassetteEnabled = false
        $0.bypassUserPhrasesData = true
        $0.fetchSuggestionsFromPerceptionOverrideModel = false
      }
      return facade
    }
    let firstFacade = makeFacade()
    let otherFacade = makeFacade()
    // The same inputs, model settings and source generation have identical
    // counters; only the owning LXFacade differs.
    #expect(firstFacade.sengenYukibaReadOnlyRevision !=
            otherFacade.sengenYukibaReadOnlyRevision)
    let first = try #require(
      YukibaReadingInput(generation: 1, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    let next = try #require(
      YukibaReadingInput(generation: 2, syllables: ["ㄘㄜˋ", "ㄕˋ", "ㄐㄧㄢˋ"])
    )
    var session = YukibaR3Session()
    _ = YukibaExistingLexiconBridge(facade: firstFacade).inspectIncrementally(
      session: &session, input: first, cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    let swapped = YukibaExistingLexiconBridge(facade: otherFacade).inspectIncrementally(
      session: &session, input: next, cursorSyllableOffset: 3,
      mode: .experimentalShadow
    )
    #expect(swapped.metrics.build == .full)
    #expect(swapped.metrics.invalidation == .lexiconChanged)
    #expect(swapped.metrics.reusedSpanCount == 0)
  }

  @Test("R5: negative cached readings are discarded after a MOE replacement")
  func missingReadingsDoNotSurviveSourceReplacement() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    var session = YukibaR3Session()
    let first = try #require(
      YukibaReadingInput(generation: 1, syllables: ["ㄘㄜˋ", "ㄕˋ"])
    )
    _ = bridge.inspectIncrementally(
      session: &session, input: first, cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    try SengenMoeLexicon.load(
      data: Data("ㄘㄜˋ-ㄕˋ\t策士\nㄘㄜˋ-ㄕˋ-ㄐㄧㄢˋ\t策士件\n".utf8)
    )
    let next = try #require(
      YukibaReadingInput(generation: 2, syllables: ["ㄘㄜˋ", "ㄕˋ", "ㄐㄧㄢˋ"])
    )
    let updated = bridge.inspectIncrementally(
      session: &session, input: next, cursorSyllableOffset: 3,
      mode: .experimentalShadow
    )
    var fresh = YukibaR3Session()
    let rebuilt = bridge.inspectIncrementally(
      session: &fresh, input: next, cursorSyllableOffset: 3,
      mode: .experimentalShadow
    )
    #expect(updated.metrics.build == .full)
    #expect(updated.metrics.invalidation == .lexiconChanged)
    #expect(updated.metrics.reusedSpanCount == 0)
    #expect(updated.proposal == rebuilt.proposal)
    #expect(updated.proposal?.text == "策士件")
  }

  @Test("R5: invalid MOE index does not publish a new revision")
  func rejectedMoeReloadPreservesStableRevision() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    let previous = facade.sengenYukibaReadOnlyRevision
    #expect(throws: SengenMoeLexicon.IndexError.self) {
      try SengenMoeLexicon.load(data: Data("bad\tline\tformat\n".utf8))
    }
    #expect(facade.sengenYukibaReadOnlyRevision == previous)
  }

  @Test("R5: temporary phrase insert and clear each invalidate the source")
  func temporaryPhraseEditsInvalidateCache() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = false
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    var session = YukibaR3Session()
    let keys = ["ㄘㄜˋ", "ㄕˋ"]
    let first = try #require(YukibaReadingInput(generation: 1, syllables: keys))
    _ = bridge.inspectIncrementally(
      session: &session, input: first, cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    let before = facade.sengenYukibaReadOnlyRevision
    facade.insertTemporaryData(
      unigram: .init(keyArray: keys, current: "策士", probability: -1),
      isFiltering: false
    )
    #expect(facade.sengenYukibaReadOnlyRevision != before)
    let second = try #require(YukibaReadingInput(generation: 2, syllables: keys))
    let inserted = bridge.inspectIncrementally(
      session: &session, input: second, cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    #expect(inserted.metrics.invalidation == .lexiconChanged)
    #expect(inserted.metrics.reusedSpanCount == 0)
    let afterInsertion = facade.sengenYukibaReadOnlyRevision
    facade.clearTemporaryData(isFiltering: false)
    #expect(facade.sengenYukibaReadOnlyRevision != afterInsertion)
    let third = try #require(YukibaReadingInput(generation: 3, syllables: keys))
    let cleared = bridge.inspectIncrementally(
      session: &session, input: third, cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    #expect(cleared.metrics.invalidation == .lexiconChanged)
    #expect(cleared.metrics.reusedSpanCount == 0)
  }

  @Test("R5: every user-data replaceable type advances research revision")
  func allUserDataReplacementKindsInvalidateCache() {
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    func check(_ write: () -> Void) {
      let prior = facade.sengenYukibaReadOnlyRevision
      write()
      #expect(facade.sengenYukibaReadOnlyRevision != prior)
    }
    check { facade.replaceData(textData: "", for: .thePhrases, save: false) }
    check { facade.replaceData(textData: "", for: .theFilter, save: false) }
    check { facade.replaceData(textData: "", for: .theReplacements, save: false) }
    check { facade.replaceData(textData: "", for: .theSymbols, save: false) }
    check { facade.replaceData(textData: "", for: .theAssociates, save: false) }
    check { facade.purgeUserData() }
    check { facade.resetResources() }
  }

  @Test("R5: toggling async gate clears the old cache before reuse")
  func asyncGateCannotReanimateOldSession() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    try SengenMoeLexicon.load(data: Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade = LXAssembly.LXFacade(isCHS: false, factory: .init())
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let bridge = YukibaExistingLexiconBridge(facade: facade)
    var session = YukibaR3Session()
    func input(_ generation: UInt64) -> YukibaReadingInput {
      YukibaReadingInput(generation: generation, syllables: ["ㄘㄜˋ", "ㄕˋ"])!
    }
    _ = bridge.inspectIncrementally(
      session: &session, input: input(1), cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    facade.asyncLoadingUserData = true
    let blocked = bridge.inspectIncrementally(
      session: &session, input: input(2), cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    #expect(blocked.route == .homa)
    #expect(blocked.proposal == nil)
    #expect(blocked.metrics.queriedSpanCount == 0)
    facade.asyncLoadingUserData = false
    let resumed = bridge.inspectIncrementally(
      session: &session, input: input(3), cursorSyllableOffset: 2,
      mode: .experimentalShadow
    )
    #expect(resumed.metrics.build == .full)
    #expect(resumed.metrics.invalidation == .firstBuild)
    #expect(resumed.metrics.reusedSpanCount == 0)
  }

  @Test("R5: cassette source validator invalidates every facade sharing its factory")
  func sharedFactoryValidatorInvalidatesAllFacades() {
    let shared = FactoryDictionary()
    let first = LXAssembly.LXFacade(isCHS: false, factory: shared)
    let second = LXAssembly.LXFacade(isCHS: false, factory: shared)
    let previousFirst = first.sengenYukibaReadOnlyRevision
    let previousSecond = second.sengenYukibaReadOnlyRevision
    first.setCassetCandidateKeyValidator { _ in true }
    #expect(first.sengenYukibaReadOnlyRevision != previousFirst)
    #expect(second.sengenYukibaReadOnlyRevision != previousSecond)
  }

  @Test("S8 audits actual personal collisions without inferring origin from public score")
  func s8AuditsPersonalCollision() throws {
    defer { try? SengenMoeLexicon.load(data: Data()) }
    let keys=["ㄘㄜˋ","ㄕˋ"]
    try SengenMoeLexicon.load(data:Data("ㄘㄜˋ-ㄕˋ\t測試\n".utf8))
    let facade=LXAssembly.LXFacade(isCHS:false,locator:DisabledUserDataLocator(),factory:.init())
    facade.asyncLoadingUserData=false
    facade.setOptions {
      $0.bypassUserPhrasesData=false
      $0.isPhraseReplacementEnabled=false
      $0.fetchSuggestionsFromPerceptionOverrideModel=false
    }
    let original=facade.sengenYukibaReadOnlyCandidates(readings:keys)
    let first=try #require(facade.sengenYukibaAuditedCandidates(readings:keys))
    #expect(first.map{$0.gram.current}==original.map(\.current))
    #expect(first.contains{$0.gram.current=="測試" && $0.origin == .moe})
    facade.insertTemporaryData(unigram:.init(keyArray:keys,current:"測試",probability:-1),isFiltering:false)
    let collision=try #require(facade.sengenYukibaAuditedCandidates(readings:keys))
    #expect(collision.contains{$0.gram.current=="測試" && $0.origin == .personal})
    facade.clearTemporaryData(isFiltering:false)
    let cleared=try #require(facade.sengenYukibaAuditedCandidates(readings:keys))
    #expect(cleared.contains{$0.gram.current=="測試" && $0.origin == .moe})
    facade.setOptions{$0.isPhraseReplacementEnabled=true}
    let unchanged=try #require(facade.sengenYukibaAuditedCandidates(readings:keys))
    #expect(unchanged.contains{$0.gram.current=="測試" && $0.origin == .moe})
    facade.replaceData(textData:"測試 測驗\n",for:.theReplacements,save:false)
    let uncertain=try #require(facade.sengenYukibaAuditedCandidates(readings:keys))
    #expect(uncertain.contains{$0.gram.current=="測驗" && $0.origin == .personal})
    facade.asyncLoadingUserData=true
    #expect(facade.sengenYukibaAuditedCandidates(readings:keys)==nil)
  }
}
