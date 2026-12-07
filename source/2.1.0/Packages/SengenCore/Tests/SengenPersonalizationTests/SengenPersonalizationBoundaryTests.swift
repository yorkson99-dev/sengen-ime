// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Testing
@testable import SengenPersonalization

struct SengenPersonalizationBoundaryTests {
  @Test func timingAndKeysRemainStable() {
    let t = 1_800_000_000.0
    typealias P = SengenShortLongMemoryPolicy
    #expect(P.exactKey(readings: ["ㄧˇ", "ㄍㄥ", "ㄒㄧㄣ"], precedingContext: "已經")
      == "sengen-exact-v3:ㄧˇ\tㄍㄥ\tㄒㄧㄣ\n已經")
    #expect(P.shortChoiceKey(reading: "ㄧˇ") == "sengen-exact-v2:ㄧˇ")
    #expect(P.temporaryWeight(first: t, now: t + 599) == 1)
    #expect(P.temporaryWeight(first: t, now: t + 600) == 1)
    #expect(P.temporaryWeight(first: t, now: t + 900) < 1)
    #expect(P.temporaryWeight(first: t, now: t + 1800) == 0)
    #expect(P.temporaryWeight(first: t, now: t - 1) == 0)
    #expect(P.temporaryWeight(first: t, now: .nan) == 0)
  }

  @Test func localScopeRequiresValidHanReadings() {
    let text = "我去散步"
    let readings = ["ㄨㄛˇ", "ㄑㄩˋ", "ㄙㄢˋ", "ㄅㄨˋ"]
    let scope = YukibaLocalMemoryScope.resolve(text: text, readings: readings,
      start: 2, length: 1, lexicalSpans: [2..<4])
    #expect(scope?.surface == "散步")
    #expect(scope?.readings == Array(readings[2..<4]))
    #expect(YukibaLocalMemoryScope.resolve(text: "碗", readings: ["ㄨㄢˇ"], start: 0, length: 1) == nil)
    #expect(YukibaLocalMemoryScope.resolve(text: "A碗", readings: ["_letter_A", "ㄨㄢˇ"],
      start: 0, length: 2) == nil)
  }

  @Test func disabledStorageNeverCreatesOrReturnsData() throws {
    let locator: any UserDataLocator = DisabledUserDataLocator()
    let url = URL(fileURLWithPath: "/sengen-personalization-disabled-test")
    let data = Data([0x41])
    #expect(!locator.isBackedByFileSystem)
    try locator.write(data, to: url)
    try locator.append(data, to: url)
    try locator.remove(at: url)
    #expect(!locator.exists(at: url))
    #expect(locator.byteSize(at: url) == nil)
    #expect(throws: CocoaError.self) { try locator.read(at: url) }
  }
}
