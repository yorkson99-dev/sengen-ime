// SPDX-License-Identifier: LGPL-3.0-or-later
#if DEBUG && SENGEN_YUKIBA_EXCLUSIVE_BUILD
import Foundation
import SengenPersonalization
import SengenComposition
import LexiconAssembly
import Shared
import Testing
import TrieKit
@testable import SengenInputRuntime

@MainActor
struct SengenNativeCommitTests {
  #if SENGEN_T1_R6_ASSETS
  @Test("Sengen Beta.3 actual split assets: every shown ㄧˋ candidate commits its exact glyph")
  func r6Beta3ActualCandidateCommit() throws {
    let stage = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SENGEN_R6_STAGE"]))
    let env = TestEnvironment()
    try env.host.factoryDictionary.connectSplit(
      language: Data(contentsOf: stage.appendingPathComponent("ChihaneLanguage.txtMap")),
      functional: Data(contentsOf: stage.appendingPathComponent("SengenFunctional.txtMap"))
    )
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    env.host.pomDataURL = { _ in root.appendingPathComponent("memory") }
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    env.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    env.prefs.useRearCursorMode = true
    let proxy = MockClientProxy()
    let session = InputSession(preallocated: (), manuallyAssignedClientProxy: proxy, host: env.host)
    let pilotID = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: pilotID))
    defer { defaults.removePersistentDomain(forName: pilotID) }
    session.corpusPilotTestInstance = SengenCorpusPilot(defaults: defaults, root: root)
    let ui = MockSessionUI()
    session.ui = ui
    session.inputMode = .imeModeCHT
    session.isASCIIMode = false
    session.isActivated = true
    session.syncCurrentSessionID()
    defer { InputSession.current = nil }
    let handler = try #require(session.inputHandler)
    func show(_ keys: [(String, UInt16)], reading: String) throws -> [CandidateInState] {
      for (key, code) in keys {
        _ = session.handleEvent(KBEvent.KeyEventData(chars: key, charsSansModifiers: key, keyCode: code).asEvent)
      }
      try #require(handler.assembler.actualKeys == [reading])
      handler.assembler.cursor = 0
      session.switchState(handler.generateStateOfCandidates(dodge: false))
      return session.state.candidates
    }
    let yi: [(String, UInt16)] = [("u", 32), ("4", 21)]
    let initial = try show(yi, reading: "ㄧˋ")
    let singles = initial.filter { $0.keyArray == ["ㄧˋ"] && $0.value.count == 1 &&
      $0.value.unicodeScalars.allSatisfy { $0.properties.isIdeographic } }
    try #require(singles.count > 256)
    let grid = handler.assembler.fetchCandidates(at: 0)
    for candidate in initial {
      #expect(grid.contains {
        $0.pair.keyArray == candidate.keyArray && $0.pair.value.utf8.elementsEqual(candidate.value.utf8)
      })
    }
    print("Beta3 ㄧˋ visible=\(initial.count), exact Han=\(singles.count)")
    for (n, target) in singles.enumerated() {
      if n > 0 { _ = try show(yi, reading: "ㄧˋ") }
      let index = try #require(session.state.candidates.firstIndex {
        $0.keyArray == target.keyArray && $0.value.utf8.elementsEqual(target.value.utf8)
      })
      let before = proxy.committedText
      session.candidatePairSelectionConfirmed(at: index)
      try #require(session.state.displayedText.utf8.elementsEqual(target.value.utf8))
      _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
      #expect(proxy.committedText.utf8.elementsEqual((before + target.value).utf8))
    }
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    handler.currentLM.setOptions { $0.fetchSuggestionsFromPerceptionOverrideModel = true }
    let dai = try show([("2", 19), ("9", 25), ("4", 21)], reading: "ㄉㄞˋ")
    print("Beta3 ㄉㄞˋ visible=\(dai.count)")
    let index = try #require(dai.firstIndex { $0.keyArray == ["ㄉㄞˋ"] && $0.value == "大" })
    let before = proxy.committedText
    session.candidatePairSelectionConfirmed(at: index)
    try #require(session.state.displayedText == "大")
    _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
    #expect(proxy.committedText == before + "大")
    let now = Date().timeIntervalSince1970
    #expect(handler.currentLM.sengenNativeShortChoices(readings: ["ㄉㄞˋ"], timestamp: now)[0] != "大")
    #expect(handler.currentLM.confirmedUsage(readings: ["ㄉㄞˋ"], timestamp: now)["大"] == nil)
  }
  #endif

  @Test(.enabled(if: ProcessInfo.processInfo.environment["SENGEN_RC2_MEMORY_MAP"] != nil))
  func textMapManualSelectionLearnsAndReopens() throws {
    guard let path = ProcessInfo.processInfo.environment["SENGEN_RC2_MEMORY_MAP"] else { return }
    let env = TestEnvironment()
    env.host.factoryDictionary.trie = try VanguardTrie.TextMapTrie(
      data: Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe])
    )
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("memory")
    env.host.pomDataURL = { _ in url }
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    env.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    let proxy = MockClientProxy()
    let session = InputSession(preallocated: (), manuallyAssignedClientProxy: proxy, host: env.host)
    let pilotID = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: pilotID))
    defer { defaults.removePersistentDomain(forName: pilotID) }
    session.corpusPilotTestInstance = SengenCorpusPilot(defaults: defaults, root: root)
    session.ui = MockSessionUI()
    session.inputMode = .imeModeCHT
    session.isASCIIMode = false
    session.isActivated = true
    session.syncCurrentSessionID()
    defer { InputSession.current = nil }
    let handler = try #require(session.inputHandler)
    let lm = handler.currentLM
    try #require(lm.loadNativeSengenMemory(fromLegacyURL: url))
    let snapshot = LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: url)
    let pristine = try Data(contentsOf: snapshot)
    #expect(lm.saveSengenMemory(toURL: url))
    #expect(try Data(contentsOf: snapshot) == pristine)
    #expect(!FileManager.default.fileExists(atPath: snapshot.appendingPathExtension("journal").path))
    let readings = ["ㄑㄩㄢˊ", "ㄌㄧˋ"]
    let key = try #require(SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: nil))
    let initial = Date().timeIntervalSince1970 - 10
    handler.sengenMemoryTestClock = { initial }
    func typeReadings() {
      let keys: [(String, UInt16)] = [("f", 3), ("m", 46), ("0", 29), ("6", 22), ("x", 7), ("u", 32), ("4", 21)]
      for (key, code) in keys {
        _ = session.handleEvent(KBEvent.KeyEventData(chars: key, charsSansModifiers: key, keyCode: code).asEvent)
      }
    }
    typeReadings()
    let initialText = session.state.displayedText
    try #require(handler.assembler.actualKeys == readings)
    let correction = initialText == "權利" ? "權力" : "權利"
    handler.assembler.cursor = 0
    session.switchState(handler.generateStateOfCandidates(dodge: false))
    let index = try #require(session.state.candidates.firstIndex { $0.value == correction })
    session.candidatePairSelectionConfirmed(at: index)
    try #require(session.state.displayedText == correction)
    _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
    try #require(proxy.committedText == correction)
    print("RC2_MEMORY first=\(initialText) chosen=\(correction) short=\(lm.shortSengenCorrection(for: key, timestamp: initial) ?? "-")")
    try #require(lm.activeSengenShortMemories(timestamp: initial).contains { $0.key == key && $0.text == correction })
    #expect(lm.shortSengenCorrection(for: key, timestamp: initial + 599) == correction)
    #expect(lm.shortSengenCorrection(for: key, timestamp: initial + 601) == nil)
    let decaying = lm.sengenNativeMemoryFragments(readings: readings, precedingContext: nil, timestamp: initial + 601)
    #expect(decaying.contains { $0.surface == correction && $0.weight > 0 && $0.weight < 1 })
    #expect(lm.sengenNativeMemoryFragments(readings: readings, precedingContext: nil, timestamp: initial + 1_801).isEmpty)
    handler.sengenMemoryTestClock = { initial + 1 }
    typeReadings()
    try #require(session.state.displayedText == correction)
    _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
    #expect(proxy.committedText == correction + correction)
    #expect(lm.rememberedCorrections().contains { $0.key == key && $0.text == correction })
    let reopened = LXAssembly.LXFacade(isCHS: false, prefs: env.prefs, factory: env.host.factoryDictionary)
    try #require(reopened.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(reopened.exactCorrection(for: key, timestamp: initial + 601) == correction)
    handler.currentLM = reopened
    handler.sengenMemoryTestClock = { initial + 601 }
    typeReadings()
    #expect(session.state.displayedText == correction)
  }

  @Test func secureAndInactiveSessionRejectCommitPreparation() throws {
    let env = TestEnvironment()
    let proxy = MockClientProxy()
    let session = InputSession(preallocated: (), manuallyAssignedClientProxy: proxy, host: env.host)
    let handler = try #require(session.inputHandler)
    let pilotID = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: pilotID))
    defer { defaults.removePersistentDomain(forName: pilotID) }
    session.corpusPilotTestInstance = SengenCorpusPilot(defaults: defaults,
      root: FileManager.default.temporaryDirectory.appendingPathComponent(pilotID))
    let ui = MockSessionUI()
    session.ui = ui
    session.syncCurrentSessionID()
    handler.session = session
    let previous = InputSession.current
    defer { InputSession.current = previous }
    session.inputMode = .imeModeCHT
    session.isASCIIMode = false
    handler.assembler.yukibaExclusiveEnabled = true
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    let readings = ["ㄑㄩㄢˊ", "ㄌㄧˋ"]
    let candidate = SengenComposition.CandidatePair(keyArray: readings, value: "權力")
    InputSession.current = session
    env.host.isSecureInputActive = { true }
    handler.pendingYukibaLocalSelections[0] = candidate
    #expect(handler.prepareYukibaCommitConfirmation("權力") == nil)
    #expect(handler.pendingYukibaLocalSelections.isEmpty)
    #expect(proxy.committedText.isEmpty)
    env.host.isSecureInputActive = { false }
    ui.currentSessionID = UUID()
    InputSession.current = nil
    #expect(handler.prepareYukibaCommitConfirmation("權力") == nil)
  }
  @Test func internalManualRejectionCommitsAndPersistsWithoutHostSuffix() throws {
    let env=TestEnvironment()
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:root)}
    let url=root.appendingPathComponent("memory")
    env.host.pomDataURL={_ in url}
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel=true
    let proxy=MockClientProxy()
    let session=InputSession(preallocated:(),manuallyAssignedClientProxy:proxy,host:env.host)
    let pilotID=UUID().uuidString
    let defaults=try #require(UserDefaults(suiteName:pilotID))
    defer {defaults.removePersistentDomain(forName:pilotID)}
    session.corpusPilotTestInstance=SengenCorpusPilot(defaults:defaults,
      root:FileManager.default.temporaryDirectory.appendingPathComponent(pilotID))
    let ui=MockSessionUI()
    session.ui=ui
    session.syncCurrentSessionID()
    session.inputMode = .imeModeCHT
    session.isASCIIMode=false
    let handler=try #require(session.inputHandler)
    handler.session=session
    let lm=LXAssembly.LXFacade(isCHS:false,locator:DiskUserDataLocator(),prefs:env.prefs,
      factory:env.host.factoryDictionary)
    handler.currentLM=lm
    try #require(lm.loadNativeSengenMemory(fromLegacyURL:url))
    let now=Date().timeIntervalSince1970-10
    handler.sengenMemoryTestClock={now}
    session.sengenVerifiedPrecedingTextProvider={nil}
    let keys=["ㄅㄠˇ","ㄓㄤˋ","ㄑㄩㄢˊ","ㄌㄧˋ"]
    let a=handler.assembler
    a.gramAvailabilityChecker=nil
    a.gramQuerier={ query in
      let r=query.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[("保",0)]
      case [keys[1]]:pairs=[("障",0)]
      case [keys[2]]:pairs=[("權",-4)]
      case [keys[3]]:pairs=[("力",-4),("利",-5)]
      case Array(keys.suffix(2)):pairs=[("權力",0),("權利",-1)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    try #require(a.assembledSentence.values.joined()=="保障權力")
    let chosen=SengenComposition.CandidatePair(keyArray:Array(keys.suffix(2)),value:"權利")
    let original=a.assembledSentence
    try #require(a.yukibaApplyManualCandidate(chosen,at:2)==2)
    handler.stageSengenSelection(chosen,from:original,at:2)
    #expect(handler.pendingYukibaRejection?.evidence.rejected=="保障權力")
    #expect(handler.pendingYukibaRejection?.evidence.context=="")
    #expect(lm.sengenNativeRejections(readings:keys,precedingContext:nil,timestamp:now).isEmpty)
    session.switchState(.ofCommitting(textToCommit:"保障權利"))
    #expect(proxy.committedText=="保障權利")
    #expect(lm.sengenNativeRejections(readings:keys,precedingContext:nil,timestamp:now)[4]?.surface=="保障權力")
    #expect(lm.sengenNativeRejections(readings:keys,precedingContext:"其他",timestamp:now).isEmpty)
    let reopened=LXAssembly.LXFacade(isCHS:false,locator:DiskUserDataLocator(),prefs:env.prefs,
      factory:env.host.factoryDictionary)
    try #require(reopened.loadNativeSengenMemory(fromLegacyURL:url))
    #expect(reopened.sengenNativeRejections(readings:keys,precedingContext:nil,timestamp:now)[4]?.surface=="保障權力")
  }

  @Test func movedManualWordCommitUsesOriginalSelectionIdentity() throws {
    let env=TestEnvironment()
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:root)}
    let url=root.appendingPathComponent("memory")
    env.host.pomDataURL={_ in url}
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel=true
    let proxy=MockClientProxy()
    let session=InputSession(preallocated:(),manuallyAssignedClientProxy:proxy,host:env.host)
    let pilotID=UUID().uuidString
    let defaults=try #require(UserDefaults(suiteName:pilotID))
    defer {defaults.removePersistentDomain(forName:pilotID)}
    session.corpusPilotTestInstance=SengenCorpusPilot(defaults:defaults,
      root:FileManager.default.temporaryDirectory.appendingPathComponent(pilotID))
    let ui=MockSessionUI()
    session.ui=ui
    session.syncCurrentSessionID()
    session.inputMode = .imeModeCHT
    session.isASCIIMode=false
    let handler=try #require(session.inputHandler)
    handler.session=session
    let lm=LXAssembly.LXFacade(isCHS:false,locator:DiskUserDataLocator(),prefs:env.prefs,
      factory:env.host.factoryDictionary)
    handler.currentLM=lm
    try #require(lm.loadNativeSengenMemory(fromLegacyURL:url))
    let now=Date().timeIntervalSince1970-10
    handler.sengenMemoryTestClock={now}
    let readings=["ㄑㄩㄢˊ","ㄌㄧˋ"],extra="ㄕㄨㄟˇ"
    handler.assembler.gramAvailabilityChecker=nil
    handler.assembler.gramQuerier={query in
      let keys=query.map(\.first)
      switch keys {
      case [readings[0]]:return [.init(keyArray:keys,current:"權",probability:-4)]
      case [readings[1]]:return [.init(keyArray:keys,current:"利",probability:-4),.init(keyArray:keys,current:"力",probability:-5)]
      case [extra]:return [.init(keyArray:keys,current:"水",probability:0)]
      case readings:return [.init(keyArray:keys,current:"權利",probability:0),.init(keyArray:keys,current:"權力",probability:-2)]
      default:return []
      }
    }
    let a=handler.assembler
    try a.insertKeys(readings.map{.singleKey($0)})
    let original=a.assembledSentence
    let chosen=SengenComposition.CandidatePair(keyArray:readings,value:"權力")
    try #require(a.yukibaApplyManualCandidate(chosen,at:0)==0)
    handler.stageSengenSelection(chosen,from:original,at:0)
    try #require(handler.pendingYukibaSelectionEvidence.count==1)
    a.cursor=0;a.marker=0
    try a.insertKey(extra)
    #expect(a.assembledSentence.values.joined()=="水權力")
    #expect(a.yukibaResolveManualEvidence(handler.pendingYukibaSelectionEvidence).keys.sorted()==[1])
    let key=try #require(SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:nil))
    session.switchState(.ofCommitting(textToCommit:"水權力"))
    #expect(proxy.committedText=="水權力")
    #expect(lm.sengenConfirmationTicket(key:key,timestamp:now)?.surface=="權力")
    #expect(handler.pendingYukibaSelectionEvidence.isEmpty)
  }

  @Test func manualThenIndependentExactCommitPersistsLongMemory() throws {
    let env = TestEnvironment()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("memory")
    env.host.pomDataURL = { _ in url }
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    let proxy = MockClientProxy()
    let session = InputSession(preallocated: (), manuallyAssignedClientProxy: proxy, host: env.host)
    let pilotID = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: pilotID))
    defer { defaults.removePersistentDomain(forName: pilotID) }
    session.corpusPilotTestInstance = SengenCorpusPilot(defaults: defaults,
      root: FileManager.default.temporaryDirectory.appendingPathComponent(pilotID))
    let ui = MockSessionUI()
    session.ui = ui
    session.syncCurrentSessionID()
    session.inputMode = .imeModeCHT
    session.isASCIIMode = false
    let handler = try #require(session.inputHandler)
    handler.session = session
    let lm = LXAssembly.LXFacade(isCHS: false, locator: DiskUserDataLocator(), prefs: env.prefs,
                                factory: env.host.factoryDictionary)
    handler.currentLM = lm
    try #require(lm.loadNativeSengenMemory(fromLegacyURL: url))
    let started = Date().timeIntervalSince1970 - 10
    handler.sengenMemoryTestClock = { started }
    let readings = ["ㄑㄩㄢˊ", "ㄌㄧˋ"]
    let key = try #require(SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: nil))
    handler.assembler.gramAvailabilityChecker = nil
    handler.assembler.gramQuerier = { query in
      let keys = query.map(\.first)
      if keys == [readings[0]] { return [.init(keyArray: keys, current: "權", probability: -4)] }
      if keys == [readings[1]] { return [.init(keyArray: keys, current: "利", probability: -4)] }
      guard keys == readings else { return [] }
      return [.init(keyArray: keys, current: "權利", probability: 0),
              .init(keyArray: keys, current: "權力", probability: -2)]
    }
    try handler.assembler.insertKeys(readings.map { .singleKey($0) })
    try #require(handler.assembler.assembledSentence.values.joined() == "權利")
    let chosen = SengenComposition.CandidatePair(keyArray: readings, value: "權力")
    let original = handler.assembler.assembledSentence
    try handler.assembler.overrideCandidate(chosen, at: 0, type: .withSpecified, isExplicitlyOverridden: true)
    handler.stageSengenSelection(chosen, from: original, at: 0)
    session.switchState(.ofCommitting(textToCommit: "權力"))
    try #require(proxy.committedText == "權力")
    try #require(lm.sengenConfirmationTicket(key: key, timestamp: started) != nil)
    #expect(lm.exactCorrection(for: key, timestamp: started) == nil)

    handler.sengenMemoryTestClock = { started + 1 }
    try handler.assembler.insertKeys(readings.map { .singleKey($0) })
    try #require(handler.assembler.assembledSentence.values.joined() == "權力")
    #expect(handler.assembler.lastExclusiveOutcome == .exactMemory)
    session.switchState(.ofCommitting(textToCommit: "權力"))
    #expect(proxy.committedText == "權力權力")
    #expect(lm.exactCorrection(for: key, timestamp: started + 601) == "權力")
    let reloaded = LXAssembly.LXFacade(isCHS: false, locator: DiskUserDataLocator(), prefs: env.prefs, factory: env.host.factoryDictionary)
    try #require(reloaded.loadNativeSengenMemory(fromLegacyURL: url))
    try #require(reloaded.exactCorrection(for: key, timestamp: started + 601) == "權力")
    try reloaded.clearNativeSengenMemory()
    let cleared = LXAssembly.LXFacade(isCHS: false, locator: DiskUserDataLocator(), prefs: env.prefs,
                                     factory: env.host.factoryDictionary)
    try #require(cleared.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(cleared.exactCorrection(for: key, timestamp: started + 601) == nil)
  }

  @Test(arguments: [true, false], [true, false])
  func verifiedContextManualCommitDoesNotOverwriteGeneralMemory(verified: Bool,single:Bool) throws {
    let env = TestEnvironment()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("memory")
    env.host.pomDataURL = { _ in url }
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    let proxy = MockClientProxy()
    let session = InputSession(preallocated: (), manuallyAssignedClientProxy: proxy, host: env.host)
    let pilotID = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: pilotID))
    defer { defaults.removePersistentDomain(forName: pilotID) }
    session.corpusPilotTestInstance = SengenCorpusPilot(defaults: defaults,
      root: FileManager.default.temporaryDirectory.appendingPathComponent(pilotID))
    let ui = MockSessionUI()
    session.ui = ui
    session.syncCurrentSessionID()
    session.inputMode = .imeModeCHT
    session.isASCIIMode = false
    let handler = try #require(session.inputHandler)
    handler.session = session
    let lm = LXAssembly.LXFacade(isCHS: false, locator: DiskUserDataLocator(), prefs: env.prefs,
                                factory: env.host.factoryDictionary)
    handler.currentLM = lm
    try #require(lm.loadNativeSengenMemory(fromLegacyURL: url))
    let started = Date().timeIntervalSince1970 - 10
    handler.sengenMemoryTestClock = { started }
    let readings = ["ㄑㄩㄢˊ", "ㄌㄧˋ"]
    let general = try #require(SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: nil))
    // "的" is a generic one-glyph normalized suffix and cannot authorize negative memory.
    let context = "行使"
    handler.assembler.updateSengenPrecedingContext(context)
    let actualContext = try #require(handler.assembler.sengenPrecedingContext)
    let key = try #require(SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: actualContext))
    session.sengenVerifiedPrecedingTextProvider = { verified ? context : nil }
    var rejections=[YukibaLocalMemoryScope.Rejection]()
    handler.sengenRejectionTestObserver = { evidence,_ in rejections.append(evidence) }
    lm.recordSengenCorrection(key: general, payload:"權利", timestamp:started-1000, shortLong:true)
    lm.recordSengenCorrection(key: general, payload:"權利", timestamp:started-1, shortLong:true)
    try #require(lm.exactCorrection(for:general,timestamp:started) == "權利")
    handler.assembler.gramAvailabilityChecker = nil
    handler.assembler.gramQuerier = { query in
      let keys = query.map(\.first)
      if keys == [readings[0]] { return [.init(keyArray: keys, current: "權", probability: -4)] }
      if keys == [readings[1]] { return [.init(keyArray: keys, current: "利", probability: -4),
        .init(keyArray: keys,current:"力",probability:-5)] }
      guard keys == readings else { return [] }
      return [.init(keyArray: keys, current: "權利", probability: 0),
              .init(keyArray: keys, current: "權力", probability: -2)]
    }
    func selectCorrection() throws {
      handler.assembler.updateSengenPrecedingContext(context)
      try handler.assembler.insertKeys(readings.map { .singleKey($0) })
      try #require(handler.assembler.assembledSentence.values.joined() == "權利")
      let chosen = SengenComposition.CandidatePair(keyArray:single ? [readings[1]] : readings,
        value:single ? "力" : "權力")
      let anchor=single ? 1 : 0
      let original = handler.assembler.assembledSentence
      try handler.assembler.overrideCandidate(chosen, at:anchor, type: .withSpecified, isExplicitlyOverridden: true)
      handler.stageSengenSelection(chosen, from: original, at:anchor)
      #expect(handler.pendingYukibaRejection?.anchor==anchor)
      #expect(handler.pendingYukibaRejection?.evidence.rejected=="權利")
      #expect(handler.pendingYukibaRejection?.evidence.selected=="權力")
      #expect(rejections.isEmpty)
    }
    try selectCorrection()
    handler.clear()
    #expect(handler.pendingYukibaRejection==nil)
    #expect(rejections.isEmpty)
    #expect(proxy.committedText.isEmpty)
    try selectCorrection()
    session.switchState(.ofCommitting(textToCommit: "權力"))
    #expect(handler.pendingYukibaRejection==nil)
    #expect(rejections.count==(verified ? 1 : 0))
    let rejected=lm.sengenNativeRejections(readings:readings,precedingContext:actualContext,timestamp:started)
    #expect(rejected[2]?.surface==(verified ? "權利" : nil))
    #expect(lm.sengenNativeRejections(readings:readings,precedingContext:"其他",timestamp:started).isEmpty)
    if verified { #expect(rejections.first?.selected=="權力") }
    try #require(proxy.committedText == "權力")
    if !verified {
      #expect(lm.sengenConfirmationTicket(key:key,timestamp:started) == nil)
      #expect(lm.shortSengenCorrection(for:key,timestamp:started) == nil)
      #expect(lm.exactCorrection(for:general,timestamp:started) == "權利")
      return
    }
    try #require(lm.sengenConfirmationTicket(key: key, timestamp: started) != nil)
    #expect(lm.exactCorrection(for: key, timestamp: started) == nil)

    #expect(lm.exactCorrection(for:general,timestamp:started) == "權利")
    #expect(lm.sengenConfirmationTicket(key:general,timestamp:started) == nil)
    handler.sengenMemoryTestClock = { started + 1 }
    handler.assembler.updateSengenPrecedingContext(context)
    try handler.assembler.insertKeys(readings.map { .singleKey($0) })
    try #require(handler.assembler.assembledSentence.values.joined() == "權力")
    #expect(handler.assembler.lastExclusiveOutcome == .exactMemory)
    session.switchState(.ofCommitting(textToCommit: "權力"))
    #expect(proxy.committedText == "權力權力")
    #expect(rejections.count==1)
    #expect(lm.exactCorrection(for: key, timestamp: started + 601) == "權力")
    let reloaded = LXAssembly.LXFacade(isCHS: false, locator: DiskUserDataLocator(), prefs: env.prefs, factory: env.host.factoryDictionary)
    try #require(reloaded.loadNativeSengenMemory(fromLegacyURL: url))
    try #require(reloaded.exactCorrection(for: key, timestamp: started + 601) == "權力")
    #expect(reloaded.exactCorrection(for:general,timestamp:started+601) == "權利")
    #expect(reloaded.sengenNativeRejections(readings:readings,precedingContext:actualContext,timestamp:started+601)[2]?.surface=="權利")
    #expect(reloaded.sengenNativeRejections(readings:readings,precedingContext:actualContext,timestamp:started+1800).isEmpty)
    #expect(reloaded.sengenNativeExactMemory(readings:readings,precedingContext:"行使行政",timestamp:started+601) == .learned("權利"))
    try reloaded.clearNativeSengenMemory()
    let cleared = LXAssembly.LXFacade(isCHS: false, locator: DiskUserDataLocator(), prefs: env.prefs,
                                     factory: env.host.factoryDictionary)
    try #require(cleared.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(cleared.exactCorrection(for: key, timestamp: started + 601) == nil)
  }

}
#endif
