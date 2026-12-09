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

@Test func fullAndDecayedWholeMemoryActuallyChangeLexicalWinner() throws {
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let readings=input.map(\.first)
    switch readings {
    case [primaryKeys[0]]:
      return [.init(keyArray:readings,current:"甲",probability:0),
        .init(keyArray:readings,current:"假",probability:-2)]
    case [primaryKeys[1]]:
      return [.init(keyArray:readings,current:"乙",probability:0)]
    default:return []
    }
  })
  let key="sengen-exact-v3:ㄐㄧㄚˇ\tㄧˇ\n行使"
  a.updateSengenPrecedingContext("行使")
  try a.insertKeys(primaryKeys)
  #expect(a.assembledSentence.values.joined()=="甲乙")
  for (weight,eligible,expected) in [(1.0,true,"假乙"),(1.0,false,"假乙"),
    (7.0/15.0,false,"甲乙"),(3.0/15.0,false,"甲乙"),(0.0,false,"甲乙")] {
    a.yukibaMemoryFragments={ readings,_ in
      guard readings==primaryKeys,weight>0 else {return []}
      return [.init(start:0,end:2,surface:"假乙",learned:false,weight:weight,
        confirmationKey:eligible ? key:nil,contextual:true)]
    }
    a.assemble()
    #expect(a.assembledSentence.values.joined()==expected)
    #expect(a.lastYukibaFragmentEvidence.compactMap(\.confirmationKey)==(eligible ? [key]:[]))
    let hasExplicitSelection = a.assembledSentence.contains { $0.isExplicit }
    #expect(!hasExplicitSelection)
    #expect(a.lastExclusiveOutcome == .base)
  }
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exactMissAdmitsBoundedGeneralWholeFallback() throws {
  let a=SengenComposition.Assembler(gramQuerier:primaryFixture)
  a.updateSengenPrecedingContext("行使")
  var calls=0
  a.yukibaExclusiveMemory={readings,_ in readings==primaryKeys ? "假丙" : nil}
  a.yukibaMemoryFragments={readings,_ in
    guard readings==primaryKeys else {return []}
    calls+=1
    return [.init(start:0,end:2,surface:"假丙",learned:true,contextual:true),
      .init(start:0,end:2,surface:"假乙",learned:true)]
  }
  try a.insertKeys(primaryKeys)
  #expect(a.assembledSentence.values.joined()=="假乙")
  #expect(a.lastExclusiveOutcome == .base)
  #expect(a.totalExclusiveMemoryMisses==1)
  #expect(calls==1)
  #expect(a.totalAssemblyHomaRuns==0)
  a.yukibaExclusiveMemory={readings,_ in readings==primaryKeys ? "甲乙" : nil}
  a.assemble()
  #expect(a.assembledSentence.values.joined()=="甲乙")
  #expect(a.lastExclusiveOutcome == .exactMemory)
  #expect(calls==1)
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

@Test func exclusiveUnreachableMemoryDoesNotSuppressLaterLegalMemory() throws {
  let keys = ["ㄨㄛˇ", "ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"]
  let ticket = "sengen-exact-v2:ㄨㄢˇ\tㄊㄤ"
  for learned in [true, false] {
    let a = SengenComposition.Assembler(gramQuerier: { input in
      let r = input.map(\.first)
      let entries: [(String, Double)]
      switch r {
      case ["ㄨㄛˇ"]: entries = [("我", 0)]
      case ["ㄓㄜˋ"]: entries = [("這", 0)]
      case ["ㄨㄢˇ"]: entries = [("晚", 0), ("碗", -1)]
      case ["ㄊㄤ"]: entries = [("湯", 0)]
      default: entries = []
      }
      return entries.map { .init(keyArray: r, current: $0.0, probability: $0.1) }
    })
    a.yukibaExclusiveEnabled = true
    a.yukibaMemoryFragments = { readings, _ in
      guard readings.count == 4 else { return [] }
      return [
        .init(start: 0, end: 3, surface: "我這不", learned: learned),
        .init(start: 2, end: 4, surface: "碗湯", learned: learned,
          confirmationKey: learned ? nil : ticket)
      ]
    }
    try a.insertKeys(keys)
    #expect(a.assembledSentence.values.joined() == "我這碗湯")
    #expect(a.totalYukibaFragmentMisses > 0)
    #expect(a.lastYukibaFragmentEvidence.compactMap(\.confirmationKey) == (learned ? [] : [ticket]))
    let hasExplicitSelection = a.assembledSentence.contains { $0.isExplicit }
    #expect(!hasExplicitSelection)
    a.yukibaMemoryFragments = { _, _ in [] }
    a.assemble()
    #expect(a.assembledSentence.values.joined() == "我這晚湯")
    #expect(a.lastYukibaFragmentEvidence.isEmpty)
    #expect(a.totalAssemblyHomaRuns == 0)
  }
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

@Test func manualEvidenceFollowsOriginalNodeNotRepeatedSurface() throws {
  let reading="ㄌㄧˋ",extra="ㄕㄨㄟˇ"
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    if r==[reading] {return [.init(keyArray:r,current:"力",probability:0),.init(keyArray:r,current:"利",probability:-1)]}
    if r==[extra] {return [.init(keyArray:r,current:"水",probability:0)]}
    return []
  })
  a.yukibaExclusiveEnabled=true
  try a.insertKeys([reading,reading].map{.singleKey($0)})
  let chosen=SengenComposition.CandidatePair(keyArray:[reading],value:"利")
  #expect(a.yukibaApplyManualGlyph(chosen,at:1))
  let evidence=try #require(a.yukibaManualSelectionEvidence(chosen,at:1))
  a.cursor=0;a.marker=0
  try a.insertKey(extra)
  #expect(a.yukibaResolveManualEvidence([evidence]).keys.sorted()==[2])
  #expect(a.yukibaApplyManualGlyph(chosen,at:1))
  #expect(a.yukibaResolveManualEvidence([evidence]).keys.sorted()==[2])
  a.cursor=2;a.marker=2
  try a.dropKey(direction:.front)
  #expect(a.yukibaResolveManualEvidence([evidence]).isEmpty)
  #expect(a.yukibaHasExplicitSelection(chosen,at:1))
  #expect(a.yukibaResolveManualEvidence([evidence,evidence]).isEmpty)
}

