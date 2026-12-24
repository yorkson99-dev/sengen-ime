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
    #expect(SengenTaiwanPlaceLexicon.readingsByPlace.count == 351)
    #expect(SengenTaiwanPlaceLexicon.hasEntry(readings: ["ㄊㄞˊ", "ㄅㄟˇ", "ㄕˋ"]))
    #expect(!SengenTaiwanLexicon.hasEntry(readings: ["_letter_A"]))
    #expect(SengenVerifiedRareHanzi.unigrams(for: ["_punctuation_list"]).isEmpty)
  }
  @Test func t2UnifiedSupplementSupplyPreservesSourcesAndScores() {
    let readings = ["ㄕㄡˇ", "ㄧㄠˊ", "ㄧㄣˇ"]
    let placeReadings = ["ㄊㄞˊ", "ㄅㄟˇ", "ㄕˋ"]
    let rareReadings = ["ㄧㄤˊ"]
    #expect(ChihaneBuiltInSupply.hasEntry(readings: readings))
    #expect(ChihaneBuiltInSupply.candidates(source: .taiwanWord, readings: readings) == SengenTaiwanLexicon.unigrams(for: readings))
    let late = ChihaneBuiltInSupply.lateBatch(readings: placeReadings)
    #expect(late.places == SengenTaiwanPlaceLexicon.unigrams(for: placeReadings))
    #expect(late.moe == SengenMoeLexicon.unigrams(readings: placeReadings).filter { !ChihaneBuiltInSupply.excludes($0) })
    #expect(ChihaneBuiltInSupply.generation == SengenMoeLexicon.generation)
    for source in ChihaneBuiltInSupply.Source.allCases {
      #expect(ChihaneBuiltInSupply.candidates(source: source, readings: ["_letter_A"]).isEmpty)
      #expect(ChihaneBuiltInSupply.candidates(source: source, readings: []).isEmpty)
    }
    let core = SengenComposition.Gram(keyArray: rareReadings, current: "霷", probability: -1)
    var existing = [core]
    ChihaneBuiltInSupply.appendEarly(readingSets: [rareReadings, readings], to: &existing)
    #expect(existing.filter { $0.current == "霷" }.count == 1)
    #expect(existing.first == core)
    #expect(existing.contains { $0.current == "手搖飲" })
    var alternative = [SengenComposition.Gram(keyArray: ["ㄧㄤˋ"], current: "霷", probability: -1)]
    ChihaneBuiltInSupply.appendEarly(readingSets: [rareReadings], to: &alternative)
    #expect(alternative.contains { $0.current == "霷" && $0.keyArray == rareReadings })
  }

  @Test func t2FactoryAdmissionPrecedesAlternativeDeduplication() {
    let legal = SengenComposition.Gram(keyArray: ["ㄉㄚˋ"], current: "大", probability: -4)
    let excluded = SengenComposition.Gram(keyArray: ["ㄊㄞˋ"], current: "大", probability: -1)
    #if SENGEN_T1_R6_ASSETS
    #expect(ChihaneBuiltInSupply.bestFactoryAlternatives([excluded, legal], enforceAdmission: true, isCHS: false) == [legal])
    #expect(ChihaneBuiltInSupply.admittedPlainValues(["大","太","太"], reading:"ㄊㄞˋ",isCHS:false) == ["太","太"])
    let fallback = ChihaneBuiltInSupply.nativeETenFallback(readings:["ㄊㄞˋ"],values:["大","太","太","A"],existing:[])
    #expect(fallback.map(\.current) == ["太"])
    #else
    #expect(ChihaneBuiltInSupply.bestFactoryAlternatives([excluded, legal], enforceAdmission: true, isCHS: false) == [excluded])
    #endif
    #expect(ChihaneBuiltInSupply.bestFactoryAlternatives([excluded, legal], enforceAdmission: false, isCHS: false) == [excluded])
    #expect(ChihaneBuiltInSupply.bestFactoryAlternatives([excluded, legal], enforceAdmission: true, isCHS: true) == [excluded])
    #expect(ChihaneBuiltInSupply.rareFactorySources(expanded:false,standard:false,isCHS:false,readingCount:1).isEmpty)
    #expect(ChihaneBuiltInSupply.rareFactorySources(expanded:false,standard:true,isCHS:false,readingCount:1) == [.cns])
    #expect(ChihaneBuiltInSupply.rareFactorySources(expanded:true,standard:false,isCHS:false,readingCount:1) == [.cns,.gbex])
    #expect(ChihaneBuiltInSupply.rareFactorySources(expanded:true,standard:false,isCHS:true,readingCount:1) == [.gbex,.cns])
  }

  @Test(arguments: [false, true])
  func t2FactoryAlternativesKeepFirstAdmittedOrderAndBestReading(reverseTies: Bool) {
    func gram(_ value: String, _ reading: String, _ score: Double,
              previous: String? = nil, anterior: String? = nil) -> SengenComposition.Gram {
      .init(keyArray: [reading], current: value, previous: previous, anterior: anterior, probability: score)
    }
    let first = gram("行", "ㄒㄧㄥˊ", -4)
    let otherReading = gram("行", "ㄏㄤˊ", -4)
    let low = gram("和", "ㄏㄢˋ", -8)
    let better = gram("和", "ㄏㄜˊ", -4)
    let homophone = gram("刑", "ㄒㄧㄥˊ", -4)
    let bigram = gram("和", "ㄏㄜˊ", -4, previous: "你")
    let trigram = gram("和", "ㄏㄜˊ", -4, previous: "你", anterior: "是")
    let sortedInput = reverseTies
      ? [homophone, otherReading, low, bigram, first, better, trigram]
      : [first, low, homophone, bigram, otherReading, better, trigram]
    let expected = reverseTies
      ? [homophone, otherReading, better, bigram, trigram]
      : [first, better, homophone, bigram, trigram]
    let actual = ChihaneBuiltInSupply.bestFactoryAlternatives(
      sortedInput, enforceAdmission: false, isCHS: false
    )
    // Gram equality does not verify every payload field.
    func signature(_ gram: SengenComposition.Gram) -> [String] {
      [gram.current, gram.keyArray.joined(separator: "-"), String(gram.probability.bitPattern),
       gram.previous ?? "", gram.anterior ?? ""]
    }
    #expect(actual.map(signature) == expected.map(signature))
  }

  @Test func t2AvailabilityAdditionsThroughSharedSupply() {
    let terms: [(String, String)] = [
      ("好康", "ㄏㄠˇ-ㄎㄤ"),
      ("耍廢", "ㄕㄨㄚˇ-ㄈㄟˋ"),
      ("雷到", "ㄌㄟˊ-ㄉㄠˋ"),
      ("母單", "ㄇㄨˇ-ㄉㄢ"),
      ("趴趴走", "ㄆㄚ-ㄆㄚ-ㄗㄡˇ"),
      ("撿到槍", "ㄐㄧㄢˇ-ㄉㄠˋ-ㄑㄧㄤ"),
      ("米血糕", "ㄇㄧˇ-ㄒㄧㄝˇ-ㄍㄠ"),
      ("大腸包小腸", "ㄉㄚˋ-ㄔㄤˊ-ㄅㄠ-ㄒㄧㄠˇ-ㄔㄤˊ"),
      ("棺材板", "ㄍㄨㄢ-ㄘㄞˊ-ㄅㄢˇ"),
      ("太陽餅", "ㄊㄞˋ-ㄧㄤˊ-ㄅㄧㄥˇ"),
      ("鳳梨酥", "ㄈㄥˋ-ㄌㄧˊ-ㄙㄨ"),
      ("統一發票", "ㄊㄨㄥˇ-ㄧ-ㄈㄚ-ㄆㄧㄠˋ"),
      ("一卡通", "ㄧ-ㄎㄚˇ-ㄊㄨㄥ"),
      ("臺北捷運", "ㄊㄞˊ-ㄅㄟˇ-ㄐㄧㄝˊ-ㄩㄣˋ"),
      ("台北捷運", "ㄊㄞˊ-ㄅㄟˇ-ㄐㄧㄝˊ-ㄩㄣˋ"),
      ("補班", "ㄅㄨˇ-ㄅㄢ"),
      ("颱風假", "ㄊㄞˊ-ㄈㄥ-ㄐㄧㄚˋ"),
      ("共乘", "ㄍㄨㄥˋ-ㄔㄥˊ"),
      ("檔案總管", "ㄉㄤˇ-ㄢˋ-ㄗㄨㄥˇ-ㄍㄨㄢˇ"),
      ("印表機", "ㄧㄣˋ-ㄅㄧㄠˇ-ㄐㄧ"),
      ("隨身碟", "ㄙㄨㄟˊ-ㄕㄣ-ㄉㄧㄝˊ"),
      ("觸控板", "ㄔㄨˋ-ㄎㄨㄥˋ-ㄅㄢˇ"),
      ("筆電", "ㄅㄧˇ-ㄉㄧㄢˋ"),
      ("行動網路", "ㄒㄧㄥˊ-ㄉㄨㄥˋ-ㄨㄤˇ-ㄌㄨˋ"),
      ("一目了然", "ㄧ-ㄇㄨˋ-ㄌㄧㄠˇ-ㄖㄢˊ"),
      ("恍然大悟", "ㄏㄨㄤˇ-ㄖㄢˊ-ㄉㄚˋ-ㄨˋ"),
      ("不知所措", "ㄅㄨˋ-ㄓ-ㄙㄨㄛˇ-ㄘㄨㄛˋ"),
      ("半信半疑", "ㄅㄢˋ-ㄒㄧㄣˋ-ㄅㄢˋ-ㄧˊ"),
      ("若無其事", "ㄖㄨㄛˋ-ㄨˊ-ㄑㄧˊ-ㄕˋ"),
      ("出乎意料", "ㄔㄨ-ㄏㄨ-ㄧˋ-ㄌㄧㄠˋ"),
      ("不約而同", "ㄅㄨˋ-ㄩㄝ-ㄦˊ-ㄊㄨㄥˊ"),
      ("自相矛盾", "ㄗˋ-ㄒㄧㄤ-ㄇㄠˊ-ㄉㄨㄣˋ"),
    ]
    for (word, key) in terms {
      let readings = key.split(separator: "-").map(String.init)
      #expect(ChihaneBuiltInSupply.hasEntry(readings: readings))
      #expect(ChihaneBuiltInSupply.candidates(source: .taiwanWord, readings: readings)
        .contains { $0.current == word && $0.probability == -10.0 })
    }
    let aliases: [(String, String)] = [
      ("板橋區", "ㄅㄢˇ-ㄑㄧㄠˊ-ㄑㄩ"),
      ("中和區", "ㄓㄨㄥ-ㄏㄜˊ-ㄑㄩ"),
      ("永和區", "ㄩㄥˇ-ㄏㄜˊ-ㄑㄩ"),
      ("新莊區", "ㄒㄧㄣ-ㄓㄨㄤ-ㄑㄩ"),
      ("三重區", "ㄙㄢ-ㄔㄨㄥˊ-ㄑㄩ"),
      ("蘆洲區", "ㄌㄨˊ-ㄓㄡ-ㄑㄩ"),
      ("新店區", "ㄒㄧㄣ-ㄉㄧㄢˋ-ㄑㄩ"),
      ("汐止區", "ㄒㄧˋ-ㄓˇ-ㄑㄩ"),
      ("樹林區", "ㄕㄨˋ-ㄌㄧㄣˊ-ㄑㄩ"),
      ("土城區", "ㄊㄨˇ-ㄔㄥˊ-ㄑㄩ"),
      ("淡水區", "ㄉㄢˋ-ㄕㄨㄟˇ-ㄑㄩ"),
      ("瑞芳區", "ㄖㄨㄟˋ-ㄈㄤ-ㄑㄩ"),
      ("三峽區", "ㄙㄢ-ㄒㄧㄚˊ-ㄑㄩ"),
      ("鶯歌區", "ㄧㄥ-ㄍㄜ-ㄑㄩ"),
      ("林口區", "ㄌㄧㄣˊ-ㄎㄡˇ-ㄑㄩ"),
      ("五股區", "ㄨˇ-ㄍㄨˇ-ㄑㄩ"),
      ("泰山區", "ㄊㄞˋ-ㄕㄢ-ㄑㄩ"),
      ("八里區", "ㄅㄚ-ㄌㄧˇ-ㄑㄩ"),
      ("金山區", "ㄐㄧㄣ-ㄕㄢ-ㄑㄩ"),
      ("萬里區", "ㄨㄢˋ-ㄌㄧˇ-ㄑㄩ"),
      ("平溪區", "ㄆㄧㄥˊ-ㄒㄧ-ㄑㄩ"),
      ("貢寮區", "ㄍㄨㄥˋ-ㄌㄧㄠˊ-ㄑㄩ"),
      ("烏來區", "ㄨ-ㄌㄞˊ-ㄑㄩ"),
      ("中壢區", "ㄓㄨㄥ-ㄌㄧˋ-ㄑㄩ"),
      ("平鎮區", "ㄆㄧㄥˊ-ㄓㄣˋ-ㄑㄩ"),
      ("龜山區", "ㄍㄨㄟ-ㄕㄢ-ㄑㄩ"),
      ("蘆竹區", "ㄌㄨˊ-ㄓㄨˊ-ㄑㄩ"),
      ("楊梅區", "ㄧㄤˊ-ㄇㄟˊ-ㄑㄩ"),
      ("竹北市", "ㄓㄨˊ-ㄅㄟˇ-ㄕˋ"),
      ("竹東鎮", "ㄓㄨˊ-ㄉㄨㄥ-ㄓㄣˋ"),
      ("竹南鎮", "ㄓㄨˊ-ㄋㄢˊ-ㄓㄣˋ"),
      ("頭份市", "ㄊㄡˊ-ㄈㄣˋ-ㄕˋ"),
      ("後龍鎮", "ㄏㄡˋ-ㄌㄨㄥˊ-ㄓㄣˋ"),
      ("苑裡鎮", "ㄩㄢˋ-ㄌㄧˇ-ㄓㄣˋ"),
      ("鹿港鎮", "ㄌㄨˋ-ㄍㄤˇ-ㄓㄣˋ"),
      ("員林市", "ㄩㄢˊ-ㄌㄧㄣˊ-ㄕˋ"),
      ("和美鎮", "ㄏㄜˊ-ㄇㄟˇ-ㄓㄣˋ"),
      ("埔里鎮", "ㄆㄨˇ-ㄌㄧˇ-ㄓㄣˋ"),
      ("草屯鎮", "ㄘㄠˇ-ㄊㄨㄣˊ-ㄓㄣˋ"),
      ("斗六市", "ㄉㄡˇ-ㄌㄧㄡˋ-ㄕˋ"),
      ("虎尾鎮", "ㄏㄨˇ-ㄨㄟˇ-ㄓㄣˋ"),
      ("西螺鎮", "ㄒㄧ-ㄌㄨㄛˊ-ㄓㄣˋ"),
      ("朴子市", "ㄆㄨˊ-ㄗˇ-ㄕˋ"),
      ("民雄鄉", "ㄇㄧㄣˊ-ㄒㄩㄥˊ-ㄒㄧㄤ"),
      ("斗南鎮", "ㄉㄡˇ-ㄋㄢˊ-ㄓㄣˋ"),
      ("新營區", "ㄒㄧㄣ-ㄧㄥˊ-ㄑㄩ"),
      ("永康區", "ㄩㄥˇ-ㄎㄤ-ㄑㄩ"),
      ("善化區", "ㄕㄢˋ-ㄏㄨㄚˋ-ㄑㄩ"),
      ("安平區", "ㄢ-ㄆㄧㄥˊ-ㄑㄩ"),
      ("歸仁區", "ㄍㄨㄟ-ㄖㄣˊ-ㄑㄩ"),
      ("左營區", "ㄗㄨㄛˇ-ㄧㄥˊ-ㄑㄩ"),
      ("鼓山區", "ㄍㄨˇ-ㄕㄢ-ㄑㄩ"),
      ("苓雅區", "ㄌㄧㄥˊ-ㄧㄚˇ-ㄑㄩ"),
      ("鳳山區", "ㄈㄥˋ-ㄕㄢ-ㄑㄩ"),
      ("岡山區", "ㄍㄤ-ㄕㄢ-ㄑㄩ"),
      ("旗山區", "ㄑㄧˊ-ㄕㄢ-ㄑㄩ"),
      ("美濃區", "ㄇㄟˇ-ㄋㄨㄥˊ-ㄑㄩ"),
      ("屏東市", "ㄆㄧㄥˊ-ㄉㄨㄥ-ㄕˋ"),
      ("潮州鎮", "ㄔㄠˊ-ㄓㄡ-ㄓㄣˋ"),
      ("東港鎮", "ㄉㄨㄥ-ㄍㄤˇ-ㄓㄣˋ"),
      ("恆春鎮", "ㄏㄥˊ-ㄔㄨㄣ-ㄓㄣˋ"),
      ("宜蘭市", "ㄧˊ-ㄌㄢˊ-ㄕˋ"),
      ("羅東鎮", "ㄌㄨㄛˊ-ㄉㄨㄥ-ㄓㄣˋ"),
      ("頭城鎮", "ㄊㄡˊ-ㄔㄥˊ-ㄓㄣˋ"),
      ("礁溪鄉", "ㄐㄧㄠ-ㄒㄧ-ㄒㄧㄤ"),
      ("蘇澳鎮", "ㄙㄨ-ㄠˋ-ㄓㄣˋ"),
      ("花蓮市", "ㄏㄨㄚ-ㄌㄧㄢˊ-ㄕˋ"),
      ("吉安鄉", "ㄐㄧˊ-ㄢ-ㄒㄧㄤ"),
      ("玉里鎮", "ㄩˋ-ㄌㄧˇ-ㄓㄣˋ"),
      ("臺東市", "ㄊㄞˊ-ㄉㄨㄥ-ㄕˋ"),
      ("馬公市", "ㄇㄚˇ-ㄍㄨㄥ-ㄕˋ"),
      ("南竿鄉", "ㄋㄢˊ-ㄍㄢ-ㄒㄧㄤ"),
    ]
    for (word, key) in aliases {
      let readings = key.split(separator: "-").map(String.init)
      #expect(ChihaneBuiltInSupply.hasEntry(readings: readings))
      #expect(ChihaneBuiltInSupply.lateBatch(readings: readings).places
        .contains { $0.current == word && $0.probability == -5.5 })
    }
  }

  @Test func t2GeographyAvailabilityOnly() {
    let lines = SengenTaiwanGeographyLexicon.sourceText.split(separator: "\n")
    #expect(lines.count == 2831)
    var seen = Set<String>()
    for line in lines {
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
      guard fields.count == 2 else { Issue.record("Malformed geography row"); continue }
      let name = String(fields[0])
      let keys = fields[1].split(separator: "-").map(String.init)
      #expect(seen.insert(name).inserted)
      #expect(keys.count == name.count)
      #expect(ChihaneBuiltInSupply.hasEntry(readings: keys))
      #expect(ChihaneBuiltInSupply.candidates(source: .taiwanGeography, readings: keys)
        .contains { $0.current == name && $0.probability == -10.0 })
    }
    let keys = ["ㄇㄚˇ", "ㄊㄞˋ", "ㄢ", "ㄒㄧ"]
    let old = SengenComposition.Gram(keyArray: keys, current: "馬太鞍溪", probability: -20.0)
    #expect(ChihaneBuiltInSupply.missingGeography(readingSets: [keys], existing: [old])
      .allSatisfy { $0.current != old.current })
    #expect(ChihaneBuiltInSupply.missingGeography(readingSets: [keys, keys], existing: [])
      .filter { $0.current == "馬太鞍溪" }.count == 1)
    #expect(ChihaneBuiltInSupply.candidates(source: .taiwanGeography, readings: ["ㄖˋ", "ㄩㄝˋ", "ㄊㄢˊ"])
      .allSatisfy { $0.current != "日月潭" })
    #expect(ChihaneBuiltInSupply.candidates(source: .taiwanGeography, readings: ["ㄕˊ"]).isEmpty)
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
