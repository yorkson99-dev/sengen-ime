// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s8Graph(_ specs: [(Int,Int,String,Double)]) -> YukibaCandidateLattice {
  let keys=Array(repeating:"ㄧˇ",count:specs.map{$0.1}.max()!)
  let input=YukibaReadingInput(generation:8,syllables:keys)!
  return YukibaCandidateLattice(input:input,edges:specs.enumerated().map { i,s in
    YukibaCandidateEdge(id:"e\(i)",start:s.0,end:s.1,
      syllables:Array(keys[s.0..<s.1]),text:s.2,lexicalScore:s.3,origin:.factory)!
  })!
}
private func s8Model() -> YukibaS7FictionModel {
  YukibaS7FictionModel(unigrams:["甲":40,"乙":80,"丙":40,"丁":40],
    bigrams:["甲乙":40,"乙丙":40,"乙丁":40],trigrams:["甲乙丙":40])!
}
@Test func s8UnsupportedPairCanonicalizationPreservesSupportedContext() {
  let m=s8Model()
  #expect(m.supportsTrigramContext(older:"甲",previous:"乙"))
  #expect(!m.supportsTrigramContext(older:"丁",previous:"乙"))
  let g=s8Graph([(0,1,"甲",0),(0,1,"丁",0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01)])
  let a=YukibaS7DualDecoder(fiction:m,fictionWeight:0.5)!
  let b=YukibaS7DualDecoder(fiction:m,fictionWeight:0.5,compactContext:true)!
  #expect(a.decode(g)==b.decode(g))
  #expect(b.decode(g)?.text=="甲乙丙")
}
@Test func s8UnsupportedPairsAvoidUnnecessaryStateOverflow() {
  let left=Array("天地玄黃宇宙洪荒日月盈昃").map(String.init)
  let right=Array("辰宿列張寒來暑往秋收冬藏").map(String.init)
  let g=s8Graph(left.map{(0,1,$0,0.0)}+right.map{(1,2,$0,0.0)}+[(2,3,"甲",0.0)])
  let m=s8Model()
  let a=YukibaS7DualDecoder(fiction:m,fictionWeight:0.5)!.analyze(g)
  let b=YukibaS7DualDecoder(fiction:m,fictionWeight:0.5,compactContext:true)!.analyze(g)
  #expect(a?.reason=="budget")
  #expect(b?.reason != "budget")
  #expect(b?.states==12)
  #expect(b?.path==YukibaR2Decoder().decode(g))
}
@Test func s8OneRawCaptureAndDefaultOff() {
  let input=YukibaReadingInput(generation:8,syllables:["ㄧˇ","ㄧˇ"])!
  var calls=0
  func supply(_ keys:[String])->[YukibaLexicalHit]? {
    calls += 1
    return [YukibaLexicalHit(text:keys.count==1 ? "甲":"甲甲",
      syllables:keys,score:-1,origin:.factory)!]
  }
  #expect(YukibaS8Inspector.inspect(input:input,lookup:supply)==nil)
  #expect(calls==0)
  let result=YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,lookup:supply)
  #expect(result != nil)
  #expect(calls==3)
  #expect(result?.baseline.text=="甲甲")
  #expect(result?.protectedOrUnresolved==false)
}
@Test func s8SourceFailureAndManualAbstain() {
  let input=YukibaReadingInput(generation:8,syllables:["ㄧˇ"])!
  #expect(YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow){_ in nil}==nil)
  let manual=YukibaReadingInput(generation:8,syllables:["ㄧˇ"],containsManualSelection:true)!
  #expect(YukibaS8Inspector.inspect(input:manual,mode:.experimentalShadow){_ in
    Issue.record("manual must not query"); return nil
  }==nil)
}
@Test func s8RawUnknownSuppressesEvenWhenPruned() {
  let input=YukibaReadingInput(generation:8,syllables:["ㄧˇ"])!
  let model=YukibaS7DualDecoder(fiction:s8Model(),fictionWeight:0.5,compactContext:true)!
  let result=YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,glyph:model) { keys in
    Array("天地玄黃宇宙洪荒日月盈昃").enumerated().map {
      YukibaLexicalHit(text:String($0.element),syllables:keys,score:-Double($0.offset),origin:.factory)!
    }+[YukibaLexicalHit(text:"甲",syllables:keys,score:-100,origin:.legacyMerged)!]
  }
  #expect(result?.protectedOrUnresolved==true)
  #expect(result?.glyph==nil)
  #expect(result?.lattice.edges.contains{$0.origin == .legacyMerged}==false)
}
@Test func s8EpochRequiresCurrentSessionRevisionCursorAndDeadline() {
  func e(_ session:UInt64=1,_ gen:UInt64=2,_ rev:UInt64=3,_ cursor:Int=2,
    _ manual:Bool=false,_ window:Bool=false)->YukibaS8Epoch {
    .init(session:session,generation:gen,revision:rev,cursor:cursor,readingCount:2,
      manual:manual,candidateWindow:window)
  }
  let a=e()
  #expect(a.accepts(latest:a,elapsedMilliseconds:1))
  #expect(!a.accepts(latest:e(2),elapsedMilliseconds:1))
  #expect(!a.accepts(latest:e(1,3),elapsedMilliseconds:1))
  #expect(!a.accepts(latest:e(1,2,4),elapsedMilliseconds:1))
  #expect(!a.accepts(latest:e(1,2,3,1),elapsedMilliseconds:1))
  #expect(!a.accepts(latest:e(1,2,3,2,true),elapsedMilliseconds:1))
  #expect(!a.accepts(latest:e(1,2,3,2,false,true),elapsedMilliseconds:1))
  #expect(!a.accepts(latest:a,elapsedMilliseconds:13))
  #expect(!a.accepts(latest:a,elapsedMilliseconds:.nan))
  #expect(!a.accepts(latest:a,elapsedMilliseconds:13,deadlineMilliseconds:20))
}
