// 川源輸入法｜臺灣地名候選。SPDX-License-Identifier: LGPL-3.0-or-later
import ChihaneLexicon
import Foundation
import SengenComposition
import Testing
@testable import LexiconAssembly

struct SengenTaiwanPlaceLexiconTests {
  @Test("Place spellings have one legal reading per character and cover all 22 county/city names")
  func validatesPlaces() {
    let allowed = Set("ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙")
    for (word, reading) in SengenTaiwanPlaceLexicon.readingsByPlace {
      let keys = reading.split(separator: "-", omittingEmptySubsequences: false)
      #expect(keys.count == word.count)
      #expect(keys.allSatisfy { !$0.isEmpty && $0.allSatisfy { allowed.contains($0) } })
    }
    let counties = ["臺北市", "新北市", "桃園市", "臺中市", "臺南市", "高雄市", "基隆市", "新竹市", "嘉義市", "新竹縣", "苗栗縣", "彰化縣", "南投縣", "雲林縣", "嘉義縣", "屏東縣", "宜蘭縣", "花蓮縣", "臺東縣", "澎湖縣", "金門縣", "連江縣"]
    #expect(counties.allSatisfy { SengenTaiwanPlaceLexicon.readingsByPlace[$0] != nil })
    #expect(SengenTaiwanPlaceLexicon.readingsByPlace.count == 351)
  }

  @Test("Regional place names and 台/臺 spellings reach ordinary CHT candidates")
  func placeCandidates() {
    let lexicon = LXAssembly.LXFacade(isCHS: false, factory: .init())
    lexicon.setOptions { $0.isCassetteEnabled = false; $0.bypassUserPhrasesData = false }
    for word in ["萬芳", "萬芳路", "羅斯福路", "中山路", "文心路", "臺灣大道", "五福路", "木柵", "景美", "中壢", "芎林", "豐原", "鹿港", "斗六", "民雄", "新營", "楠梓", "恆春", "礁溪", "玉里", "池上", "馬公", "南竿", "台北", "臺北"] {
      let reading = SengenTaiwanPlaceLexicon.readingsByPlace[word]!.components(separatedBy: "-")
      #expect(lexicon.hasUnigramsForFast(keyArray: reading))
      #expect(lexicon.unigramsFor(keyArray: reading).contains { $0.current == word })
    }
    lexicon.setOptions { $0.bypassUserPhrasesData = true }
    #expect(lexicon.unigramsFor(keyArray: ["ㄨㄢˋ", "ㄈㄤ"]).contains { $0.current == "萬芳" })
  }

  @Test("G1/G2 geography reaches ordinary CHT candidates without enabling personal data")
  func geographyCandidates() {
    let lexicon = LXAssembly.LXFacade(isCHS: false, factory: .init())
    lexicon.setOptions { $0.isCassetteEnabled = false; $0.bypassUserPhrasesData = true }
    for (word, reading) in [
      ("馬太鞍溪", "ㄇㄚˇ-ㄊㄞˋ-ㄢ-ㄒㄧ"),
      ("曾文溪", "ㄗㄥ-ㄨㄣˊ-ㄒㄧ"),
      ("砂卡礑溪", "ㄕㄚ-ㄎㄚˇ-ㄉㄤˋ-ㄒㄧ"),
      ("海岸山脈", "ㄏㄞˇ-ㄢˋ-ㄕㄢ-ㄇㄞˋ"),
      ("日月潭", "ㄖˋ-ㄩㄝˋ-ㄊㄢˊ"),
    ] {
      let keys = reading.components(separatedBy: "-")
      #expect(lexicon.hasUnigramsForFast(keyArray: keys))
      let grams = lexicon.unigramsFor(keyArray: keys).filter { $0.current == word }
      #expect(grams.count == 1)
      #expect(grams.first?.probability == (word == "日月潭" ? -5.5 : -10.0))
    }
    let chs = LXAssembly.LXFacade(isCHS: true, factory: .init())
    #expect(!chs.unigramsFor(keyArray: ["ㄇㄚˇ", "ㄊㄞˋ", "ㄢ", "ㄒㄧ"]).contains { $0.current == "馬太鞍溪" })
  }

