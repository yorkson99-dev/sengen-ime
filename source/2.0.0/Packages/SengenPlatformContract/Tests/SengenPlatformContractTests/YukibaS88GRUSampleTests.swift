// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

@Test func s88GRUSampleLabelAndIsolation() throws {
  let i=try #require(YukibaReadingInput(generation:1,syllables:["ㄨㄢˇ"]))
  let a=try #require(YukibaCandidateEdge(id:"a",start:0,end:1,syllables:i.syllables,text:"晚",lexicalScore:0,origin:.factory))
  let b=try #require(YukibaCandidateEdge(id:"b",start:0,end:1,syllables:i.syllables,text:"碗",lexicalScore:-1,origin:.factory))
  let grid=try #require(YukibaCandidateLattice(input:i,edges:[a,b]))
  let p=try #require(YukibaDecodedPath(generation:1,edgeIDs:["a"],text:"晚",score:0))
  let q=try #require(YukibaDecodedPath(generation:1,edgeIDs:["b"],text:"碗",score:-1))
  #expect(YukibaS88GRUSample.label(lattice:grid,paths:[p,q],reference:"碗",rawReachable:true).positiveIndex==1)
  #expect(YukibaS88GRUSample.label(lattice:grid,paths:[p],reference:"碗",rawReachable:true).status == .listMissing)
  #expect(YukibaS88GRUSample.label(lattice:grid,paths:[p],reference:"婉",rawReachable:true).status == .retainedMissing)
  #expect(YukibaS88GRUSample.label(lattice:grid,paths:[p],reference:"婉",rawReachable:false).status == .sourceMissing)
  #expect(YukibaS88GRUSample.label(lattice:grid,paths:[p],reference:"晚",rawReachable:true).status == .noCompetition)
  #expect(!YukibaS88GRUSample.isolated([.init(family:"f",split:.train),.init(family:"f",split:.holdout)]))
  #expect(YukibaS88GRUSample.isolated([.init(family:"f",split:.train),.init(family:"g",split:.holdout)]))
}