@Test func manualGlyphEligibilityAndAtomicExplicitWordRevision() throws {
  let keys=["ㄐㄧㄢˋ","ㄕㄜˋ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    switch r {
    case [keys[0]]:return [.init(keyArray:r,current:"鍵",probability:0),.init(keyArray:r,current:"建",probability:-4)]
    case [keys[1]]:return [.init(keyArray:r,current:"設",probability:0)]
    case keys:return [.init(keyArray:r,current:"鍵設",probability:8),.init(keyArray:r,current:"建設",probability:3)]
    default:return []
    }
  })
  a.yukibaExclusiveEnabled=true
  try a.insertKeys(keys.map{.singleKey($0)})
  let chosen=SengenComposition.CandidatePair(keyArray:[keys[0]],value:"建")
  #expect(a.yukibaCanApplyManualGlyph(chosen,at:0))
  #expect(!a.yukibaCanApplyManualGlyph(chosen,at:1))
  #expect(!a.yukibaCanApplyManualGlyph(chosen,at:2))
  #expect(!a.yukibaCanApplyManualGlyph(.init(keyArray:[keys[0]],value:"見"),at:0))
  try a.overrideCandidate(.init(keyArray:keys,value:"鍵設"),at:0,type:.withSpecified,isExplicitlyOverridden:true)
  #expect(a.yukibaCanApplyManualGlyph(chosen,at:0))
  #expect(a.assembledSentence.values==["鍵設"])
  #expect(a.yukibaApplyManualGlyph(chosen,at:0))
  #expect(a.assembledSentence.values==["建設"])
  #expect(a.yukibaHasExplicitSelection(chosen,at:0))
  #expect(a.yukibaHasExplicitSelection(.init(keyArray:[keys[1]],value:"設"),at:1))
  #expect(!a.yukibaHasExplicitSelection(.init(keyArray:keys,value:"鍵設"),at:0))
}

