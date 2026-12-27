// SPDX-License-Identifier: LGPL-3.0-or-later
import SengenComposition
import Testing
@testable import SengenInputRuntime

@Suite(.serialized)
struct SengenExactMemoryPlanTests {
  @Test("P1 exact recall composes legal multi-node paths in diverse contexts")
  func diverseContexts() throws {
    let cases:[([String],String,String)]=[
      (["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],"這晚湯","這碗湯"),
      (["ㄧˇ","ㄐㄧㄥ","ㄨㄢˊ","ㄔㄥˊ"],"以經完成","已經完成"),
      (["ㄗㄞˋ","ㄘˋ","ㄑㄩㄝˋ","ㄖㄣˋ"],"在次確認","再次確認"),
      (["ㄒㄧㄥˊ","ㄕˇ","ㄑㄩㄢˊ","ㄌㄧˋ"],"行駛權利","行使權力"),
      (["ㄈㄢˇ","ㄧㄥˋ","ㄧˋ","ㄐㄧㄢˋ"],"反應意見","反映意見"),
      (["ㄧ","ㄑㄧˊ","ㄧㄚˇ","ㄩㄣˊ"],"伊奇雅芸","伊奇雅雲"),
    ]
    for (readings,baseline,remembered) in cases {
      let words=Array(baseline).map(String.init)
      let target=Array(remembered).map(String.init)
      let assembler=SengenComposition.Assembler(gramQuerier:{ keys in
        guard keys.count==1, let i=readings.firstIndex(of:keys[0].first) else { return [] }
        let values=words[i]==target[i] ? [words[i]]:[words[i],target[i]]
        return values.enumerated().map { SengenComposition.Gram(keyArray:[readings[i]],current:$0.element,
          probability: -Double($0.offset)*2) }
      })
      try assembler.insertKeys(readings)
      try #require(assembler.assembledSentence.values.joined()==baseline)
      let plan=try #require(assembler.sengenExactMemoryPlan(remembered))
      #expect(plan.flatMap(\.keyArray)==readings)
      #expect(plan.map(\.value).joined()==remembered)
      #expect(plan.count==readings.count)
      #expect(assembler.assembledSentence.values.joined()==baseline)
      #expect(assembler.sengenExactMemoryPlan(remembered+"龍")==nil)
      #expect(assembler.sengenExactMemoryPlan(String(remembered.dropLast())+"龘")==nil)
      assembler.cursor=0
      #expect(assembler.sengenExactMemoryPlan(remembered)==nil)
    }
  }

  @Test("P1 exact planner respects manual and incomplete-reading protection")
  func manualProtection() throws {
    let keys=["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
    let assembler=SengenComposition.Assembler(gramQuerier:{ reading in
      let keys=reading.map(\.first)
      switch keys {
      case ["ㄓㄜˋ"]: return [.init(keyArray:keys,current:"這",probability:0)]
      case ["ㄨㄢˇ"]: return [.init(keyArray:keys,current:"晚",probability:0),
        .init(keyArray:keys,current:"碗",probability:-2)]
      case ["ㄊㄤ"]: return [.init(keyArray:keys,current:"湯",probability:0)]
      default: return []
      }
    })
    try assembler.insertKeys(keys)
    #expect(assembler.sengenExactMemoryPlan("這碗湯") != nil)
    try assembler.overrideCandidate(.init(keyArray:["ㄨㄢˇ"],value:"晚"),at:1,
      type:.withSpecified,isExplicitlyOverridden:true)
    let hasExplicitSelection = assembler.assembledSentence.contains { $0.isExplicit }
    #expect(hasExplicitSelection)
    #expect(assembler.sengenExactMemoryPlan("這碗湯")==nil)
  }
}
