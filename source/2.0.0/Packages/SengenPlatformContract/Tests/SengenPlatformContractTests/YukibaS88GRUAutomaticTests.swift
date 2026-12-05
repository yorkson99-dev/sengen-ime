// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

@Test func s88GRUAutomaticSupplyUsesExistingLatticeAndFailsClosed() throws {
  let w=try #require(YukibaS88GRU.Weights(vocabulary:3,embeddingSize:1,hiddenSize:1,
    embedding:[0,1,-1],inputMatrix:[0,0,1],recurrentMatrix:[0,0,0],
    inputBias:[0,0,0],recurrentBias:[0,0,0],outputMatrix:[0,2,-2],outputBias:[0,0,0]))
  let model=YukibaS88GRU(weights:w)
  let input=try #require(YukibaReadingInput(generation:1,syllables:["ㄨㄢˇ"]))
  let a=try #require(YukibaCandidateEdge(id:"a",start:0,end:1,syllables:input.syllables,text:"晚",lexicalScore:0,origin:.factory))
  let b=try #require(YukibaCandidateEdge(id:"b",start:0,end:1,syllables:input.syllables,text:"碗",lexicalScore:-0.2,origin:.factory))
  let lattice=try #require(YukibaCandidateLattice(input:input,edges:[a,b]))
  let baseline=try #require(YukibaR2Decoder().decode(lattice))
  let vocab:[Character:Int]=["晚":2,"碗":1]
  let result=try #require(YukibaS88GRUPathResearch.automatic(lattice:lattice,baseline:baseline,
    model:model,vocabulary:vocab,committed:[1],totalScore:{ $0.reduce(0) { $0+$1.lexicalScore } }))
  #expect(result.result.path.text=="碗")
  #expect(result.alternatives==1)
  #expect(result.result.path.isComplete(on:lattice))
  #expect(YukibaS88GRUPathResearch.automatic(lattice:lattice,baseline:baseline,model:model,
    vocabulary:vocab,expansionLimit:1,totalScore:{ $0.reduce(0) { $0+$1.lexicalScore } })==nil)
  #expect(YukibaS88GRUPathResearch.automatic(lattice:lattice,baseline:baseline,model:model,
    vocabulary:vocab,protected:true,totalScore:{ _ in 0 })==nil)
  #expect(YukibaS88GRUPathResearch.automatic(lattice:lattice,baseline:baseline,model:model,
    vocabulary:vocab,totalScore:{ _ in 1 })==nil)
}
