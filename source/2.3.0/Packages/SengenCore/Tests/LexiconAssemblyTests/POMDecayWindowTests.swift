// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenComposition
import LXAssemblyMaterials4Tests
import Testing

@testable import LexiconAssembly

// 更新時間常數，使用天為單位，與 Perceptor 保持一致
private let nowTimeStamp: Double = 114_514 * 10_000
private let capacity = 5
private let dayInSeconds: Double = 24 * 3_600 // 一天的秒數
private let nullURL = URL(fileURLWithPath: "/dev/null")

// MARK: - POMTestSuite.POMDecayWindowTests

extension POMTestSuite {
  /// 記憶衰退視窗的邊界值覆蓋。
  ///
  /// 既有的 `POMBasicTests` 只探測「視窗內」（5 天內／7.5 天）與「明顯逾窗」（8 天／10 天）；
  /// 本組測項補上視窗邊界前後的細粒度探針，以及「視窗自最近一次使用起算」這一語意。
  @Suite(.serialized)
  struct POMDecayWindowTests {
    /// 有效視窗自「最近一次使用」起算，而非自「首次記錄」起算。

    /// 逐日掃描長期記憶的衰退情形，含 8 天之後不得復活的長時程探針。

    /// 連續覆寫所產生的洞察，其可保存資料的排序須為「最近使用者在先」。
    @Test
    func testPOM_DW03_SavableDataOrderingAfterOverrides() throws {
      defer {
        LXAssembly.LXFacade.disconnectFactoryDictionary()
      }
      #expect(
        LXAssembly.LXFacade.connectToTestFactoryDictionary(
          textMapData: LXATestsData.textMapTestCoreLXData
        )
      )
      let pom = LXAssembly.LXPerceptor(
        capacity: capacity,
        dataURL: nullURL
      )
      let instance = LXAssembly.LXFacade(isCHS: false)
      instance.setOptions { config in
        config.partialMatchEnabled = false
        config.alwaysSupplyETenDOSUnigrams = false
      }
      let readings: [Substring] = "ㄧㄡ ㄉㄧㄝˊ ㄋㄥˊ ㄌㄧㄡˊ ㄧˋ ㄌㄩˇ ㄈㄤ".split(separator: " ")
      let assembler = SengenComposition.Assembler(
        gramQuerier: instance.lxQuerier.grams(for:)
      )
      try readings.forEach { try assembler.insertKey($0.description) }
      #expect(assembler.assemble().compactMap(\.value) == ["優", "跌", "能", "留意", "旅", "方"])

      var observations: [SengenComposition.PerceptionIntel] = []
      try assembler.overrideCandidate(.init((["ㄧㄡ"], "幽")), at: 0) { observations.append($0) }
      try assembler.overrideCandidate(.init((["ㄉㄧㄝˊ"], "蝶")), at: 1) { observations.append($0) }
      try assembler.overrideCandidate(.init((["ㄌㄧㄡˊ"], "留")), at: 3) { observations.append($0) }
      try assembler.overrideCandidate(.init((["ㄧˋ", "ㄌㄩˇ"], "一縷")), at: 4) { observations.append($0) }
      try assembler.overrideCandidate(.init((["ㄈㄤ"], "芳")), at: 6) { observations.append($0) }
      #expect(assembler.assemble().compactMap(\.value) == ["幽", "蝶", "能", "留", "一縷", "芳"])

      for (index, intel) in observations.enumerated() {
        pom.memorizePerception(
          (intel.contextualizedGramKey, intel.candidate),
          timestamp: nowTimeStamp + Double(index)
        )
      }

      let expectedPerceptionKeys: [String] = [
        "(ㄌㄧㄡˊ,留)&(ㄧˋ-ㄌㄩˇ,一縷)&(ㄈㄤ,芳)",
        "(ㄋㄥˊ,能)&(ㄌㄧㄡˊ,留)&(ㄧˋ-ㄌㄩˇ,一縷)",
        "(ㄉㄧㄝˊ,蝶)&(ㄋㄥˊ,能)&(ㄌㄧㄡˊ,留)",
        "()&(ㄧㄡ,幽)&(ㄉㄧㄝˊ,蝶)",
        "()&()&(ㄧㄡ,幽)",
      ]
      #expect(pom.getSavableData().map(\.key) == expectedPerceptionKeys)
    }
  }
}
