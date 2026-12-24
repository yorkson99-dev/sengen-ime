// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenComposition
import Testing

@testable import LexiconAssembly

// MARK: - POMTestSuite

@Suite(.serialized)
struct POMTestSuite {}

// 更新時間常數，使用天為單位，與 Perceptor 保持一致
private let nowTimeStamp: Double = 114_514 * 10_000
private let capacity = 5
private let dayInSeconds: Double = 24 * 3_600 // 一天的秒數
private let nullURL = URL(fileURLWithPath: "/dev/null")

// MARK: POMTestSuite.POMBasicTests

extension POMTestSuite {
  // MARK: - POMBasicTests

  @Suite(.serialized)
  struct POMBasicTests {
    @Test("Retired POM suggestion and alternate-key operations remain inert")
    func testSengenRetiredPOMSuggestionSeam() {
      let pom = LXAssembly.LXPerceptor(capacity: capacity, dataURL: nullURL)
      let key = "()&()&(ㄕˊ,時)"
      let timestamp = Date().timeIntervalSince1970
      pom.memorizePerception((key, "時"), timestamp: timestamp, saveCallback: {})
      #expect(pom.getSuggestion(key: key, timestamp: timestamp) == nil)
      #expect(pom.getToneInsensitiveSuggestion(key: key, timestamp: timestamp) == nil)
      #expect(pom.perceptionsFor(headReading: "ㄕˊ", timestamp: timestamp).isEmpty)
      #expect(pom.alternateKeysForTesting(key).isEmpty)
    }

    @Test("Sengen exact correction accepts a second confirmation within 30 minutes",
          arguments: [1_799.0, 1_800.0, 1_801.0])
    func testSengenConfirmationWindow(gap: Double) {
      let pom = LXAssembly.LXPerceptor(capacity: capacity, dataURL: nullURL)
      let key = "sengen-exact-v2:ㄑㄩㄢˊ\tㄌㄧˋ"
      let payload = "0\t2\t權利"
      let start = Date().timeIntervalSince1970 - gap
      pom.memorizePerception((key, payload), timestamp: start, saveCallback: {})
      #expect(pom.exactCorrection(for: key, timestamp: start) == nil)
      pom.memorizePerception((key, payload), timestamp: start + gap, saveCallback: {})
      #expect(pom.exactCorrection(for: key, timestamp: start + gap) == (gap <= 1_800 ? payload : nil))
    }

    @Test("Sengen tracks learned usage in three-day periods")
    func testSengenLearnedUsagePeriods() throws {
      let pom = LXAssembly.LXPerceptor(capacity: capacity, dataURL: nullURL)
      let key = "sengen-exact-v1:ㄧˇ\n以"
      let payload = "0\t1\t已"
      let start = Date().timeIntervalSince1970
      pom.memorizePerception((key, payload), timestamp: start, saveCallback: {})
      pom.memorizePerception((key, payload), timestamp: start + 1, saveCallback: {})
      let initial = try #require(pom.getSavableData().first?.perception.overrides[payload])
      #expect(initial.learnedAt == start + 1)
      #expect(initial.lastUsedAt == nil)
      #expect(initial.usage(inPeriodAt: start + 1) == 0)
      #expect(pom.recordLearnedUsage(key: key, timestamp: start + 2))
      let used = try #require(pom.getSavableData().first?.perception.overrides[payload])
      #expect(used.usage(inPeriodAt: start + 3) == 1)
      #expect(used.usage(inPeriodAt: start + 259_201) == 0)
      let data = try JSONEncoder().encode(used)
      #expect(try JSONDecoder().decode(LXAssembly.LXPerceptor.Override.self, from: data) == used)
    }