@Test func manualWordRevisionWithoutLegalSurvivingGlyphPreservesOriginalGrid() throws {
  let keys=["ㄐㄧㄢˋ","ㄕㄜˋ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    switch r {
    case [keys[0]]:return [.init(keyArray:r,current:"鍵",probability:0),.init(keyArray:r,current:"建",probability:-4)]
    case [keys[1]]:return [.init(keyArray:r,current:"攝",probability:0)]
    case keys:return [.init(keyArray:r,current:"鍵設",probability:8),.init(keyArray:r,current:"建設",probability:3)]
    default:return []
    }
  })
  try a.insertKeys(keys.map{.singleKey($0)})
  let word=SengenComposition.CandidatePair(keyArray:keys,value:"鍵設")
  try a.overrideCandidate(word,at:0,type:.withSpecified,isExplicitlyOverridden:true)
  let before=a.config,score=a.mostRecentPathScore
  let chosen=SengenComposition.CandidatePair(keyArray:[keys[0]],value:"建")
  #expect(a.yukibaCanApplyManualGlyph(chosen,at:0))
  #expect(!a.yukibaApplyManualGlyph(chosen,at:0))
  #expect(a.config==before)
  #expect(a.mostRecentPathScore==score)
  #expect(a.yukibaHasExplicitSelection(word,at:0))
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

@Test func negativePrefixScalarBoundariesAndNestedWeightsAreSegmentationIndependent() throws {
  typealias B=SengenComposition.YukibaRejectionBias
  let machine=try #require(B.PrefixMachine(rejections:[
    2:(surface:"權力",weight:0.5),3:(surface:"權力範",weight:1)
  ]))
  let whole=machine.advance(state:0,start:0,end:3,surface:"權力範")
  let a=machine.advance(state:0,start:0,end:1,surface:"權")
  let b=machine.advance(state:a.state,start:1,end:2,surface:"力")
  let d=machine.advance(state:b.state,start:2,end:3,surface:"範")
  #expect(whole.penalty == -SengenComposition.YukibaShortBias.unit)
  #expect(a.penalty+b.penalty+d.penalty==whole.penalty)
  #expect(machine.advance(state:0,start:0,end:3,surface:"權力範\u{E0100}").penalty == -SengenComposition.YukibaShortBias.unit/2)
  #expect(machine.advance(state:0,start:0,end:2,surface:"權\u{E0100}力").penalty == 0)
  #expect(machine.advance(state:0,start:0,end:3,surface:"權利範").penalty == 0)
}

