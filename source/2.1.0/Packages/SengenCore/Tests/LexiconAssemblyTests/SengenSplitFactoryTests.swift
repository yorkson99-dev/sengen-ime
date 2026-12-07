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
