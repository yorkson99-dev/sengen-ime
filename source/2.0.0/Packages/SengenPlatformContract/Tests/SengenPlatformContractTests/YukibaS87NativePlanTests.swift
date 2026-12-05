// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

@Test func s87NativePlanRejectsStaleReadingsAndMultipleChanges() {
  typealias P=YukibaS87NativePlan
  let keys=["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
  let old=[P.Span(start:0,end:1,readings:[keys[0]],text:"這"),
    .init(start:1,end:2,readings:[keys[1]],text:"晚"),
    .init(start:2,end:3,readings:[keys[2]],text:"湯")]
  var changed=old
  changed[1] = .init(start:1,end:2,readings:[keys[1]],text:"碗")
  #expect(P.replacementIndex(original:old,proposed:changed,readings:keys)==1)
  #expect(P.replacementIndex(original:old,proposed:old,readings:keys)==nil)
  #expect(P.replacementIndex(original:old,proposed:changed,readings:["ㄓㄜˋ","ㄨㄢˋ","ㄊㄤ"])==nil)
  changed[0] = .init(start:0,end:1,readings:[keys[0]],text:"蔗")
  #expect(P.replacementIndex(original:old,proposed:changed,readings:keys)==nil)
  let merged=[P.Span(start:0,end:3,readings:keys,text:"這碗湯")]
  #expect(P.replacementIndex(original:old,proposed:merged,readings:keys)==nil)
  #expect(P.replacementIndex(original:old,proposed:Array(old.dropLast()),readings:keys)==nil)
}

@Test func s87SemanticRuleLedAdoptsOnlyKnownNegativeToPositiveRelation() throws {
  let keys=["ㄒㄧㄥˊ","ㄕˇ","ㄑㄩㄢˊ","ㄌㄧˋ"]
  let input=try #require(YukibaReadingInput(generation:87,syllables:keys))
  let rules=try #require(YukibaS1Decoder(
    syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    semanticModel:.pilot,classifierCompatibility:true,
    weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!))
  #expect(rules.semanticCorrectionEvidence(oldLeft:"行駛",oldRight:"權力",newLeft:"行使",newRight:"權力")==2)
  #expect(rules.semanticCorrectionEvidence(oldLeft:"行使",oldRight:"道路",newLeft:"行駛",newRight:"道路")==2)
  #expect(rules.semanticCorrectionEvidence(oldLeft:"保障",oldRight:"權力",newLeft:"保障",newRight:"權利")==0)
  #expect(rules.semanticCorrectionEvidence(oldLeft:"未標註",oldRight:"權力",newLeft:"行使",newRight:"權力")==0)
  let actual=try #require(YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,
    syntaxSemantic:rules,diagnosticTarget:"行使權力",classifierRuleLed:true) { reading in
      let values:[(String,Double)]
      switch reading {
      case ["ㄒㄧㄥˊ","ㄕˇ"]: values=[("行駛",0),("行使",-0.4)]
      case ["ㄑㄩㄢˊ","ㄌㄧˋ"]: values=[("權力",0)]
      default: values=[]
      }
      return values.map { YukibaLexicalHit(text:$0.0,syllables:reading,score:$0.1,origin:.factory)! }
    })
  #expect(actual.baseline.text=="行駛權力")
  #expect(actual.agreement.reason == .semanticRuleLed)
  #expect(actual.agreement.proposal?.text=="行使權力")
  #expect(actual.agreement.semanticDelta==2)
  #expect(actual.target?.proposalChosen==true)
}
