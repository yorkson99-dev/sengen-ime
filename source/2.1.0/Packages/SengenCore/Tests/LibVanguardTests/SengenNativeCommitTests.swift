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

}
#endif
