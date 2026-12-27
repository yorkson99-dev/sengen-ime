// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenComposition
import Testing

@testable import LexiconAssembly

extension POMTestSuite {
  @Suite(.serialized)
  struct POMDataManagementTests {
    @Test
    func testBasicDataOperations() throws {
      let pom = LXAssembly.LXPerceptor(capacity: 10)

      // 新增一些測試數據
      let testData = [
        ("(test1,測試1)&(key,鍵)&(target,target)", "目標1"),
        ("(test2,測試2)&(key,鍵)&(target,target)", "目標2"),
        ("(test3,測試3)&(key,鍵)&(target,target)", "目標3"),
      ]

      let timestamp = Date.now.timeIntervalSince1970

      for (key, candidate) in testData {
        pom.memorizePerception((ngramKey: key, candidate: candidate), timestamp: timestamp)
      }

      // 檢查數據是否正確存儲
      for (key, expectedCandidate) in testData {
        #expect(pom.mutLRUMap[key]?.perception.overrides[expectedCandidate] != nil)
      }

      // 測試 getSavableData 基本功能
      let savableData = pom.getSavableData()
      #expect(savableData.count == testData.count)
    }

  }
}
