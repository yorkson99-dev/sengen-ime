// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private let s8RescueAlternatives=["人","朋友","同學","家人","老師","學生","先生","醫生","司機","店員","旅客","客人"]
private func s8RescueModel()->YukibaS7DualDecoder {
  let model=YukibaS1CountModel(unigramCounts:["這":100,"碗":100,"湯":100,"人":100],
    bigramCounts:[.init(previous:"這",current:"碗"):90,.init(previous:"碗",current:"湯"):90])!
  return YukibaS7DualDecoder(local:model,localWeight:0.5,compactContext:true)!
}
private func s8RescueSupply(_ keys:[String],origin:YukibaLexiconOrigin = .factory,
  unknownVictims:Bool=false)->[YukibaLexicalHit]? {
  let words:[(String,Double,YukibaLexiconOrigin)]
  switch keys {
  case ["ㄓㄜˋ"]: words=[("這",0,.factory)]
  case ["ㄨㄢˇ"]:
    let victims=unknownVictims ? Array("㐀㐁㐂㐃㐄㐅㐆㐇㐈㐉㐊㐋").map(String.init) : s8RescueAlternatives
    words=victims.map{($0,0,.factory)}+[("碗",-0.2,origin)]
  case ["ㄊㄤ"]: words=[("湯",0,.factory)]
  default: words=[]
  }
  return words.map{YukibaLexicalHit(text:$0.0,syllables:keys,score:$0.1,origin:$0.2)!}
}
private func s8RescueInput(manual:Bool=false)->YukibaReadingInput {
  YukibaReadingInput(generation:9,syllables:["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],containsManualSelection:manual)!
}
@Test func s8RescueRestoresActualPrunedWord() throws {
  let result=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),mode:.experimentalShadow,
    glyph:s8RescueModel(),diagnosticTarget:"這碗湯"){s8RescueSupply($0)})
  #expect(result.rescue.promoted==1)
  #expect(result.rescue.evaluated<=2048)
  #expect(result.lattice.edges.count==result.baselineLattice.edges.count)
  #expect(result.baseline.text=="這人湯")
  #expect(result.target?.rawReachable==true)
  #expect(result.target?.baselineReachable==false)
  #expect(result.target?.retainedReachable==true)
  #expect(result.target?.glyphChosen==true)
  #expect(result.glyph?.path.text=="這碗湯")
  #expect(result.glyph?.path.isComplete(on:result.lattice)==true)
  #expect(result.retainedBaseline.text==result.baseline.text)
}
@Test func s8RescueDisabledAndAbsentSourceDistinguished() throws {
  let result=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),mode:.experimentalShadow,
    diagnosticTarget:"這碗湯"){s8RescueSupply($0)})
  #expect(result.rescue == .zero)
  #expect(result.target?.status == .pruned)
  let missing=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),mode:.experimentalShadow,
    diagnosticTarget:"這龍湯"){s8RescueSupply($0)})
  #expect(missing.target?.status == .sourceMissing)
}
@Test func s8RescueProtectsUnknownAndPersonal() throws {
  let unknown=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),mode:.experimentalShadow,
    glyph:s8RescueModel(),diagnosticTarget:"這碗湯"){s8RescueSupply($0,unknownVictims:true)})
  #expect(unknown.rescue.promoted==0)
  #expect(unknown.target?.status == .pruned)
  for origin in [YukibaLexiconOrigin.userDictionary,.legacyMerged] {
    let result=YukibaS8Inspector.inspect(input:s8RescueInput(),mode:.experimentalShadow,
      glyph:s8RescueModel()){s8RescueSupply($0,origin:origin)}
    // S0 can reject if it cannot preserve a personal overflow.
    if let result {
      #expect(result.protectedOrUnresolved)
      #expect(result.rescue.promoted==0)
      #expect(result.glyph==nil)
    }
  }
}
@Test func s8RescueNoReadingInventionOrManualLookup() {
  #expect(YukibaS8Inspector.inspect(input:s8RescueInput(manual:true),mode:.experimentalShadow,
    glyph:s8RescueModel()){_ in Issue.record("manual queried");return nil}==nil)
  #expect(YukibaS8Inspector.inspect(input:s8RescueInput(),mode:.experimentalShadow,
    glyph:s8RescueModel()){_ in s8RescueSupply(["ㄊㄤ"])}==nil)
}
@Test func s8RescueRetainedButNotSelectedIsDistinct() throws {
  let result=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),mode:.experimentalShadow,
    glyph:s8RescueModel(),diagnosticTarget:"這人湯"){s8RescueSupply($0)})
  #expect(result.target?.retainedReachable==true)
  #expect(result.target?.glyphChosen==false)
  #expect(result.target?.status == .retained)
}

