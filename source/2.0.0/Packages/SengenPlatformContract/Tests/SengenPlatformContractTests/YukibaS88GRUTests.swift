// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func fixture() throws -> YukibaS88GRU {
  // 3 glyph IDs, embedding=hidden=1. r=z=.5; n=tanh(embedding).
  let w=try #require(YukibaS88GRU.Weights(vocabulary:3,embeddingSize:1,hiddenSize:1,
    embedding:[0,1,-1],inputMatrix:[0,0,1],recurrentMatrix:[0,0,0],
    inputBias:[0,0,0],recurrentBias:[0,0,0],outputMatrix:[0,2,-2],outputBias:[0,0,0]))
  return .init(weights:w)
}

@Test func s88GRUStepAndBoundary() throws {
  let model=try fixture()
  let state=try #require(model.step(token:1,state:model.zeroState))
  #expect(abs(state[0]-0.38079708)<0.000001)
  #expect(model.seed(committed:[1,nil],composition:[]) == model.zeroState)
  #expect(model.seed(committed:[1],composition:[2]) == model.seed(committed:[],composition:[1,2]))
  #expect(model.step(token:3,state:state)==nil)
  #expect(model.step(token:1,state:[.nan])==nil)
}

@Test func s88GRURelativeAndProtection() throws {
  let model=try fixture()
  let state=try #require(model.seed(committed:[1],composition:[]))
  let candidates=[YukibaS88GRU.Candidate(id:"a",tokens:[2]),.init(id:"b",tokens:[1])]
  let result=try #require(model.relativeAdjustments(candidates:candidates,referenceID:"a",state:state))
  #expect(result.map(\.id)==["a","b"])
  #expect(result.map(\.value)==[0,1])
  #expect(model.relativeAdjustments(candidates:candidates,referenceID:"a",state:state,protected:true)==nil)
  #expect(model.relativeAdjustments(candidates:candidates,referenceID:"missing",state:state)==nil)
  #expect(model.relativeAdjustments(candidates:[candidates[0],candidates[0]],referenceID:"a",state:state)==nil)
  #expect(model.relativeAdjustments(candidates:[candidates[0],.init(id:"bad",tokens:[9])],referenceID:"a",state:state)==nil)
}

@Test func s88GRURejectMalformedWeights() {
  #expect(YukibaS88GRU.Weights(vocabulary:3,embeddingSize:1,hiddenSize:1,
    embedding:[0,1,.nan],inputMatrix:[0,0,1],recurrentMatrix:[0,0,0],
    inputBias:[0,0,0],recurrentBias:[0,0,0],outputMatrix:[0,2,-2],outputBias:[0,0,0])==nil)
}
