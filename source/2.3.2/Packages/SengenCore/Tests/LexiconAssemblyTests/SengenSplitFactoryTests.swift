// 川源 T0-M: split asset behavior contract; private in-memory fixtures only.
// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import SengenComposition
import Testing
import TrieKit
@testable import LexiconAssembly

@Suite
struct SengenSplitFactoryTests {
  private func map(_ groups: [(String, [String])], functional: Bool) -> Data {
    var rows = [String]()
    var index = [String]()
    for (key, group) in groups {
      index.append("\(key)\t\(rows.count)\t\(group.count)")
      rows += group
    }
    var header = [
      "#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER", "VERSION\t2.0", "TYPE\tTYPING",
      "READING_SEPARATOR\t-", "ENTRY_COUNT\t\(rows.count)", "KEY_COUNT\t\(index.count)",
    ]
    if functional { header += ["DEFAULT_PROB_4\t0", "DEFAULT_PROB_9\t-13", "DEFAULT_PROB_10\t-1"] }
    return Data((header + ["#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES"] + rows
      + ["#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP"] + index).joined(separator: "\n").appending("\n").utf8)
  }

  @Test func largeSplitValidationAndAtomicPublication() throws {
    let factory = FactoryDictionary()
    let fn = map([("_letter_A", [">4\tＡ|A"])], functional: true)
    var rows = Array(repeating: "@-3\t爱心\t愛心", count: 32_769)
    let language = map([("ㄞˋ-ㄒㄧㄣ", rows)], functional: false)
    #expect(language.count >= 512 * 1024)
    try factory.connectSplit(language: language, functional: fn)
    #expect(factory.isComplete)
    #if SENGEN_T1_R6_ASSETS
    #expect(factory.readingSupport.evidence(glyph: "愛", reading: "ㄞˋ").attested)
    #endif
    let generation = factory.dictionaryGeneration
    let original = factory.trie
    rows[8192] = "invalid"
    rows[32768] = "invalid"
    do {
      try factory.connectSplit(language: map([("ㄞˋ-ㄒㄧㄣ", rows)], functional: false), functional: fn)
      Issue.record("Malformed language accepted")
    } catch {
      #expect(String(describing: error).contains("8192") || error.localizedDescription.contains("8192"))
    }
    #expect(factory.dictionaryGeneration == generation)
    #expect(factory.trie === original)
    #expect(factory.isComplete)
  }

  private func fixture() throws -> (FactoryDictionary, FactoryDictionary) {
    let combined = FactoryDictionary(), split = FactoryDictionary()
    let lang = [("ㄞˋ", ["@-2\t爱\t愛"]), ("ㄞˋ-ㄒㄧㄣ", ["@-3\t爱心\t愛心"])]
    let fn = [("_letter_A", [">4\tＡ|A"]), ("_punctuation_list", [">4\t，|。"]),
              ("ㄞˋ", [">9\t❤️", ">10\tㄞˋ"]), ("ㄞˋ-ㄒㄧㄣ", [">9\t愛心|愛新"])]
    combined.trie = try VanguardTrie.TextMapTrie(data: map(fn.prefix(2).map { $0 }
      + [(lang[0].0, lang[0].1 + fn[2].1), (lang[1].0, lang[1].1 + fn[3].1)], functional: true))
    try split.connectSplit(language: map(lang, functional: false), functional: map(fn, functional: true))
    return (combined, split)
  }

  private func signature(_ grams: [SengenComposition.Gram]) -> [String] {
    grams.map { "\($0.keyArray)|\($0.current)|\($0.probability)|\($0.previous ?? "")|\($0.anterior ?? "")" }
  }

