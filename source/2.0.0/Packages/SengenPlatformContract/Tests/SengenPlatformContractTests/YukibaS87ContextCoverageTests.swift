// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

/// This checks only the supported S2/S3 evidence on controlled public graphs.
/// The broader regression manifest is evaluated separately on actual suppliers.
@Suite struct YukibaS87ContextCoverageTests {
  @Test("S87: grammar and same-POS semantic choices generalize beyond soup")
  func supportedSemanticContexts() throws {
    let cases:[([String],[(Int,Int,String,Double)],String,String)]=[
      (["ㄒㄧㄥˊ","ㄕˇ","ㄑㄩㄢˊ","ㄌㄧˋ"],
       [(0,2,"行駛",0),(0,2,"行使",-0.4),(2,4,"權力",0)],"行駛權力","行使權力"),
      (["ㄒㄧㄥˊ","ㄕˇ","ㄉㄠˋ","ㄌㄨˋ"],
       [(0,2,"行使",0),(0,2,"行駛",-0.4),(2,4,"道路",0)],"行使道路","行駛道路"),
      (["ㄅㄠˇ","ㄓㄤˋ","ㄑㄩㄢˊ","ㄌㄧˋ"],
       [(0,2,"保障",0),(2,4,"權力",0),(2,4,"權利",-0.4)],"保障權力","保障權利"),
      (["ㄓㄜˋ","ㄅㄣˇ","ㄕㄨ"],
       [(0,1,"這",0),(1,2,"笨",0),(1,2,"本",-0.4),(2,3,"書",0)],"這笨書","這本書"),
      (["ㄋㄚˋ","ㄅㄟ","ㄕㄨㄟˇ"],
       [(0,1,"那",0),(1,2,"悲",0),(1,2,"杯",-0.4),(2,3,"水",0)],"那悲水","那杯水"),
      (["ㄓㄨˋ","ㄌㄜ˙","ㄙㄢ","ㄨㄢˇ"],
       [(0,1,"住",0),(1,2,"了",0),(2,3,"三",0),(3,4,"晚",0),(3,4,"碗",-0.4)],"住了三晚","住了三晚"),
      (["ㄓㄜˋ","ㄏㄜˊ","ㄕㄨ"],
       [(0,1,"這",0),(1,2,"盒",0),(2,3,"書",0)],"這盒書","這盒書"),
    ]
    let rules=try #require(YukibaS1Decoder(
      syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
      semanticModel:.pilot,classifierCompatibility:true,
      weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!))
    for (keys,items,before,after) in cases {
      let input=try #require(YukibaReadingInput(generation:87,syllables:keys))
      let edges=try items.enumerated().map { i,item in
        try #require(YukibaCandidateEdge(id:"coverage:\(i)",start:item.0,end:item.1,
          syllables:Array(keys[item.0..<item.1]),text:item.2,lexicalScore:item.3,origin:.factory))
      }
      let lattice=try #require(YukibaCandidateLattice(input:input,edges:edges))
      #expect(YukibaR2Decoder().decode(lattice)?.text==before)
      let result=try #require(rules.analyze(lattice))
      #expect(result.path.text==after)
      #expect(result.path.isComplete(on:lattice))
    }
  }
}
