// SPDX-License-Identifier: MulanPSL-2.0
import SengenComposition
import Foundation
import LexiconAssembly
import Testing
import YukibaEngine
@testable import SengenYukibaBridge

private let readings=["ㄒㄧㄥˊ","ㄕˇ","ㄑㄩㄢˊ","ㄌㄧˋ"]

private func batches()->[[String]:[YukibaNativePrimaryPrototype.AuthorizedGram]] {
  let items:[([String],String,Double)]=[
    (["ㄒㄧㄥˊ"],"行",-1),(["ㄕˇ"],"使",-1),
    (["ㄑㄩㄢˊ"],"權",-1),(["ㄌㄧˋ"],"力",-1),
    (["ㄒㄧㄥˊ","ㄕˇ"],"行使",0),(["ㄒㄧㄥˊ","ㄕˇ"],"行駛",-1),
    (["ㄑㄩㄢˊ","ㄌㄧˋ"],"權力",0),(["ㄑㄩㄢˊ","ㄌㄧˋ"],"權利",-1)]
  return Dictionary(grouping:items.map { item in
    YukibaNativePrimaryPrototype.AuthorizedGram(gram:.init(keyArray:item.0,current:item.1,
      probability:item.2),origin:.factory)
  },by:{$0.gram.keyArray})
}

private extension SengenComposition.Assembler {
  func installResearchProvider(_ provider: SengenComposition.PrimaryRouteProvider?, exact: Bool) {
    if yukibaExclusiveEnabled {
      primaryEventRouteProvider = provider
    } else if exact {
      primaryExactMemoryProvider = provider
    } else {
      primaryRouteProvider = provider
    }
  }
}

@Test func nativeYukibaR2ControlsAssemblerWithoutHomaSearch() throws {
  let source=batches()
  let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:source), exact: false)
  try a.insertKeys(readings)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns==0)
  #expect(a.assembledSentence.values==["行使","權力"])
  #expect(a.mostRecentPathScore==0)
  #expect(a.actualKeys==readings)
  #expect(!a.assembledSentence.map { $0.isExplicit }.contains(true))
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns==0)
}

@Test func nativeYukibaRejectsPersonalUnknownAndMissingAuthorization() throws {
  let source=batches()
  for origin in [YukibaLexiconOrigin.userDictionary,.legacyMerged] {
    var auth=source
    let key=["ㄒㄧㄥˊ","ㄕˇ"]
    let old=try #require(auth[key]?.last)
    auth[key]?.append(.init(gram:old.gram,origin:origin))
    let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
    a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:auth), exact: false)
    try a.insertKeys(readings)
    #expect(a.lastPrimaryRoute == .declined)
    #expect(a.lastAssemblyHomaRuns == (a.yukibaExclusiveEnabled ? 0 : 1))
  }
  var auth=source
  auth[["ㄒㄧㄥˊ","ㄕˇ"]]=nil
  let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:auth), exact: false)
  try a.insertKeys(readings)
  #expect(a.lastPrimaryRoute == .declined)
  #expect(a.lastAssemblyHomaRuns == (a.yukibaExclusiveEnabled ? 0 : 1))
}

@Test func nativeUnifiedContextControlsAssemblerAndBudgetDeclines() throws {
  let source=batches()
  let lm=try #require(YukibaS1CountModel(unigramCounts:["行":100,"使":100,"權":100,"力":100,"利":100,"駛":100],
    bigramCounts:[.init(previous:"使",current:"權"):100,.init(previous:"權",current:"利"):100]))
  let glyph=try #require(YukibaS7DualDecoder(local:lm,localWeight:0.5,compactContext:true))
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights))
  let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,contextDecoder:decoder), exact: false)
  try a.insertKeys(readings)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns==0)
  #expect(a.actualKeys==readings)
  #expect(!a.assembledSentence.map { $0.isExplicit }.contains(true))
  let limited=try #require(YukibaS1Decoder(nativeUnified:true,glyphDecoder:glyph,weights:weights,
    maximumEvaluatedTransitions:1))
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,contextDecoder:limited), exact: false)
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .declined)
  #expect(a.lastAssemblyHomaRuns == (a.yukibaExclusiveEnabled ? 0 : 1))
}