  @Test("G1/G2 every admitted source row remains reachable in the real factory",
        .enabled(if: ProcessInfo.processInfo.environment["SENGEN_FACTORY_AUDIT_PATH"] != nil))
  func geographyWithFactory() throws {
    let path = try #require(ProcessInfo.processInfo.environment["SENGEN_FACTORY_AUDIT_PATH"])
    let data = try String(contentsOfFile: path, encoding: .utf8)
    let factory = LXAssembly.LXFacade.makeTestFactoryDictionary(textMapData: data)
    let lexicon = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: factory)
    lexicon.asyncLoadingUserData = false
    lexicon.setOptions {
      $0.isCassetteEnabled = false
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
      $0.isPhraseReplacementEnabled = false
    }
    for line in SengenTaiwanGeographyLexicon.sourceText.split(separator: "\n") {
      let fields = line.split(separator: "\t")
      guard fields.count == 2 else { Issue.record("Malformed geography row"); continue }
      let name = String(fields[0])
      let keys = fields[1].split(separator: "-").map(String.init)
      #expect(lexicon.hasUnigramsForFast(keyArray: keys))
      #expect(lexicon.unigramsFor(keyArray: keys).contains { $0.current == name })
    }
  }

  @Test("Bundled factory: 萬芳 beats 萬方 while 儀態萬方 and explicit selection remain correct",
        .enabled(if: ProcessInfo.processInfo.environment["SENGEN_FACTORY_AUDIT_PATH"] != nil))
  func bundledFactoryPlaces() throws {
    let path = try #require(ProcessInfo.processInfo.environment["SENGEN_FACTORY_AUDIT_PATH"])
    let data = try String(contentsOfFile: path, encoding: .utf8)
    let factory = LXAssembly.LXFacade.makeTestFactoryDictionary(textMapData: data)
    let lexicon = LXAssembly.LXFacade(isCHS: false, factory: factory)
    lexicon.setOptions { config in
      config.isCassetteEnabled = false
      config.bypassUserPhrasesData = false
      config.alwaysSupplyETenDOSUnigrams = false
      config.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let keys = ["ㄨㄢˋ", "ㄈㄤ"]
    let candidates = lexicon.unigramsFor(keyArray: keys)
    #expect(candidates.first?.current == "萬芳")
    #expect(candidates.contains { $0.current == "萬方" })
    func assemble(_ readings: [String]) throws -> SengenComposition.Assembler {
      let result = SengenComposition.Assembler(gramQuerier: { lexicon.unigramsFor(keyArray: $0, partiallyMatch: false) })
      for reading in readings { try result.insertKey(reading) }
      _ = result.assemble()
      return result
    }
    let short = try assemble(keys)
    #expect(short.assembledSentence.values.joined() == "萬芳")
    try short.overrideCandidateLiteral("萬方", at: 0, isExplicitlyOverridden: true)
    #expect(short.assemble().values.joined() == "萬方")
    let idiom = try assemble(["ㄧˊ", "ㄊㄞˋ"] + keys)
    #expect(idiom.assembledSentence.values.joined() == "儀態萬方")
    lexicon.replaceData(textData: "萬方 ㄨㄢˋ-ㄈㄤ 0\n", for: .thePhrases, save: false)
    #expect(lexicon.unigramsFor(keyArray: keys).first?.current == "萬方")
  }
  @Test("S8.5-R: audit preserves Taipei aliases and explicit selection in an isolated factory",
        .enabled(if: ProcessInfo.processInfo.environment["SENGEN_FACTORY_AUDIT_PATH"] != nil))
  func isolatedTaipeiAliasAudit() throws {
    let path = try #require(ProcessInfo.processInfo.environment["SENGEN_FACTORY_AUDIT_PATH"])
    let factory = LXAssembly.LXFacade.makeTestFactoryDictionary(
      textMapData: try String(contentsOfFile: path, encoding: .utf8)
    )
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: factory)
    facade.asyncLoadingUserData = false
    facade.setOptions {
      $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
      $0.isPhraseReplacementEnabled = false
    }
    let keys = ["ㄊㄞˊ","ㄅㄟˇ"]
    let candidates = facade.unigramsFor(keyArray: keys)
    let audited = try #require(facade.sengenYukibaAuditedCandidates(readings: keys))
    #expect(audited.map { $0.gram.current } == candidates.map(\.current))
    #expect(audited.map { $0.gram.probability } == candidates.map(\.probability))
    #expect(Set(candidates.map(\.current)).isSuperset(of: ["臺北","台北"]))
    let assembler = SengenComposition.Assembler(gramQuerier: { facade.unigramsFor(keyArray: $0, partiallyMatch: false) })
    for key in keys { try assembler.insertKey(key) }
    let baseline = assembler.assemble().values.joined()
    #expect(["臺北","台北"].contains(baseline))
    let aliases = audited.filter { ["臺北","台北"].contains($0.gram.current) }
    let diagnostic = aliases.map { "\($0.gram.current):\($0.gram.probability):\($0.origin)" }
    print("Taipei fixture aliases=\(diagnostic.joined(separator: ",")) winner=\(baseline)")
    let alternate = baseline == "臺北" ? "台北" : "臺北"
    try assembler.overrideCandidateLiteral(alternate, at: 0, isExplicitlyOverridden: true)
    _ = try #require(facade.sengenYukibaAuditedCandidates(readings: keys))
    #expect(assembler.assemble().values.joined() == alternate)
  }

}
