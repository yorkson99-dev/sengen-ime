// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Testing

@testable import LexiconAssembly

extension POMTestSuite {
  @Suite(.serialized)
  struct POMBleacherTests {
    @Test
    func testBleachSpecifiedSuggestions() throws {
      let pom = LXAssembly.LXPerceptor(capacity: 10)
      let timestamp = Date.now.timeIntervalSince1970

      // 記憶幾個候選詞
      let key1 = "(test1,測試1)&(key,鍵)&(target,目標1)"
      let candidate1 = "目標1"
      pom.memorizePerception((ngramKey: key1, candidate: candidate1), timestamp: timestamp)

      let key2 = "(test2,測試2)&(key,鍵)&(target,目標2)"
      let candidate2 = "目標2"
      pom.memorizePerception((ngramKey: key2, candidate: candidate2), timestamp: timestamp)

      let key3 = "(test3,測試3)&(key,鍵)&(target,目標3)"
      let candidate3 = "目標3"
      pom.memorizePerception((ngramKey: key3, candidate: candidate3), timestamp: timestamp)

      // 確認儲存紀錄存在
      #expect(pom.mutLRUMap[key1]?.perception.overrides[candidate1] != nil)

      #expect(pom.mutLRUMap[key2]?.perception.overrides[candidate2] != nil)

      #expect(pom.mutLRUMap[key3]?.perception.overrides[candidate3] != nil)

      // 現在清除 candidate2（使用 candidateTargets 移除所有上下文中的該候選詞）
      pom.bleachSpecifiedSuggestions(candidateTargets: [candidate2])

      // key1 和 key3 應該還在
      #expect(pom.mutLRUMap[key1]?.perception.overrides[candidate1] != nil)

      #expect(pom.mutLRUMap[key3]?.perception.overrides[candidate3] != nil)

      // key2 應該被清除了
      #expect(pom.mutLRUMap[key2] == nil)
    }

    @Test
    func testBleachSpecifiedSuggestionsWithMultipleOverrides() throws {
      let pom = LXAssembly.LXPerceptor(capacity: 10)
      let timestamp = Date.now.timeIntervalSince1970

      // 為同一個 key 記憶多個候選詞
      let key = "(test,測試)&(key,鍵)&(target,基底)"
      let candidate1 = "目標A"
      let candidate2 = "目標B"
      let candidate3 = "目標C"

      pom.memorizePerception((ngramKey: key, candidate: candidate1), timestamp: timestamp)
      pom.memorizePerception((ngramKey: key, candidate: candidate2), timestamp: timestamp + 10)
      pom.memorizePerception((ngramKey: key, candidate: candidate3), timestamp: timestamp + 20)

      // 確認儲存紀錄存在
      #expect(pom.mutLRUMap[key]?.perception.overrides.count == 3)

      // 現在只清除 candidate2（使用 candidateTargets 移除所有上下文中的該候選詞）
      pom.bleachSpecifiedSuggestions(candidateTargets: [candidate2])

      // 驗證修復結果：key 應該還在，但只有 candidate2 被移除
      guard let overrides = pom.mutLRUMap[key]?.perception.overrides else {
        Issue.record("Failed to retrieve overrides for key after bleaching.")
        return
      }
      #expect(!overrides.keys.contains(candidate2))
      #expect(overrides.keys.contains(candidate1))
      #expect(overrides.keys.contains(candidate3))
      #expect(overrides.count == 2)
    }

    @Test
    func testBleachSpecifiedSuggestionsRemovesKeyWhenAllOverridesRemoved() throws {
      let pom = LXAssembly.LXPerceptor(capacity: 10)
      let timestamp = Date.now.timeIntervalSince1970

      // 為同一個 key 記憶一個候選詞
      let key = "(test,測試)&(key,鍵)&(target,基底)"
      let candidate = "唯一目標"

      pom.memorizePerception((ngramKey: key, candidate: candidate), timestamp: timestamp)

      // 確認儲存紀錄存在
      #expect(pom.mutLRUMap[key]?.perception.overrides[candidate] != nil)

      // 清除唯一的候選詞（使用 candidateTargets 移除所有上下文中的該候選詞）
      pom.bleachSpecifiedSuggestions(candidateTargets: [candidate])

      // 整個 key 應該被移除了
      #expect(pom.mutLRUMap[key] == nil)

      // 確認儲存鍵已移除
      #expect(pom.mutLRUMap[key] == nil)
    }

    @Test
    func testBleachSpecifiedSuggestionsWithContextPairs() throws {
      let pom = LXAssembly.LXPerceptor(capacity: 10)
      let timestamp = Date.now.timeIntervalSince1970

      // 記憶同一個候選詞在不同上下文中
      let key1 = "(context1,上下文1)&(test,測試)&(target,共用目標)"
      let key2 = "(context2,上下文2)&(test,測試)&(target,共用目標)"
      let candidate = "共用目標"

      pom.memorizePerception((ngramKey: key1, candidate: candidate), timestamp: timestamp)
      pom.memorizePerception((ngramKey: key2, candidate: candidate), timestamp: timestamp)

      // 確認兩筆上下文紀錄存在
      #expect(pom.mutLRUMap[key1]?.perception.overrides[candidate] != nil)

      #expect(pom.mutLRUMap[key2]?.perception.overrides[candidate] != nil)

      // 只清除 key1 的候選詞（使用 context-specific API）
      pom.bleachSpecifiedSuggestions(targets: [(ngramKey: key1, candidate: candidate)])

      // key1 應該被清除了
      #expect(pom.mutLRUMap[key1] == nil)

      // key2 應該還在（因為只清除了特定上下文）
      #expect(pom.mutLRUMap[key2]?.perception.overrides[candidate] != nil)
    }

    @Test
    func testBleachSpecifiedSuggestionsByHeadReading() throws {
      let pom = LXAssembly.LXPerceptor(capacity: 10)
      let timestamp = Date.now.timeIntervalSince1970

      // 兩筆記憶的上下文相同，僅 head reading 不同。
      let headReading = "ㄍㄡˇ"
      let key = "(ㄕㄤˋ-ㄒㄧㄚˋ-ㄨㄣˊ,上下文)&(ㄊㄡˊ,頭)&(ㄍㄡˇ,狗)"
      let otherKey = "(ㄕㄤˋ-ㄒㄧㄚˋ-ㄨㄣˊ,上下文)&(ㄊㄡˊ,頭)&(ㄇㄠ,貓)"

      pom.memorizePerception((ngramKey: key, candidate: "狗"), timestamp: timestamp)
      pom.memorizePerception((ngramKey: otherKey, candidate: "貓"), timestamp: timestamp)

      pom.bleachSpecifiedSuggestions(headReadingTargets: [headReading])

      // 指定讀音者應被清除；其他讀音者必須原樣保留。
      #expect(pom.mutLRUMap[key] == nil)
      #expect(pom.mutLRUMap[otherKey] != nil)
      #expect(pom.mutLRUMap[otherKey]?.perception.overrides["貓"] != nil)
    }
  }
}