@Test func nativeExactMemoryConstrainsMultiNodePathWithoutAutomaticObservation() throws {
  let source=batches()
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,
    contextDecoder:decoder,exactMemory:.required(surface:"行駛權利")), exact: false)
  try a.insertKeys(readings)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns == 0)
  #expect(a.assembledSentence.values.joined() == "行駛權利")
  #expect(!a.assembledSentence.map { $0.isExplicit }.contains(true))
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,
    contextDecoder:decoder,exactMemory:.none), exact: false)
  _=a.assemble()
  #expect(a.assembledSentence.values.joined() == "行使權力")
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,
    contextDecoder:decoder,exactMemory:.required(surface:"完全不存在")), exact: false)
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .declined)
  #expect(a.lastAssemblyHomaRuns == (a.yukibaExclusiveEnabled ? 0 : 1))
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,
    contextDecoder:decoder,exactMemory:.unavailable), exact: false)
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .declined)
  #expect(a.lastAssemblyHomaRuns == (a.yukibaExclusiveEnabled ? 0 : 1))
}

@Test func nativeLongCompositionUsesFullLatticeWithoutTruncation() throws {
  let keys=Array(repeating:"ㄊㄤ",count:32)
  let source:[ [String]:[YukibaNativePrimaryPrototype.AuthorizedGram] ] = [
    ["ㄊㄤ"]:[.init(gram:.init(keyArray:["ㄊㄤ"],current:"湯",probability:0),origin:.factory)]
  ]
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let a=SengenComposition.Assembler(gramQuerier:{ possible in source[possible.map(\.first)]?.map(\.gram) ?? [] })
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:keys,batches:source,contextDecoder:decoder), exact: false)
  try a.insertKeys(keys)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns == 0)
  #expect(a.actualKeys == keys)
  #expect(a.assembledSentence.values.joined() == String(repeating:"湯",count:32))
}

@Test func nativeConfirmedPersonalMemoryWinsBeforeLegacyRanking() throws {
  let source=batches()
  var authorized=source
  let key=["ㄒㄧㄥˊ","ㄕˇ"]
  authorized[key]=source[key]?.filter{$0.gram.current=="行駛"}.map {
    .init(gram:$0.gram,origin:.userDictionary)
  }
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,
    weights: YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0)!))
  let a=SengenComposition.Assembler(gramQuerier:{ possible in source[possible.map(\.first)]?.map(\.gram) ?? [] })
  a.appendStabilityEnabled=true
  a.sengenSemanticRankingEnabled=true
  a.updateSengenPrecedingContext("今天")
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:readings,
    batches:authorized,contextDecoder:decoder,exactMemory:.required(surface:"行駛權利")), exact: true)
  try a.insertKeys(readings)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns == 0)
  #expect(a.assembledSentence.values.joined()=="行駛權利")
  #expect(!a.assembledSentence.map { $0.isExplicit }.contains(true))
  #expect(a.copy.primaryExactMemoryProvider == nil)
  a.installResearchProvider(nil, exact: true)
  _=a.assemble()
  #expect(a.lastAssemblyHomaRuns == (a.yukibaExclusiveEnabled ? 0 : 1))
}

@Test func nativeBowlSoupRecallOverridesWrongLexicalWinnerWithoutGlobalBias() throws {
  let keys=["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
  typealias Auth=YukibaNativePrimaryPrototype.AuthorizedGram
  let source:[[String]:[Auth]]=[
    [keys[0]]:[.init(gram:.init(keyArray:[keys[0]],current:"這",probability:0),origin:.factory)],
    [keys[1]]:[.init(gram:.init(keyArray:[keys[1]],current:"晚",probability:0),origin:.factory),
               .init(gram:.init(keyArray:[keys[1]],current:"碗",probability:-10),origin:.factory)],
    [keys[2]]:[.init(gram:.init(keyArray:[keys[2]],current:"湯",probability:0),origin:.factory)],
    keys:[.init(gram:.init(keyArray:keys,current:"這碗湯",probability:-20),origin:.userDictionary)]
  ]
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,
    weights:YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0)!))
  let a=SengenComposition.Assembler(gramQuerier:{ possible in source[possible.map(\.first)]?.map(\.gram) ?? [] })
  try a.insertKeys(keys)
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:keys,batches:source,
    contextDecoder:decoder,exactMemory:.required(surface:"這碗湯")), exact: true)
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns == 0)
  #expect(a.assembledSentence.values.joined()=="這碗湯")
  #expect(!a.assembledSentence.map { $0.isExplicit }.contains(true))
  // Same exact decision also works with a real multi-node path, not only
  // the whole phrase injected into the candidate window by learned memory.
  var multi=source
  multi[keys]=nil
  let m=multi
  let b=SengenComposition.Assembler(gramQuerier:{ possible in m[possible.map(\.first)]?.map(\.gram) ?? [] })
  b.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:keys,batches:m,
    contextDecoder:decoder,exactMemory:.required(surface:"這碗湯")), exact: true)
  try b.insertKeys(keys)
  #expect(b.lastPrimaryRoute == .adopted)
  #expect(b.lastAssemblyHomaRuns == 0)
  #expect(b.assembledSentence.values.joined()=="這碗湯")
  b.installResearchProvider(nil, exact: true)
  _=b.assemble()
  #expect(b.lastAssemblyHomaRuns == (b.yukibaExclusiveEnabled ? 0 : 1))
}

