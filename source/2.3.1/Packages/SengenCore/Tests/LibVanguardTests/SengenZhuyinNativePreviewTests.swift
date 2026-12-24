// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Shared
import LexiconAssembly
import Testing
import Tekkon
@testable import SengenInputRuntime

@MainActor
struct SengenZhuyinNativePreviewTests {
  typealias K = SengenZhuyinRecoveryBuffer.Key
  typealias P = SengenZhuyinNativePreview

  private func key(_ c: Character) -> K {
    let s = String(c)
    let event = KBEvent.KeyEventData(chars: s).asEvent
    let byte = s.utf8.first!
    return K(code: event.keyCode, kind: .printable(byte, unmodified: byte))!
  }

  private func target(_ env: TestEnvironment) -> P {
    env.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    env.prefs.pinyinTypingEnabled = false
    env.prefs.cassetteEnabled = false
    env.prefs.mixedAlphanumericalEnabled = false
    env.prefs.furiousTypingEnabled4Zhuyin = false
    env.prefs.useSCPCTypingMode = false
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    let values = Dictionary(uniqueKeysWithValues: env.store.sortedKeys.compactMap { k in
      env.store.object(forKey: k).map { (k, $0) }
    })
    return P(factory: env.host.factoryDictionary, preferenceValues: values)
  }

  @Test func nativeEventRetainsOriginalFields() throws {
    let shifted = K(code: 0, kind: .printable(65, unmodified: 97), shifted: true, repeated: true)!
    let event = try #require(P.event(for: shifted))
    #expect(event.type == .keyDown)
    #expect(event.keyCode == 0)
    #expect(event.text == "A")
    #expect(event.inputTextIgnoringModifiers == "a")
    #expect(event.isShiftHeld)
    #expect(event.isARepeat)
    let bk = try #require(P.event(for: K(code: KeyCode.kBackSpace.rawValue, kind: .backspace)!))
    #expect(bk.keyCode == KeyCode.kBackSpace.rawValue)
    #expect(P.event(for: K(code: 0, kind: .backspace)!) == nil)
    for code: UInt16 in [36, 48, 53, 76, 82, 123] {
      #expect(P.event(for: K(code: code, kind: .printable(97, unmodified: 97))!) == nil)
    }
  }

