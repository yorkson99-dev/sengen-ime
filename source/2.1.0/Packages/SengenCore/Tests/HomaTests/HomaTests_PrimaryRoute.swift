// SPDX-License-Identifier: LGPL-3.0-or-later
import Testing
@testable import SengenComposition

private let primaryKeys=["ㄐㄧㄚˇ","ㄧˇ"]
private func primaryFixture(_ keys:[SengenComposition.PossibleKey])->[SengenComposition.Gram] {
  let readings=keys.map(\.first)
  switch readings {
  case ["ㄐㄧㄚˇ"]: return [.init(keyArray:readings,current:"甲",probability:0),
    .init(keyArray:readings,current:"假",probability:-2)]
  case ["ㄧˇ"]: return [.init(keyArray:readings,current:"乙",probability:0)]
  case primaryKeys: return [.init(keyArray:readings,current:"甲乙",probability:2)]
  default: return []
  }
}


@Test func exclusiveBaseNeverFallsThroughWithoutProviderOrOnDecline() throws {
  let a=SengenComposition.Assembler(gramQuerier:primaryFixture)
  a.yukibaExclusiveEnabled=true
  try a.insertKeys(primaryKeys)
  #expect(a.lastExclusiveOutcome == .base)
  #expect(a.assembledSentence.values.joined()=="甲乙")
  #expect(a.totalAssemblyHomaRuns==0)
  a.primaryEventRouteProvider={_ in nil}
  _=a.assemble()
  #expect(a.lastExclusiveOutcome == .base)
  #expect(a.totalAssemblyHomaRuns==0)
  #expect(a.totalExclusiveFailures==0)
  let copy=a.copy
  #expect(copy.yukibaExclusiveEnabled)
  #expect(copy.primaryEventRouteProvider==nil)
  _=copy.assemble()
  #expect(copy.totalAssemblyHomaRuns==0)
  #expect(copy.assembledSentence.values.joined()=="甲乙")
  a.primaryEventRouteProvider=nil
  try a.overrideCandidate(.init(keyArray:[primaryKeys[0]],value:"假"),at:0,
    type:.withSpecified,isExplicitlyOverridden:true)
  #expect(a.assembledSentence.values.joined()=="假乙")
  #expect(a.assembledSentence.map(\.isExplicit).contains(true))
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveBaseExactRecallWithoutModelAndNoAutomaticOverride() throws {
  let a=SengenComposition.Assembler(gramQuerier:primaryFixture)
  a.yukibaExclusiveEnabled=true
  a.yukibaExclusiveMemory={ readings,_ in readings==primaryKeys ? "假乙" : nil }
  try a.insertKeys(primaryKeys)
  #expect(a.lastExclusiveOutcome == .exactMemory)
  #expect(a.assembledSentence.values.joined()=="假乙")
  #expect(!a.assembledSentence.map(\.isExplicit).contains(true))
  #expect(a.totalAssemblyHomaRuns==0)
  a.yukibaExclusiveMemory={_,_ in nil}
  _=a.assemble()
  #expect(a.lastExclusiveOutcome == .base)
  #expect(a.assembledSentence.values.joined()=="甲乙")
  a.yukibaExclusiveMemory={_,_ in "不存在"}
  _=a.assemble()
  #expect(a.totalExclusiveMemoryMisses==1)
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveEventCannotSilentlyIgnoreExactMemoryLease() throws {
  for light in [false,true] {
    let a=SengenComposition.Assembler(gramQuerier:primaryFixture)
    a.yukibaExclusiveEnabled=true
    a.yukibaEventUsesLightContext=light
    a.yukibaExclusiveMemory={readings,_ in readings==primaryKeys ? "假乙" : nil}
    a.primaryEventRouteProvider={input in
      guard let i=input.candidates.firstIndex(where:{$0.gram.current=="甲乙"}) else {return nil}
      return .init(generation:input.generation,requestID:input.requestID,candidateIndices:[i],score:100)
    }
    try a.insertKeys(primaryKeys)
    #expect(a.lastExclusiveOutcome == .exactMemory)
    #expect(a.assembledSentence.values.joined()=="假乙")
    #expect(a.lastPrimaryRoute == .invalid)
    #expect(a.totalAssemblyHomaRuns==0)
    #expect(!a.assembledSentence.map(\.isExplicit).contains(true))
    #expect(a.activeYukibaExactSurface==nil)
    // An unavailable memory must not erase an otherwise valid route.
    a.yukibaExclusiveMemory={_,_ in "假丙"}
    _=a.assemble()
    #expect(a.lastExclusiveOutcome == .base)
    #expect(a.assembledSentence.values.joined()=="甲乙")
    #expect(a.totalExclusiveMemoryMisses==1)
  }
}

@Test func exclusiveExactAdoptionIsInvalidatedWhenTheDisplayedPathIsReplaced() throws {
  let assembler = SengenComposition.Assembler(gramQuerier: primaryFixture)
  assembler.yukibaExclusiveEnabled = true
  assembler.yukibaExclusiveMemory = { readings, _ in readings == primaryKeys ? "假乙" : nil }
  try assembler.insertKeys(primaryKeys)
  #expect(assembler.lastExclusiveOutcome == .exactMemory)
  let displayed = assembler.assembledSentence
  assembler.assembledSentence = displayed
  #expect(assembler.lastExclusiveOutcome == .notRequested)
  #expect(assembler.assembledSentence.values.joined() == "假乙")
  assembler.assemble()
  #expect(assembler.lastExclusiveOutcome == .exactMemory)
  assembler.clear()
  #expect(assembler.lastExclusiveOutcome == .notRequested)
}

@Test func exclusiveBaseSupportsAlternativesSymbolsAndLongInput() throws {
  let a=SengenComposition.Assembler(gramQuerier:{ keys in
    guard keys.count==1,let key=keys.first else {return []}
    if key.allValues.contains("ㄊㄤ") {return [.init(keyArray:["ㄊㄤ"],current:"湯",probability:-1)]}
    if key.allValues.contains("_symbol") {return [.init(keyArray:["_symbol"],current:"……",probability:0)]}
    return []
  })
  a.yukibaExclusiveEnabled=true
  try a.insertKeys(Array(repeating:SengenComposition.PossibleKey.singleKey("ㄊㄤ"),count:40))
  #expect(a.assembledSentence.values.joined()==String(repeating:"湯",count:40))
  try a.insertKeys([.multipleKeys(["ㄊㄤˊ","ㄊㄤ"]),.singleKey("_symbol")])
  #expect(a.assembledSentence.values.joined()==String(repeating:"湯",count:41)+"……")
  #expect(a.totalAssemblyHomaRuns==0)
  try a.dropKey(direction:.rear)
  #expect(a.assembledSentence.values.joined()==String(repeating:"湯",count:41))
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveInsertFailureRollsBackAllKeysAndNeverRunsLegacy() throws {
  let a=SengenComposition.Assembler(gramQuerier: { keys in
    keys.map(\.first)==[primaryKeys[0]] ? [.init(keyArray:[primaryKeys[0]],current:"甲")] : []
  },gramAvailabilityChecker:{_ in true})
  a.yukibaExclusiveEnabled=true
  try a.insertKey(primaryKeys[0])
  let prior=a.config
  do {
    try a.insertKey(primaryKeys[1])
    Issue.record("Incomplete route must not succeed")
  } catch {}
  #expect(a.config==prior)
  #expect(a.assembledSentence.values.joined()=="甲")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveLightAdoptionAndInvalidPlanUseSeparateCounters() throws {
  let a=SengenComposition.Assembler(gramQuerier:primaryFixture)
  a.yukibaExclusiveEnabled=true
  a.yukibaEventUsesLightContext=true
  a.primaryEventRouteProvider={ input in
    guard let index=input.candidates.firstIndex(where:{$0.start==0 && $0.end==2 && $0.gram.current=="甲乙"}) else {return nil}
    return .init(generation:input.generation,requestID:input.requestID,candidateIndices:[index],score:2)
  }
  try a.insertKeys(primaryKeys)
  #expect(a.lastExclusiveOutcome == .lightContext)
  #expect(a.totalExclusiveLightAdoptions==1)
  #expect(a.totalExclusiveBaseRuns==0)
  #expect(a.totalAssemblyHomaRuns==0)
  a.primaryEventRouteProvider={ input in
    .init(generation:input.generation,requestID:input.requestID,candidateIndices:[999],score:0)
  }
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .invalid)
  #expect(a.lastExclusiveOutcome == .base)
  #expect(a.totalExclusiveLightAdoptions==1)
  #expect(a.totalExclusiveBaseRuns==1)
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveBuildPolicyCannotBeDisabledAtRuntime() {
  let a=SengenComposition.Assembler(gramQuerier:primaryFixture)
  a.yukibaExclusiveEnabled=false
  #expect(a.yukibaExclusiveEnabled == SengenComposition.Assembler.yukibaExclusiveBuild)
  #expect(a.copy.yukibaExclusiveEnabled == SengenComposition.Assembler.yukibaExclusiveBuild)
}

@Test func exclusivePrimaryFiltersUnselectedMismatchedGlyphAndAdoptsValidPath() throws {
  let a=SengenComposition.Assembler(gramQuerier:{ keys in
    let reading=keys.map(\.first)
    if reading==[primaryKeys[0]] {
      return [.init(keyArray:reading,current:"甲甲",probability:2),
        .init(keyArray:reading,current:"甲",probability:0)]
    }
    return primaryFixture(keys)
  })
  a.yukibaExclusiveEnabled=true
  a.primaryEventRouteProvider={input in
    guard let index=input.candidates.firstIndex(where:{$0.gram.current=="甲" && $0.start==0}) else {return nil}
    if input.readings.count==1 {
      return .init(generation:input.generation,requestID:input.requestID,candidateIndices:[index],score:0)
    }
    guard let second=input.candidates.firstIndex(where:{$0.gram.current=="乙" && $0.start==1}) else {return nil}
    return .init(generation:input.generation,requestID:input.requestID,candidateIndices:[index,second],score:0)
  }
  try a.insertKeys(primaryKeys)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastPrimaryRejection == .none)
  #expect(a.lastPrimaryFilteredGrams==1)
  #expect(a.assembledSentence.values.joined()=="甲乙")
  #expect(a.totalAssemblyHomaRuns==0)
  a.primaryEventRouteProvider={_ in nil}
  _=a.assemble()
  #expect(a.lastPrimaryRejection == .providerDecline)
  #expect(a.totalAssemblyHomaRuns==0)
  a.primaryEventRouteProvider=nil
  _=a.assemble()
  #expect(a.lastPrimaryRejection == .none)
  #expect(a.lastPrimaryFilteredGrams==0)
}

@Test func exclusiveRememberedFragmentSurvivesPrefixAndSuffixAndExpiry() throws {
  let keys=["ㄨㄛˇ","ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ","ㄏㄠˇ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    guard r.count==1 else {return []}
    switch r[0] {
    case "ㄨㄛˇ":return [.init(keyArray:r,current:"我")]
    case "ㄓㄜˋ":return [.init(keyArray:r,current:"這")]
    case "ㄨㄢˇ":return [.init(keyArray:r,current:"晚",probability:2),.init(keyArray:r,current:"碗",probability:0)]
    case "ㄊㄤ":return [.init(keyArray:r,current:"湯")]
    case "ㄏㄠˇ":return [.init(keyArray:r,current:"好")]
    default:return []
    }
  })
  a.yukibaExclusiveEnabled=true
  a.yukibaMemoryFragments={ readings,_ in
    guard readings.count>=4 else {return []}
    return [.init(start:1,end:4,surface:"這碗湯",learned:true)]
  }
  try a.insertKeys(keys)
  #expect(a.assembledSentence.values.joined()=="我這碗湯好")
  #expect(a.totalYukibaFragmentAdoptions==1)
  #expect(a.totalAssemblyHomaRuns==0)
  a.yukibaMemoryFragments={_,_ in []}
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="我這晚湯好")
  #expect(a.totalAssemblyHomaRuns==0)

  a.yukibaMemoryFragments = { _, _ in
    [.init(start: 1, end: 4, surface: "這碗湯", learned: true)]
  }
  a.primaryEventRouteProvider = { input in
    guard !input.candidates.contains(where: { $0.start == 2 && $0.gram.current == "晚" }) else {
      return nil
    }
    let indices = input.readings.indices.compactMap { start in
      input.candidates.firstIndex { $0.start == start && $0.end == start + 1 }
    }
    return .init(generation: input.generation, requestID: input.requestID, candidateIndices: indices, score: 0)
  }
  _ = a.assemble()
  #expect(a.lastExclusiveOutcome == .contextual)
  #expect(a.assembledSentence.values.joined() == "我這碗湯好")
  #expect(a.totalAssemblyHomaRuns == 0)
}