@MainActor @Test func nativeBowlSoupFirstChoiceFollowsShortAndLongMemory() throws {
  let keys = ["ㄓㄜˋ", "ㄨㄢˇ", "ㄊㄤ"]
  let context = "今天喝"
  let memoryKey = "sengen-exact-v3:" + keys.joined(separator: "\t") + "\n" + context
  let baseline = "這晚湯"
  let target = "這碗湯"
  typealias Authorized = YukibaNativePrimaryPrototype.AuthorizedGram
  let pinned: [[String]: [Authorized]] = Dictionary(uniqueKeysWithValues:
    zip(keys, [["這"], ["晚", "碗"], ["湯"]]).map { key, alternatives in
      ([key], alternatives.enumerated().map { item in
        .init(gram: .init(keyArray: [key], current: item.element,
          probability: -10 * Double(item.offset)), origin: .factory)
      })
    })
  let facade = LXAssembly.LXFacade(isCHS: false, locator: InMemoryUserDataLocator(), factory: .init())
  facade.loadPOMData(fromURL: URL(fileURLWithPath: "/isolated-s87-test/pom.json"),
    separateSengenMemory: true, enableLegacyPOM: false)
  facade.setOptions {
    $0.fetchSuggestionsFromPerceptionOverrideModel = true
    $0.bypassUserPhrasesData = false
  }
  let time = 1_800_000_000.0
  let weights = try #require(YukibaS1Weights(ngram: 0, pos: 0, syntax: 0, semantic: 0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  let assembler = SengenComposition.Assembler(gramQuerier: { readings in
    pinned[readings.map(\.first)]?.map(\.gram) ?? []
  })
  try assembler.insertKeys(keys.map { .singleKey($0) })
  try #require(assembler.assembledSentence.values.joined() == baseline)

  @MainActor func check(age: Double, expected: LXAssembly.LXFacade.NativeExactMemoryDecision) {
    let decision = facade.sengenNativeExactMemory(
      readings: keys, precedingContext: context, timestamp: time + age
    )
    #expect(decision == expected)
    let exact: YukibaNativePrimaryPrototype.ExactMemory
    switch decision {
    case .learned(let value), .temporary(let value): exact = .required(surface: value)
    case .none: exact = .none
    case .unavailable: exact = .unavailable
    }
    assembler.primaryEventRouteProvider = YukibaNativePrimaryPrototype.provider(
      readings: keys, batches: pinned, contextDecoder: decoder, exactMemory: exact
    )
    let winner = assembler.assemble().values.joined()
    #expect(assembler.lastAssemblyHomaRuns == 0)
    #expect(winner == (expected == .none ? baseline : target))
  }

  facade.recordSengenCorrection(key: memoryKey, payload: target, timestamp: time, shortLong: true)
  check(age: 0, expected: .temporary(target))
  check(age: 599, expected: .temporary(target))
  check(age: 600, expected: .none)
  #expect(facade.sengenNativeExactMemory(
    readings: keys, precedingContext: "別的前文", timestamp: time + 599
  ) == .none)
  facade.recordSengenCorrection(key: memoryKey, payload: target, timestamp: time + 1800, shortLong: true)
  check(age: 1800, expected: .learned(target))
  check(age: 1801, expected: .learned(target))
}

