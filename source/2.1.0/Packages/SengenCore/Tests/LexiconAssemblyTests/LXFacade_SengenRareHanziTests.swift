// Original lexicon API © The vChewing Project (LGPL-3.0-or-later).
// Sengen regression tests © 2026 川源文部院.
// SPDX-License-Identifier: LGPL-3.0-or-later

import LXAssemblyMaterials4Tests
import Testing
import Shared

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
}
