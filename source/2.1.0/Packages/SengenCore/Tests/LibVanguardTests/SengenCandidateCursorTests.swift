// 川源新注音選字游標回歸測試。SPDX-License-Identifier: LGPL-3.0-or-later
import SengenComposition
import Shared
import Testing
@testable import SengenInputRuntime

extension LibVanguardTestsRoot.InputHandlerTests {
  @Test("Sengen: Microsoft New Phonetic uses trailing-word cursor by default")
  func sengenMicrosoftCandidateCursorDefault() throws {
    let handler = try #require(testHandler)
    // 與上游唯音的「詞尾」游標模式對齊，不能誤用 macOS 式預設值。
    #expect(handler.prefs.useRearCursorMode)
    #expect(handler.prefs.dodgeInvalidEdgeCandidateCursorPosition)

    // 句尾呼叫選字時，避免游標落在詞後的虛位，先定位到最後一個已完成音節。
    try handler.assembler.insertKey("ㄅㄛ")
    try handler.assembler.insertKey("ㄅㄛ")
    #expect(handler.assembler.length == 2)
    #expect(handler.assembler.cursor == handler.assembler.length)
    #expect(handler.isInvalidEdgeCursorSituation())

    handler.dodgeInvalidEdgeCursorForCandidateState()
    #expect(handler.assembler.cursor == 1)
    #expect(handler.homaCandidateCursorType == .placedRear)

    // 句中移動後仍使用同一種選字方向；詞首不是微軟式的不合法盡頭。
    handler.assembler.cursor = 0
    #expect(!handler.isInvalidEdgeCursorSituation())
    #expect(handler.homaCandidateCursorType == .placedRear)
  }
}

extension LibVanguardTestsRoot.InputHandlerTests.Session {
  @Test("Sengen: Down and confirm advance across a word and individual characters", arguments: [true, false])
  func sengenSequentialCandidateSelection(rearCursor: Bool) throws {
    testHandler.prefs.useRearCursorMode = rearCursor
    testHandler.prefs.useSCPCTypingMode = false
    testHandler.prefs.cursorPlacementAfterSelectingCandidate = 2
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    let readings = ["ㄌㄧㄡˊ", "ㄧˋ", "ㄌㄩˇ", "ㄅㄛ"]
    for (keys, word) in [(Array(readings.prefix(2)), "留意"), ([readings[2]], "旅"), ([readings[3]], "波")] {
      testHandler.currentLM.insertTemporaryData(
        unigram: SengenComposition.Gram(keyArray: keys, current: word, probability: 10),
        isFiltering: false
      )
    }
    try testHandler.assembler.insertKeys(readings.map { SengenComposition.PossibleKey.singleKey($0) })
    testHandler.assembler.cursor = rearCursor ? 0 : 2
    testSession.switchState(testHandler.generateStateOfInputting())

    for (value, range) in [("留意", 0..<2), ("旅", 2..<3), ("波", 3..<4)] {
      press(.dataArrowDown)
      try #require(testSession.state.type == .ofCandidates)
      let keys = Array(readings[range])
      let index = try #require(
        testSession.state.candidates.firstIndex { $0.value == value && $0.keyArray == keys },
        "Missing \(value) at \(testHandler.assembler.cursor); first candidates: \(testSession.state.candidates.prefix(5).map(\.value))"
      )
      testSession.candidatePairSelectionConfirmed(at: index)
      #expect(testSession.state.type == .ofInputting)
      #expect(testHandler.assembler.cursor == min(readings.count, range.upperBound + (rearCursor ? 0 : 1)))
      #expect(testHandler.backupCursor == nil)
    }
    #expect(testHandler.assembler.assembledSentence.values == ["留意", "旅", "波"])
    #expect(testClientProxy.committedText.isEmpty)
  }
}