@Test func exclusiveShortBiasChangesSingleReadingWithoutPermanentOverride() throws {
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    guard input.map(\.first)==["ㄧˇ"] else {return []}
    return [.init(keyArray:["ㄧˇ"],current:"以",probability:0),
      .init(keyArray:["ㄧˇ"],current:"已",probability:-2)]
  })
  a.yukibaExclusiveEnabled=true
  a.yukibaShortChoices={_ in [0:"已"]}
  try a.insertKey("ㄧˇ")
  #expect(a.assembledSentence.values.joined()=="已")
  let hasManualSelection = a.assembledSentence.contains(where: \.isExplicit)
  #expect(!hasManualSelection)
  a.yukibaShortChoices={_ in [:]}
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="以")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveTemporaryFragmentRemainsSoftAndCompetingContextCanWin() throws {
  let keys=["ㄑㄩㄝˋ","ㄧˇ","ㄍㄥ","ㄒㄧㄣ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    switch r {
    case ["ㄑㄩㄝˋ"]:return [.init(keyArray:r,current:"確",probability:0)]
    case ["ㄧˇ"]:return [.init(keyArray:r,current:"以",probability:0),.init(keyArray:r,current:"已",probability:-2)]
    case ["ㄍㄥ"]:return [.init(keyArray:r,current:"更",probability:0)]
    case ["ㄒㄧㄣ"]:return [.init(keyArray:r,current:"新",probability:0)]
    case ["ㄍㄥ","ㄒㄧㄣ"]:return [.init(keyArray:r,current:"更新",probability:1)]
    default:return []
    }
  })
  a.yukibaExclusiveEnabled=true
  a.yukibaMemoryFragments={readings,_ in
    readings.count==4 ? [.init(start:1,end:4,surface:"已更新",learned:false)] : []
  }
  try a.insertKeys(keys)
  #expect(a.assembledSentence.values.joined()=="確已更新")
  #expect(a.totalYukibaFragmentAdoptions==0) // not a hard adoption
  a.primaryEventRouteProvider={ input in
    guard input.shortChoices[1]=="已",
      input.candidates.contains(where:{$0.start==1 && $0.gram.current=="已"}),
      let head=input.candidates.firstIndex(where:{$0.start==0 && $0.end==1 && $0.gram.current=="確"}),
      let alternative=input.candidates.firstIndex(where:{$0.start==1 && $0.end==2 && $0.gram.current=="以"}),
      let tail=input.candidates.firstIndex(where:{$0.start==2 && $0.end==4 && $0.gram.current=="更新"})
      else {return nil}
    return .init(generation:input.generation,requestID:input.requestID,candidateIndices:[head,alternative,tail],score:10)
  }
  _=a.assemble()
  #expect(a.lastExclusiveOutcome == .contextual)
  #expect(a.assembledSentence.values.joined()=="確以更新")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveTemporaryFragmentDoesNotOverrideNewerSingleChoice() throws {
  let keys=["ㄨㄛˇ","ㄧˇ","ㄍㄥ","ㄒㄧㄣ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    switch r {
    case ["ㄨㄛˇ"]:return [.init(keyArray:r,current:"我",probability:0)]
    case ["ㄧˇ"]:return [.init(keyArray:r,current:"以",probability:0),.init(keyArray:r,current:"已",probability:0)]
    case ["ㄍㄥ"]:return [.init(keyArray:r,current:"更",probability:0)]
    case ["ㄒㄧㄣ"]:return [.init(keyArray:r,current:"新",probability:0)]
    default:return []
    }
  })
  a.yukibaExclusiveEnabled=true
  a.yukibaShortChoices={readings in readings.count==4 ? [1:"以"] : [:]}
  a.yukibaMemoryFragments={readings,_ in
    readings.count==4 ? [.init(start:1,end:4,surface:"已更新",learned:false)] : []
  }
  try a.insertKeys(keys)
  #expect(a.assembledSentence.values.joined()=="我以更新")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveBaseResegmentsOnAppendButPreservesManualSpan() throws {
  let keys=["ㄧㄢˊ","ㄐㄧㄡˋ","ㄕㄥ","ㄇㄧㄥˋ"]
  let lookup: SengenComposition.GramQuerier = { input in
    let r=input.map(\.first)
    switch r {
    case ["ㄧㄢˊ"]:return [.init(keyArray:r,current:"研",probability:0)]
    case ["ㄐㄧㄡˋ"]:return [.init(keyArray:r,current:"究",probability:0)]
    case ["ㄕㄥ"]:return [.init(keyArray:r,current:"生",probability:0)]
    case ["ㄇㄧㄥˋ"]:return [.init(keyArray:r,current:"命",probability:0)]
    case ["ㄧㄢˊ","ㄐㄧㄡˋ"]:return [.init(keyArray:r,current:"研究",probability:2)]
    case ["ㄧㄢˊ","ㄐㄧㄡˋ","ㄕㄥ"]:return [.init(keyArray:r,current:"研究生",probability:4)]
    case ["ㄕㄥ","ㄇㄧㄥˋ"]:return [.init(keyArray:r,current:"生命",probability:4)]
    default:return []
    }
  }
  let a=SengenComposition.Assembler(gramQuerier:lookup)
  a.yukibaExclusiveEnabled=true
  try a.insertKeys(Array(keys.prefix(3)).map{.singleKey($0)})
  #expect(a.assembledSentence.values==["研究生"])
  try a.insertKey(keys[3])
  #expect(a.assembledSentence.values==["研究","生命"])
  #expect(a.totalAssemblyHomaRuns==0)

  let b=SengenComposition.Assembler(gramQuerier:lookup)
  b.yukibaExclusiveEnabled=true
  try b.insertKeys(Array(keys.prefix(3)).map{.singleKey($0)})
  try b.overrideCandidate(.init(keyArray:Array(keys.prefix(3)),value:"研究生"),at:0,
    type:.withSpecified,isExplicitlyOverridden:true)
  try b.insertKey(keys[3])
  #expect(b.assembledSentence.values==["研究生","命"])
  #expect(b.assembledSentence.first?.isExplicit==true)
  #expect(b.totalAssemblyHomaRuns==0)
}