    @Test("Sengen exact correction requires repeated choices in the same context")
    func testSengenExactCorrection() {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.appendingPathExtension("journal"))
      }
      let nowTimeStamp = Date().timeIntervalSince1970
      let pom = LXAssembly.LXPerceptor(capacity: capacity, dataURL: url, locator: DiskUserDataLocator())
      let key = "sengen-exact-v1:ㄧˇ\tㄑㄧㄝ\tㄏㄨㄢˋ\n以切換"
      let other = "sengen-exact-v1:ㄧˇ\tㄑㄧㄝ\tㄏㄨㄢˋ\n已切換"
      let payload = "0\t1\t已"
      pom.memorizePerception((key, payload), timestamp: nowTimeStamp)
      #expect(pom.exactCorrection(for: key, timestamp: nowTimeStamp) == nil)
      pom.memorizePerception((key, payload), timestamp: nowTimeStamp + 1)
      pom.saveData(toURL: url)
      let reloaded = LXAssembly.LXPerceptor(capacity: capacity, dataURL: url, locator: DiskUserDataLocator())
      reloaded.loadData(fromURL: url)
      #expect(reloaded.exactCorrection(for: key, timestamp: nowTimeStamp + 2) == payload)
      #expect(reloaded.exactCorrection(for: other, timestamp: nowTimeStamp + 2) == nil)
      #expect(reloaded.exactCorrection(for: key, timestamp: nowTimeStamp + 9 * dayInSeconds) == nil)
      reloaded.memorizePerception((key, "0\t1\t以"), timestamp: nowTimeStamp + 3)
      #expect(reloaded.exactCorrection(for: key, timestamp: nowTimeStamp + 4) == nil)
      reloaded.memorizePerception((key, payload), timestamp: nowTimeStamp + 5)
      #expect(reloaded.exactCorrection(for: key, timestamp: nowTimeStamp + 5) == nil)
      reloaded.memorizePerception((key, payload), timestamp: nowTimeStamp + 6)
      #expect(reloaded.exactCorrection(for: key, timestamp: nowTimeStamp + 6) == payload)
    }

    // 添加一個專門測試長期記憶衰減的測試

    @Test
    func testPOM_BS05_BleachUnigramsRemovesDelimitedUnigrams() throws {
      let json = """
      [
        {
          "p": { "ovr": { "流溢": { "ts": 1760430443.677927, "cnt": 1 } } },
          "k": "()&()&(ㄌㄧㄡˊ-ㄧˋ,流溢)"
        },
        {
          "p": { "ovr": { "【】": { "ts": 1760420369.484758, "cnt": 2 } } },
          "k": "()&()&(_punctuation_|,【】)"
        },
        {
          "k": "()&()&(ㄧˋ-ㄧˋ,意譯)",
          "p": { "ovr": { "意譯": { "cnt": 1, "ts": 1760420293.741153 } } }
        },
        {
          "p": { "ovr": { "《》": { "ts": 1760365764.630261, "cnt": 1 } } },
          "k": "()&()&(_punctuation_|,《》)"
        },
        {
          "k": "(ㄧ,一)&(ㄎㄞ-ㄕˇ,開始)&(ㄓ,隻)",
          "p": { "ovr": { "隻": { "cnt": 1, "ts": 1760361739.6757479 } } }
        },
        {
          "p": { "ovr": { "煸": { "ts": 1760358515.301589, "cnt": 1 } } },
          "k": "()&()&(ㄅㄧㄢ,煸)"
        },
        {
          "k": "()&()&(ㄓㄜˋ-ㄧㄤˋ-ㄗ˙,這樣子)",
          "p": { "ovr": { "這樣子": { "cnt": 1, "ts": 1760327246.0910969 } } }
        },
        {
          "p": { "ovr": { "→": { "ts": 1760275750.28729, "cnt": 1 } } },
          "k": "()&()&(_punctuation_+,→)"
        }
      ]
      """
      let data = Data(json.utf8)
      let decoder = JSONDecoder()
      let pairs = try decoder.decode([LXAssembly.LXPerceptor.KeyPerceptionPair].self, from: data)
      let pom = LXAssembly.LXPerceptor(dataURL: nullURL)
      pom.loadData(from: pairs)

      #expect(pom.mutLRUMap.count == 5)
      #expect(!pom.mutLRUMap.keys.contains(where: { $0.contains("_punctuation_") }))

      pom.bleachUnigrams()

      #expect(pom.mutLRUMap.count == 1)
      #expect(pom.mutLRUMap.keys.contains("(ㄧ,一)&(ㄎㄞ-ㄕˇ,開始)&(ㄓ,隻)"))
      #expect(pom.mutLRUKeySeqList == ["(ㄧ,一)&(ㄎㄞ-ㄕˇ,開始)&(ㄓ,隻)"])
    }

    @Test
    func testPOM_BS06_PerceptionKeyGeneration() throws {
      let nonInterruptionSuffix: [SengenComposition.GramInPath] = [
        ("neng2", "能", -5.36),
        ("liu2", "留", -5.245),
        ("yi4-lv3", "一縷", -8.496),
      ].map(SengenComposition.GramInPath.fromTuplet)

      guard let nonInterruptionResult = nonInterruptionSuffix.generateKeyForPerception() else {
        Issue.record("Failed to generate perception key for non-interruption suffix.")
        return
      }

      #expect(nonInterruptionResult.ngramKey == "(neng2,能)&(liu2,留)&(yi4-lv3,一縷)")
      #expect(nonInterruptionResult.candidate == "一縷")
      #expect(nonInterruptionResult.headReading == "lv3")

      let interruptionSuffix: [SengenComposition.GramInPath] = [
        ("you1-die2", "幽蝶", -8.496),
        ("neng2", "能", -5.36),
        ("liu2", "留", -5.245),
      ].map(SengenComposition.GramInPath.fromTuplet)

      guard let interruptionResult = interruptionSuffix.generateKeyForPerception() else {
        Issue.record("Failed to generate perception key for interruption suffix.")
        return
      }

      #expect(interruptionResult.ngramKey == "(you1-die2,幽蝶)&(neng2,能)&(liu2,留)")
      #expect(interruptionResult.candidate == "留")
      #expect(interruptionResult.headReading == "liu2")
    }

    @Test
    func testPOM_BS07_ParsePerceptionKeyUnigramHasNoContext() throws {
      let pom = LXAssembly.LXPerceptor(dataURL: nullURL)
      guard let parsed = pom.parsePerceptionKey("()&()&(ㄧˋ-ㄧˋ,意譯)") else {
        Issue.record("Failed to parse unigram perception key.")
        return
      }
      #expect(parsed.headReading == "ㄧˋ-ㄧˋ")
      #expect(parsed.headValue == "意譯")
      #expect(parsed.previous == nil)
      #expect(parsed.anterior == nil)
    }

    @Test
    func testPOM_BS08_ParsePerceptionKeyContextualParts() throws {
      let pom = LXAssembly.LXPerceptor(dataURL: nullURL)
      let key = "(ㄧ,一)&(ㄎㄞ-ㄕˇ,開始)&(ㄓ,隻)"
      guard let parsed = pom.parsePerceptionKey(key) else {
        Issue.record("Failed to parse contextual perception key.")
        return
      }
      #expect(parsed.headReading == "ㄓ")
      #expect(parsed.headValue == "隻")
      #expect(parsed.previous?.reading == "ㄎㄞ-ㄕˇ")
      #expect(parsed.previous?.value == "開始")
      #expect(parsed.anterior?.reading == "ㄧ")
      #expect(parsed.anterior?.value == "一")
    }

    @Test
    func testPOM_BS09_IgnoresUnderscorePrefixedReadings() throws {
      let pom = LXAssembly.LXPerceptor(dataURL: nullURL)
      let punctuationKey = "()&()&(_punctuation_|,《》)"
      pom.memorizePerception((punctuationKey, "《》"), timestamp: nowTimeStamp)
      #expect(pom.mutLRUMap.isEmpty)
      #expect(pom.getSuggestion(key: punctuationKey, timestamp: nowTimeStamp + 1) == nil)

      let dashedKey = "()&()&(ㄍㄡˇ-_punctuation_|,狗，)"
      pom.memorizePerception((dashedKey, "狗，"), timestamp: nowTimeStamp)
      #expect(pom.mutLRUMap.isEmpty)
      #expect(pom.getSuggestion(key: dashedKey, timestamp: nowTimeStamp + 1) == nil)
    }

  }
}

extension SengenComposition.GramInPath {
  fileprivate static func fromTuplet(
    _ tuplet4Test: (keyChain: String, value: String, score: Double)
  )
    -> SengenComposition.GramInPath {
    let keyCells = tuplet4Test.keyChain.split(separator: "-").map(\.description)
    return SengenComposition.GramInPath(
      gram: SengenComposition.Gram(keyArray: keyCells, current: tuplet4Test.value, probability: tuplet4Test.score),
      isExplicit: false
    )
  }
}
