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
