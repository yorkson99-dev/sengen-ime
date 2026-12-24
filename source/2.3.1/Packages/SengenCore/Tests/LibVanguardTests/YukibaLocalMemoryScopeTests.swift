// SPDX-License-Identifier: LGPL-3.0-or-later
import Testing
import SengenPersonalization
@testable import SengenInputRuntime

#if SENGEN_YUKIBA_EXCLUSIVE_BUILD
import Foundation
import SengenComposition
import LexiconAssembly
import Shared

@Test func exclusiveLocalMemoryIsRecordedOnCommitAndClearedOnCancel() throws {
  let env = TestEnvironment()
  env.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
  let handler = MockInputHandler(lx: env.lx, pref: env.prefs)
  let defaults = UserDefaults.standard
  let domain = UserDefaults.argumentDomain
  let previous = defaults.volatileDomain(forName: domain)
  var arguments = previous
  arguments[SengenExperimentalFeatures.shortLongMemoryKey] = true
  defaults.removeVolatileDomain(forName: domain)
  defaults.setVolatileDomain(arguments, forName: domain)
  defer {
    defaults.removeVolatileDomain(forName: domain)
    defaults.setVolatileDomain(previous, forName: domain)
  }

  let suffix = ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"]
  let key = try #require(SengenShortLongMemoryPolicy.exactKey(readings: suffix, precedingContext: nil))
  let useCases = [
    (["ㄨㄛˇ", "ㄏㄜ", "ㄌㄜ˙"] + suffix, "我喝了這碗湯"),
    (["ㄨㄛˇ", "ㄓㄨˇ", "ㄌㄜ˙"] + suffix, "我煮了這碗湯"),
  ]
  for (caseIndex, entry) in useCases.enumerated() {
    let (readings, sentence) = entry
    let chars = Array(sentence).map(String.init)
    handler.assembler.gramQuerier = { keys in
      guard keys.count == 1, let index = readings.firstIndex(of: keys[0].first) else { return [] }
      let words: [String]
      switch index {
      case 1 where caseIndex == 1: words = ["主", chars[index]]
      case 4: words = ["晚", "碗"]
      default: words = [chars[index]]
      }
      return words.enumerated().map {
        .init(keyArray: [readings[index]], current: $0.element, probability: -Double($0.offset))
      }
    }
    func select() throws {
      try handler.assembler.insertKeys(readings.map { .singleKey($0) })
      if caseIndex == 1 {
        let original = handler.assembler.assembledSentence
        let candidate = SengenComposition.CandidatePair(keyArray: [readings[1]], value: chars[1])
        try handler.assembler.overrideCandidate(candidate, at: 1, type: .withSpecified, isExplicitlyOverridden: true)
        handler.stageSengenSelection(candidate, from: original, at: 1)
        #expect(handler.pendingYukibaLocalSelections[1] == candidate)
      }
      let original = handler.assembler.assembledSentence
      let candidate = SengenComposition.CandidatePair(keyArray: [suffix[1]], value: "碗")
      try handler.assembler.overrideCandidate(candidate, at: 4, type: .withSpecified, isExplicitlyOverridden: true)
      handler.stageSengenSelection(candidate, from: original, at: 4)
      #expect(handler.pendingYukibaLocalSelections[4] == candidate)
      #expect(handler.pendingExactCorrection == nil)
    }
    try select()
    handler.clear()
    #expect(handler.pendingYukibaLocalSelections.isEmpty)
    try select()
    _ = handler.rememberCommittedExactCorrection(sentence)
    let now = Date().timeIntervalSince1970
    #expect(env.lx.shortSengenCorrection(for: key, timestamp: now) == "這碗湯")
    if caseIndex == 1 {
      let otherKey = try #require(SengenShortLongMemoryPolicy.exactKey(
        readings: Array(readings.prefix(3)), precedingContext: nil
      ))
      #expect(env.lx.shortSengenCorrection(for: otherKey, timestamp: now) == "我煮了")
    }
    let fullKey = try #require(SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: nil))
    #expect(env.lx.shortSengenCorrection(for: fullKey, timestamp: now) == nil)
    #expect(handler.assembler.totalAssemblyHomaRuns == 0)
    handler.clear()
  }
}
#endif