@Test func negativePrefixDefersPartialLearnedLockOnlyInMatchingContext() throws {
  let keys=["ㄑㄩㄢˊ","ㄌㄧˋ","ㄈㄢˋ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    let pairs:[(String,Double)]
    switch r {
    case [keys[0]]: pairs=[("權",0)]
    case [keys[1]]: pairs=[("力",0),("利",-1)]
    case [keys[2]]: pairs=[("範",0)]
    case Array(keys[1...2]): pairs=[("力範",0),("利範",-1)]
    default: pairs=[]
    }
    return pairs.map { .init(keyArray:r,current:$0.0,probability:$0.1) }
  })
  a.updateSengenPrecedingContext("行使")
  a.yukibaRejections={ _,context in
    context=="行使" ? [2:(surface:"權力",weight:1)] : [:]
  }
  a.yukibaMemoryFragments={readings,_ in
    readings.count==3 ? [.init(start:1,end:3,surface:"力範",learned:true)] : []
  }
  try a.insertKeys(keys.map { .singleKey($0) })
  #expect(a.assembledSentence.values.joined()=="權利範")
  #expect(a.totalYukibaFragmentAdoptions==0)
  a.updateSengenPrecedingContext("其他")
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="權力範")
  #expect(a.totalYukibaFragmentAdoptions==1)
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func internalNegativePrefixOnlyPenalizesMatchingActualLeftPath() throws {
  let keys=["ㄅㄠˇ","ㄓㄤˋ","ㄑㄩㄢˊ","ㄌㄧˋ"]
  for otherLeft in [false,true] {
    let a=SengenComposition.Assembler(gramQuerier:{ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[(otherLeft ? "寶" : "保",0)]
      case [keys[1]]:pairs=[(otherLeft ? "障" : "障",0)]
      case [keys[2]]:pairs=[("權",0)]
      case [keys[3]]:pairs=[("力",0),("利",-1)]
      case Array(keys.suffix(2)):pairs=[("權力",0),("權利",-1)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    })
    a.yukibaRejections={ readings,context in
      readings==keys && context==nil ? [4:(surface:"保障權力",weight:1)] : [:]
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    #expect(a.assembledSentence.values.joined()==(otherLeft ? "寶障權力" : "保障權利"))
    #expect(a.totalYukibaRejectionStateFallbacks==0)
    #expect(a.totalAssemblyHomaRuns==0)
  }
}

@Test func exclusiveNegativePrefixAcrossSplitAndCrossingEdges() throws {
  let keys=["ㄑㄩㄢˊ","ㄌㄧˋ","ㄈㄢˋ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    let pairs:[(String,Double)]
    switch r {
    case [keys[0]]: pairs=[("權",0)]
    case [keys[1]]: pairs=[("力",0),("利",-1)]
    case [keys[2]]: pairs=[("範",0)]
    case Array(keys[1...2]): pairs=[("力範",0),("利範",-1)]
    default: pairs=[]
    }
    return pairs.map { .init(keyArray:r,current:$0.0,probability:$0.1) }
  })
  a.updateSengenPrecedingContext("行使")
  a.yukibaRejections={ _,context in
    context=="行使" ? [2:(surface:"權力",weight:1)] : [:]
  }
  try a.insertKeys(keys.map { .singleKey($0) })
  #expect(a.assembledSentence.values.joined()=="權利範")
  #expect(a.totalYukibaRejectionStateFallbacks==0)
  a.updateSengenPrecedingContext("其他")
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="權力範")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveNegativePrefixIsSoftAndPreservesManualSelection() throws {
  let keys=["ㄑㄩㄢˊ","ㄌㄧˋ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    let pairs:[(String,Double)]
    switch r {
    case keys: pairs=[("權力",0),("權利",-1)]
    case ["ㄑㄩㄢˊ"]: pairs=[("權",-10)]
    case ["ㄌㄧˋ"]: pairs=[("力",-10),("利",-10)]
    default: pairs=[]
    }
    return pairs.map { .init(keyArray:r,current:$0.0,probability:$0.1) }
  })
  a.updateSengenPrecedingContext("行使")
  a.yukibaRejections={ _,context in
    context=="行使" ? [2:(surface:"權力",weight:1)] : [:]
  }
  a.yukibaExclusiveMemory={ readings,context in
    readings.count==2 && context=="行使" ? "權力" : nil
  }
  try a.insertKeys(keys.map { .singleKey($0) })
  #expect(a.assembledSentence.values.joined()=="權利")
  #expect(a.lastExclusiveOutcome != .exactMemory)
  let chosen=SengenComposition.CandidatePair(keyArray:keys,value:"權力")
  try a.overrideCandidate(chosen,at:0,type:.withSpecified,isExplicitlyOverridden:true)
  #expect(a.assembledSentence.values.joined()=="權力")
  let hasExplicitSelection = a.assembledSentence.contains { $0.isExplicit }
  #expect(hasExplicitSelection)
  a.clear()
  a.updateSengenPrecedingContext("其他")
  try a.insertKeys(keys.map { .singleKey($0) })
  #expect(a.assembledSentence.values.joined()=="權力")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func exclusiveContextFragmentOutranksOverlappingGeneralMemoryAndGlyphBias() throws {
  let keys = ["ㄑㄩㄢˊ","ㄌㄧˋ","ㄈㄢˋ"]
  let ticket = "sengen-exact-v3:ㄑㄩㄢˊ\tㄌㄧˋ\n行使"
  let a = SengenComposition.Assembler(gramQuerier: { input in
    let r = input.map(\.first)
    let entries: [(String,Double)]
    switch r {
    case ["ㄑㄩㄢˊ"]: entries = [("權",0)]
    case ["ㄌㄧˋ"]: entries = [("利",0),("力",-1)]
    case ["ㄈㄢˋ"]: entries = [("犯",0),("範",-1)]
    default: entries = []
    }
    return entries.map { .init(keyArray:r,current:$0.0,probability:$0.1) }
  })
  a.yukibaExclusiveEnabled = true
  a.updateSengenPrecedingContext("行使")
  a.yukibaShortChoices = { _ in [1:"利"] }
  a.yukibaMemoryFragments = { readings, context in
    guard readings.count == 3 else {return []}
    let general = SengenComposition.YukibaMemoryFragment(start:0,end:3,surface:"權利犯",learned:true)
    guard context == "行使" else {return [general]}
    return [general,.init(start:0,end:2,surface:"權力",learned:false,
      confirmationKey:ticket,contextual:true)]
  }
  try a.insertKeys(keys)
  #expect(a.assembledSentence.values.joined()=="權力犯")
  #expect(a.lastYukibaFragmentEvidence.compactMap(\.confirmationKey)==[ticket])
  let hasExplicitSelection = a.assembledSentence.contains { $0.isExplicit }
  #expect(!hasExplicitSelection)
  a.updateSengenPrecedingContext(nil)
  a.assemble()
  #expect(a.assembledSentence.values.joined()=="權利犯")
  #expect(a.lastYukibaFragmentEvidence.isEmpty)
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func unreachableContextualFragmentDoesNotSuppressSameSpanGeneralMemory() throws {
  let keys=["ㄑㄩㄢˊ","ㄌㄧˋ","ㄈㄢˋ"]
  for contextReachable in [false,true] {
    let a=SengenComposition.Assembler(gramQuerier:{ input in
      let r=input.map(\.first)
      let pairs:[(String,Double)]
      switch r {
      case [keys[0]]:pairs=[("權",0)]
      case [keys[1]]:pairs=[("立",0),("利",-2)]
      case [keys[2]]:pairs=[("範",0)]
      case Array(keys.prefix(2)):pairs=contextReachable ? [("權力",-2),("權利",-2)] : [("權利",-2)]
      default:pairs=[]
      }
      return pairs.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    })
    a.updateSengenPrecedingContext("行使")
    a.yukibaMemoryFragments={ readings,context in
      guard readings==keys,context=="行使" else {return []}
      return [.init(start:0,end:2,surface:"權利",learned:true),
        .init(start:0,end:2,surface:"權力",learned:true,contextual:true)]
    }
    try a.insertKeys(keys.map{.singleKey($0)})
    #expect(a.assembledSentence.values.joined()==(contextReachable ? "權力範" : "權利範"))
    #expect(a.totalAssemblyHomaRuns==0)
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


@Test func manualCorrectionPreservesAllOtherGlyphsAcrossNativeLanes() throws {
  // Controlled scores, not a replay of shipped asset weights.
  for example in 0..<3 {
    let keys = example==0 ? ["ㄕㄡˇ","ㄒㄩㄢˇ","ㄗˋ"] :
      example==1 ? ["ㄔㄤˊ","ㄒㄧㄠˋ","ㄏㄨㄚˋ","ㄇㄧㄢˋ"] : ["ㄨㄛˇ","ㄒㄧㄤˇ","ㄏㄜ","ㄧ","ㄨㄢˇ","ㄊㄤ"]
    let before = ["手選字","長嘯畫面","我想喝一晚湯"][example]
    let desired = ["首選字","長效畫面","我想喝一碗湯"][example]
    let wrong = ["首選自","常效畫面","我響喝一碗湯"][example]
    let position = [0,1,4][example]
    let chosen = ["首","效","碗"][example]
    let extra="ㄏㄠˇ"
    for lane in 0..<3 {
      let a=SengenComposition.Assembler(gramQuerier:{ input in
        let r=input.map(\.first)
        let entries:[(String,Double)]
        if r==keys {entries=[(before,1000),(desired,3),(wrong,900)]}
        else if r==[keys[position]] {entries=[(String(Array(before)[position]),-10),(chosen,-10)]}
        else if r==[extra] {entries=[("好",0)]}
        else if r.count==1,let i=keys.firstIndex(of:r[0]) {entries=[(String(Array(before)[i]),-10)]}
        else {entries=[]}
        return entries.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
      })
      try a.insertKeys(keys.map{.singleKey($0)})
      #expect(a.assembledSentence.values.joined()==before)
      if lane != 0 {
        a.yukibaEventUsesLightContext=lane==2
        a.primaryEventRouteProvider={input in
          guard !input.candidates.contains(where:{$0.gram.current==wrong}),
            let index=input.candidates.firstIndex(where:{$0.gram.current==desired}) else {return nil}
          return .init(generation:input.generation,requestID:input.requestID,candidateIndices:[index],score:3)
        }
      }
      let pair=SengenComposition.CandidatePair(keyArray:[keys[position]],value:chosen)
      #expect(a.yukibaApplyManualCandidate(pair,at:position)==position)
      #expect(a.assembledSentence.values==[desired])
      #expect(a.lastExclusiveOutcome==(lane==0 ? .base : lane==1 ? .contextual : .lightContext))
      #expect(a.yukibaHasExplicitSelection(pair,at:position))
      for i in keys.indices where i != position {
        #expect(!a.yukibaHasExplicitSelection(.init(keyArray:[keys[i]],value:String(Array(desired)[i])),at:i))
      }
      a.cursor=0;_ = a.assemble();a.cursor=a.length;_ = a.assemble()
      #expect(a.assembledSentence.values.joined()==desired)
      #expect(a.copy.assemble().values.joined()==desired)
      #expect(a.lastYukibaFragmentEvidence.isEmpty)
      let previewPair=SengenComposition.CandidatePair(keyArray:[keys[position]],value:String(Array(before)[position]))
      let old=a.config
      let previewed = a.withYukibaManualPreview(previewPair,at:position,body:{
        #expect(a.assembledSentence.values.joined()==before)
      })
      #expect(previewed)
      #expect(a.config==old)
      #expect(a.assembledSentence.values.joined()==desired)
      a.primaryEventRouteProvider=nil
      try a.insertKey(extra)
      #expect(a.yukibaManualEditSurface==nil)
      #expect(a.assembledSentence.values.joined()==wrong+"好")
      #expect(a.yukibaHasExplicitSelection(pair,at:position))
      a.clear()
      #expect(a.yukibaManualEditSurface==nil)
    }
  }
}

@Test func manualCorrectionUsesLegalSinglesOrRollsBackWithoutChangingNeighbors() throws {
  let keys=["ㄔㄤˊ","ㄒㄧㄠˋ"]
  for reachable in [false,true] {
    let a=SengenComposition.Assembler(gramQuerier:{input in
      let r=input.map(\.first)
      let entries:[(String,Double)]
      switch r {
      case [keys[0]]: entries=reachable ? [("常",20),("長",0)] : [("常",20)]
      case [keys[1]]: entries=[("嘯",0),("效",0)]
      case keys: entries=[("長嘯",100),("常效",90)]
      default:entries=[]
      }
      return entries.map{.init(keyArray:r,current:$0.0,probability:$0.1)}
    })
    try a.insertKeys(keys.map{.singleKey($0)})
    #expect(a.assembledSentence.values.joined()=="長嘯")
    let original=a.config,score=a.mostRecentPathScore
    let pair=SengenComposition.CandidatePair(keyArray:[keys[1]],value:"效")
    let result=a.yukibaApplyManualCandidate(pair,at:1)
    if reachable {
      #expect(result==1)
      #expect(a.assembledSentence.values==["長","效"])
      _=a.assemble()
      #expect(a.assembledSentence.values.joined()=="長效")
      a.cursor=0
      try a.dropKey(direction:.front)
      #expect(a.yukibaManualEditSurface==nil)
      #expect(a.assembledSentence.values.joined()=="效")
    } else {
      #expect(result==nil)
      #expect(a.config==original && a.mostRecentPathScore==score)
      #expect(a.yukibaManualEditSurface==nil)
    }
  }
}

@Test func signedTemporaryEvidenceUsesSharedUnitAndNoNegativeStacking() throws {
  typealias R=SengenComposition.YukibaRejectionBias
  typealias P=SengenComposition.YukibaShortBias
  for weight in [0.25,0.5,1.0] {
    let positive=P.adjustment(start:1,end:2,surface:"利",choices:[1:"利"],weights:[1:weight])
    let snapshot:R.Snapshot=[2:(surface:"權力",weight:weight),3:(surface:"權力範",weight:weight)]
    let negative=R.adjustment(start:0,end:2,surface:"權力",rejections:snapshot)
    #expect(positive == -negative)
    let machine=try #require(R.PrefixMachine(rejections:snapshot))
    let head=machine.advance(state:0,start:0,end:2,surface:"權力")
    let tail=machine.advance(state:head.state,start:2,end:3,surface:"範")
    #expect(head.penalty+tail.penalty==negative)
    #expect(R.adjustment(start:0,end:2,surface:"權利",rejections:snapshot)==0)
  }
}

@Test func isolatedFullSingleMemoryOvercomesLargeLexicalGapWithoutCreatingLock() throws {
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    guard input.map(\.first)==["ㄊㄞˋ"] else {return []}
    return [.init(keyArray:["ㄊㄞˋ"],current:"大",probability:-1),
      .init(keyArray:["ㄊㄞˋ"],current:"太",probability:-10)]
  })
  a.yukibaExclusiveEnabled=true
  a.yukibaShortChoices={_ in [0:"太"]}
  try a.insertKey("ㄊㄞˋ")
  #expect(a.assembledSentence.values.joined()=="太")
  #expect(a.mostRecentPathScore==3)
  #expect(!a.assembledSentence.contains { $0.isExplicit })
  a.updateSengenPrecedingContext("今天")
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="大")
  a.updateSengenPrecedingContext(nil)
  a.yukibaShortChoices={_ in [:]}
  a.yukibaMemoryFragments={_,_ in [.init(start:0,end:1,surface:"太",learned:false,weight:1)]}
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="大")
  a.yukibaMemoryFragments={_,_ in []}
  a.yukibaShortChoices={_ in [0:"不存在"]}
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="大")
}

