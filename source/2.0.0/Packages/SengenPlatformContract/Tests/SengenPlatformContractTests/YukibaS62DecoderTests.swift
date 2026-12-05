// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s62Graph(manual: Bool = false, origin: YukibaLexiconOrigin = .factory,
                      loss: Double = 0.1) -> YukibaCandidateLattice {
  let keys = ["ㄐㄧㄚˇ", "ㄧˇ"]
  let input = YukibaReadingInput(generation: 62, syllables: keys, containsManualSelection: manual)!
  let a = YukibaCandidateEdge(id:"a",start:0,end:1,syllables:[keys[0]],text:"甲",lexicalScore:0,origin:origin)!
  let b = YukibaCandidateEdge(id:"b",start:1,end:2,syllables:[keys[1]],text:"丁",lexicalScore:0,origin:origin)!
  let c = YukibaCandidateEdge(id:"c",start:1,end:2,syllables:[keys[1]],text:"乙",lexicalScore:-loss,origin:origin)!
  return YukibaCandidateLattice(input:input,edges:[a,b,c])!
}
private func s62Model(reverse: Bool = false) -> YukibaS1CountModel {
  YukibaS6GlyphCounts.count(Array(repeating: reverse ? "甲丁。丙乙。" : "甲乙。丙丁。", count:80))!.model()!
}
@Test func s62DefaultAndMissingEvidence() {
  let l = s62Graph()
  #expect(YukibaS62Decoder()!.decode(l) == YukibaR2Decoder().decode(l))
  #expect(YukibaS62Decoder(enabled:true)!.analyze(l)?.reason == .unavailable)
}
@Test func s62AgreementAndCompletePath() {
  let l = s62Graph(), m = s62Model()
  let d = YukibaS62Decoder(word:m,glyph:m,enabled:true)!.analyze(l)!
  #expect(d.reason == .agreement)
  #expect(d.path.text == "甲乙")
  #expect(d.path.isComplete(on:l))
}
@Test func s62ConflictingModelsPreserveBaseline() {
  let l = s62Graph()
  let d = YukibaS62Decoder(word:s62Model(reverse:true),glyph:s62Model(),enabled:true)!.analyze(l)!
  #expect(d.reason == .disagreement)
  #expect(d.path == YukibaR2Decoder().decode(l))
}
@Test func s62LexicalLossAndMargin() {
  let m = s62Model(), l = s62Graph()
  #expect(YukibaS62Decoder(word:m,glyph:m,enabled:true,maximumLoss:0)!.analyze(l)?.reason == .lexicalLoss)
  #expect(YukibaS62Decoder(word:m,glyph:m,enabled:true,margin:8)!.analyze(l)?.reason == .weakEvidence)
}
@Test func s62ManualAndUserOrigins() {
  let m = s62Model(), d = YukibaS62Decoder(word:m,glyph:m,enabled:true)!
  #expect(d.decode(s62Graph(manual:true)) == nil)
  for origin in [YukibaLexiconOrigin.userDictionary, .legacyMerged] {
    let l = s62Graph(origin:origin)
    #expect(d.analyze(l)?.reason == .protectedSource)
    #expect(d.decode(l) == YukibaR2Decoder().decode(l))
  }
}
@Test func s62UnknownContextAndInvalidPolicy() {
  let m = YukibaS6GlyphCounts.count(["戊己"])!.model()!, l = s62Graph()
  #expect(YukibaS62Decoder(word:m,glyph:m,enabled:true)!.decode(l) == YukibaR2Decoder().decode(l))
  #expect(YukibaS62Decoder(margin:0) == nil)
  #expect(YukibaS62Decoder(maximumLoss:.nan) == nil)
}
@Test func s62OversizedSpanAndMissingPath() {
  let l = s62Graph(), m = s62Model()
  let d = YukibaS62Decoder(word:m,glyph:m,enabled:true)!
  let edges = (0..<13).map { i in
    YukibaCandidateEdge(id:"x\(i)",start:0,end:1,syllables:[l.input.syllables[0]],text:"甲\(i)",lexicalScore:0,origin:.factory)!
  }
  #expect(d.decode(YukibaCandidateLattice(input:l.input,edges:edges)!) == nil)
  #expect(d.decode(YukibaCandidateLattice(input:l.input,edges:[])!) == nil)
}

@Test func s62OverflowNeverReturnsPartialPath() {
  let keys = ["ㄐㄧㄚˇ", "ㄧˇ"]
  let input = YukibaReadingInput(generation: 0, syllables: keys)!
  let edges = keys.enumerated().map { i, key in
    YukibaCandidateEdge(id: "\(i)", start: i, end: i+1, syllables: [key],
                        text: i == 0 ? "甲" : "乙", lexicalScore: .greatestFiniteMagnitude,
                        origin: .factory)!
  }
  let decoder = YukibaS62Decoder(word: s62Model(), glyph: s62Model(), enabled: true)!
  #expect(decoder.decode(YukibaCandidateLattice(input: input, edges: edges)!) == nil)
  let safe = YukibaCandidateEdge(id: "safe", start: 0, end: 2, syllables: keys, text: "甲乙",
                                 lexicalScore: 0, origin: .factory)!
  let mixed = YukibaCandidateLattice(input: input, edges: edges + [safe])!
  #expect(decoder.decode(mixed)?.edgeIDs == ["safe"])
  #expect(decoder.decode(mixed)?.isComplete(on: mixed) == true)
}

@Test func s62SingleObservationCannotPromoteCandidate() {
  let one = YukibaS6GlyphCounts.count(["甲乙。丙丁。"])!.model()!
  let l = s62Graph()
  let result = YukibaS62Decoder(word: one, glyph: one, enabled: true)!.analyze(l)
  #expect(result?.reason == .unchanged)
  #expect(result?.path == YukibaR2Decoder().decode(l))
}