@Test func yukibaLocalScopeDoesNotAbsorbRepeatedRemotePrefix() throws {
  let a=Array("我喝了這碗湯").map{String($0)}
  let b=Array("我煮了這碗湯").map{String($0)}
  let x=YukibaLocalMemoryScope.resolve(text:a.joined(),readings:a,start:4,length:1)
  let y=YukibaLocalMemoryScope.resolve(text:b.joined(),readings:b,start:4,length:1)
  #expect(x?.surface=="這碗湯")
  #expect(x==y)
}
@Test func yukibaLocalScopeRespectsManualWordAndPunctuation() {
  let chars=Array("我喝湯，散步").map{String($0)}
  #expect(YukibaLocalMemoryScope.resolve(text:chars.joined(),readings:chars,start:4,length:2)?.surface=="散步")
  #expect(YukibaLocalMemoryScope.resolve(text:chars.joined(),readings:chars,start:4,length:1)?.surface=="散步")
  #expect(YukibaLocalMemoryScope.resolve(text:"碗",readings:["ㄨㄢˇ"],start:0,length:1)==nil)
}

@Test func yukibaLocalScopeUsesCompleteRightWordAcrossDifferentPrefixes() {
  let readings=[["ㄒㄧㄢˋ","ㄗㄞˋ"],["ㄑㄩㄝˋ","ㄖㄣˋ"],["ㄕˋ","ㄈㄡˇ"]]
  let suffix=["ㄧˇ","ㄍㄥ","ㄒㄧㄣ"]
  for (i,prefix) in ["現在","確認","是否"].enumerated() {
    let s=YukibaLocalMemoryScope.resolve(text:prefix+"已更新",readings:readings[i]+suffix,
      start:2,length:1,lexicalSpans:[0..<2,2..<3,3..<5])
    #expect(s?.surface=="已更新")
    #expect(s?.readings==suffix)
  }
}

