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
      if expected {
        let dash = handler.currentLM.unigramsFor(keyArray: ["_punctuation__"]).map(\.current)
        #expect(dash.first == "—")
        #expect(Array(dash.suffix(2)) == ["／", "＼"])
        for position in 0..<6 {
          let cursor = position % 3
          env.prefs.zhuyinRecoveryModifier = position / 3
          send("s", "s", 1)
          send("u", "u", 32)
          send("3", "3", 20)
          send("c", "c", 8)
          send("l", "l", 37)
          send("3", "3", 20)
          let chinese = session.state.displayedText
          try #require(chinese.count == 2)
          handler.assembler.cursor = cursor
          let chord = KBEvent.KeyEventData(flags: position < 3 ? [.control] : [.option],
            chars: position < 3 ? "\u{6}" : "ƒ", charsSansModifiers: "f", keyCode: 3).asEvent
          #expect(session.handleEvent(chord))
          if position >= 3 {
            let optionA = KBEvent(with: .keyDown, modifierFlags: .option, characters: "å",
                                  charactersIgnoringModifiers: "å", keyCode: 0)
            #expect(session.handleEvent(optionA))
          }
          let mixed = String(chinese.prefix(cursor)) + (position < 3 ? "f" : "fa") + String(chinese.dropFirst(cursor))
          #expect(session.state.displayedText == mixed)
          #expect(proxy.committedText.isEmpty)
          _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
          #expect(proxy.committedText == mixed)
          proxy.clear()
        }
        send("\\", "\\", 42)
        #expect(session.state.displayedText == "、")
        _ = session.handleEvent(KBEvent.KeyEventData.dataEnterReturn.asEvent)
        proxy.clear()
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

  @MainActor @Test("Top row digits use only the configured chord and leave Command to the host")
  func shortcutDigits() {
    for (code, digit) in mapMainAreaNumKey {
      let input = KBEvent.KeyEventData(chars: digit, charsSansModifiers: digit, keyCode: code).asEvent
      #expect(input.mainAreaNumKeyChar == digit)
      for (index, key) in [KBEvent.ModifierFlags.control, .option, .command].enumerated() {
        for preference in 0...2 {
          let enabled = index == preference && preference != 2
          let wide = Array("０１２３４５６７８９").map { String($0) }[Int(digit)!]
          #expect(MockInputHandler.shortcutDigit(digit, flags: key, preference: preference) == (enabled ? digit : nil))
          #expect(MockInputHandler.shortcutDigit(digit, flags: key.union(.shift), preference: preference) == (enabled ? wide : nil))
          #expect(MockInputHandler.shortcutDigit(digit, flags: [], preference: preference) == nil)
          #expect(MockInputHandler.shortcutDigit(digit, flags: [.control, .option], preference: preference) == nil)
        }
      }
    }
  }

  @MainActor @Test("Only the chosen trigger inserts letters, with Control reserved outside composition")
  func letterTrigger() {
    let env = TestEnvironment()
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    let session = MockSession()
    session.inputHandler = handler
    handler.session = session
    env.prefs.useSCPCTypingMode = false
    let control = KBEvent.KeyEventData(flags: [.control], chars: "\u{6}", charsSansModifiers: "f", keyCode: 3).asEvent
    let option = KBEvent.KeyEventData(flags: [.option], chars: "ƒ", charsSansModifiers: "f", keyCode: 3).asEvent
    let command = KBEvent.KeyEventData(flags: [.command], chars: "f", charsSansModifiers: "f", keyCode: 3).asEvent
    env.prefs.zhuyinRecoveryModifier = 0
    #expect(handler.shortcutLetter(control) == nil)
    #expect(handler.shortcutLetter(option) == nil)
    env.prefs.zhuyinRecoveryModifier = 1
    #expect(handler.shortcutLetter(option) == "f")
    #expect(handler.triageInput(event: KBEvent.KeyEventData(chars: "'", charsSansModifiers: "'", keyCode: 39).asEvent))
    for preference in 0...2 {
      env.prefs.zhuyinRecoveryModifier = preference
      #expect(handler.shortcutLetter(control) == (preference == 0 ? "f" : nil))
      #expect(handler.shortcutLetter(option) == (preference == 1 ? "f" : nil))
      #expect(handler.shortcutLetter(command) == nil)
    }
  }

  @MainActor @Test("Option letters with missing or transformed IMK text stay in the marked buffer")
  func optionPhysicalKeys() {
    let env = TestEnvironment()
    env.prefs.zhuyinRecoveryModifier = 1
    env.prefs.useSCPCTypingMode = false
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    let session = MockSession()
    session.inputHandler = handler
    handler.session = session
    let bar = KBEvent.KeyEventData(flags: [.shift], chars: "|", charsSansModifiers: "\\", keyCode: 42).asEvent
    #expect(handler.triageInput(event: bar))
    #expect(handler.triageInput(event: bar))
    handler.assembler.cursor = 1
    for (code, glyph) in [(0, "å"), (14, ""), (3, "ƒ")] {
      let key = KBEvent(with: .keyDown, modifierFlags: .option, characters: glyph,
                        charactersIgnoringModifiers: glyph, keyCode: UInt16(code))
      #expect(handler.triageInput(event: key))
    }
    #expect(session.state.displayedText == "│aef│")
    #expect(handler.assembler.cursor == 4)
    #expect(session.state.type == .ofInputting)
    #expect(session.recentCommissions.isEmpty)
  }

  @MainActor @Test("Option letter preserves marked text at both edges and in the middle")
  func mixedLetters() {
    for cursor in 0...2 {
      let env = TestEnvironment()
      let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
      let session = MockSession()
      session.inputHandler = handler
      handler.session = session
      env.prefs.useSCPCTypingMode = false
      let bar = KBEvent.KeyEventData(flags: [.shift], chars: "|", charsSansModifiers: "\\", keyCode: 42).asEvent
      let letter = KBEvent.KeyEventData(flags: [.option], chars: "å", charsSansModifiers: "a", keyCode: 0).asEvent
      #expect(handler.triageInput(event: bar))
      #expect(handler.triageInput(event: bar))
      handler.assembler.cursor = cursor
      #expect(handler.triageInput(event: letter))
      #expect(session.state.displayedText == ["a││", "│a│", "││a"][cursor])
      #expect(handler.assembler.cursor == cursor + 1)
      #expect(session.recentCommissions.isEmpty)
      #expect(session.state.type == .ofInputting)
    }
  }

  @MainActor @Test("English punctuation stays with the client")
  func asciiPunctuation() {
    let env = TestEnvironment()
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    let session = MockSession()
    session.inputHandler = handler
    handler.session = session
    session.isASCIIMode = true
    let quote = KBEvent.KeyEventData(chars: "'", charsSansModifiers: "'", keyCode: 39).asEvent
    let bar = KBEvent.KeyEventData(flags: [.shift], chars: "|", charsSansModifiers: "\\", keyCode: 42).asEvent
    #expect(!handler.triageInput(event: quote))
    #expect(!handler.triageInput(event: bar))
    #expect(handler.assembler.isEmpty)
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

  @Test("Sengen: apostrophe inserts ellipsis and keeps alternate candidates")
  func ellipsis() {
    let env = TestEnvironment()
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    let session = MockSession()
    session.inputHandler = handler
    handler.session = session
    env.prefs.useSCPCTypingMode = false
    let event = KBEvent.KeyEventData(chars: "'", charsSansModifiers: "'", keyCode: 39).asEvent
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