@Test func s8RescueBudgetFallsBackToEntireUnmodifiedGrid() throws {
  let input=YukibaReadingInput(generation:10,syllables:Array(repeating:"ㄨㄢˇ",count:16))!
  func supply(_ keys:[String])->[YukibaLexicalHit]? {
    guard keys.count==1 else {return []}
    let names=s8RescueAlternatives+(0..<244).map{String(UnicodeScalar(0x3400+$0)!)}
    return names.enumerated().map{YukibaLexicalHit(text:$0.element,syllables:keys,
      score:$0.offset<12 ? 0 : -0.2,origin:.factory)!}
  }
  let base=try #require(YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,lookup:supply))
  let got=try #require(YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,
    glyph:s8RescueModel(),lookup:supply))
  #expect(got.rescue.budgetFallback)
  #expect(got.rescue.evaluated==2048)
  #expect(got.rescue.promoted==0)
  #expect(got.lattice==base.lattice)
}

@Test func s86PackedModelRescuesAndCoordinatesSamePath() throws {
  let packed=try #require(YukibaS86CompactGlyphModel(
    unigrams:["這":100,"碗":100,"湯":100,"人":100],
    bigrams:["這碗":90,"碗湯":90]))
  let glyph=try #require(YukibaS7DualDecoder(compactLocal:packed,compactFiction:nil,
    localWeight:0.5,compactContext:true))
  let rules=try #require(YukibaS1Decoder(
    syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    semanticModel:.pilot,weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!))
  // First exercise glyph-only rescue: rule retention could independently
  // rescue the witness, which would hide a broken compact rescue lane.
  let legacy=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),
    mode:.experimentalShadow,glyph:s8RescueModel(),diagnosticTarget:"這碗湯"){s8RescueSupply($0)})
  let compact=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),
    mode:.experimentalShadow,glyph:glyph,diagnosticTarget:"這碗湯"){s8RescueSupply($0)})
  #expect(compact.rescue.promoted==1)
  #expect(compact.target?.glyphChosen==true)
  #expect(compact.lattice==legacy.lattice && compact.rescue==legacy.rescue &&
    compact.glyph?.path==legacy.glyph?.path && compact.target==legacy.target)
  let a=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),
    mode:.experimentalShadow,syntaxSemantic:rules,glyph:s8RescueModel()){s8RescueSupply($0)})
  let b=try #require(YukibaS8Inspector.inspect(input:s8RescueInput(),
    mode:.experimentalShadow,syntaxSemantic:rules,glyph:glyph){s8RescueSupply($0)})
  #expect(a.lattice==b.lattice && a.rescue==b.rescue && a.agreement==b.agreement)
  for origin in [YukibaLexiconOrigin.userDictionary,.legacyMerged] {
    let blocked=YukibaS8Inspector.inspect(input:s8RescueInput(),
      mode:.experimentalShadow,syntaxSemantic:rules,glyph:glyph){s8RescueSupply($0,origin:origin)}
    if let blocked {
      #expect(blocked.protectedOrUnresolved && blocked.rescue.promoted==0 &&
        blocked.glyph==nil && blocked.agreement.proposal==nil)
    }
  }
}