@Test func isolatedWholeWordWinsAgainstPureSingleSplitWithoutCreatingLock() throws {
  let keys=["ㄑㄩㄢˊ","ㄓㄨㄥˋ"]
  let a=SengenComposition.Assembler(gramQuerier:{ input in
    let r=input.map(\.first)
    switch r {
    case [keys[0]]:return [.init(keyArray:r,current:"全",probability:-1),
      .init(keyArray:r,current:"權",probability:-2)]
    case [keys[1]]:return [.init(keyArray:r,current:"中",probability:-1),
      .init(keyArray:r,current:"重",probability:-2)]
    case keys:return [.init(keyArray:r,current:"權重",probability:-6)]
    default:return []
    }
  })
  a.yukibaExclusiveEnabled=true
  try a.insertKeys(keys)
  #expect(a.assembledSentence.values==["權重"])
  #expect(!a.assembledSentence.contains { $0.isExplicit })
  a.updateSengenPrecedingContext("今天")
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="全中")
  a.updateSengenPrecedingContext(nil)
  a.yukibaShortChoices={_ in [0:"全"]}
  _=a.assemble()
  #expect(a.assembledSentence.values.joined()=="全中")
  a.yukibaShortChoices={_ in [:]}
  _=a.assemble()
  #expect(a.assembledSentence.values==["權重"])
}

