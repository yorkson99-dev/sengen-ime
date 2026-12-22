import Foundation
import Shared
import Testing
import TrieKit
@testable import LexiconAssembly
@testable import SengenInputRuntime

@Suite(.serialized)
struct SengenPunctuationTests {
  @MainActor @Test("RC2: actual TextMap and product input event path",
    .enabled(if: ProcessInfo.processInfo.environment["SENGEN_RC2_TEXTMAPS"] != nil))
  func rc2FunctionalTextMaps() throws {
    guard let paths = ProcessInfo.processInfo.environment["SENGEN_RC2_TEXTMAPS"] else { return }
    for entry in paths.split(separator: "\n") {
      let fields = entry.split(separator: "=", maxSplits: 1)
      let path = String(fields[1])
      let expected = fields[0] != "rc1"
      let env = TestEnvironment()
      env.host.factoryDictionary.trie = try VanguardTrie.TextMapTrie(
        data: Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe])
      )
      env.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
      env.prefs.upperCaseLetterKeyBehavior = 0
      env.prefs.useSCPCTypingMode = false
      let proxy = MockClientProxy()
      let session = InputSession(preallocated: (), manuallyAssignedClientProxy: proxy, host: env.host)
      session.ui = MockSessionUI()
      session.inputMode = .imeModeCHT
      session.isASCIIMode = false
      session.isActivated = true
      session.syncCurrentSessionID()
      InputSession.current = session
      defer { InputSession.current = nil }
      let handler = try #require(session.inputHandler)
      handler.ensureKeyboardParser()
      func send(_ text: String, _ base: String, _ code: UInt16, shift: Bool = false) {
        _ = session.handleEvent(KBEvent.KeyEventData(
          flags: shift ? [.shift] : [], chars: text, charsSansModifiers: base, keyCode: code
        ).asEvent)
      }
      send("?", "/", 44, shift: true)
      let empty = session.state.displayedText
      #expect(empty.contains("？") == expected)
      _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
      proxy.clear()
      send("s", "s", 1)
      send("u", "u", 32)
      send("3", "3", 20)
      send("A", "a", 0, shift: true)
      send("?", "/", 44, shift: true)
      send("c", "c", 8)
      send("l", "l", 37)
      send("3", "3", 20)
      let marked = session.state.displayedText
      print("RC2_KEYBOARD \(fields[0]) empty=\(empty) marked=\(marked)")
      #expect(proxy.committedText.isEmpty)
      #expect(marked.contains("A") == expected)
      #expect(marked.contains("？") == expected)
      _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
      #expect(proxy.committedText == marked)
    }
  }

  @Test("Sengen: Enter commits unfinished Zhuyin without candidate conversion")
  func rawZhuyinEnter() {
    let env = TestEnvironment()
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    let session = MockSession()
    session.inputHandler = handler
    handler.session = session
    env.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    handler.ensureKeyboardParser()
    for (key, code) in [("1", 18), ("j", 38), (",", 43)] {
      let event = KBEvent.KeyEventData(chars: key, charsSansModifiers: key, keyCode: UInt16(code)).asEvent
      #expect(handler.triageInput(event: event))
    }
    #expect(handler.composer.getComposition() == "ㄅㄨㄝ")
    #expect(handler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(session.recentCommissions.joined() == "ㄅㄨㄝ")
  }

  @Test("Sengen: Shift backslash inserts ellipsis and keeps alternate candidates")
  func ellipsis() {
    let env = TestEnvironment()
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    let session = MockSession()
    session.inputHandler = handler
    handler.session = session
    env.prefs.useSCPCTypingMode = false
    let event = KBEvent.KeyEventData(flags: [.shift], chars: "|", charsSansModifiers: "\\", keyCode: 42).asEvent
    #expect(handler.triageInput(event: event))
    #expect(session.state.displayedText == "⋯⋯")
    #expect(session.state.type == .ofInputting)
    #expect(handler.currentLM.unigramsFor(keyArray: ["_sengen_ellipsis"]).map(\.current) == ["⋯⋯", "……", "…"])
  }
}

extension LibVanguardTestsRoot.InputHandlerTests.Session {
  @Test("Sengen: legacy Electron setting does not force floating composition")
  func sengenInlineChatOverride() {
    var prefs = testSession.prefs
    prefs.securityHardenedCompositionBuffer = false
    prefs.alwaysUsePCBWithElectronBasedClients = true
    testSession.isClientElectronBased = true
    testSession.clientBundleIdentifier = "com.openai.codex"
    prefs.clientsIMKTextInputIncapable = ["com.openai.codex": false]
    #expect(testSession.clientMitigationLevel == 1)
    prefs.clientsIMKTextInputIncapable = ["com.openai.codex": true]
    #expect(testSession.clientMitigationLevel == 2)
    prefs.clientsIMKTextInputIncapable = [:]
    #expect(testSession.clientMitigationLevel == 1)
  }
}