@MainActor @Test func nativeContextSpecificMemoryWinsSameSpanWithoutLeaking() throws {
  let readings = ["ㄑㄩㄢˊ", "ㄌㄧˋ"]
  let extended = readings + ["ㄈㄢˋ"]
  let context = "保障人民的"
  let other = "行使行政"
  let general = "sengen-exact-v2:" + readings.joined(separator: "\t")
  let specific = "sengen-exact-v3:" + readings.joined(separator: "\t") + "\n" + context
  let facade = LXAssembly.LXFacade(isCHS: false, locator: InMemoryUserDataLocator(), factory: .init())
  facade.loadPOMData(fromURL: URL(fileURLWithPath: "/isolated-t1-context-priority/pom.json"),
    separateSengenMemory: true, enableLegacyPOM: false)
  facade.setOptions {
    $0.fetchSuggestionsFromPerceptionOverrideModel = true
    $0.bypassUserPhrasesData = false
  }
  let t = 1_800_000_000.0
  facade.recordSengenCorrection(key: general, payload: "權力", timestamp: t - 1000, shortLong: true)
  facade.recordSengenCorrection(key: general, payload: "權力", timestamp: t - 1, shortLong: true)
  try #require(facade.sengenNativeExactMemory(readings: readings, precedingContext: other, timestamp: t) == .learned("權力"))
  facade.recordSengenCorrection(key: specific, payload: "權利", timestamp: t, shortLong: true)

  for age in [0.0, 599, 600, 900, 1200, 1500, 1799, 1800] {
    let now = t + age
    let expected: LXAssembly.LXFacade.NativeExactMemoryDecision =
      age < 600 ? .temporary("權利") : age < 1800 ? .none : .learned("權力")
    #expect(facade.sengenNativeExactMemory(readings: readings, precedingContext: context, timestamp: now) == expected)
    #expect(facade.sengenNativeExactMemory(readings: readings, precedingContext: other, timestamp: now) == .learned("權力"))
    #expect(facade.sengenNativeExactMemory(readings: readings, precedingContext: nil, timestamp: now) == .learned("權力"))
    let prefix = facade.sengenNativeMemoryFragments(readings: extended, precedingContext: context, timestamp: now)
      .filter { $0.start == 0 && $0.end == 2 }
    let contextualPrefix = prefix.filter(\.contextual)
    #expect(prefix.filter { !$0.contextual }.map(\.surface) == ["權力"])
    #expect(contextualPrefix.map(\.surface) == (age < 1800 ? ["權利"] : []))
    #expect(contextualPrefix.first?.confirmationKey == (age < 600 ? specific : nil))
    if let fragment = contextualPrefix.first {
      #expect(!fragment.learned)
      let expectedWeight = age <= 600 ? 1 : (exp2(-(age - 600) / 300) - 0.0625) / 0.9375
      #expect(abs(fragment.weight - expectedWeight) < 0.000001)
    }
    let whole = facade.sengenNativeMemoryFragments(readings: readings, precedingContext: context, timestamp: now)
    #expect(whole.filter(\.contextual).map(\.surface) == (age >= 600 && age < 1800 ? ["權利"] : []))
    #expect(whole.filter { !$0.contextual }.map(\.surface) == (age < 1800 ? ["權力"] : []))

    // Use the production exclusive decoder against the same fragments supplied by the facade.
    for contextualReachable in [true, false] {
      let assembler = SengenComposition.Assembler(gramQuerier: { input in
        let keys = input.map(\.first)
        let values: [String]
        switch keys {
        case [readings[0]]: values = ["權"]
        case [readings[1]]: values = contextualReachable ? ["力", "利"] : ["力"]
        case [extended[2]]: values = ["犯"]
        default: values = []
        }
        return values.map { .init(keyArray: keys, current: $0, probability: 0) }
      })
      assembler.yukibaExclusiveEnabled = true
      assembler.updateSengenPrecedingContext(context)
      assembler.yukibaMemoryFragments = { readings, _ in readings == extended ? prefix : [] }
      try assembler.insertKeys(extended.map { .singleKey($0) })
      if age < 600 || age == 1800 || !contextualReachable {
        #expect(assembler.assembledSentence.values.joined() ==
          (contextualReachable && age < 600 ? "權利犯" : "權力犯"))
      }
      let hasExplicitSelection = assembler.assembledSentence.contains { $0.isExplicit }
      #expect(!hasExplicitSelection)
      #expect(assembler.totalAssemblyHomaRuns == 0)
      if contextualReachable {
        try assembler.overrideCandidate(.init(keyArray: [readings[1]], value: "力"), at: 1,
          type: .withSpecified, isExplicitlyOverridden: true)
        #expect(assembler.assembledSentence.values.joined() == "權力犯")
      }
    }
    let foreign = facade.sengenNativeMemoryFragments(readings: extended, precedingContext: other, timestamp: now)
      .filter { $0.start == 0 && $0.end == 2 }
    #expect(foreign.map(\.surface) == ["權力"])
  }
  // Explicit second confirmation promotes only the contextual row.
  facade.recordSengenCorrection(key: specific, payload: "權利", timestamp: t + 1800, shortLong: true)
  #expect(facade.sengenNativeExactMemory(readings: readings, precedingContext: context, timestamp: t + 1801) == .learned("權利"))
  #expect(facade.sengenNativeExactMemory(readings: readings, precedingContext: other, timestamp: t + 1801) == .learned("權力"))
}

