// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private let keys87B=["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
private func rules87B(active:Bool=true)->YukibaS1Decoder {
  YukibaS1Decoder(syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    classifierCompatibility:active,weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!)!
}
private func glyph87B(opposed:Bool=false)->YukibaS7DualDecoder {
  let counts=YukibaS1CountModel(unigramCounts:["這":100,"晚":100,"碗":100,"湯":100],
    bigramCounts:opposed ? [.init(previous:"這",current:"晚"):90,.init(previous:"晚",current:"湯"):90] : [:])!
  return YukibaS7DualDecoder(local:counts,localWeight:0.5,compactContext:true)!
}
// Adversarial synthetic supplier: late already covers all bowl POS tags,
// so POS diversity alone cannot rescue the bowl below the 12-span cap.
// Extra homophones are deliberately synthetic distractors, not a dictionary.
private func supply87B(_ reading:[String], overflow:Bool=true, missing:Bool=false,
  protected:Bool=false, unknownVictims:Bool=false, loss:Double=0.75)->[YukibaLexicalHit] {
  let entries:[(String,Double,YukibaLexiconOrigin)]
  switch reading {
  case ["ㄓㄜˋ"]: entries=[("這",0,.factory)]
  case ["ㄊㄤ"]: entries=[("湯",0,.factory)]
  case ["ㄨㄢˇ"]:
    let others=unknownVictims ? Array("㐀㐁㐂㐃㐄㐅㐆㐇㐈㐉㐊").map(String.init) :
      ["人","朋友","同學","家人","老師","學生","先生","醫生","司機","店員","旅客"]
    var list:[(String,Double,YukibaLexiconOrigin)]=[("晚",0,.factory)]
    if overflow { list += others.map{($0,0,.factory)} }
    if !missing { list.append(("碗",-loss,protected ? .userDictionary:.factory)) }
    entries=list
  default: entries=[]
  }
  return entries.map{YukibaLexicalHit(text:$0.0,syllables:reading,score:$0.1,origin:$0.2)!}
}
private func inspect87B(active:Bool=true,overflow:Bool=true,missing:Bool=false,protected:Bool=false,
  unknownVictims:Bool=false,loss:Double=0.75,glyph:YukibaS7DualDecoder?=nil,
  manual:Bool=false,target:String?="這碗湯",shouldContinue:()->Bool={true})->YukibaS8Inspection? {
  YukibaS8Inspector.inspect(input:YukibaReadingInput(generation:87,syllables:keys87B,
      containsManualSelection:manual)!,mode:.experimentalShadow,syntaxSemantic:rules87B(),
    glyph:glyph,diagnosticTarget:target,classifierRuleLed:active,shouldContinue:shouldContinue) {
      supply87B($0,overflow:overflow,missing:missing,protected:protected,unknownVictims:unknownVictims,loss:loss)
    }
}
@Test func s87RuleRescuesActualClippedCandidateWithoutGlyph() throws {
  let old=try #require(inspect87B(active:false))
  #expect(old.target?.status == .pruned)
  #expect(old.agreement.proposal==nil)
  let got=try #require(inspect87B())
  #expect(got.baseline.text=="這晚湯")
  #expect(got.target?.rawReachable==true)
  #expect(got.target?.baselineReachable==false)
  #expect(got.target?.retainedReachable==true)
  #expect(got.rescue.promoted==1)
  #expect(got.lattice.edges.count==old.lattice.edges.count)
  #expect(got.retainedBaseline.text==got.baseline.text)
  #expect(got.agreement.reason == .classifierRuleLed)
  #expect(got.agreement.proposal?.text=="這碗湯")
  #expect(got.agreement.proposal?.isComplete(on:got.lattice)==true)
  #expect(got.target?.proposalChosen==true)
  #expect(got.agreement.lexicalLoss==0.75)
  #expect(got.agreement.syntaxDelta==1.5)
  #expect(got.agreement.ruleDelta==0.75)
  #expect(got.agreement.glyphDelta==nil)
}
@Test func s87NeutralGlyphIsNotVetoButOpposedGlyphIs() throws {
  let neutral=try #require(inspect87B(overflow:false,glyph:glyph87B()))
  #expect(neutral.agreement.reason == .classifierRuleLed)
  #expect(neutral.agreement.glyphDelta == -0.75)
  #expect(neutral.agreement.proposal?.score == -0.75)
  let contrary=try #require(inspect87B(overflow:false,glyph:glyph87B(opposed:true)))
  #expect(contrary.agreement.proposal==nil)
  let disabled=try #require(inspect87B(overflow:false,glyph:YukibaS7DualDecoder()!))
  #expect(disabled.agreement.proposal==nil)
}
@Test func s87NeverInventsOrDisplacesUnknownAndPersonal() throws {
  let missing=try #require(inspect87B(missing:true))
  #expect(missing.target?.status == .sourceMissing)
  #expect(missing.agreement.proposal==nil)
  let unknown=try #require(inspect87B(unknownVictims:true))
  #expect(unknown.rescue.promoted==0)
  #expect(unknown.agreement.proposal==nil)
  let personal=inspect87B(protected:true)
  if let personal {
    #expect(personal.protectedOrUnresolved)
    #expect(personal.agreement.proposal==nil)
  }
  #expect(inspect87B(manual:true)==nil)
  #expect(inspect87B(shouldContinue:{false})==nil)
}
@Test func s87LossBoundAndTargetIndependence() throws {
  let large=try #require(inspect87B(overflow:false,loss:1.6))
  #expect(large.agreement.proposal==nil)
  let a=try #require(inspect87B(target:nil))
  let b=try #require(inspect87B(target:"這晚湯"))
  #expect(a.lattice==b.lattice && a.rescue==b.rescue && a.agreement==b.agreement)
  #expect(b.target?.proposalChosen==false)
  #expect(a.rescue.evaluated<=2048 && a.rescue.promoted<=16)
}
@Test func s87NoUnrelatedOrSegmentationChangeViaRuleException() throws {
  let input=YukibaReadingInput(generation:87,syllables:["ㄓㄨˋ","ㄌㄜ˙","ㄙㄢ","ㄨㄢˇ"])!
  let result=try #require(YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,
    syntaxSemantic:rules87B(),classifierRuleLed:true) { reading in
    let words:[String]
    switch reading {
    case ["ㄓㄨˋ"]: words=["住"]
    case ["ㄌㄜ˙"]: words=["了"]
    case ["ㄙㄢ"]: words=["三"]
    case ["ㄨㄢˇ"]: words=["晚","碗"]
    default: words=[]
    }
    return words.enumerated().map{YukibaLexicalHit(text:$0.element,syllables:reading,
      score: -Double($0.offset)*0.75,origin:.factory)!}
  })
  #expect(result.baseline.text=="住了三晚")
  #expect(result.rescue.promoted==0)
  #expect(result.agreement.proposal==nil)
}
