// SPDX-License-Identifier: LGPL-3.0-or-later
#if SENGEN_YUKIBA_EXCLUSIVE_BUILD
import Foundation
import SengenComposition
import LexiconAssembly
import Shared
import Testing
@testable import SengenInputRuntime

/// Replaces the historical POM recall assumptions with native local-selection checks.
@MainActor
struct SengenNativeSelectionSafetyTests {
  @Test func uncommittedSplitSelectionAndCancellationLeaveNoMemory() throws {
    let env = TestEnvironment()
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    handler.assembler.yukibaExclusiveEnabled = true
    let readings = ["ㄉㄤˇ", "ㄢˋ", "ㄕˋ"]
    handler.assembler.gramQuerier = { input in
      let keys = input.map(\.first)
      switch keys {
      case readings: return [.init(keyArray: keys, current: "檔案室", probability: 0)]
      case Array(readings.prefix(2)): return [.init(keyArray: keys, current: "檔案", probability: -2)]
      case [readings[0]]: return [.init(keyArray: keys, current: "檔", probability: -4)]
      case [readings[1]]: return [.init(keyArray: keys, current: "案", probability: -4)]
      case [readings[2]]: return [
        .init(keyArray: keys, current: "室", probability: 0),
        .init(keyArray: keys, current: "是", probability: -2),
      ]
      default: return []
      }
    }
    try handler.assembler.insertKeys(readings.map { .singleKey($0) })
    let original = handler.assembler.assembledSentence
    let originalText = original.values.joined()
    try #require(originalText == "檔案室")
    let candidate = SengenComposition.CandidatePair(keyArray: [readings[2]], value: "是")
    try handler.assembler.overrideCandidate(candidate, at: 2, type: .withSpecified, isExplicitlyOverridden: true)
    handler.stageSengenSelection(candidate, from: original, at: 2)
    #expect(handler.assembler.assembledSentence.values.joined() == "檔案是")
    #expect(handler.pendingYukibaLocalSelections[2] == candidate)
    #expect(env.lx.activeSengenShortMemories().isEmpty)
    #expect(env.lx.rememberedCorrections().isEmpty)

    handler.clear()
    #expect(handler.pendingYukibaLocalSelections.isEmpty)
    #expect(handler.pendingSengenCharacterSelections.isEmpty)
    #expect(handler.pendingExactCorrection == nil)
    #expect(env.lx.activeSengenShortMemories().isEmpty)
    #expect(env.lx.rememberedCorrections().isEmpty)
    try handler.assembler.insertKeys(readings.map { .singleKey($0) })
    #expect(handler.assembler.assembledSentence.values.joined() == originalText)
    #expect(handler.assembler.totalAssemblyHomaRuns == 0)
  }

  @Test func legacySuggestionCannotMutateExclusiveRoute() throws {
    let env = TestEnvironment()
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    handler.assembler.yukibaExclusiveEnabled = true
    let readings = ["ㄌㄧㄡˊ", "ㄧˋ"]
    handler.assembler.gramQuerier = { input in
      let keys = input.map(\.first)
      if keys == [readings[0]] { return [.init(keyArray: keys, current: "留", probability: -4)] }
      if keys == [readings[1]] { return [.init(keyArray: keys, current: "意", probability: -4)] }
      if keys == readings {
        return [.init(keyArray: keys, current: "留意", probability: 0),
                .init(keyArray: keys, current: "流易", probability: -2)]
      }
      return []
    }
    try handler.assembler.insertKeys(readings.map { .singleKey($0) })
    let before = handler.assembler.assembledSentence.values.joined()
    try #require(before == "留意")
    env.lx.memorizePerception((ngramKey: "()&()&(ㄌㄧㄡˊ-ㄧˋ,流易)", candidate: "流易"),
      timestamp: Date().timeIntervalSince1970)
    #expect(handler.retrievePOMSuggestions(apply: false).isEmpty)
    #expect(handler.retrievePOMSuggestions(apply: true).isEmpty)
    #expect(handler.assembler.assembledSentence.values.joined() == before)
    #expect(handler.assembler.assemble().values.joined() == before)
    #expect(env.lx.rememberedCorrections().isEmpty)
    #expect(env.lx.activeSengenShortMemories().isEmpty)
    #expect(handler.assembler.totalAssemblyHomaRuns == 0)
  }
}
#endif