@MainActor @Test func nativeContextPrefixDefersGeneralWholeLeaseAndRetainsFallback() throws {
  let keys = ["ㄑㄩㄢˊ","ㄌㄧˋ","ㄈㄢˋ"]
  let context = "行使"
  let general = "sengen-exact-v2:" + keys.joined(separator:"\t")
  let prefix = "sengen-exact-v3:" + keys.prefix(2).joined(separator:"\t") + "\n" + context
  let facade = LXAssembly.LXFacade(isCHS:false,locator:InMemoryUserDataLocator(),factory:.init())
  facade.loadPOMData(fromURL:URL(fileURLWithPath:"/isolated-t1-overlap/pom.json"),
    separateSengenMemory:true,enableLegacyPOM:false)
  facade.setOptions {
    $0.fetchSuggestionsFromPerceptionOverrideModel=true
    $0.bypassUserPhrasesData=false
  }
  let t = 1_800_000_000.0
  facade.recordSengenCorrection(key:general,payload:"權利範",timestamp:t-1000,shortLong:true)
  facade.recordSengenCorrection(key:general,payload:"權利範",timestamp:t-1,shortLong:true)
  facade.recordSengenCorrection(key:prefix,payload:"權力",timestamp:t,shortLong:true)
  for age in [0.0,599,600,1799] {
    #expect(facade.sengenNativeExactMemory(readings:keys,precedingContext:context,timestamp:t+age) == .none)
    let fragments=facade.sengenNativeMemoryFragments(readings:keys,precedingContext:context,timestamp:t+age)
    #expect(fragments.contains { $0.contextual && $0.surface=="權力" && $0.end==2 })
    #expect(fragments.contains { !$0.contextual && $0.surface=="權利範" && $0.learned })
  }
  #expect(facade.sengenNativeExactMemory(readings:keys,precedingContext:"其他",timestamp:t) == .learned("權利範"))
  #expect(facade.sengenNativeExactMemory(readings:keys,precedingContext:context,timestamp:t+1800) == .learned("權利範"))
}

@MainActor @Test func r57IndependentLearnedWholeScopesSurviveShorterCorrection() throws {
  let a=["ㄧ","ㄨㄢˇ","ㄊㄤ"]
  let b=["ㄧ","ㄨㄢˇ","ㄇㄟˊ","ㄕㄨㄟˋ"]
  let prefix=Array(a.prefix(2))
  let facade=LXAssembly.LXFacade(isCHS:false,locator:InMemoryUserDataLocator(),factory:.init())
  facade.loadPOMData(fromURL:URL(fileURLWithPath:"/isolated-r57-scope/pom.json"),
    separateSengenMemory:true,enableLegacyPOM:false)
  facade.setOptions {
    $0.fetchSuggestionsFromPerceptionOverrideModel=true
    $0.bypassUserPhrasesData=false
  }
  func key(_ r:[String])->String {"sengen-exact-v2:"+r.joined(separator:"\t")}
  let t=1_800_000_000.0
  facade.recordSengenCorrection(key:key(a),payload:"一碗湯",timestamp:t,shortLong:true)
  facade.recordSengenCorrection(key:key(a),payload:"一碗湯",timestamp:t+601,shortLong:true)
  facade.recordSengenCorrection(key:key(b),payload:"一晚沒睡",timestamp:t+602,shortLong:true)
  facade.recordSengenCorrection(key:key(b),payload:"一晚沒睡",timestamp:t+1203,shortLong:true)
  facade.recordSengenVerifiedManualCorrection(key:key(prefix),payload:"一晚",commitID:UUID(),timestamp:t+1204)
  for now in [t+1205,t+1804] {
    #expect(facade.sengenNativeExactMemory(readings:a,precedingContext:nil,timestamp:now) == .learned("一碗湯"))
    #expect(facade.sengenNativeExactMemory(readings:b,precedingContext:nil,timestamp:now) == .learned("一晚沒睡"))
  }
  facade.recordSengenVerifiedManualCorrection(key:key(prefix),payload:"一晚",commitID:UUID(),timestamp:t+1805)
  #expect(facade.sengenNativeExactMemory(readings:a,precedingContext:nil,timestamp:t+1806) == .learned("一碗湯"))
  #expect(facade.sengenNativeExactMemory(readings:b,precedingContext:nil,timestamp:t+1806) == .learned("一晚沒睡"))
}