@Test func exclusiveManualGlyphCanBeCoveredByAnAuditedWordBoundary() throws {
  let keys = ["ㄐㄧㄢˋ", "ㄕㄜˋ"]
  let choice = SengenComposition.CandidatePair(keyArray: [keys[0]], value: "建")
  for lane in 0..<3 {
    let assembler = SengenComposition.Assembler(gramQuerier: { input in
      let readings = input.map(\.first)
      let entries: [(String, Double)]
      switch readings {
      case ["ㄐㄧㄢˋ"]: entries = [("鍵", 0), ("建", -4)]
      case ["ㄕㄜˋ"]: entries = [("設", -2)]
      case keys: entries = [("鍵設", 8), ("建設", 3)]
      default: entries = []
      }
      return entries.map { .init(keyArray: readings, current: $0.0, probability: $0.1) }
    })
    assembler.yukibaExclusiveEnabled = true
    try assembler.insertKeys(keys.map { .singleKey($0) })
    if lane != 0 {
      assembler.yukibaEventUsesLightContext = lane == 2
      assembler.primaryEventRouteProvider = { input in
        guard input.resegmentableManualIndices.count == 1,
          !input.candidates.contains(where: { $0.gram.current == "鍵設" }),
          let index = input.candidates.firstIndex(where: { $0.gram.current == "建設" })
        else { return nil }
        return .init(generation: input.generation, requestID: input.requestID,
          candidateIndices: [index], score: 3)
      }
    }
    try assembler.overrideCandidate(choice, at: 0, type: .withSpecified,
      isExplicitlyOverridden: true, enforceRetokenization: true)
    #expect(assembler.assembledSentence.values == ["建設"])
    #expect(assembler.yukibaHasExplicitSelection(choice, at: 0))
    #expect(assembler.assembledSentence.first?.isExplicit == true)
    assembler.assemble()
    #expect(assembler.assembledSentence.values == ["建設"])
    #expect(assembler.lastExclusiveOutcome == (lane == 0 ? .base : lane == 1 ? .contextual : .lightContext))
    #expect(assembler.totalAssemblyHomaRuns == 0)
  }
}

