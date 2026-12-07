// SPDX-License-Identifier: MulanPSL-2.0
#if SENGEN_YUKIBA_RUNTIME
import Testing
import SengenComposition
import YukibaEngine
@testable import SengenMacOS

@Test func sengenS8WorkerChecksHomaTextAndBoundaries() throws {
  let keys = ["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
  let input = try #require(YukibaReadingInput(generation: 1, syllables: keys))
  func hit(_ text: String, _ reading: String, _ score: Double) throws -> YukibaLexicalHit {
    try #require(YukibaLexicalHit(text: text, syllables: [reading], score: score, origin: .factory))
  }
  let hits: [[String]:[YukibaLexicalHit]] = [
    [keys[0]]: [try hit("這",keys[0],0)],
    [keys[1]]: [try hit("晚",keys[1],0), try hit("碗",keys[1],-0.2)],
    [keys[2]]: [try hit("湯",keys[2],0)],
    Array(keys[0...1]): [], Array(keys[1...2]): [], keys: [],
  ]
  let snapshot = try #require(YukibaS8RawSnapshot(input: input, hits: hits))
  let counts = try #require(YukibaS1CountModel(
    unigramCounts: ["這":100,"碗":100,"湯":100,"晚":100],
    bigramCounts: [.init(previous:"這",current:"碗"):90,.init(previous:"碗",current:"湯"):90]
  ))
  let rule = try #require(YukibaS1Decoder(
    syntaxModel: YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5),
    semanticModel: .pilot, weights: YukibaS1Weights(lexical: 1, ngram: 0, pos: 0)!
  ))
  let glyph = try #require(YukibaS7DualDecoder(local: counts, localWeight: 0.5, compactContext: true))
  let models = SengenS8Models(rule: rule, glyph: glyph)
  let cancelled = SengenS8WorkerReport.evaluate(
    snapshot: snapshot, models: models, homaText: "這晚湯", homaBoundaries: [1,2,3],
    shouldContinue: { false }
  )
  #expect(!cancelled.proposal && !cancelled.differentFromHoma)
  let matched = SengenS8WorkerReport.evaluate(
    snapshot: snapshot, models: models, homaText: "這晚湯", homaBoundaries: [1,2,3]
  )
  #expect(matched.outcome == "agreed")
  #expect(matched.proposal && matched.differentFromHoma)
  for (text, boundaries) in [("這碗湯",[1,2,3]),("這晚湯",[1,3])] {
    let mismatch = SengenS8WorkerReport.evaluate(
      snapshot: snapshot, models: models, homaText: text, homaBoundaries: boundaries
    )
    #expect(mismatch.outcome == "homa_baseline_mismatch")
    #expect(!mismatch.proposal && !mismatch.differentFromHoma)
  }
}
@Test func sengenS8WorkerCacheRequiresExactScopeAndPublicProvenance() throws {
  final class Session {}
  let session = Session(), other = Session()
  let scope = SengenS8SpanCache.Scope(session: ObjectIdentifier(session), revision: 1, minute: 5)
  let key = ["ㄧˇ"]
  let hit = try #require(YukibaLexicalHit(text: "以", syllables: key, score: -1, origin: .factory))
  let privateKey = ["ㄨㄛˇ"]
  let personal = try #require(YukibaLexicalHit(text: "我", syllables: privateKey, score: 0, origin: .userDictionary))
  let supplementKey = ["ㄨㄢˇ"]
  let supplement = try #require(YukibaLexicalHit(text:"碗",syllables:supplementKey,score:-4,origin:.supplemental))
  let unknownKey = ["ㄓㄜˋ"]
  let unknown = try #require(YukibaLexicalHit(text:"這",syllables:unknownKey,score:0,origin:.legacyMerged))
  var cache = SengenS8SpanCache()
  cache.replace(with: [key: [hit], privateKey: [personal], key + privateKey: [],
    supplementKey:[supplement], unknownKey:[unknown]], in: scope)
  #expect(cache.batch(key, in: scope) == [hit])
  #expect(cache.batch(supplementKey, in: scope) == [supplement])
  #expect(cache.batch(unknownKey, in: scope) == nil)
  #expect(cache.batch(privateKey, in: scope) == nil)
  #expect(cache.batch(key + privateKey, in: scope) == nil)
  for different in [
    SengenS8SpanCache.Scope(session: ObjectIdentifier(other), revision: 1, minute: 5),
    SengenS8SpanCache.Scope(session: ObjectIdentifier(session), revision: 2, minute: 5),
    SengenS8SpanCache.Scope(session: ObjectIdentifier(session), revision: 1, minute: 6),
  ] {
    #expect(cache.batch(key, in: different) == nil)
  }
}
@Test func sengenS8WorkerColdGateRequiresSourceAndFirstCommit() {
  var cold = SengenS8ColdGate()
  #expect(!cold.canLoad)
  cold.sourceInitializationScheduled = true
  #expect(!cold.canLoad)
  cold.firstCommitSent = true
  #expect(cold.canLoad)

  var commitFirst = SengenS8ColdGate()
  commitFirst.firstCommitSent = true
  #expect(!commitFirst.canLoad)
  commitFirst.sourceInitializationScheduled = true
  #expect(commitFirst.canLoad)
}

@MainActor @Test func sengenS87NativeStageIsReversibleAndDoesNotObserveManualSelection() throws {
  let keys=["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
  let assembler=SengenComposition.Assembler(gramQuerier:{ possible in
    let reading=possible.map(\.first)
    let values:[(String,Double)]
    switch reading {
    case ["ㄓㄜˋ"]: values=[("這",0)]
    case ["ㄨㄢˇ"]: values=[("晚",0),("碗",-2)]
    case ["ㄊㄤ"]: values=[("湯",0)]
    default: values=[]
    }
    return values.map{SengenComposition.Gram(keyArray:reading,current:$0.0,probability:$0.1)}
  })
  try assembler.insertKeys(keys)
  var observations=0
  assembler.perceptor={_ in observations+=1}
  try #require(assembler.assembledSentence.values.joined()=="這晚湯")
  let edges=try ["這","碗","湯"].enumerated().map { i,text in
    try #require(YukibaCandidateEdge(id:"native:\(i)",start:i,end:i+1,
      syllables:[keys[i]],text:text,lexicalScore:i==1 ? -2:0,origin:.factory))
  }
  let staged=try #require(SengenYukibaRuntime.stagedReplacement(in:assembler,edges:edges))
  #expect(staged.assembledSentence.values.joined()=="這碗湯")
  #expect(assembler.assembledSentence.values.joined()=="這晚湯")
  #expect(staged.hasExactRecall)
  let hasExplicitSelection = staged.assembledSentence.contains { $0.isExplicit }
  #expect(!hasExplicitSelection)
  #expect(observations==0)
  staged.discardExactRecall()
  #expect(staged.assembledSentence.values.joined()=="這晚湯")
  let unknown=try #require(YukibaCandidateEdge(id:"bad",start:1,end:2,
    syllables:[keys[1]],text:"碗",lexicalScore:-2,origin:.legacyMerged))
  #expect(SengenYukibaRuntime.stagedReplacement(in:assembler,edges:[edges[0],unknown,edges[2]])==nil)
  try assembler.overrideCandidate(.init(keyArray:[keys[1]],value:"晚"),at:1,
    type:.withSpecified,isExplicitlyOverridden:true)
  #expect(SengenYukibaRuntime.stagedReplacement(in:assembler,edges:edges)==nil)
}
#endif