@Test func nativeEventNegativePrefixAcrossSplitAndCrossingEdges() throws {
  let keys=["ㄑㄩㄢˊ","ㄌㄧˋ","ㄈㄢˋ"]
  let source:[[String]:[YukibaNativePrimaryPrototype.AuthorizedGram]]=[
    [keys[0]]:[.init(gram:.init(keyArray:[keys[0]],current:"權",probability:0),origin:.factory)],
    [keys[1]]:[
      .init(gram:.init(keyArray:[keys[1]],current:"力",probability:0),origin:.factory),
      .init(gram:.init(keyArray:[keys[1]],current:"利",probability:-1),origin:.factory)
    ],
    [keys[2]]:[.init(gram:.init(keyArray:[keys[2]],current:"範",probability:0),origin:.factory)],
    Array(keys[1...2]):[
      .init(gram:.init(keyArray:Array(keys[1...2]),current:"力範",probability:0),origin:.factory),
      .init(gram:.init(keyArray:Array(keys[1...2]),current:"利範",probability:-1),origin:.factory)
    ]
  ]
  let a=SengenComposition.Assembler(gramQuerier:{ input in source[input.map(\.first)]?.map(\.gram) ?? [] })
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  a.updateSengenPrecedingContext("行使")
  a.yukibaRejections={ _,context in
    context=="行使" ? [2:(surface:"權力",weight:1)] : [:]
  }
  try a.insertKeys(keys)
  a.cursor=a.length;a.marker=a.cursor
  a.primaryEventRouteProvider=YukibaNativePrimaryPrototype.provider(readings:keys,batches:source,contextDecoder:decoder)
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="權利範")
  a.updateSengenPrecedingContext("其他")
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="權力範")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func nativeEventNegativePrefixUsesSoftScoreAndContextIsolation() throws {
  let keys=["ㄑㄩㄢˊ","ㄌㄧˋ"]
  let source:[[String]:[YukibaNativePrimaryPrototype.AuthorizedGram]]=[
    keys:[
      .init(gram:.init(keyArray:keys,current:"權力",probability:0),origin:.factory),
      .init(gram:.init(keyArray:keys,current:"權利",probability:-1),origin:.factory)
    ],
    [keys[0]]:[.init(gram:.init(keyArray:[keys[0]],current:"權",probability:-10),origin:.factory)],
    [keys[1]]:[.init(gram:.init(keyArray:[keys[1]],current:"力",probability:-10),origin:.factory)]
  ]
  let a=SengenComposition.Assembler(gramQuerier:{ input in source[input.map(\.first)]?.map(\.gram) ?? [] })
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  a.updateSengenPrecedingContext("保障人民")
  a.yukibaRejections={ readings,context in
    readings==keys && context=="保障人民" ? [2:(surface:"權力",weight:1)] : [:]
  }
  try a.insertKeys(keys)
  a.cursor=a.length;a.marker=a.cursor
  a.primaryEventRouteProvider=YukibaNativePrimaryPrototype.provider(readings:keys,batches:source,contextDecoder:decoder)
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="權利")
  a.updateSengenPrecedingContext("行使")
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="權力")
  #expect(a.totalAssemblyHomaRuns==0)
}

@Test func nativeGeneralEventUsesUnifiedDecoderWithManualSpan() throws {
  let source=batches()
  let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
  try a.insertKeys(readings)
  try a.overrideCandidate(.init(keyArray:Array(readings.prefix(2)),value:"行駛"),
    at:0,type:.withSpecified,isExplicitlyOverridden:true)
  a.cursor=a.length; a.marker=a.cursor
  a.sengenSemanticRankingEnabled=true
  a.appendStabilityEnabled=true
  a.updateSengenPrecedingContext("今天")
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  a.primaryEventRouteProvider=YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,
    contextDecoder:decoder)
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.primaryEventHomaRuns==0)
  #expect(a.assembledSentence.values.joined()=="行駛權力")
  #expect(a.assembledSentence.first?.isExplicit==true)
}

@Test func nativeVerifiedUserDictionaryAllowedOnlyThroughExplicitOptIn() throws {
  let keys=["ㄊㄤ"]
  let gram=SengenComposition.Gram(keyArray:keys,current:"湯",probability:0)
  let source:[ [String]:[YukibaNativePrimaryPrototype.AuthorizedGram] ]=[
    keys:[.init(gram:gram,origin:.userDictionary)]
  ]
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:YukibaS1Weights(ngram:0)!))
  let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
  a.primaryEventRouteProvider={ input in
    YukibaNativePrimaryPrototype.decode(input,batches:source,contextDecoder:decoder)
  }
  try a.insertKey(keys[0])
  #expect(a.lastPrimaryRoute == .declined)
  #expect(a.lastAssemblyHomaRuns == (a.yukibaExclusiveEnabled ? 0 : 1))
  a.primaryEventRouteProvider={ input in
    YukibaNativePrimaryPrototype.decode(input,batches:source,contextDecoder:decoder,
      allowVerifiedUserDictionary:true)
  }
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.lastAssemblyHomaRuns==0)
  #expect(a.assembledSentence.values.joined()=="湯")
}

