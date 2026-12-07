// SPDX-License-Identifier: LGPL-3.0-or-later
import ChihaneLexicon
import Foundation
import SengenComposition
import Testing

@Suite(.serialized)
@MainActor
struct ChihaneBoundaryTests {
  @Test func publicSourcesRetainExistingEntries() {
    #expect(SengenTaiwanLexicon.validationIssues().isEmpty)
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄕㄡˇ", "ㄧㄠˊ", "ㄧㄣˇ"]).contains {
      $0.current == "手搖飲"
    })
    #expect(SengenTaiwanPlaceLexicon.readingsByPlace.count == 279)
    #expect(SengenTaiwanPlaceLexicon.hasEntry(readings: ["ㄊㄞˊ", "ㄅㄟˇ", "ㄕˋ"]))
    #expect(!SengenTaiwanLexicon.hasEntry(readings: ["_letter_A"]))
    #expect(SengenVerifiedRareHanzi.unigrams(for: ["_punctuation_list"]).isEmpty)
  }
  @Test func moeReadDoesNotAffectBundledTaiwanSources() {
    // Never mutate the process-global MOE index here: other integration
    // suites exercise it and may run concurrently. This probe reads only.
    let keys = ["ㄊㄞˊ", "ㄅㄟˇ", "ㄕˋ"]
    let places = SengenTaiwanPlaceLexicon.unigrams(for: keys)
    _ = SengenMoeLexicon.readings(for: "臺北市")
    #expect(SengenTaiwanPlaceLexicon.unigrams(for: keys) == places)
  }
}
