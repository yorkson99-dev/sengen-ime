// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenComposition
import LXAssemblyMaterials4Tests
import Shared
import Testing

import HomaSharedTestComponents
@testable import LexiconAssembly
@testable import SengenInputRuntime
@testable import Tekkon

// Product regression cases retained from the historical POM suite.
// Legacy suggestion algorithms are retired; these cases check observable safety and composition.

extension LibVanguardTestsRoot.InputHandlerTests {
  @Test("Sengen: aborting a split candidate preserves a newly added word")
  func testSengenSplitCandidateAbortAndNewWord() throws {
    // Manual split and subsequent lexicon insertion must remain independent.
    // 備註：該測試用例沒必要鏡照至 MainAssemblyTests。
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.prefs.useRearCursorMode = false
    testHandler.prefs.enforceETenDOSCandidateSequence = false
    testHandler.prefs.useSCPCTypingMode = false
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
    }
    testHandler.currentLM.clearTemporaryData(isFiltering: false)
    testHandler.currentLM.insertTemporaryData(
      unigram: .init(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], current: "年中", probability: -4.329),
      isFiltering: false
    )
    clearTestPOM()
    vCTestLog("測試組句：年中")
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("su065j/ ")
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["年中"])
    #expect(throws: Never.self) { try testHandler.assembler.moveCursorStepwise(to: .rear) }
    #expect(throws: Never.self) { try testHandler.assembler.moveCursorStepwise(to: .rear) }
    #expect(throws: SengenComposition.Exception.self) { try testHandler.assembler.moveCursorStepwise(to: .rear) }
    #expect(testHandler.assembler.isCursorAtAssemblerEdge(direction: .rear))
    testSession.switchState(testHandler.generateStateOfCandidates())
    let candidateIndex = try #require(testSession.state.candidates.firstIndex { $0.value == "粘" })
    testSession.candidatePairSelectionConfirmed(at: candidateIndex)
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["粘", "中"])
    testSession.switchState(.ofAbortion())
    // 模擬手動加詞的情況。
    testHandler.currentLM.insertTemporaryData(
      unigram: .init(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], value: "年終", score: 0),
      isFiltering: false
    )
    typeSentence("su065j/ ")
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["年終"])
  }

  @Test("Sengen: consolidation at either candidate cursor edge")
  func testSengenConsolidationAtCursorEdge() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }

    // 情境 A：後置游標模式，游標位於最前端（frontest edge；cursor == length；對後置模式而言為無效邊緣、預期被糾正）。
    testHandler.prefs.useSCPCTypingMode = false
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    testHandler.prefs.useRearCursorMode = true
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("xu.6u4")
    #expect(testHandler.assembler.assembledSentence.map(\.value).joined() == "留意")
    testHandler.assembler.cursor = testHandler.assembler.length
    #expect(
      testHandler.assembler.cursor == testHandler.assembler.length,
      "cursor: \(testHandler.assembler.cursor), length: \(testHandler.assembler.length)"
    )
    #expect(testHandler.isInvalidEdgeCursorSituation())
    // `actualNodeCursorPosition` 應指向最後一個節點索引
    #expect(testHandler.actualNodeCursorPosition == max(testHandler.assembler.length - 1, 0))
    // 直接產生候選狀態以避免 MockSession 的額外狀態變化
    let cursorPriorToGeneratingCandidateState = testHandler.assembler.cursor
    #expect(cursorPriorToGeneratingCandidateState == testHandler.assembler.length)
    let candidateState = testHandler.generateStateOfCandidates()
    let cursorAfterGeneratingCandidateState = testHandler.assembler.cursor
    // `generateStateOfCandidates` 可能會為了避免無效邊緣游標而移動游標；確認其結果為有效位置
    #expect(
      !testHandler.isInvalidEdgeCursorSituation(),
      "Cursor remains at invalid edge: \(cursorAfterGeneratingCandidateState)"
    )
    // 診斷：同時檢查 `endAt` 候選
    let rawCandidatesEnd = testHandler.assembler.fetchCandidates(filter: .endAt)
    #expect(!rawCandidatesEnd.isEmpty, "raw endAt candidates should not be empty")
    #expect(
      !candidateState.candidates.isEmpty,
      "generated state candidates should not be empty"
    )
    // 現在將狀態套用到 session，並確認選字能正常運作
    testSession.switchState(candidateState)
    testSession.candidatePairSelectionConfirmed(at: 0)
    // 確認選字沒有崩潰且組字結果非空
    #expect(!(testHandler.assembler.assembledSentence.map(\.value)).joined().isEmpty)

    // 情境 B：前置游標模式，游標位於最後端（cursor == 0；對前置模式而言為無效邊緣、預期被糾正）。
    testHandler.clear()
    testHandler.prefs.useRearCursorMode = false
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("xu.6u4")
    #expect(testHandler.assembler.assembledSentence.map(\.value).joined() == "留意")
    testHandler.assembler.cursor = 0
    #expect(testHandler.assembler.cursor == 0)
    #expect(testHandler.isInvalidEdgeCursorSituation())
    testSession.switchState(testHandler.generateStateOfCandidates())
    testSession.candidatePairSelectionConfirmed(at: 0)
    #expect(!(testHandler.assembler.assembledSentence.map(\.value)).joined().isEmpty)
  }

  @Test("Sengen: direct furious candidate confirmation does not persist memory")
  func testSengenFuriousDirectConfirmationNoMemory() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    clearTestPOM()

    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.prefs.furiousTypingEnabled4Pinyin = false
      testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
      testHandler.ensureKeyboardParser()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
      testSession.resetInputHandler(forceComposerCleanup: true)
    }

    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.keyboardParser = KeyboardParser.ofHanyuPinyin.rawValue
    testHandler.ensureKeyboardParser()
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true // POM 讀取閘門打開。
    testHandler.prefs.furiousTypingEnabled4Pinyin = true
    testHandler.currentLM.syncPrefs()

    // 「shima」：auto-chop 提交 shi、前方 ma 暫存於注拼槽、copilot 候選窗顯示。
    typeSentence("shima")
    #expect(testHandler.assembler.keys.count == 1)
    #expect(testHandler.composer.romajiBuffer == "ma")
    #expect(!testSession.state.candidates.isEmpty)

    // 以 Enter 直遞語義就地確認前方候選（預設 memorizePOM == false；保留組字器內容）。
    testHandler.confirmFuriousFrontCandidate(testSession.state.candidates.first!)
    #expect(testHandler.assembler.keys.count == 2)

    // Inspect actual memory, not the retired suggestion callback.
    #expect(testHandler.currentLM.activeSengenShortMemories().isEmpty)
    #expect(testHandler.currentLM.rememberedCorrections().isEmpty)
    #expect(testHandler.pendingYukibaLocalSelections.isEmpty)
  }

  @Test("Sengen: disabled memory preserves composition")
  func testSengenDisabledMemoryKeepsComposition() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    clearTestPOM()

    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.prefs.furiousTypingEnabled4Pinyin = false
      testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
      testHandler.ensureKeyboardParser()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
      testSession.resetInputHandler(forceComposerCleanup: true)
    }

    [
      .init(keyArray: ["ㄕˋ"], value: "是", score: -6),
      .init(keyArray: ["ㄇㄚ"], value: "媽", score: -8),
      .init(keyArray: ["ㄇㄚˊ"], value: "麻", score: -8),
      .init(keyArray: ["ㄇㄚ˙"], value: "嗎", score: -2),
    ].forEach {
      testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
    }
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.keyboardParser = KeyboardParser.ofHanyuPinyin.rawValue
    testHandler.ensureKeyboardParser()
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false // 關閉主開關（全通道停用）。
    testHandler.prefs.furiousTypingEnabled4Pinyin = true
    testHandler.currentLM.syncPrefs()

    testHandler.currentLM.memorizePerception(
      (ngramKey: "(ㄕˋ,是)&(ㄇㄚ,媽)", candidate: "媽"),
      timestamp: Date().timeIntervalSince1970
    )

    // 「shima」→ 空白鍵固化前方：主開關關閉 ⇒ 無建議、無 n-gram 餵入，組句維持 LM 最佳猜測「是嗎」。
    typeSentence("shima")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData(chars: " ", keyCode: 49).asEvent)

    #expect(testHandler.composer.romajiBuffer.isEmpty)
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["是", "嗎"])
  }

  @Test("Sengen: misaligned legacy memory cannot inject a candidate")
  func testSengenMisalignedLegacyMemoryIgnored() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    clearTestPOM()
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.prefs.furiousTypingEnabled4Pinyin = false
      testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
      testHandler.ensureKeyboardParser()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
      testSession.resetInputHandler(forceComposerCleanup: true)
    }
    [
      .init(keyArray: ["ㄕˊ"], value: "時", score: -1),
      .init(keyArray: ["ㄕˋ"], value: "是", score: -1),
    ].forEach {
      testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
    }
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.keyboardParser = KeyboardParser.ofHanyuPinyin.rawValue
    testHandler.ensureKeyboardParser()
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    testHandler.prefs.furiousTypingEnabled4Pinyin = false // 非狂拼（全拼帶調）。
    testHandler.currentLM.syncPrefs()

    // 錯位記憶：單 ㄕˊ 讀音、候選「體式」(2 字)。
    testHandler.currentLM.memorizePerception(
      (ngramKey: "()&()&(ㄕˊ,體式)", candidate: "體式"), timestamp: Date().timeIntervalSince1970
    )
    typeSentence("shi2")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData(chars: " ", keyCode: 49).asEvent)
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["時"])

    // 對照：無記憶時亦為「時」。
    testSession.switchState(.ofAbortion())
    testSession.resetInputHandler(forceComposerCleanup: true)
    clearTestPOM()
    typeSentence("shi2")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData(chars: " ", keyCode: 49).asEvent)
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["時"])
  }

  @Test("Sengen: legacy cross-tone memory cannot hijack first tone")
  func testSengenLegacyCrossToneIgnored() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    clearTestPOM()
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.prefs.furiousTypingEnabled4Pinyin = false
      testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
      testHandler.ensureKeyboardParser()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
      testSession.resetInputHandler(forceComposerCleanup: true)
    }
    [
      .init(keyArray: ["ㄕㄥ"], value: "生", score: -1),
      .init(keyArray: ["ㄕㄥ"], value: "甥", score: -2),
      .init(keyArray: ["ㄕㄥˋ"], value: "聖", score: -2),
    ].forEach {
      testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
    }
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.keyboardParser = KeyboardParser.ofHanyuPinyin.rawValue
    testHandler.ensureKeyboardParser()
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    testHandler.prefs.furiousTypingEnabled4Pinyin = false // 非狂拼（全拼帶調 sheng1＝單鍵 ㄕㄥ）。
    testHandler.currentLM.syncPrefs()

    // 記憶「(活)→聖(ㄕㄥˋ)」：ㄕㄥˋ 記憶不得注入 ㄕㄥ（第一聲）節點。
    testHandler.currentLM.memorizePerception(
      (ngramKey: "(ㄏㄨㄛˊ,活)&(ㄕㄥˋ,聖)", candidate: "聖"),
      timestamp: Date().timeIntervalSince1970
    )

    // 打 sheng1 → 組句「生」（非「聖」）。
    typeSentence("sheng1")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData(chars: " ", keyCode: 49).asEvent)
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["生"])

    // 對照：無記憶時亦為「生」。
    testSession.switchState(.ofAbortion())
    testSession.resetInputHandler(forceComposerCleanup: true)
    clearTestPOM()
    typeSentence("sheng1")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData(chars: " ", keyCode: 49).asEvent)
    #expect(testHandler.assembler.assembledSentence.map(\.value) == ["生"])
  }
}