  #if SENGEN_T1_R6_ASSETS
  @Test("R6 real staged assets: excluded readings do not return via CNS or ordinary supply")
  func r6StagedAdmissionAndRealSupply() throws {
    let stage = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SENGEN_R6_STAGE"]))
    let factory = FactoryDictionary()
    try factory.connectSplit(
      language: Data(contentsOf: stage.appendingPathComponent("ChihaneLanguage.txtMap")),
      functional: Data(contentsOf: stage.appendingPathComponent("SengenFunctional.txtMap"))
    )
    #expect(factory.isComplete)
    let lx = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: factory)
    lx.setOptions { $0.isCassetteEnabled = false; $0.bypassUserPhrasesData = true }
    let ledger = try String(contentsOf: stage.appendingPathComponent("reading-admission.tsv"), encoding: .utf8)
    var excluded = 0, limited = 0
    for row in ledger.split(separator: "\n").dropFirst() {
      let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
      #expect(fields.count == 4)
      guard fields.count == 4 else { continue }
      let word = String(fields[0]), reading = String(fields[1]), status = String(fields[2])
      if status == "excluded" { excluded += 1 } else { limited += 1 }
      for cns in [false, true] {
        lx.setOptions { $0.isCNSEnabled = cns; $0.sengenStandardCNSCandidates = true }
        let grams = lx.unigramsFor(keyArray: [reading])
        let supplied = grams.contains {
          $0.keyArray == [reading] && $0.current.utf8.elementsEqual(word.utf8)
        }
        #expect(supplied == (status == "admitted_limited"), "\(word)/\(reading) CNS=\(cns)")
      }
    }
    #expect(excluded == 96 && limited == 47)
    // Swift String equality checks both the compatibility glyph and its NFC equivalent.
    let excludedProbes = [
      ("ㄋㄚˋ", "內"), ("ㄅㄛˋ", "北"), ("ㄅㄟˋ", "北"),
      ("ㄗ", "次"), ("ㄌㄨㄛˋ", "碌"), ("ㄐㄧˇ", "紀"), ("ㄎㄨˋ", "苦"),
      ("ㄊㄞˋ", "大"), ("ㄈㄢˋ", "反"),
    ]
    for (reading, word) in excludedProbes {
      for cns in [false, true] {
        lx.setOptions { $0.isCNSEnabled = cns; $0.sengenStandardCNSCandidates = true }
        #expect(!lx.unigramsFor(keyArray: [reading]).contains { $0.keyArray == [reading] && $0.current == word })
        #expect(!lx.lxQuerier.supplementalValues(for: reading, strategy: .exactMatch).contains(word))
      }
    }
    for (readings, word) in [(["ㄉㄚˋ"], "大"), (["ㄉㄞˋ"], "大"), (["ㄉㄞˋ", "ㄈㄨ"], "大夫"),
                              (["ㄌㄨㄣˊ", "ㄩˇ"], "論語"), (["ㄋㄚˋ"], "那"), (["ㄊㄞˋ"], "太"), (["ㄈㄢˋ"], "泛"), (["ㄈㄢˋ","ㄏㄨㄚˋ"], "泛化")] {
      #expect(lx.unigramsFor(keyArray: readings).contains { $0.current == word })
    }
    lx.replaceData(textData: "大 ㄊㄞˋ -1.0\n", for: .thePhrases, save: false)
    lx.setOptions { $0.bypassUserPhrasesData = false }
    #expect(lx.unigramsFor(keyArray: ["ㄊㄞˋ"]).contains { $0.keyArray == ["ㄊㄞˋ"] && $0.current == "大" })
  }
  #endif

  @Test func splitMatchesLegacyTypedRoutes() throws {
    let (combined, split) = try fixture()
    let a = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: combined)
    let b = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: split)
    let types: [VanguardTrie.Trie.EntryType] = [.cht, .chs, .letterPunctuations, .nonKanji, .symbolPhrases, .zhuyinwen]
    for type in types {
      for keys in [["ㄞˋ"], ["ㄞˋ", "ㄒㄧㄣ"], ["_letter_A"], ["ㄞ"]] {
        let key = keys.joined(separator: "-")
        for partial in [false, true] {
          a.setOptions { $0.partialMatchEnabled = partial }
          b.setOptions { $0.partialMatchEnabled = partial }
          #expect(signature(a.factoryUnigramsFor(key: key, keyArray: keys, entryType: type))
            == signature(b.factoryUnigramsFor(key: key, keyArray: keys, entryType: type)))
          #expect(a.hasFactoryUnigramsFor(keyArray: keys, entryType: type)
            == b.hasFactoryUnigramsFor(keyArray: keys, entryType: type))
        }
      }
    }
    #expect(signature(a.getHaninSymbolMenuUnigrams()) == signature(b.getHaninSymbolMenuUnigrams()))
    #expect(combined.reverseLookup(for: "愛") == split.reverseLookup(for: "愛"))
  }

  @Test func missingAssetCannotBorrowOtherAssetAndGenerationInvalidates() throws {
    let (_, split) = try fixture()
    let lx = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: split)
    let lang = try #require(split.trie)
    let fn = try #require(split.functionalTrie)
    let generation = split.dictionaryGeneration
    #expect(split.isComplete)
    split.installSplit(language: nil, functional: fn)
    #expect(split.dictionaryGeneration == generation + 1)
    #expect(!split.isComplete)
    #expect(lx.factoryCoreUnigramsFor(key: "ㄞˋ", keyArray: ["ㄞˋ"]).isEmpty)
    #expect(!lx.getHaninSymbolMenuUnigrams().isEmpty)
    split.installSplit(language: lang, functional: nil)
    #expect(!split.isComplete)
    #expect(lx.getHaninSymbolMenuUnigrams().isEmpty)
    #expect(lx.factoryCoreUnigramsFor(key: "ㄞˋ", keyArray: ["ㄞˋ"]).first?.current == "愛")
    let before = split.dictionaryGeneration
    split.trie = lang
    #expect(split.dictionaryGeneration == before + 1)
    #expect(split.functionalTrie == nil)
    #expect(split.isComplete)
  }

  @Test func rawSupplierTypedAndWildcardExact() throws {
    let (combined, split) = try fixture()
    let a = LXAssembly.LXFactoryGramSupplier(factory: combined)
    let b = LXAssembly.LXFactoryGramSupplier(factory: split)
    let types: [VanguardTrie.Trie.EntryType] = [.cht, .symbolPhrases, .zhuyinwen, []]
    for type in types {
      #expect(signature(a.queryGrams(["ㄞˋ"], filterType: type, partiallyMatch: false,
                                     partiallyMatchedKeysPostHandler: nil))
        == signature(b.queryGrams(["ㄞˋ"], filterType: type, partiallyMatch: false,
                                  partiallyMatchedKeysPostHandler: nil)))
    }
  }

  @Test func rawAssociatedWildcardUsesSingleRankingDomain() throws {
    let (combined, split) = try fixture()
    let a = LXAssembly.LXFactoryGramSupplier(factory: combined)
    let b = LXAssembly.LXFactoryGramSupplier(factory: split)
    let previous = (keyArray: ["ㄞˋ"], value: "愛")
    let expected = try #require(a.queryAssociatedPhrasesAsGrams(previous, anterior: nil, filterType: []))
    let actual = try #require(b.queryAssociatedPhrasesAsGrams(previous, anterior: nil, filterType: []))
    #expect(signature(expected) == signature(actual))
    #expect(actual.filter { $0.current == "愛心" }.count == 1)
    #expect(actual.first(where: { $0.current == "愛心" })?.probability == -3)
  }
}
