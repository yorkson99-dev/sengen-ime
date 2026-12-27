// Original lexicon API © The vChewing Project (LGPL-3.0-or-later).
// Sengen regression tests © 2026 川源文部院.
// SPDX-License-Identifier: LGPL-3.0-or-later

import Foundation
import LXAssemblyMaterials4Tests
import Testing
import Shared
import SengenComposition

@testable import LexiconAssembly

@Suite(.serialized)
struct LXFacadeSengenRareHanziTests {
  @Test("Sengen: rare candidates follow opt-in and cannot bypass disabled CNS preference")
  func rareCandidatesOptIn() {
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    let facade = LXAssembly.LXFacade(isCHS: false, prefs: prefs)
    prefs.cns11643Enabled = false
    facade.syncPrefs()
    #expect(!facade.config.isCNSEnabled)
    #expect(!facade.config.sengenStandardCNSCandidates)
    prefs.cns11643Enabled = true
    facade.syncPrefs()
    #expect(facade.config.isCNSEnabled)
    #expect(!facade.config.sengenStandardCNSCandidates)
  }

  @Test("Sengen: 霷 is selectable with standard ㄧㄤˊ, no CNS toggle")
  func rareHanziAppearsInNormalCHTCandidates() throws {
    defer { LXAssembly.LXFacade.disconnectFactoryDictionary() }

    let facade = LXAssembly.LXFacade(isCHS: false)
    #expect(LXAssembly.LXFacade.connectToTestFactoryDictionary(
      textMapData: LXATestsData.textMapTestCoreLXData
    ))
    facade.setOptions { config in
      config.isCNSEnabled = false
      config.alwaysSupplyETenDOSUnigrams = false
      config.isSymbolEnabled = false
    }

    let grams = facade.unigramsFor(keyArray: ["ㄧㄤˊ"])
    let rare = grams.filter { $0.current == "霷" }
    #expect(rare.count == 1)
    #expect(rare.first?.keyArray == ["ㄧㄤˊ"])
    #expect(rare.first?.probability == -11.0)
    #expect(facade.unigramsFor(keyArray: ["ㄧㄤˇ"]).contains {
      $0.current == "霷"
    } == false)
  }

  @Test("Sengen: additional MOE-verified rare Hanzi remain selectable without CNS mode")
  func verifiedRareCharactersAppearInCHT() throws {
    defer { LXAssembly.LXFacade.disconnectFactoryDictionary() }
    let facade = LXAssembly.LXFacade(isCHS: false)
    #expect(LXAssembly.LXFacade.connectToTestFactoryDictionary(
      textMapData: LXATestsData.textMapTestCoreLXData
    ))
    facade.setOptions { config in
      config.isCNSEnabled = false
      config.alwaysSupplyETenDOSUnigrams = false
      config.isSymbolEnabled = false
    }
    let cases: [(String, String)] = [
      ("ㄇㄨˋ", "霂"),
      ("ㄧㄥ", "霙"),
      ("ㄆㄟˋ", "霈"),
      ("ㄧ", "禕"),
      ("ㄩˋ", "彧"),
      ("ㄩㄝˋ", "玥"),
    ]
    for (reading, value) in cases {
      let grams = facade.unigramsFor(keyArray: [reading])
      #expect(grams.contains { $0.current == value })
      #expect(grams.first { $0.current == value }?.probability == -11)
    }
  }

  @Test("Sengen: normal-CHT fallback must not change CHS candidates")
  func rareHanziFallbackIsTraditionalOnly() throws {
    defer { LXAssembly.LXFacade.disconnectFactoryDictionary() }

    let facade = LXAssembly.LXFacade(isCHS: true)
    #expect(LXAssembly.LXFacade.connectToTestFactoryDictionary(
      textMapData: LXATestsData.textMapTestCoreLXData
    ))
    facade.setOptions { config in
      config.isCNSEnabled = false
      config.alwaysSupplyETenDOSUnigrams = false
      config.isSymbolEnabled = false
    }

    #expect(facade.unigramsFor(keyArray: ["ㄧㄤˊ"]).contains {
      $0.current == "霷"
    } == false)
  }

  @Test("Traditional output excludes corroborated simplified forms independently of reading")
  func confirmedSimplifiedStrings() {
    let zhHant = LXAssembly.LXFacade(isCHS: false, prefs: PrefMgr(store: InMemoryDefaultsStore()))
    let zhHans = LXAssembly.LXFacade(isCHS: true, prefs: PrefMgr(store: InMemoryDefaultsStore()))
    for text in ["驵", "飏", "甲驵乙", "飏起", "重庆", "岸𧇣\u{FFFD}"] {
      #expect(!zhHant.sengenCandidateSurfaceIsAllowed(text))
    }
    for text in ["錊", "駔", "颺", "后", "里", "干", "面", "重慶"] {
      #expect(zhHant.sengenCandidateSurfaceIsAllowed(text))
    }
    #expect(zhHans.sengenCandidateSurfaceIsAllowed("驵"))
    #expect(!zhHans.sengenCandidateSurfaceIsAllowed("\u{FFFD}"))
    zhHant.setOptions { $0.isCassetteEnabled = true }
    #expect(!zhHant.sengenCandidateSurfaceIsAllowed("飏"))
    #expect(!zhHant.sengenCandidateSurfaceIsAllowed("驵"))
    #expect(zhHant.sengenCandidateSurfaceIsAllowed("颺"))
    zhHans.setOptions { $0.isCassetteEnabled = true }
    #expect(zhHans.sengenCandidateSurfaceIsAllowed("驵"))
  }

  @Test("Traditional cassette cannot expose simplified forms through alternative suppliers")
  func traditionalCassetteCandidatesUseSharedSurfacePolicy() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("fixture.cin")
    let source = """
    %selkey 1234567890
    %keyname begin
    a Ａ
    %keyname end
    %chardef begin
    a 飏
    a 颺
    %chardef end
    %quick begin
    a 飏颺
    %quick end
    %quickphrases begin
    a 飏起
    a 颺起
    %quickphrases end
    %symboldef begin
    a 飏
    a 颺
    %symboldef end
    """ + "\n"
    try Data(source.utf8).write(to: file)
    let factory = FactoryDictionary()
    let cassetteOpened = factory.cassette.open(file.path)
    #expect(cassetteOpened)
    let trad = LXAssembly.LXFacade(isCHS: false, prefs: PrefMgr(store: InMemoryDefaultsStore()), factory: factory)
    let simp = LXAssembly.LXFacade(isCHS: true, prefs: PrefMgr(store: InMemoryDefaultsStore()), factory: factory)
    trad.setOptions { $0.isCassetteEnabled = true }
    simp.setOptions { $0.isCassetteEnabled = true }
    #expect(trad.unigramsFor(keyArray: ["a"]).map(\.current).contains("颺"))
    #expect(!trad.unigramsFor(keyArray: ["a"]).map(\.current).contains("飏"))
    #expect(trad.lxQuerier.cassetteQuickSets(for: "a", strategy: .configuredLookup) == "颺")
    #expect(trad.lxQuerier.cassetteQuickSets(for: "a", strategy: .exactMatch) == "颺")
    #expect(trad.lxQuerier.cassetteQuickSets(for: "a", strategy: .partialMatch) == "颺")
    #expect(trad.cassetteQuickPhrases(for: "a") == ["颺起"])
    #expect(trad.cassetteSymbolDataFor(key: "a") == ["颺"])
    #expect(simp.lxQuerier.cassetteQuickSets(for: "a", strategy: .configuredLookup) == "飏\t颺")
    #expect(simp.cassetteQuickPhrases(for: "a") == ["飏起", "颺起"])
  }

  #if os(macOS) && SENGEN_T1_R6_ASSETS
  @Test("R91 full singleton eligibility and assembled-candidate consistency",
    .enabled(if: ProcessInfo.processInfo.environment["SENGEN_R91_ASSET_DIR"] != nil &&
      ProcessInfo.processInfo.environment["SENGEN_FULL_CANDIDATE_AUDIT"] == "1"))
  func r91AllSingletonCandidateConsistency() throws {
    let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SENGEN_R91_ASSET_DIR"]))
    let factory = FactoryDictionary()
    try factory.connectSplit(
      language: Data(contentsOf: dir.appendingPathComponent("ChihaneLanguage.txtMap")),
      functional: Data(contentsOf: dir.appendingPathComponent("SengenFunctional.txtMap"))
    )
    let readings = factory.plainBopomofo.sortedKeys
    try #require(!readings.isEmpty)
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    let facade = LXAssembly.LXFacade(isCHS: false, prefs: prefs, factory: factory)
    for enabled in [false, true] {
      prefs.cns11643Enabled = enabled
      facade.syncPrefs()
      var queried = 0
      var supplied = 0
      var invalid = 0
      var inconsistent = 0
      var empty = 0
      for reading in readings {
        queried += 1
        let grams = facade.unigramsFor(keyArray: [reading]).filter(\.isUnigram)
        supplied += grams.count
        let illegal = grams.filter { !facade.sengenCandidateSurfaceIsAllowed($0.current) }
        invalid += illegal.count
        if !illegal.isEmpty {
          Issue.record("Ineligible candidates for \(reading), CNS=\(enabled): \(illegal.map(\.current))")
        }
        guard !grams.isEmpty else { empty += 1; continue }
        let assembler = SengenComposition.Assembler(gramQuerier: { facade.lxQuerier.grams(for: $0) })
        do {
          try assembler.insertKey(reading)
          let assembled = assembler.assemble().values.joined()
          let visible = assembler.fetchCandidates(at: 0, filter: .beginAt).map(\.pair.value)
          let valid = !assembled.isEmpty && visible.contains(assembled) &&
            facade.sengenCandidateSurfaceIsAllowed(assembled) &&
            visible.allSatisfy { facade.sengenCandidateSurfaceIsAllowed($0) }
          if !valid {
            inconsistent += 1
            Issue.record("Inconsistent route for \(reading), CNS=\(enabled): \(assembled)")
          }
        } catch {
          inconsistent += 1
          Issue.record("Cannot assemble \(reading), CNS=\(enabled): \(error)")
        }
      }
      print("R91 singleton audit: CNS=\(enabled), readings=\(queried), candidates=\(supplied), empty=\(empty), invalid=\(invalid), inconsistent=\(inconsistent)")
      #expect(supplied > 0)
      #expect(invalid == 0)
      #expect(inconsistent == 0)
    }
  }

  @Test("R91 actual assets: ㄗㄨˋ first visible candidate is eligible to assemble",
    .enabled(if: ProcessInfo.processInfo.environment["SENGEN_R91_ASSET_DIR"] != nil))
  func r91ZhuYinZu4VisibleFirst() throws {
    let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SENGEN_R91_ASSET_DIR"]))
    let factory = FactoryDictionary()
    try factory.connectSplit(
      language: Data(contentsOf: dir.appendingPathComponent("ChihaneLanguage.txtMap")),
      functional: Data(contentsOf: dir.appendingPathComponent("SengenFunctional.txtMap"))
    )
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    let facade = LXAssembly.LXFacade(isCHS: false, prefs: prefs, factory: factory)
    for enabled in [false, true] {
      prefs.cns11643Enabled = enabled
      facade.syncPrefs()
      let visible = facade.unigramsFor(keyArray: ["ㄗㄨˋ"]).filter(\.isUnigram).map(\.current)
      #expect(visible.first == "錊")
      #expect(visible.contains("駔"))
      #expect(!visible.contains("驵"))
      #expect(visible.allSatisfy { facade.sengenCandidateSurfaceIsAllowed($0) })
    }
  }
  #endif
}