#if SENGEN_YUKIBA_EXCLUSIVE_BUILD
@Test func exclusiveManualParticlesKeepLocalKeyAndIsolateShortChoice() throws {
  let env=TestEnvironment()
  env.prefs.fetchSuggestionsFromPerceptionOverrideModel=true
  let handler=MockInputHandler(lx:env.lx,pref:env.prefs)
  let defaults=UserDefaults.standard
  let domain=UserDefaults.argumentDomain
  let old=defaults.volatileDomain(forName:domain)
  var args=old
  args[SengenExperimentalFeatures.shortLongMemoryKey]=true
  defaults.removeVolatileDomain(forName:domain)
  defaults.setVolatileDomain(args,forName:domain)
  defer {
    defaults.removeVolatileDomain(forName:domain)
    defaults.setVolatileDomain(old,forName:domain)
  }
  let suffix=["ㄧˇ","ㄍㄥ","ㄒㄧㄣ"]
  let short=try #require(SengenShortLongMemoryPolicy.shortChoiceKey(reading:suffix[0]))
  let local=try #require(SengenShortLongMemoryPolicy.exactKey(readings:suffix,precedingContext:nil))
  for (prefix,head) in [("現在",["ㄒㄧㄢˋ","ㄗㄞˋ"]),("確認",["ㄑㄩㄝˋ","ㄖㄣˋ"]),("是否",["ㄕˋ","ㄈㄡˇ"])] {
    let keys=head+suffix
    let text=prefix+"已更新"
    let chars=Array(text).map(String.init)
    handler.assembler.gramQuerier={ input in
      let r=input.map(\.first)
      if r==head {return [.init(keyArray:r,current:prefix,probability:1)]}
      if r==Array(suffix.dropFirst()) {return [.init(keyArray:r,current:"更新",probability:1)]}
      guard r.count==1,let index=keys.firstIndex(of:r[0]) else {return []}
      if index==2 {return [.init(keyArray:r,current:"以",probability:0),.init(keyArray:r,current:"已",probability:-2)]}
      return [.init(keyArray:r,current:chars[index],probability:-1)]
    }
    try handler.assembler.insertKeys(keys.map{.singleKey($0)})
    let original=handler.assembler.assembledSentence
    let choice=SengenComposition.CandidatePair(keyArray:[suffix[0]],value:"已")
    try handler.assembler.overrideCandidate(choice,at:2,type:.withSpecified,isExplicitlyOverridden:true)
    handler.stageSengenSelection(choice,from:original,at:2)
    _=handler.rememberCommittedExactCorrection(text)
    let now=Date().timeIntervalSince1970
    // R58: a selection inside a phrase must not learn a global glyph bias.
    #expect(env.lx.shortSengenCorrection(for:short,timestamp:now)==nil)
    #expect(env.lx.shortSengenCorrection(for:local,timestamp:now)=="已更新")
    #expect(!env.lx.activeSengenShortMemories(timestamp:now).contains{$0.key==short})
    #expect(env.lx.exactCorrection(for:short,timestamp:now)==nil)
    #expect(handler.assembler.totalAssemblyHomaRuns==0)
    handler.clear()
  }
  // Isolated manual input still creates the deliberately expiring bias.
  handler.assembler.gramQuerier={ input in
    let r=input.map(\.first)
    guard r==[suffix[0]] else {return []}
    return [.init(keyArray:r,current:"以",probability:0),.init(keyArray:r,current:"已",probability:-2)]
  }
  try handler.assembler.insertKeys([.singleKey(suffix[0])])
  let original=handler.assembler.assembledSentence
  let choice=SengenComposition.CandidatePair(keyArray:[suffix[0]],value:"已")
  try handler.assembler.overrideCandidate(choice,at:0,type:.withSpecified,isExplicitlyOverridden:true)
  handler.stageSengenSelection(choice,from:original,at:0)
  _=handler.rememberCommittedExactCorrection("已")
  let now=Date().timeIntervalSince1970
  #expect(env.lx.shortSengenCorrection(for:short,timestamp:now)=="已")
  #expect(env.lx.activeSengenShortMemories(timestamp:now).contains{$0.key==short && $0.text=="已"})
  #expect(env.lx.exactCorrection(for:short,timestamp:now)==nil)
  env.lx.forgetRememberedCorrection(key:short,saveCallback:{})
  #expect(!env.lx.activeSengenShortMemories().contains{$0.key==short})
  #expect(env.lx.shortSengenCorrection(for:local,timestamp:now)=="已更新")
}
#endif

@Test func yukibaLocalScopePrefersCompleteContainingWord() {
  let sentence="請確認帳戶安全"
  let readings=Array(sentence).map(String.init)
  let scope=YukibaLocalMemoryScope.resolve(text:sentence,readings:readings,start:3,length:1,
    lexicalSpans:[0..<1,1..<3,3..<5,5..<7])
  #expect(scope?.surface=="帳戶")
  #expect(scope?.readings==["帳","戶"])
}

