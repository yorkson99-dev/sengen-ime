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
  @Test("Sengen Beta.3: a large single-reading node accepts every explicitly displayed glyph")
  func largeCandidateNodeManualSelection() throws {
    let env = TestEnvironment()
    env.prefs.useRearCursorMode = true
    let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
    let a = handler.assembler
    a.yukibaExclusiveEnabled = true
    let reading = "ㄧˋ"
    let glyphs = (0..<363).map { String(UnicodeScalar(0x4E00 + $0)!) }
    a.gramQuerier = { input in
      let keys = input.map(\.first)
      guard keys == [reading] else { return [] }
      return glyphs.enumerated().map {
        .init(keyArray: keys, current: $0.element, probability: -Double($0.offset) / 100)
      }
    }
    try a.insertKey(reading)
    a.cursor = 0; a.marker = 0
    let listed = a.fetchCandidates(at: 0, filter: .beginAt).map(\.pair)
    try #require(listed.count == 363)
    for index in [0, 1, 8, 9, 255, 256, 362] {
      let selected = listed[index]
      a.cursor = 0; a.marker = 0
      #expect(a.yukibaCanApplyManualGlyph(selected, at: 0))
      handler.consolidateNode(candidate: (keyArray: selected.keyArray, value: selected.value),
        respectCursorPushing: false, preConsolidate: true,
        skipObservation: true, explicitlyChosen: true)
      #expect(a.assembledSentence.values.joined() == selected.value)
      #expect(a.yukibaHasExplicitSelection(selected, at: 0))
    }
    #expect(a.totalAssemblyHomaRuns == 0)
  }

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

  @Test(arguments:[true,false])
  func candidateWindowManualGlyphRejoinsWithoutConsolidatingNeighbours(preConsolidate:Bool) throws {
    let env=TestEnvironment()
    env.prefs.fetchSuggestionsFromPerceptionOverrideModel=true
    env.prefs.useRearCursorMode=true
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    a.yukibaExclusiveEnabled=true
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ","ㄕㄨㄟˇ"]
    a.gramQuerier={ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[("鍵",0),("建",-4)]
      case [keys[1]]:pairs=[("設",0)]
      case [keys[2]]:pairs=[("水",0)]
      case Array(keys.prefix(2)):pairs=[("鍵設",8),("建設",3)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    try #require(a.assembledSentence.values==["鍵設","水"])
    a.cursor=0;a.marker=0
    let chosen=SengenComposition.CandidatePair(keyArray:[keys[0]],value:"建")
    #expect(a.yukibaCanApplyManualGlyph(chosen,at:0))
    handler.consolidateNode(candidate:(keyArray:chosen.keyArray,value:chosen.value),
      respectCursorPushing:true,preConsolidate:preConsolidate,skipObservation:true,explicitlyChosen:true)
    #expect(a.assembledSentence.values==["建設","水"])
    #expect(a.yukibaHasExplicitSelection(chosen,at:0))
    #expect(a.cursor==1)
    #expect(a.totalAssemblyHomaRuns==0)
  }

  @Test(arguments:[true,false])
  func deletingPartOfRejoinedWordDoesNotInventManualLocks(deletePinned:Bool) throws {
    let env=TestEnvironment()
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    a.yukibaExclusiveEnabled=true
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ","ㄔㄨˋ","ㄕㄨㄟˇ"]
    a.gramQuerier={ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[("件",0),("建",-1)]
      case [keys[1]]:pairs=[("攝",0),("設",-1)]
      case [keys[2]]:pairs=[("處",0)]
      case [keys[3]]:pairs=[("水",0)]
      case Array(keys.prefix(3)):pairs=[("建攝處",8),("建設處",3)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    let choice=SengenComposition.CandidatePair(keyArray:[keys[1]],value:"設")
    try a.overrideCandidate(choice,at:1,type:.withSpecified,isExplicitlyOverridden:true)
    try #require(a.assembledSentence.values==["建設處","水"])
    a.cursor=deletePinned ? 2 : 0;a.marker=a.cursor
    let direction:SengenComposition.Assembler.TypingDirection=deletePinned ? .rear : .front
    // Both operations cut the interior of the displayed word. The old
    // path-based isExplicit check would have fabricated a repair lock.
    #expect(a.assembledSentence.isCursorCuttingRegion(cursor:1))
    #expect(KeyDropContext.getManualOverrideKeyDropContext(for:direction,from:handler)==nil)
    #expect(handler.dropKey(direction:direction))
    if deletePinned {
      #expect(a.assembledSentence.values.joined()=="件處水")
      let hasExplicitSelection = a.assembledSentence.contains { $0.isExplicit }
      #expect(!hasExplicitSelection)
    } else {
      #expect(a.assembledSentence.values.joined()=="設處水")
      #expect(a.yukibaHasExplicitSelection(choice,at:0))
      #expect(!a.yukibaHasExplicitSelection(.init(keyArray:[keys[2]],value:"處"),at:1))
    }
    #expect(a.totalAssemblyHomaRuns==0)
  }

  @Test(arguments:[true,false])
  func sequentialNativeCandidateConfirmationsKeepEarlierGlyphs(editWholeWord:Bool) throws {
    let env=TestEnvironment()
    env.prefs.useRearCursorMode=true
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ","ㄔㄨˋ"]
    a.gramQuerier={ input in
      let r=input.map(\.first)
      let entries:[(String,Double)]
      switch r {
      case [keys[0]]:entries=[("鍵",0),("建",-4)]
      case [keys[1]]:entries=[("攝",0),("設",-4)]
      case [keys[2]]:entries=[("處",0)]
      case keys:entries=[("鍵攝處",8),("建攝處",6),("建設處",3)]
      default:entries=[]
      }
      return entries.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    if editWholeWord {
      try a.overrideCandidate(.init(keyArray:keys,value:"鍵攝處"),at:0,type:.withSpecified,isExplicitlyOverridden:true)
    }
    let first=SengenComposition.CandidatePair(keyArray:[keys[0]],value:"建")
    let second=SengenComposition.CandidatePair(keyArray:[keys[1]],value:"設")
    for (position,choice) in [(0,first),(1,second)] {
      a.cursor=position;a.marker=position
      handler.consolidateNode(candidate:(keyArray:choice.keyArray,value:choice.value),
        respectCursorPushing:false,preConsolidate:true,skipObservation:true,explicitlyChosen:true)
      #expect(a.yukibaHasExplicitSelection(choice,at:position))
    }
    #expect(a.assembledSentence.values==["建設處"])
    #expect(a.yukibaHasExplicitSelection(first,at:0))
    #expect(a.yukibaHasExplicitSelection(second,at:1))
    #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[2]],value:"處"),at:2)==editWholeWord)
    #expect(a.totalAssemblyHomaRuns==0)
  }

  @Test(arguments:[true,false])
  func rejectedNativeWordRevisionDoesNotFallBackToConsolidation(missingSurvivor:Bool) throws {
    let env=TestEnvironment()
    env.prefs.useRearCursorMode=true
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ"]
    a.gramQuerier={ input in
      let r=input.map(\.first)
      switch r {
      case [keys[0]]: return [.init(keyArray:r,current:"鍵",probability:0),.init(keyArray:r,current:"建",probability:-4)]
      case [keys[1]]: return missingSurvivor ? [.init(keyArray:r,current:"攝",probability:0)] :
        [.init(keyArray:r,current:"設",probability:0)]
      case keys: return [.init(keyArray:r,current:"鍵設",probability:8),.init(keyArray:r,current:"建設",probability:3)]
      default:return []
      }
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    let word=SengenComposition.CandidatePair(keyArray:keys,value:"鍵設")
    try a.overrideCandidate(word,at:0,type:.withSpecified,isExplicitlyOverridden:true)
    a.cursor=0;a.marker=0
    let before=a.config
    let score=a.mostRecentPathScore
    let requests=a.totalAssemblyRequests
    #expect(a.yukibaHasManualWordCovering(at:0))
    handler.consolidateNode(candidate:(keyArray:[keys[0]],value:missingSurvivor ? "建" : "見"),
      respectCursorPushing:true,preConsolidate:true,skipObservation:false,explicitlyChosen:true)
    #expect(a.config==before)
    #expect(a.mostRecentPathScore==score)
    #expect(a.totalAssemblyRequests==requests)
    #expect(a.yukibaHasExplicitSelection(word,at:0))
    #expect(handler.pendingYukibaLocalSelections.isEmpty)
  }

  @Test(arguments:[true,false])
  func structuralEditPreservesSurvivingManualWordGlyphs(insert:Bool) throws {
    let env=TestEnvironment()
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ","ㄔㄨˋ"]
    let extra="ㄕㄨㄟˇ"
    a.gramQuerier={ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[("件",0),("建",-2)]
      case [keys[1]]:pairs=[("攝",0),("設",-2)]
      case [keys[2]]:pairs=[("觸",0),("處",-2)]
      case [extra]:pairs=[("水",0)]
      case keys:pairs=[("建設處",3)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    try a.overrideCandidate(.init(keyArray:keys,value:"建設處"),at:0,type:.withSpecified,isExplicitlyOverridden:true)
    a.cursor=1;a.marker=1
    if insert {
      try a.insertKey(extra)
      #expect(a.assembledSentence.values.joined()=="建水設處")
      #expect(!a.yukibaHasExplicitSelection(.init(keyArray:[extra],value:"水"),at:1))
      #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[1]],value:"設"),at:2))
    } else {
      #expect(handler.dropKey(direction:.front))
      #expect(a.assembledSentence.values.joined()=="建處")
    }
    #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[0]],value:"建"),at:0))
    #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[2]],value:"處"),at:insert ? 3 : 1))
    #expect(a.totalAssemblyHomaRuns==0)
  }

  @Test(arguments:[true,false])
  func structuralEditRejectsMissingSurvivingGlyphWithoutLosingWord(insert:Bool) throws {
    let env=TestEnvironment()
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ","ㄔㄨˋ"]
    a.gramQuerier={ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[("件",0)]
      case [keys[1]]:pairs=[("設",0)]
      case [keys[2]]:pairs=[("處",0)]
      case ["ㄕㄨㄟˇ"]:pairs=[("水",0)]
      case keys:pairs=[("建設處",3)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    let word=SengenComposition.CandidatePair(keyArray:keys,value:"建設處")
    try a.overrideCandidate(word,at:0,type:.withSpecified,isExplicitlyOverridden:true)
    a.cursor=1;a.marker=1
    let before=a.config,score=a.mostRecentPathScore
    if insert {
      #expect(throws:SengenComposition.Exception.self) {try a.insertKey("ㄕㄨㄟˇ")}
    } else {#expect(!handler.dropKey(direction:.front))}
    #expect(a.config==before)
    #expect(a.mostRecentPathScore==score)
    #expect(a.yukibaHasExplicitSelection(word,at:0))
  }

  @Test func overlappingMultiwordSelectionPreservesOutsideManualGlyphs() throws {
    let env=TestEnvironment()
    env.prefs.useRearCursorMode=true
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    a.yukibaExclusiveEnabled=true
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ","ㄔㄨˋ"]
    a.gramQuerier={ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[("件",0),("建",-2)]
      case [keys[1]]:pairs=[("攝",0),("設",-2)]
      case [keys[2]]:pairs=[("處",0)]
      case Array(keys.prefix(2)):pairs=[("建設",4)]
      case Array(keys.suffix(2)):pairs=[("攝處",3)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    let old=SengenComposition.CandidatePair(keyArray:Array(keys.prefix(2)),value:"建設")
    try a.overrideCandidate(old,at:0,type:.withSpecified,isExplicitlyOverridden:true)
    a.cursor=1;a.marker=1
    handler.consolidateNode(candidate:(keyArray:Array(keys.suffix(2)),value:"攝處"),
      respectCursorPushing:false,preConsolidate:true,skipObservation:true,explicitlyChosen:true)
    #expect(a.assembledSentence.values.joined()=="建攝處")
    #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[0]],value:"建"),at:0))
    #expect(a.yukibaHasExplicitSelection(.init(keyArray:Array(keys.suffix(2)),value:"攝處"),at:1))
    #expect(!a.yukibaHasExplicitSelection(old,at:0))
    #expect(a.totalAssemblyHomaRuns==0)
  }

  @Test(arguments:[true,false])
  func overlappingWordSelectionBridgesTwoManualWordsAtomically(missingSurvivor:Bool) throws {
    let env=TestEnvironment()
    env.prefs.useRearCursorMode=true
    let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
    let a=handler.assembler
    a.yukibaExclusiveEnabled=true
    let keys=["ㄐㄧㄢˋ","ㄕㄜˋ","ㄔㄨˋ","ㄕㄨㄟˇ"]
    a.gramQuerier={ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=missingSurvivor ? [("件",0)] : [("件",0),("建",-2)]
      case [keys[1]]:pairs=[("攝",0),("設",-2)]
      case [keys[2]]:pairs=[("處",0)]
      case [keys[3]]:pairs=[("水",0),("稅",-2)]
      case Array(keys[0..<2]):pairs=[("建設",4)]
      case Array(keys[1..<3]):pairs=[("攝處",3)]
      case Array(keys[2..<4]):pairs=[("處水",4)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    let left=SengenComposition.CandidatePair(keyArray:Array(keys[0..<2]),value:"建設")
    let right=SengenComposition.CandidatePair(keyArray:Array(keys[2..<4]),value:"處水")
    try a.overrideCandidate(left,at:0,type:.withSpecified,isExplicitlyOverridden:true)
    try a.overrideCandidate(right,at:2,type:.withSpecified,isExplicitlyOverridden:true)
    a.cursor=2;a.marker=2
    let original=a.config,score=a.mostRecentPathScore
    let middle=SengenComposition.CandidatePair(keyArray:Array(keys[1..<3]),value:"攝處")
    handler.consolidateNode(candidate:(keyArray:middle.keyArray,value:middle.value),
      respectCursorPushing:false,preConsolidate:true,skipObservation:true,explicitlyChosen:true)
    if missingSurvivor {
      #expect(a.config==original)
      #expect(a.mostRecentPathScore==score)
      #expect(a.yukibaHasExplicitSelection(left,at:0))
      #expect(a.yukibaHasExplicitSelection(right,at:2))
    } else {
      #expect(a.assembledSentence.values.joined()=="建攝處水")
      #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[0]],value:"建"),at:0))
      #expect(a.yukibaHasExplicitSelection(middle,at:1))
      #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[3]],value:"水"),at:3))
      #expect(!a.yukibaHasExplicitSelection(left,at:0))
      #expect(!a.yukibaHasExplicitSelection(right,at:2))
    }
    #expect(a.totalAssemblyHomaRuns==0)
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
