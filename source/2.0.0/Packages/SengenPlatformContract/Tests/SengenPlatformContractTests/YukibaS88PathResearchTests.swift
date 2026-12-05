// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

struct YukibaS88PathResearchTests {
  private func fixture(manual: Bool = false, personal: Bool = false) throws -> YukibaCandidateLattice {
    let input = try #require(YukibaReadingInput(generation: 1, syllables: ["ㄨㄢˇ","ㄊㄤ"],
      containsManualSelection: manual))
    let a = try #require(YukibaCandidateEdge(id:"a",start:0,end:1,syllables:["ㄨㄢˇ"],
      text:"晚",lexicalScore:0,origin:.factory))
    let b = try #require(YukibaCandidateEdge(id:"b",start:0,end:1,syllables:["ㄨㄢˇ"],
      text:"碗",lexicalScore:-3,origin:personal ? .userDictionary : .factory))
    let c = try #require(YukibaCandidateEdge(id:"c",start:1,end:2,syllables:["ㄊㄤ"],
      text:"湯",lexicalScore:0,origin:.factory))
    let d = try #require(YukibaCandidateEdge(id:"d",start:0,end:2,syllables:input.syllables,
      text:"碗湯",lexicalScore:-4,origin:.factory))
    return try #require(YukibaCandidateLattice(input:input,edges:[a,b,c,d]))
  }
  private func score(_ edges:[YukibaCandidateEdge]) -> Double {
    edges.map(\.text).joined().hasSuffix("碗湯") ? 5 : 0
  }

  @Test func rawCompetitionAndSegmentation() throws {
    let grid = try fixture()
    let lexical = try #require(YukibaS88PathResearch.search(grid,width:4) { _ in 0 })
    let context = try #require(YukibaS88PathResearch.search(grid,width:4,contextualScore:score))
    #expect(lexical.paths.first?.text == "晚湯")
    #expect(context.paths.first?.text == "碗湯")
    #expect(context.paths.filter { $0.text == "碗湯" }.count == 2)
    #expect(context.paths.allSatisfy { $0.isComplete(on:grid) })
  }

  @Test func deterministicAndBudget() throws {
    let grid = try fixture()
    let reversed = try #require(YukibaCandidateLattice(input:grid.input,edges:Array(grid.edges.reversed())))
    let a = YukibaS88PathResearch.search(grid,width:4,contextualScore:score)
    let b = YukibaS88PathResearch.search(reversed,width:4,contextualScore:score)
    #expect(a == b)
    let cap = try #require(YukibaS88PathResearch.search(grid,width:4,expansionLimit:1,contextualScore:score))
    #expect(cap.budgetExhausted)
    #expect(cap.paths.isEmpty)
    #expect(cap.expansions == 1)
    let narrow = try #require(YukibaS88PathResearch.search(grid,width:1,contextualScore:score))
    #expect(narrow.discarded > 0)
  }

  @Test func protectionAndInvalidScore() throws {
    let grid = try fixture()
    let manual = try fixture(manual:true)
    let personal = try fixture(personal:true)
    #expect(YukibaS88PathResearch.search(manual,contextualScore:score) == nil)
    #expect(YukibaS88PathResearch.search(personal,contextualScore:score) == nil)
    #expect(YukibaS88PathResearch.search(grid,width:0,contextualScore:score) == nil)
    #expect(YukibaS88PathResearch.search(grid) { _ in .infinity } == nil)
  }

  @Test func sharedTotalAndExhaustiveOracle() throws {
    let grid = try fixture()
    let total: ([YukibaCandidateEdge]) -> Double? = {
      $0.reduce(0) { $0 + $1.lexicalScore } + score($0)
    }
    let oracle = try #require(YukibaS88PathResearch.exhaustiveSmall(grid,totalScore:total))
    let wide = try #require(YukibaS88PathResearch.searchTotal(grid,width:4,totalScore:total))
    let narrow = try #require(YukibaS88PathResearch.searchTotal(grid,width:1,totalScore:total))
    #expect(oracle.paths.first?.score == 2)
    #expect(oracle.paths.first == wide.paths.first)
    // Narrow beam loses the winning single-character prefix; it keeps a
    // different segmentation of the same output at a lower total.
    #expect(narrow.paths.first?.score == 1)
    let cap = try #require(YukibaS88PathResearch.exhaustiveSmall(grid,expansionLimit:1,totalScore:total))
    #expect(cap.budgetExhausted && cap.paths.isEmpty)
    #expect(YukibaS88PathResearch.exhaustiveSmall(grid) { _ in nil } == nil)
    #expect(YukibaS88PathResearch.searchTotal(grid) { _ in nil } == nil)
    #expect(YukibaS88PathResearch.searchTotal(grid) { _ in .nan } == nil)
  }
}