@Test func pairedContextualRejectionUsesPositiveLocalScopeWithoutChangingNeighbors() throws {
  typealias R=YukibaLocalMemoryScope.Rejection
  let readings=["ㄔㄤˊ","ㄒㄧㄠˋ","ㄏㄨㄚˋ","ㄇㄧㄢˋ"]
  let spans=[0..<2,2..<4]
  let scope=try #require(YukibaLocalMemoryScope.resolve(text:"長效畫面",readings:readings,
    start:1,length:1,lexicalSpans:spans))
  func capture(_ old:String="長嘯畫面",_ new:String="長效畫面",_ context:String?="顯示",
    explicit: Set<Int> = [])->R? {
    R.capturePairedPrefix(readings:readings,original:old,corrected:new,manualStart:1,
      manualLength:1,manualSurface:"效",precedingContext:context,lexicalSpans:spans,
      explicitPositions:explicit)
  }
  let paired=try #require(capture())
  #expect(paired.usesPairedPositiveScope)
  #expect(paired.key==scope.commitKey(precedingContext:"顯示",verified:true))
  #expect(paired.readings==scope.readings && paired.selected==scope.surface)
  #expect(paired.rejected=="長嘯")
  #expect(capture("長嘯畫面","常效畫面")==nil)
  #expect(capture("長效畫面")==nil)
  #expect(capture("長嘯畫面","長效畫面",nil)==nil)
  #expect(capture(explicit:[0])==nil)
  #expect(capture(explicit:[1])==nil)
  #expect(paired.matches(readings:scope.readings,surface:scope.surface,context:"顯示",verified:true))
  #expect(!paired.matches(readings:scope.readings,surface:scope.surface,context:"其他",verified:true))
  #expect(!paired.matches(readings:scope.readings,surface:scope.surface,context:"顯示",verified:false))
  for age in [0.0,599,600,900,1799,1800] {
    #expect(R.weight(first:100,now:100+age)==SengenShortLongMemoryPolicy.temporaryWeight(first:100,now:100+age))
  }
}

@Test func crossBoundaryConfirmationReusesUniqueTicketWithoutCreatingAlias() throws {
  let readings=["ㄧ","ㄨㄢˇ","ㄊㄤ"]
  let text="一碗湯"
  let left=try #require(YukibaLocalMemoryScope.resolve(text:text,readings:readings,start:1,length:1,lexicalSpans:[0..<2,2..<3]))
  let right=try #require(YukibaLocalMemoryScope.resolve(text:text,readings:readings,start:1,length:1,lexicalSpans:[0..<1,1..<3]))
  let whole=try #require(YukibaLocalMemoryScope.resolve(text:text,readings:readings,start:1,length:1))
  #expect(left.surface=="一碗")
  #expect(right.surface=="碗湯")
  #expect(whole.surface==text)
  func reuse(_ primary:YukibaLocalMemoryScope.Scope,_ existing:[YukibaLocalMemoryScope.Scope],
    context:String?=nil,verified:Bool=false,sameEvent:Bool=false)->YukibaLocalMemoryScope.Scope? {
    YukibaLocalMemoryScope.reusableConfirmationScope(text:text,readings:readings,anchor:1,
      primary:primary,precedingContext:context,contextVerified:verified,
      hasTicket:{scope,key in existing.contains(scope) && scope.commitKey(precedingContext:context,verified:verified)==key},
      sameObservation:{localKey,wholeKey in
        sameEvent && localKey != wholeKey && whole.commitKey(precedingContext:context,verified:verified)==wholeKey
      })
  }
  #expect(reuse(left,[right])==right)
  #expect(reuse(right,[left])==left)
  #expect(reuse(left,[whole])==whole)
  #expect(reuse(left,[right,whole])==nil)
  #expect(reuse(left,[right,whole],sameEvent:true)==right)
  #expect(reuse(right,[left,whole],sameEvent:true)==left)
  #expect(reuse(whole,[left,right],sameEvent:true)==nil)
  #expect(reuse(left,[left,right,whole],sameEvent:true)==nil)
  #expect(reuse(right,[left,whole],context:"喝了",verified:true,sameEvent:true)==nil)
  #expect(reuse(left,[left,right])==nil)
  #expect(reuse(left,[])==nil)
  #expect(reuse(left,[right],context:"喝了",verified:true)==nil)
  #expect(reuse(left,[whole],context:"喝了",verified:true)==whole)
  #expect(reuse(left,[whole],context:"喝了",verified:false)==nil)
}