@Test func exclusiveModelFreeContextUsesNativeRuleDecoder() throws {
  let source=batches()
  let a=SengenComposition.Assembler(gramQuerier:{ keys in source[keys.map(\.first)]?.map(\.gram) ?? [] })
  a.yukibaExclusiveEnabled=true
  let syntax=try #require(YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5))
  let weights=try #require(YukibaS1Weights(lexical:1,ngram:0,pos:0))
  let decoder=try #require(YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
    classifierCompatibility:true,nativeUnified:true,weights:weights,
    maximumStatesPerBoundary:16,maximumEvaluatedTransitions:2048))
  a.yukibaEventUsesLightContext=true
  a.primaryEventRouteProvider=YukibaNativePrimaryPrototype.provider(readings:readings,batches:source,contextDecoder:decoder)
  try a.insertKeys(readings)
  #expect(a.lastExclusiveOutcome == .lightContext)
  #expect(a.assembledSentence.flatMap(\.keyArray)==readings)
  #expect(a.totalExclusiveLightAdoptions==1)
  #expect(a.totalAssemblyHomaRuns==0)

  let exhausted = try #require(YukibaS1Decoder(
    syntaxModel: syntax, semanticModel: .pilot, classifierCompatibility: true,
    nativeUnified: true, weights: weights, maximumStatesPerBoundary: 16,
    maximumEvaluatedTransitions: 1
  ))
  a.primaryEventRouteProvider = YukibaNativePrimaryPrototype.provider(
    readings: readings, batches: source, contextDecoder: exhausted
  )
  let route = a.assemble()
  #expect(a.lastPrimaryRoute == .declined)
  #expect(a.lastExclusiveOutcome == .base)
  #expect(route.flatMap(\.keyArray) == readings)
  #expect(a.totalExclusiveBaseRuns == 1)
  #expect(a.totalAssemblyHomaRuns == 0)
}

@Test func nativeIsolatedSingleMemoryRelativeScoreMatchesBasePolicy() throws {
  let keys=["ㄊㄞˋ"]
  let source:[ [String]:[YukibaNativePrimaryPrototype.AuthorizedGram] ] = [keys:[
    .init(gram:.init(keyArray:keys,current:"大",probability:-1),origin:.factory),
    .init(gram:.init(keyArray:keys,current:"太",probability:-10),origin:.moeConcised)]]
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let a=SengenComposition.Assembler(gramQuerier:{ input in source[input.map(\.first)]?.map(\.gram) ?? [] })
  a.yukibaExclusiveEnabled=true
  a.yukibaShortChoices={_ in [0:"太"]}
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:keys,batches:source,contextDecoder:decoder),exact:false)
  try a.insertKeys(keys)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="太")
  #expect(!a.assembledSentence.contains { $0.isExplicit })
  a.updateSengenPrecedingContext("今天")
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="大")
  a.updateSengenPrecedingContext(nil)
  a.yukibaShortChoices={_ in [:]}
  a.yukibaMemoryFragments={_,_ in [.init(start:0,end:1,surface:"太",learned:false,weight:1)]}
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="大")
}

@Test func nativeIsolatedWholeWordMatchesBaseFloorWithoutLock() throws {
  let keys=["ㄑㄩㄢˊ","ㄓㄨㄥˋ"]
  typealias Auth=YukibaNativePrimaryPrototype.AuthorizedGram
  let source:[[String]:[Auth]]=[
    [keys[0]]:[.init(gram:.init(keyArray:[keys[0]],current:"全",probability:-1),origin:.factory),
      .init(gram:.init(keyArray:[keys[0]],current:"權",probability:-2),origin:.factory)],
    [keys[1]]:[.init(gram:.init(keyArray:[keys[1]],current:"中",probability:-1),origin:.factory),
      .init(gram:.init(keyArray:[keys[1]],current:"重",probability:-2),origin:.factory)],
    keys:[.init(gram:.init(keyArray:keys,current:"權重",probability:-6),origin:.factory)]
  ]
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  let a=SengenComposition.Assembler(gramQuerier:{ input in source[input.map(\.first)]?.map(\.gram) ?? [] })
  a.yukibaExclusiveEnabled=true
  a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:keys,batches:source,contextDecoder:decoder),exact:false)
  try a.insertKeys(keys)
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values==["權重"])
  #expect(!a.assembledSentence.contains { $0.isExplicit })
  a.updateSengenPrecedingContext("今天")
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="全中")
  a.updateSengenPrecedingContext(nil)
  a.yukibaShortChoices={_ in [0:"全"]}
  _=a.assemble()
  #expect(a.lastPrimaryRoute == .adopted)
  #expect(a.assembledSentence.values.joined()=="全中")
}

