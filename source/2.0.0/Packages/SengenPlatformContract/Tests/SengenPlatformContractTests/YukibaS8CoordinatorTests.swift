// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s8AgreementRules() -> YukibaS1Decoder {
  YukibaS1Decoder(syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    semanticModel:.pilot,weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!)!
}
private func s8AgreementGlyph() -> YukibaS7DualDecoder {
  let model=YukibaS1CountModel(unigramCounts:["這":100,"碗":100,"湯":100,"晚":100],
    bigramCounts:[.init(previous:"這",current:"碗"):90,.init(previous:"碗",current:"湯"):90])!
  return YukibaS7DualDecoder(local:model,localWeight:0.5,compactContext:true)!
}
private func s8AgreementGraph(segmentation:Bool=false,loss:Double=0.2,
  manual:Bool=false,personal:Bool=false)->YukibaCandidateLattice {
  let keys=["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
  let input=YukibaReadingInput(generation:33,syllables:keys,containsManualSelection:manual)!
  func edge(_ id:String,_ start:Int,_ end:Int,_ text:String,_ score:Double,
    _ origin:YukibaLexiconOrigin = .factory)->YukibaCandidateEdge {
    YukibaCandidateEdge(id:id,start:start,end:end,syllables:Array(keys[start..<end]),
      text:text,lexicalScore:score,origin:origin)!
  }
  var edges=[YukibaCandidateEdge]()
  if segmentation {edges.append(edge("whole",0,3,"這碗湯",0))}
  edges.append(edge("first",0,1,"這",0))
  if !segmentation {edges.append(edge("wrong",1,2,"晚",0))}
  edges.append(edge("right",1,2,"碗",segmentation ? 0 : -loss,personal ? .userDictionary:.factory))
  edges.append(edge("last",2,3,"湯",0))
  return YukibaCandidateLattice(input:input,edges:edges)!
}
private func s8Decision(_ lattice:YukibaCandidateLattice,
  rule:YukibaS1Decoder=s8AgreementRules(),glyph:YukibaS7DualDecoder=s8AgreementGlyph(),
  protected:Bool=false,segmentation:Bool=false)throws->YukibaS8Agreement {
  let base=try #require(YukibaR2Decoder().decode(lattice))
  return YukibaS8Coordinator.compare(lattice:lattice,baseline:base,protectedRaw:protected,
    ruleDecoder:rule,glyphDecoder:glyph,rules:rule.analyze(lattice),glyph:glyph.analyze(lattice),
    allowSegmentationOnly:segmentation)
}
@Test func s8AgreementRequiresBothIndependentImprovements() throws {
  let lattice=s8AgreementGraph()
  let d=try s8Decision(lattice)
  #expect(d.reason == .agreed)
  #expect(d.proposal?.text=="這碗湯")
  #expect(d.proposal?.isComplete(on:lattice)==true)
  #expect(d.proposal?.score == -0.2)
  #expect(d.ruleDelta!>0.1 && d.glyphDelta!>0.1)
  // Both 晚 and 碗 can be classifiers, so the syntax score ties.
  #expect(d.syntaxDelta == 0)
  #expect(d.semanticDelta == 1.5)
  #expect(d.textChanged && !d.boundariesChanged)
}
@Test func s8AgreementNeverUsesOneLaneOrProtectedRaw() throws {
  let lattice=s8AgreementGraph()
  #expect(try s8Decision(lattice,protected:true).reason == .protected)
  #expect(try s8Decision(s8AgreementGraph(personal:true)).reason == .protected)
  let disabled=YukibaS7DualDecoder()!
  let d=try s8Decision(lattice,glyph:disabled)
  #expect(d.reason == .glyphFallback)
  #expect(d.proposal==nil)
}
@Test func s8AgreementRejectsWordNgramAndLexicalScaleMismatch() throws {
  let lattice=s8AgreementGraph()
  let model=YukibaS1CountModel(unigramCounts:["這":1],bigramCounts:[:])!
  let mixed=YukibaS1Decoder(languageModel:model,semanticModel:.pilot,
    weights:YukibaS1Weights(lexical:1,ngram:1)!)!
  #expect(try s8Decision(lattice,rule:mixed).reason == .incompatibleRule)
  let scaled=YukibaS1Decoder(semanticModel:.pilot,weights:YukibaS1Weights(lexical:2,ngram:0)!)!
  #expect(try s8Decision(lattice,rule:scaled).reason == .incompatibleRule)
}
@Test func s8AgreementSegmentationIsOptInAndNeverChangesGlyphs() throws {
  let lattice=s8AgreementGraph(segmentation:true)
  let strict=try s8Decision(lattice)
  #expect(strict.proposal==nil)
  let d=try s8Decision(lattice,segmentation:true)
  #expect(d.reason == .segmentationOnly)
  #expect(d.proposal?.edgeIDs==["first","right","last"])
  #expect(d.proposal?.text=="這碗湯")
  #expect(!d.textChanged && d.boundariesChanged)
  #expect(abs(d.glyphDelta!)<1e-9)
}
@Test func s8AgreementRejectsLexicalLossEvenWhenRulesPrefer() throws {
  let lattice=s8AgreementGraph(loss:0.8)
  let d=try s8Decision(lattice)
  #expect(d.proposal==nil)
}
@Test func s8AgreementRejectsStaleBaselineAndMissingLane() throws {
  let lattice=s8AgreementGraph()
  let base=try #require(YukibaR2Decoder().decode(lattice))
  let rd=s8AgreementRules(),gd=s8AgreementGlyph()
  let stale=YukibaDecodedPath(generation:32,edgeIDs:base.edgeIDs,text:base.text,score:base.score)!
  let bad=YukibaS8Coordinator.compare(lattice:lattice,baseline:stale,protectedRaw:false,
    ruleDecoder:rd,glyphDecoder:gd,rules:rd.analyze(lattice),glyph:gd.analyze(lattice))
  #expect(bad.reason == .invalidPath && bad.proposal==nil)
  let missing=YukibaS8Coordinator.compare(lattice:lattice,baseline:base,protectedRaw:false,
    ruleDecoder:rd,glyphDecoder:gd,rules:nil,glyph:gd.analyze(lattice))
  #expect(missing.reason == .unavailable && missing.proposal==nil)
}

@Test func s8AgreementDisagreementDoesNotPromoteRuleOnlyText() throws {
  let lattice=s8AgreementGraph()
  let counts=YukibaS1CountModel(unigramCounts:["這":100,"碗":100,"湯":100,"晚":100],
    bigramCounts:[.init(previous:"這",current:"晚"):90,.init(previous:"晚",current:"湯"):90])!
  let gd=YukibaS7DualDecoder(local:counts,localWeight:0.5,compactContext:true)!
  let d=try s8Decision(lattice,glyph:gd)
  #expect(d.reason == .disagreement && d.proposal==nil)
}