  #if SENGEN_YUKIBA_RUNTIME
  @Test func recoveryLoadedProviderSnapshotIsolated() throws {
    let env = TestEnvironment()
    let locator = InMemoryUserDataLocator()
    let source = LXAssembly.LXFacade(isCHS:false,locator:locator,prefs:env.prefs,
                                    factory:env.host.factoryDictionary)
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel=false
    env.prefs.cassetteEnabled=false
    env.prefs.useSCPCTypingMode=false
    env.prefs.phraseReplacementEnabled=false
    source.syncPrefs()
    source.asyncLoadingUserData=false
    let data=URL(fileURLWithPath:"/r56-fixture-user-phrases.txt")
    try locator.write(Data("你 ㄋㄧˇ -1\n".utf8),to:data)
    source.loadUserPhrasesData(path:data.path,filterPath:nil,async:false)
    let revision=source.sengenYukibaReadOnlyRevision
    let copy=try #require(source.recoveryReadOnlySnapshot(prefs:env.prefs))
    #expect(copy !== source)
    #expect(!copy.locator.isBackedByFileSystem)
    #expect(copy.containsSengenUserPhrase((keyArray:["ㄋㄧˇ"],value:"你")))
    #expect(copy.lxQuerier.grams(for:[.singleKey("ㄋㄧˇ")]) ==
            source.lxQuerier.grams(for:[.singleKey("ㄋㄧˇ")]))
    #expect(source.sengenYukibaReadOnlyRevision==revision)
    #expect(locator.sortedPaths == [data.path])
  }
  @Test func recoveryColdMemoryIndexBuildsOnlyInDetachedCopy() throws {
    let env=TestEnvironment()
    let locator=InMemoryUserDataLocator()
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel=true
    env.prefs.userPhrasesDatabaseBypassed=false
    env.prefs.cassetteEnabled=false
    env.prefs.useSCPCTypingMode=false
    env.prefs.phraseReplacementEnabled=false
    let source=LXAssembly.LXFacade(isCHS:false,locator:locator,prefs:env.prefs,
      factory:env.host.factoryDictionary)
    source.syncPrefs()
    source.asyncLoadingUserData=false
    try #require(source.loadNativeSengenMemory(fromLegacyURL:URL(fileURLWithPath:"/r66-memory")))
    let revision=source.sengenYukibaReadOnlyRevision
    let paths=locator.sortedPaths
    #expect(!source.sengenYukibaAllowsLiveShadow)
    var reason=""
    let copy=try #require(source.recoveryReadOnlySnapshot(prefs:env.prefs,report:{reason=$0}))
    #expect(reason == "readyRebuiltIndex")
    #expect(copy.sengenYukibaAllowsLiveShadow)
    #expect(!copy.locator.isBackedByFileSystem)
    #expect(!source.sengenYukibaAllowsLiveShadow)
    #expect(source.sengenYukibaReadOnlyRevision == revision)
    #expect(locator.sortedPaths == paths)
    #expect(copy.rememberedCorrections().isEmpty)
  }

  @Test func recoveryColdSourceRunsActualPreviewAndHandoff() throws {
    let env=TestEnvironment()
    env.prefs.keyboardParser=KeyboardParser.ofStandard.rawValue
    env.prefs.pinyinTypingEnabled=false
    env.prefs.furiousTypingEnabled4Zhuyin=false
    env.prefs.mixedAlphanumericalEnabled=false
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel=true
    env.prefs.userPhrasesDatabaseBypassed=false
    env.prefs.cassetteEnabled=false
    env.prefs.useSCPCTypingMode=false
    env.prefs.phraseReplacementEnabled=false
    let locator=InMemoryUserDataLocator()
    let source=LXAssembly.LXFacade(isCHS:false,locator:locator,prefs:env.prefs,
      factory:env.host.factoryDictionary)
    source.syncPrefs()
    source.asyncLoadingUserData=false
    try #require(source.loadNativeSengenMemory(fromLegacyURL:URL(fileURLWithPath:"/r66-preview-memory")))
    let revision=source.sengenYukibaReadOnlyRevision
    let values=Dictionary(uniqueKeysWithValues:env.store.sortedKeys.compactMap { k in
      env.store.object(forKey:k).map{(k,$0)}
    })
    // Use the actual detached parser, without pretending this no-op fixture
    // route reproduces the macOS native primary provider.
    let p=P(factory:env.host.factoryDictionary,preferenceValues:values,source:source,
      routeScope:{ _ in { } })
    #expect(p.session.recoverySnapshotDiagnostic == "readyRebuiltIndex")
    let result=p.replay("su3".map{key($0)})
    #expect(result.outcome == .ready)
    #expect(result.attempted == 3)
    let handoff=try #require(p.handoff())
    #expect(!handoff.composition.text.isEmpty)
    #expect(source.sengenYukibaReadOnlyRevision == revision)
    #expect(!source.sengenYukibaAllowsLiveShadow)
    #expect(p.session.clientProxy == nil)
  }
  #endif

  @Test func intermediateCommitIsRejectedWithoutDispatch() {
    let p = target(TestEnvironment())
    p.session.switchState(.ofCommitting(textToCommit: "synthetic"))
    #expect(p.session.recoveryPreviewFailure == .unsafe)
    #expect(p.session.state.type == .ofEmpty)
    #expect(p.session.clientProxy == nil)
  }
}