@Test func nativeLocalWholeWordInContinuousCompositionRespectsCrossingSpan() throws {
  let keys=["ㄨㄛˇ","ㄑㄩㄢˊ","ㄓㄨㄥˋ"]
  typealias A=YukibaNativePrimaryPrototype.AuthorizedGram
  let weights=try #require(YukibaS1Weights(ngram:0,pos:0,syntax:0,semantic:0))
  let decoder=try #require(YukibaS1Decoder(nativeUnified:true,weights:weights))
  for crossing in [false,true] {
    var source:[[String]:[A]]=[:]
    for (i,w) in ["我","全","中"].enumerated() {
      source[[keys[i]]]=[.init(gram:.init(keyArray:[keys[i]],current:w,probability:-1),origin:.factory)]
    }
    let span=Array(keys[1...])
    source[span]=[.init(gram:.init(keyArray:span,current:"權重",probability:-6),origin:.factory)]
    if crossing {
      let span=Array(keys[..<2])
      source[span]=[.init(gram:.init(keyArray:span,current:"我全",probability:-1),origin:.factory)]
    }
    let fixed=source
    let a=SengenComposition.Assembler(gramQuerier:{ input in fixed[input.map(\.first)]?.map(\.gram) ?? [] })
    a.yukibaExclusiveEnabled=true
    a.installResearchProvider(YukibaNativePrimaryPrototype.provider(readings:keys,batches:fixed,contextDecoder:decoder),exact:false)
    try a.insertKeys(keys)
    #expect(a.lastPrimaryRoute == .adopted)
    #expect(a.assembledSentence.values == (crossing ? ["我全","中"] : ["我","權重"]))
    #expect(!a.assembledSentence.contains { $0.isExplicit })
  }
}

@Test(arguments: [false, true])
func nativeScopedPositivePhraseRemainsLocalInLongComposition(light: Bool) throws {
  typealias Auth = YukibaNativePrimaryPrototype.AuthorizedGram
  let prefix = ["ㄕˇ", "ㄩㄥˋ", "ㄓㄜˇ", "ㄗˋ", "ㄐㄧㄢˋ"]
  let remembered = ["ㄏㄢˋ", "ㄏㄨㄟˋ", "ㄖㄨˋ"]
  let keys = prefix + remembered + ["ㄩˇ", "ㄌㄧㄠˋ"]
  let control = ["ㄏㄢˋ", "ㄗˋ"]
  var supply = [[String]: [Auth]]()
  func add(_ readings: [String], _ text: String, _ score: Double) {
    supply[readings, default: []].append(.init(
      gram: .init(keyArray: readings, current: text, probability: score), origin: .factory))
  }
  for (i, glyph) in "使用者自建漢匯入語料".enumerated() {
    add([keys[i]], String(glyph), -1)
  }
  add([keys[5]], "和", -4)
  add(control, "漢字", 0)
  let fixed = supply
  let weights = try #require(YukibaS1Weights(ngram: 0, pos: 0, syntax: 0, semantic: 0))
  let decoder = try #require(YukibaS1Decoder(nativeUnified: true, weights: weights))
  let wrong = "使用者自建漢匯入語料", correct = "使用者自建和匯入語料"
  for (input, weight, expected) in [
    (keys, nil as Double?, wrong), (keys, 1, correct), (keys, 0.4666666667, wrong),
    (control, 1, "漢字")
  ] {
    let a = SengenComposition.Assembler(gramQuerier: { readings in
      fixed[readings.map(\.first)]?.map(\.gram) ?? []
    })
    a.yukibaExclusiveEnabled = true
    a.yukibaEventUsesLightContext = light
    a.yukibaMemoryFragments = { readings, _ in
      guard let weight, readings.count >= 8, Array(readings[5..<8]) == remembered else { return [] }
      return [.init(start: 5, end: 8, surface: "和匯入", learned: false, weight: weight,
        confirmationKey: weight == 1 ? "fixture-v2" : nil, verifiedManual: true)]
    }
    if light {
      a.primaryEventRouteProvider = YukibaNativePrimaryPrototype.provider(
        readings: input, batches: fixed, contextDecoder: decoder)
    }
    try a.insertKeys(input)
    #expect(a.lastExclusiveOutcome == (light ? .lightContext : .base))
    #expect(a.assembledSentence.values.joined() == expected)
    #expect(!a.assembledSentence.contains { $0.isExplicit })
    #expect(a.lastYukibaFragmentEvidence.map(\.surface) == (expected == correct ? ["和匯入"] : []))
  }
}