@Test func exclusiveTemporaryFragmentEvidenceRequiresAnAppliedCompleteRoute() throws {
  let keys = ["ㄨㄛˇ","ㄨㄢˇ","ㄊㄤ"]
  let memoryKey = "sengen-exact-v2:ㄨㄢˇ\tㄊㄤ"
  let a = SengenComposition.Assembler(gramQuerier: { input in
    let readings = input.map(\.first)
    let values: [(String, Double)]
    switch readings {
    case ["ㄨㄛˇ"]: values = [("我",0)]
    case ["ㄨㄢˇ"]: values = [("晚",0),("碗",-1)]
    case ["ㄊㄤ"]: values = [("湯",0)]
    default: values = []
    }
    return values.map { .init(keyArray: readings,current: $0.0,probability: $0.1) }
  })
  a.yukibaExclusiveEnabled = true
  a.yukibaMemoryFragments = { _,_ in [
    .init(start:1,end:3,surface:"碗湯",learned:false,confirmationKey:memoryKey)
  ]}
  try a.insertKeys(keys.map { .singleKey($0) })
  #expect(a.assembledSentence.values.joined() == "我碗湯")
  #expect(a.lastYukibaFragmentEvidence.map(\.confirmationKey) == [memoryKey])
  a.yukibaShortChoices = { _ in [1:"碗"] }
  a.assemble()
  #expect(a.assembledSentence.values.joined() == "我碗湯")
  #expect(a.lastYukibaFragmentEvidence.map(\.confirmationKey) == [memoryKey])
  a.yukibaShortChoices = { _ in [1:"晚"] }
  a.assemble()
  #expect(a.assembledSentence.values.joined() == "我晚湯")
  #expect(a.lastYukibaFragmentEvidence.isEmpty)
  a.yukibaShortChoices = { _ in [1:"碗",2:"湯"] }
  a.assemble()
  #expect(a.assembledSentence.values.joined() == "我碗湯")
  #expect(a.lastYukibaFragmentEvidence.isEmpty)
  a.clear()
  #expect(a.lastYukibaFragmentEvidence.isEmpty)
}