@Test func localWholeWordFloorsProtectOnlyNonOverlappingSpans() {
  typealias B=SengenComposition.YukibaWholeWordBias
  let singles=Dictionary(uniqueKeysWithValues:(0..<6).map{($0..<($0+1),-1.0)})
  var best=singles
  best[1..<3] = -6;best[3..<6] = -7
  let offsets=B.localOffsets(length:6,best:best)
  #expect(offsets.count==2)
  #expect(abs((offsets[1..<3] ?? 0)-4.01)<1e-9)
  #expect(abs((offsets[3..<6] ?? 0)-4.01)<1e-9)
  best[2..<4] = -20
  #expect(B.localOffsets(length:6,best:best).isEmpty)
  best[2..<4]=nil;best[0..<5] = -20
  #expect(B.localOffsets(length:6,best:best).isEmpty)
  best[0..<5]=nil;best[2..<3]=nil
  #expect(B.localOffsets(length:6,best:best).keys.sorted(by:{$0.lowerBound<$1.lowerBound}) == [3..<6])
}

@Test func localWholeWordInContinuousBaseCompositionKeepsCrossingAlternative() throws {
  let keys=["ㄨㄛˇ","ㄑㄩㄢˊ","ㄓㄨㄥˋ"]
  for crossing in [false,true] {
    let a=SengenComposition.Assembler(gramQuerier:{ input in
      let r=input.map(\.first)
      switch r {
      case [keys[0]]:return [.init(keyArray:r,current:"我",probability:-1)]
      case [keys[1]]:return [.init(keyArray:r,current:"全",probability:-1)]
      case [keys[2]]:return [.init(keyArray:r,current:"中",probability:-1)]
      case Array(keys[1...]):return [.init(keyArray:r,current:"權重",probability:-6)]
      case Array(keys[..<2]):return crossing ? [.init(keyArray:r,current:"我全",probability:-1)] : []
      default:return []
      }
    })
    a.yukibaExclusiveEnabled=true
    try a.insertKeys(keys)
    #expect(a.assembledSentence.values == (crossing ? ["我全","中"] : ["我","權重"]))
    #expect(!a.assembledSentence.contains { $0.isExplicit })
  }
}