extension LibVanguardTestsRoot.InputHandlerTests.Session {
  // Real normal Session event ingress, not a second detached preview.
  // The client is the existing portable fake; fixed product provider/IMK
  // equivalence still requires the Mac Release integration lane.
  @Test("Recovery preview versus normal Session", arguments: [
    "u. ", "tk54u wu0", "5k4j03w", "ck61u/454main", "main",
    "u. 2u,", "u.\u{8}. ", "u\u{8}u. "
  ])
  func recoveryNormalSessionParity(_ text: String) throws {
    let env = try #require(testEnv)
    env.host.allowsCorpusPilot = false
    // Explicit fixed-stage test lane; Make verifies the asset receipt first.
    if let stage = ProcessInfo.processInfo.environment["SENGEN_T2_RECOVERY_STAGE"] {
      let root = URL(fileURLWithPath: stage)
      try env.host.factoryDictionary.connectSplit(
        language: Data(contentsOf: root.appendingPathComponent("ChihaneLanguage.txtMap")),
        functional: Data(contentsOf: root.appendingPathComponent("SengenFunctional.txtMap")))
    }
    env.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    env.prefs.pinyinTypingEnabled = false
    env.prefs.cassetteEnabled = false
    env.prefs.mixedAlphanumericalEnabled = false
    env.prefs.furiousTypingEnabled4Zhuyin = false
    env.prefs.useSCPCTypingMode = false
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    env.prefs.isDebugModeEnabled = false
    // No user data in either arm; fixture shares only the factory.
    testHandler.currentLM = LXAssembly.LXFacade(isCHS: false,
      locator: DisabledUserDataLocator(), prefs: env.prefs, factory: env.host.factoryDictionary)
    testHandler.ensureKeyboardParser()
    testHandler.narrator = nil
    testSession.isASCIIMode = false
    testSession.isActivated = true
    resetToAbortionAndClear()
    recordedErrors.removeAll()
    let values = Dictionary(uniqueKeysWithValues: env.store.sortedKeys.compactMap { k in
      env.store.object(forKey: k).map { (k, $0) }
    })
    let preview = SengenZhuyinNativePreview(factory: env.host.factoryDictionary, preferenceValues: values)
    let referenceEvents = text.map { c -> KBEvent in
      if c == "\u{8}" { return KBEvent.KeyEventData.backspace.asEvent }
      return KBEvent.KeyEventData(chars: String(c)).asEvent
    }
    let keys = try referenceEvents.map { e -> SengenZhuyinRecoveryBuffer.Key in
      if e.isBackSpace {
        return try #require(SengenZhuyinRecoveryBuffer.Key(code: e.keyCode, kind: .backspace))
      }
      let byte = try #require(e.text.utf8.first)
      let raw = try #require(e.inputTextIgnoringModifiers?.utf8.first)
      return try #require(SengenZhuyinRecoveryBuffer.Key(
        code: e.keyCode, kind: .printable(byte, unmodified: raw)))
    }
    var clean = true
    var attempted = 0
    for (k, e) in zip(keys, referenceEvents) {
      let priorComposition = testSession.state.hasComposition
      attempted += 1
      let handled = testSession.handleEvent(e)
      _ = testSession.handleEvent(e.reinitiate(with: .keyUp))
      if !handled || !recordedErrors.isEmpty || !testClientProxy.committedText.isEmpty ||
        testSession.state.isCandidateContainer ||
        (priorComposition && !testSession.state.hasComposition && k.kind != .backspace) {
        clean = false
        break
      }
    }
    let result = preview.replay(keys)
    let actual = try #require(preview.session.inputHandler)
    if clean && testSession.state.type == .ofInputting && testSession.state.hasComposition &&
      !testSession.state.data.isProvisional && !testSession.state.displayedText.isEmpty {
      #expect(result.outcome == .ready)
      #expect(result.attempted == keys.count)
      #expect(actual.assembler.actualKeys == testHandler.assembler.actualKeys)
      #expect(actual.composer.getComposition() == testHandler.composer.getComposition())
      #expect(actual.assembler.assembledSentence.map(\.value) == testHandler.assembler.assembledSentence.map(\.value))
      #expect(preview.session.state.displayedText == testSession.state.displayedText)
      #expect(preview.session.state.type == testSession.state.type)
      #expect(actual.assembler.cursor == testHandler.assembler.cursor)
      #expect(preview.session.state.candidates.map(\.value) == testSession.state.candidates.map(\.value))
    } else {
      #expect(result.outcome != .ready)
      #expect(result.attempted <= attempted)
    }
    if text == "u. " { #expect(result.outcome == .ready) }
    // R55: value-only transfer to an existing handler with its own provider.
    // The fixture is factory-only. This does NOT prove live provider parity.
    if result.outcome == .ready {
      let handoff = try #require(preview.handoff())
      let receiver = SengenZhuyinNativePreview(factory:env.host.factoryDictionary,preferenceValues:values)
      let live = try #require(receiver.session.inputHandler)
      let originalAssembler = live.assembler
      let originalFacade = live.currentLM
      #expect(SengenZhuyinNativePreview.importHandoff(handoff,into:live))
      #expect(live.assembler === originalAssembler)
      #expect(live.currentLM === originalFacade)
      #expect(live.assembler.actualKeys == actual.assembler.actualKeys)
      #expect(live.assembler.assembledSentence == actual.assembler.assembledSentence)
      #expect(live.assembler.cursor == actual.assembler.cursor)
      #expect(live.assembler.marker == actual.assembler.marker)
      #expect(live.composer.getComposition() == actual.composer.getComposition())
      #expect(handoff.composition.text == preview.session.attributedStringSecured.value.string)
      #expect(handoff.composition.selection == preview.session.attributedStringSecured.range)
      #expect(!SengenZhuyinNativePreview.importHandoff(handoff,into:live))
    } else {
      #expect(preview.handoff() == nil)
    }
    #expect(preview.session.clientProxy == nil)
    #expect(!actual.canRecordCompositionMemory)
    #expect(preview.replay(keys).outcome == .unsafe)
  }
}