@Test func exclusiveSoftRevolveProtectsTheOriginalGlyphInsideAMergedWord() throws {
  let keys = ["ㄐㄧㄢˋ", "ㄕㄜˋ"]
  let choice = SengenComposition.CandidatePair(keyArray: [keys[0]], value: "建")
  let a = SengenComposition.Assembler(gramQuerier: { input in
    let readings = input.map(\.first)
    let entries: [(String, Double)]
    switch readings {
    case ["ㄐㄧㄢˋ"]: entries = [("鍵", 0), ("建", -4)]
    case ["ㄕㄜˋ"]: entries = [("設", 0), ("攝", -1)]
    case keys: entries = [("鍵攝", 8), ("建設", 3)]
    default: entries = []
    }
    return entries.map { .init(keyArray: readings, current: $0.0, probability: $0.1) }
  })
  a.yukibaExclusiveEnabled = true
  try a.insertKeys(keys.map { .singleKey($0) })
  try a.overrideCandidate(choice, at: 0, type: .withSpecified, isExplicitlyOverridden: true)
  #expect(a.assembledSentence.values == ["建設"])
  a.cursor = a.length
  let result = try a.revolveCandidate(cursorType: .placedFront, counterClockwise: false, softRevolve: true)
  #expect(result.0.pair.value == "攝")
  #expect(a.assembledSentence.values.joined() == "建攝")
  #expect(a.yukibaHasExplicitSelection(choice, at: 0))
  #expect(a.totalAssemblyHomaRuns == 0)
}
