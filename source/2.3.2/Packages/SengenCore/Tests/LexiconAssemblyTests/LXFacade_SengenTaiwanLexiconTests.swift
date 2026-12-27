// (c) 2026 川源文部院.
// SPDX-License-Identifier: LGPL-3.0-or-later

import ChihaneLexicon
import SengenComposition
import Testing

@testable import LexiconAssembly

@Suite(.serialized)
struct LXFacadeSengenTaiwanLexiconTests {
  @Test("Sengen: 2026 Taiwan seed includes transport, food, and slang")
  func seedWordsAreIndexedByZhuyin() {
    #expect(SengenTaiwanLexicon.hasEntry(readings: ["ㄐㄧㄝˊ", "ㄩㄣˋ"]))
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄕㄡˇ", "ㄧㄠˊ", "ㄧㄣˇ"])
      .contains(where: { $0.current == "手搖飲" }))
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄆㄛˋ", "ㄈㄤˊ"])
      .contains(where: { $0.current == "破防" }))
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄔㄨ", "ㄐㄧˊ", "ㄉㄚˋ", "ㄖㄣˊ"])
      .contains(where: { $0.current == "初級大人" }))
    #expect(!SengenTaiwanLexicon.hasEntry(readings: ["ㄐㄧㄝˊ", "ㄩㄣˇ"]))
  }

  @Test("Sengen brand and phrase are selectable under correct standard Zhuyin")
  func sengenBrandAndCommonSentence() {
    let pairs: [([String], String)] = [
      (["ㄔㄨㄢ", "ㄩㄢˊ"], "川源"),
      (["ㄔㄨㄢ", "ㄩㄢˊ", "ㄕㄨ", "ㄖㄨˋ", "ㄈㄚˇ"], "川源輸入法"),
      (["ㄕˋ", "ㄅㄧˋ", "ㄧㄠˋ", "ㄉㄜ˙"], "是必要的"),
    ]
    for (readings, word) in pairs {
      #expect(SengenTaiwanLexicon.unigrams(for: readings).contains { $0.current == word })
    }
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄕˋ", "ㄅㄧˋ", "ㄧㄠˋ", "ㄉㄜ˙"])
      .first(where: { $0.current == "是必要的" })?.probability == -3.0)
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄅㄧˋ", "ㄧㄠˋ", "ㄉㄜ˙"])
      .first(where: { $0.current == "必要的" })?.probability == -8.5)
  }

  @Test("Sengen, Yukiba and Chihane: all eight official brand terms are built-in CHT candidates")
  func chihaneBrandTerms() {
    let pairs: [([String], String)] = [
      (["ㄔㄨㄢ", "ㄩㄢˊ"], "川源"),
      (["ㄒㄩㄝˇ", "ㄧㄚˊ"], "雪牙"),
      (["ㄑㄧㄢ", "ㄩˇ"], "千羽"),
      (["ㄔㄨㄢ", "ㄩㄢˊ", "ㄕㄨ", "ㄖㄨˋ", "ㄈㄚˇ"], "川源輸入法"),
      (["ㄔㄨㄢ", "ㄩㄢˊ", "ㄓㄨˋ", "ㄧㄣ"], "川源注音"),
      (["ㄒㄩㄝˇ", "ㄧㄚˊ", "ㄧㄣˇ", "ㄑㄧㄥˊ"], "雪牙引擎"),
      (["ㄑㄧㄢ", "ㄩˇ", "ㄘˊ", "ㄎㄨˋ"], "千羽辭庫"),
      (["ㄑㄧㄢ", "ㄩˇ", "ㄘˊ", "ㄉㄧㄢˇ"], "千羽辭典"),
    ]
    let facade = LXAssembly.LXFacade(isCHS: false)
    facade.setOptions { config in
      config.isCNSEnabled = false
      config.bypassUserPhrasesData = true
      config.isCassetteEnabled = false
    }
    for (readings, word) in pairs {
      let grams = SengenTaiwanLexicon.unigrams(for: readings)
      #expect(SengenTaiwanLexicon.hasEntry(readings: readings))
      #expect(grams.filter { $0.current == word }.count == 1)
      #expect(grams.first { $0.current == word }?.probability == (word == "千羽" ? -5.7 : -8.5))
      #expect(facade.unigramsFor(keyArray: readings).contains { $0.current == word })
    }
    #expect(!SengenTaiwanLexicon.hasEntry(readings: ["ㄑㄧㄢ", "ㄩˊ", "ㄘˊ", "ㄉㄧㄢˇ"]))
    #expect(!SengenTaiwanLexicon.hasEntry(readings: ["ㄑㄧㄢ", "ㄩˇ", "ㄕㄨㄛˋ", "ㄉㄧㄢˇ"]))
  }

  @Test("Sengen: built-in simplified-only characters are distinguished from shared and rare characters")
  func simplifiedOnlyFactoryCandidates() {
    let lexicon = LXAssembly.LXFacade(isCHS: false)
    let reading = ["ㄧㄤˊ"]
    for (text, keys, excluded) in [
      ("杨", reading, true),
      ("楊", reading, false),
      ("霷", reading, false),
      ("皇后", ["ㄏㄨㄤˊ", "ㄏㄡˋ"], false),
      ("小杨", ["ㄒㄧㄠˇ", "ㄧㄤˊ"], true),
    ] {
      let gram = SengenComposition.Gram(keyArray: keys, current: text, probability: -1)
      #expect(lexicon.isSimplifiedOnlyFactoryGram(gram) == excluded)
    }
  }

  @Test("Sengen: all supplementary words have low fallback scores")
  func seedScoresDoNotOutrankNormalFactoryWords() {
    let grams = SengenTaiwanLexicon.unigrams(for: ["ㄍㄨㄥ", "ㄔㄜ"])
    #expect(!grams.isEmpty)
    #expect(grams.allSatisfy { $0.probability == -8.5 })
  }

  @Test("Sengen: bundled Taiwan readings have one syllable per Han character")
  func seedIntegrity() {
    // R60 added four existing product terms to the bundled inventory.
    #expect(SengenTaiwanLexicon.wordCount == 352)
    #expect(SengenTaiwanLexicon.validationIssues().isEmpty)
  }

  @Test("R57: idiom is an ordinary four-syllable candidate, not a forced replacement")
  func r57IdiomAvailability() {
    let readings=["ㄧˊ","ㄊㄞˋ","ㄨㄢˋ","ㄈㄤ"]
    let grams=SengenTaiwanLexicon.unigrams(for:readings)
    #expect(grams.filter { $0.current == "儀態萬方" }.count==1)
    #expect(grams.first { $0.current == "儀態萬方" }?.probability == -10)
    let facade=LXAssembly.LXFacade(isCHS:false)
    #expect(facade.unigramsFor(keyArray:readings).contains { $0.current == "儀態萬方" })
  }

  @Test("Sengen: everyday and official Taiwan terms are covered")
  func expandedTaiwanWords() {
    let cases: [([String], String)] = [
      (["ㄍㄠ", "ㄊㄧㄝˇ"], "高鐵"),
      (["ㄓㄢˋ", "ㄆㄞˊ"], "站牌"),
      (["ㄔㄡˋ", "ㄉㄡˋ", "ㄈㄨˇ"], "臭豆腐"),
      (["ㄉㄧˋ", "ㄐㄧˊ", "ㄊㄨˊ"], "地籍圖"),
      (["ㄊㄨˇ", "ㄉㄧˋ", "ㄈㄨˋ", "ㄓㄤˋ"], "土地複丈"),
      (["ㄐㄧㄝˊ", "ㄊㄨˊ"], "截圖"),
      (["ㄅㄟˋ", "ㄈㄣˋ"], "備份"),
    ]
    for (reading, value) in cases {
      #expect(SengenTaiwanLexicon.unigrams(for: reading).contains {
        $0.current == value
      })
    }
  }

  @Test("Sengen: Taiwan abbreviations and colloquial words appear under their intended readings")
  func commonAbbreviationsAndCurrentUsage() {
    let pairs: [([String], String)] = [
      (["ㄓㄣ", "ㄋㄞˇ"], "珍奶"),
      (["ㄅㄟˇ", "ㄔㄜ"], "北車"),
      (["ㄅㄟˇ", "ㄐㄧㄝˊ"], "北捷"),
      (["ㄊㄞˊ", "ㄊㄧㄝˇ"], "台鐵"),
      (["ㄕㄡˇ", "ㄧㄠˊ", "ㄅㄟ"], "手搖杯"),
      (["ㄧˇ", "ㄉㄨˊ", "ㄅㄨˋ", "ㄏㄨㄟˊ"], "已讀不回"),
      (["ㄉㄧㄢˋ", "ㄉㄠˋ", "ㄉㄧㄢˋ"], "店到店"),
      (["ㄕㄜˋ", "ㄔㄨˋ"], "社畜"),
      (["ㄐㄧㄡ", "ㄊㄨㄢˊ"], "揪團"),
      (["ㄉㄧˋ", "ㄓㄥˋ", "ㄐㄩˊ"], "地政局"),
      (["ㄉㄨ", "ㄍㄥ"], "都更"),
    ]
    for (readings, word) in pairs {
      #expect(SengenTaiwanLexicon.unigrams(for: readings).contains { $0.current == word })
    }
  }

  @Test("Sengen: newly added slang never outranks base Taiwan words")
  func addedSlangScores() {
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄕㄜˋ", "ㄔㄨˋ"])
      .first(where: { $0.current == "社畜" })?.probability == -10)
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄓㄣ", "ㄋㄞˇ"])
      .first(where: { $0.current == "珍奶" })?.probability == -8.5)
  }

  @Test("Sengen: short-lived slang is lower priority than general vocabulary")
  func seedSlangScoring() {
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄆㄛˋ", "ㄈㄤˊ"])
      .first(where: { $0.current == "破防" })?.probability == -10.0)
    #expect(SengenTaiwanLexicon.unigrams(for: ["ㄍㄠ", "ㄊㄧㄝˇ"])
      .first(where: { $0.current == "高鐵" })?.probability == -8.5)
  }

  @Test("Sengen: all grammar particles remain available as low-score fallbacks")
  func grammarParticleFallbacks() {
    let de = Set(SengenTaiwanLexicon.unigrams(for: ["ㄉㄜ˙"]).map(\.current))
    let zai = Set(SengenTaiwanLexicon.unigrams(for: ["ㄗㄞˋ"]).map(\.current))
    #expect(de.isSuperset(of: ["的", "得", "地"]))
    #expect(zai.isSuperset(of: ["在", "再"]))
  }

  @Test("Sengen: new word appears in ordinary CHT candidates")
  func seedWordsWorkWithoutUserDictionary() {
    let facade = LXAssembly.LXFacade(isCHS: false)
    // The regular query path also loads the seed without CNS mode or a user dictionary.
    facade.setOptions { config in
      config.isCNSEnabled = false
      config.bypassUserPhrasesData = true
      config.isCassetteEnabled = false
    }
    #expect(facade.unigramsFor(keyArray: ["ㄕㄡˇ", "ㄧㄠˊ", "ㄧㄣˇ"])
      .contains(where: { $0.current == "手搖飲" }))
  }

  @Test("Sengen: supplementary words are not injected into CHS")
  func seedWordsTraditionalOnly() {
    let facade = LXAssembly.LXFacade(isCHS: true)
    facade.setOptions { config in
      config.isCNSEnabled = false
      config.bypassUserPhrasesData = true
      config.isCassetteEnabled = false
    }
    #expect(!facade.unigramsFor(keyArray: ["ㄔㄨ", "ㄐㄧˊ", "ㄉㄚˋ", "ㄖㄣˊ"])
      .contains(where: { $0.current == "初級大人" }))
  }

  @Test("G1/G2: geography supply does not leak across mode changes or reading keys")
  func geographySupplyModeAndCacheBoundaries() throws {
    let readings = ["ㄍㄨㄟ", "ㄊㄡˊ", "ㄕㄢ"]
    let alternatives: [SengenComposition.PossibleKey] = [
      .multipleKeys(["ㄎㄨㄟ", readings[0]]), .singleKey(readings[1]), .singleKey(readings[2]),
    ]
    let different = ["ㄎㄨㄟ", readings[1], readings[2]]
    let word = "龜頭山"
    func make(_ isCHS: Bool) -> LXAssembly.LXFacade {
      let lx = LXAssembly.LXFacade(isCHS: isCHS, locator: DisabledUserDataLocator(), factory: .init())
      lx.asyncLoadingUserData = false
      lx.setOptions {
        $0.isCNSEnabled = false
        $0.isSymbolEnabled = false
        $0.isCassetteEnabled = false
        $0.fetchSuggestionsFromPerceptionOverrideModel = false
        $0.bypassUserPhrasesData = true
      }
      return lx
    }
    let cht = make(false), chs = make(true)
    func matches(_ grams: [SengenComposition.Gram]) -> [SengenComposition.Gram] {
      grams.filter { $0.isUnigram && $0.current == word && $0.keyArray == readings }
    }
    func assertVisibleInCHT() throws {
      #expect(cht.lxQuerier.hasGrams(for: readings))
      #expect(matches(cht.lxQuerier.grams(for: readings)).count == 1)
      #expect(matches(cht.lxQuerier.grams(for: alternatives)).count == 1)
      #expect(!cht.lxQuerier.grams(for: different).contains { $0.current == word })
      let audited = try #require(cht.sengenYukibaAuditedCandidates(readings: readings))
      #expect(audited.contains { $0.gram.current == word && $0.gram.keyArray == readings && $0.origin == .supplemental })
    }
    try assertVisibleInCHT()
    #expect(matches(chs.lxQuerier.grams(for: readings)).isEmpty)
    #expect(matches(chs.lxQuerier.grams(for: alternatives)).isEmpty)
    cht.setOptions { $0.isCassetteEnabled = true }
    #expect(!cht.lxQuerier.hasGrams(for: readings))
    #expect(matches(cht.lxQuerier.grams(for: readings)).isEmpty)
    #expect(matches(cht.lxQuerier.grams(for: alternatives)).isEmpty)
    #expect(cht.sengenYukibaAuditedCandidates(readings: readings) == nil)
    cht.setOptions { $0.isCassetteEnabled = false }
    try assertVisibleInCHT()
  }
}

