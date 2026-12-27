// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenComposition
import Shared
import Testing

@testable import LexiconAssembly
import SengenPersonalization
import LXAssemblyMaterials4Tests

@Suite(.serialized)
struct LXFacadeTests {
  @Test func associatesEditsKeepExistingPersistenceAndDoNotChangePeer() throws {
    let store = InMemoryUserDataLocator()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let source = root.appendingPathComponent("associated.txt")
    let peerSource = root.appendingPathComponent("peer.txt")
    let facade = LXAssembly.LXFacade(isCHS: false, pomDataURL: root, locator: store)
    let peer = LXAssembly.LXFacade(isCHS: true, pomDataURL: root, locator: store)
    let pair = SengenComposition.CandidatePair(keyArray: ["ㄐㄧㄚˇ"], value: "甲")
    let original = Data("甲 舊\n".utf8)
    let peerBytes = Data("甲 別\n".utf8)
    try store.write(original, to: source)
    try store.write(peerBytes, to: peerSource)
    facade.asyncLoadingUserData = false
    peer.asyncLoadingUserData = false
    facade.loadUserAssociatesData(path: source.path)
    peer.loadUserAssociatesData(path: peerSource.path)

    facade.replaceData(textData: "甲 草稿\n", for: .theAssociates, save: false)
    #expect(facade.associatedPhrasesFor(pair: pair) == ["草稿"])
    #expect(try store.read(at: source) == original)
    facade.replaceData(textData: "甲 新詞\n", for: .theAssociates, save: true)
    #expect(facade.associatedPhrasesFor(pair: pair) == ["新詞"])
    #expect(try store.read(at: source) != original)
    facade.loadUserAssociatesData(path: source.path)
    #expect(facade.associatedPhrasesFor(pair: pair) == ["新詞"])
    #expect(peer.associatedPhrasesFor(pair: pair) == ["別"])
    #expect(try store.read(at: peerSource) == peerBytes)
  }

  @Test(arguments: ["", "# reserved\n"])
  func loadedEmptyAssociatesWaitForExplicitReload(contents: String) throws {
    let store = InMemoryUserDataLocator()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let source = url.appendingPathComponent("associates.txt")
    let facade = LXAssembly.LXFacade(isCHS: false, pomDataURL: url, locator: store)
    let peer = LXAssembly.LXFacade(isCHS: true, pomDataURL: url, locator: InMemoryUserDataLocator())
    let pair = SengenComposition.CandidatePair(keyArray: ["ㄐㄧㄚˇ"], value: "甲")
    let originalLoader = LXAssembly.LXFacade.associatesLazyLoader
    var loads = 0
    defer { LXAssembly.LXFacade.associatesLazyLoader = originalLoader }
    LXAssembly.LXFacade.associatesLazyLoader = {
      loads += 1
      facade.loadUserAssociatesData(path: source.path)
    }

    // Missing still retries, so a new file is visible without changing monitor policy.
    facade.ensureAssociatesLoaded()
    #expect(loads == 1)
    try store.write(Data(contents.utf8), to: source)
    facade.ensureAssociatesLoaded()
    facade.ensureAssociatesLoaded()
    #expect(loads == 2)
    #expect(facade.associatedPhrasesFor(pair: pair).isEmpty)
    #expect(peer.lxAssociates.filePath == nil)

    // External change is not swallowed by caching a successfully read empty result.
    let newContents = "甲 乙 丙\n"
    try store.write(Data(newContents.utf8), to: source)
    facade.asyncLoadingUserData = false
    facade.loadUserAssociatesData(path: source.path)
    facade.ensureAssociatesLoaded()
    #expect(loads == 2)
    #expect(facade.associatedPhrasesFor(pair: pair) == ["乙", "丙"])
    #expect(peer.associatedPhrasesFor(pair: pair).isEmpty)

    try store.remove(at: source)
    facade.loadUserAssociatesData(path: source.path)
    facade.ensureAssociatesLoaded()
    #expect(loads == 3)
    #expect(facade.associatedPhrasesFor(pair: pair).isEmpty)
  }

  @Test("R6-E: admitted rare readings remain distinct from normal readings and complete words")
  func admittedRareReadingsDoNotLearnOrRecall() throws {
    let locator=InMemoryUserDataLocator()
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let facade=LXAssembly.LXFacade(isCHS:false,pomDataURL:url,locator:locator)
    facade.loadPOMData(separateSengenMemory:true,enableLegacyPOM:false)
    facade.setOptions {$0.fetchSuggestionsFromPerceptionOverrideModel=true;$0.bypassUserPhrasesData=false}
    let now=Date().timeIntervalSince1970
    let rare=["ㄌㄨㄣˊ"],normal=["ㄌㄨㄣˋ"],whole=["ㄌㄨㄣˊ","ㄩˇ"]
    let rareKey=try #require(SengenShortLongMemoryPolicy.shortChoiceKey(reading:rare[0]))
    let normalKey=try #require(SengenShortLongMemoryPolicy.shortChoiceKey(reading:normal[0]))
    let wholeKey=try #require(SengenShortLongMemoryPolicy.exactKey(readings:whole,precedingContext:nil))
    #expect(!facade.sengenAllowsAutomaticLearning(readings:rare,surface:"論"))
    #expect(facade.sengenAllowsAutomaticLearning(readings:normal,surface:"論"))
    #expect(facade.sengenAllowsAutomaticLearning(readings:rare,surface:"倫"))
    #expect(facade.sengenAllowsAutomaticLearning(readings:whole,surface:"論語"))
    #expect(facade.sengenAllowsAutomaticLearning(readings:["ㄧㄤˊ"],surface:"霷"))
    // R6-A exclusion is a separate contract, not a second learning blacklist.
    #expect(!facade.sengenAllowsAutomaticLearning(readings:["ㄉㄞˋ"],surface:"大"))
    #expect(facade.sengenAllowsAutomaticLearning(readings:["ㄉㄚˋ"],surface:"大"))
    #expect(facade.sengenAllowsAutomaticLearning(readings:["ㄊㄞˋ"],surface:"大"))
    #expect(facade.sengenAllowsAutomaticLearning(readings:["ㄑㄧㄡ"],surface:"\u{FACE}"))
    #expect(!facade.sengenAllowsAutomaticLearning(readings:["ㄑㄧㄡ"],surface:"龜"))
    for offset in 0..<3 {
      facade.recordSengenCorrection(key:rareKey,payload:"論",timestamp:now+Double(offset),shortLong:true)
      facade.recordSengenConfirmedUsage(readings:rare,text:"論",timestamp:now+Double(offset))
    }
    #expect(facade.sengenPerceptor.shortSengenCorrection(for:rareKey,timestamp:now+3)==nil)
    #expect(facade.sengenPerceptor.confirmedUsage(readings:rare,timestamp:now+3).isEmpty)
    facade.recordSengenCorrection(key:normalKey,payload:"論",timestamp:now+3,shortLong:true)
    facade.recordSengenCorrection(key:wholeKey,payload:"論語",timestamp:now+3,shortLong:true)
    facade.recordSengenConfirmedUsage(readings:rare,text:"倫",timestamp:now+3)
    #expect(facade.shortSengenCorrection(for:normalKey,timestamp:now+4)=="論")
    #expect(facade.shortSengenCorrection(for:wholeKey,timestamp:now+4)=="論語")
    #expect(facade.confirmedUsage(readings:rare,timestamp:now+4)["倫"] != nil)
    // Simulate records made before R6-E, bypassing the new facade guards.
    facade.sengenPerceptor.memorizePerception((rareKey,"論"),timestamp:now+5,shortLongSengen:true,saveCallback:{})
    facade.sengenPerceptor.memorizePerception(("sengen-usage-v1:ㄌㄨㄣˊ","論"),timestamp:now+5,saveCallback:{})
    #expect(facade.sengenPerceptor.shortSengenCorrection(for:rareKey,timestamp:now+6)=="論")
    #expect(facade.sengenPerceptor.confirmedUsage(readings:rare,timestamp:now+6)["論"] != nil)
    #expect(facade.shortSengenCorrection(for:rareKey,timestamp:now+6)==nil)
    #expect(facade.confirmedUsage(readings:rare,timestamp:now+6)["論"]==nil)
    #expect(facade.sengenNativeShortChoices(readings:rare,timestamp:now+6).isEmpty)
    #expect(facade.sengenNativeMemoryFragments(readings:rare,precedingContext:nil,timestamp:now+605).isEmpty)
    #expect(facade.sengenNativeShortChoices(readings:normal,timestamp:now+6)[0]=="論")
  }

  @Test("Sengen: technical word remains reachable from bundled Taiwan vocabulary")
  func technicalGeneralizationCandidateIsReachable() {
    let facade=LXAssembly.LXFacade(isCHS:false,pomDataURL:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),locator:InMemoryUserDataLocator())
    let readings=["ㄈㄢˋ","ㄏㄨㄚˋ"]
    #expect(facade.hasUnigramsForFast(keyArray:readings))
    #expect(facade.unigramsFor(keyArray:readings).contains { $0.current == "泛化" })
  }

  @Test func negativeManagementDeletesOnlyDisplayedEventAndSurvivesReopen() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let locator=InMemoryUserDataLocator()
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let facade=LXAssembly.LXFacade(pomDataURL:url,locator:locator)
    facade.loadPOMData(separateSengenMemory:true,enableLegacyPOM:false)
    facade.setOptions {$0.fetchSuggestionsFromPerceptionOverrideModel=true;$0.bypassUserPhrasesData=false}
    let now=Date().timeIntervalSince1970-5
    let readings=["ㄑㄩㄢˊ","ㄌㄧˋ"]
    let first=try #require(R.capture(readings:readings,rejected:"權力",selected:"權利",
      precedingContext:"保障人民",start:0,wasExplicit:false))
    let other=try #require(R.capture(readings:readings,rejected:"權利",selected:"權力",
      precedingContext:"行使",start:0,wasExplicit:false))
    #expect(facade.recordSengenVerifiedRejection(first,commitID:UUID(),timestamp:now))
    #expect(facade.recordSengenVerifiedRejection(other,commitID:UUID(),timestamp:now))
    let stale=try #require(facade.activeSengenRejectionRecords(timestamp:now).first{$0.text=="權力"})
    #expect(facade.recordSengenVerifiedRejection(first,commitID:UUID(),timestamp:now+1))
    #expect(facade.forgetSengenRejection(stale,timestamp:now+2) == .stale)
    let fresh=try #require(facade.activeSengenRejectionRecords(timestamp:now+2).first{$0.text=="權力"})
    #expect(fresh.context=="保障人民")
    #expect(fresh.readings=="ㄑㄩㄢˊ-ㄌㄧˋ")
    #expect(facade.forgetSengenRejection(fresh,timestamp:now+2) == .deleted)
    #expect(facade.activeSengenRejectionRecords(timestamp:now+2).map(\.text)==["權利"])
    let reopened=LXAssembly.LXFacade(pomDataURL:url,locator:locator)
    #expect(reopened.loadNativeSengenMemory(fromLegacyURL:url))
    #expect(reopened.activeSengenRejectionRecords(timestamp:now+2).map(\.text)==["權利"])
    #expect(reopened.activeSengenRejectionRecords(timestamp:now+1800).isEmpty)
    #expect(reopened.rememberedCorrections().isEmpty)
  }

  @Test("Native reset preserves retired source and prevents remigration")
  func nativeResetKeepsMigrationMarker() throws {
    let locator=InMemoryUserDataLocator()
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let split=LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL:url)
    let key="sengen-exact-v2:ㄑㄩㄢˊ\tㄌㄧˋ"
    let now=Date().timeIntervalSince1970
    // Create a legacy-format migration fixture without relying on legacy
    // learning, which is intentionally disabled in the exclusive build.
    let seed=LXAssembly.LXPerceptor(locator:locator)
    seed.memorizePerception((key,"權利"),timestamp:now,saveCallback:{})
    seed.memorizePerception((key,"權利"),timestamp:now+1,saveCallback:{})
    let original=try JSONEncoder().encode(seed.getSavableData())
    try locator.write(original,to:url)
    let facade=LXAssembly.LXFacade(pomDataURL:url,locator:locator)
    facade.loadPOMData(separateSengenMemory:true,enableLegacyPOM:false)
    #expect(facade.exactCorrection(for:key,timestamp:now+2)=="權利")
    try facade.clearNativeSengenMemory()
    #expect(try locator.read(at:url)==original)
    #expect(locator.exists(at:split))
    #expect(!locator.exists(at:split.appendingPathExtension("journal")))
    #expect(facade.exactCorrection(for:key,timestamp:now+2)==nil)
    let restarted=LXAssembly.LXFacade(pomDataURL:url,locator:locator)
    restarted.loadPOMData(separateSengenMemory:true,enableLegacyPOM:false)
    #expect(restarted.exactCorrection(for:key,timestamp:now+2)==nil)
    #expect(try locator.read(at:url)==original)
  }

  @Test("Sengen: learned candidates are gated by the preference and deletion")
  func testSengenP1RememberedCandidates() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
      try? FileManager.default.removeItem(at: url)
      let split = LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: url)
      try? FileManager.default.removeItem(at: split)
      try? FileManager.default.removeItem(at: split.appendingPathExtension("journal"))
    }
    let facade = LXAssembly.LXFacade(isCHS: false, pomDataURL: url, locator: DiskUserDataLocator())
    let readings = ["ㄨㄟˊ", "ㄓㄨˋ", "ㄧㄣ"]
    let key = "sengen-exact-v2:" + readings.joined(separator: "\t")
    let payload = "唯注音"
    let now = Date().timeIntervalSince1970 - 10
    facade.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    facade.recordSengenCorrection(key: key, payload: payload, timestamp: now)
    #expect(facade.rememberedCorrections().isEmpty)
    #expect(facade.rememberedCandidateGrams(readings: readings).isEmpty)
    #expect(facade.saveSengenMemory(toURL: url))
    facade.recordSengenCorrection(key: key, payload: payload, timestamp: now + 1)
    #expect(facade.saveSengenMemory(toURL: url))
    let fresh = LXAssembly.LXFacade(isCHS: false, pomDataURL: url, locator: DiskUserDataLocator())
    fresh.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(fresh.rememberedCorrections().map(\.text) == ["唯注音"])
    #expect(fresh.unigramsFor(keyArray: readings).contains { $0.current == "唯注音" })
    #expect(facade.hasUnigramsForFast(keyArray: readings))
    #expect(facade.unigramsFor(keyArray: readings).contains { $0.current == "唯注音" })
    fresh.setOptions { $0.fetchSuggestionsFromPerceptionOverrideModel = false }
    #expect(!fresh.unigramsFor(keyArray: readings).contains { $0.current == payload })
    fresh.setOptions { $0.fetchSuggestionsFromPerceptionOverrideModel = true }
    fresh.forgetRememberedCorrection(key: key, saveCallback: {})
    #expect(fresh.rememberedCorrections().isEmpty)
    #expect(!fresh.unigramsFor(keyArray: readings).contains { $0.current == payload })
    #expect(fresh.saveSengenMemory(toURL: url))
    let afterDeletion = LXAssembly.LXFacade(isCHS: false, pomDataURL: url, locator: DiskUserDataLocator())
    afterDeletion.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(afterDeletion.exactCorrection(for: key, timestamp: now + 1) == nil)
    #expect(afterDeletion.rememberedCorrections().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: url.path))
  }


  @Test("Sengen P1-C: malformed legacy journals are retained")
  func testSengenP1SplitLeavesMalformedJournal() throws {
    let locator = InMemoryUserDataLocator()
    let legacy = URL(fileURLWithPath: "/Sengen-corrupt.dat")
    let journal = legacy.appendingPathExtension("journal")
    let original = Data("invalid journal".utf8)
    try locator.write(original, to: journal)
    let facade = LXAssembly.LXFacade(pomDataURL: legacy, locator: locator)
    facade.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(!facade.legacyPOMEnabled)
    #expect(!locator.exists(at: LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: legacy)))
    #expect(!facade.savePOMData())
    #expect(try locator.read(at: journal) == original)
  }

  @Test("Sengen P1-D: empty installation creates a separate store without legacy POM")
  func testSengenP1FreshMemoryStore() throws {
    let locator = InMemoryUserDataLocator()
    let legacy = URL(fileURLWithPath: "/Sengen-fresh.dat")
    let split = LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: legacy)
    let facade = LXAssembly.LXFacade(pomDataURL: legacy, locator: locator)
    facade.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(!facade.legacyPOMEnabled)
    #expect(locator.exists(at: split))
    #expect(!locator.exists(at: legacy))
    let key = "sengen-exact-v2:ㄓㄜˋ\tㄨㄢˇ"
    let now = Date().timeIntervalSince1970
    facade.recordSengenCorrection(key: key, payload: "這晚", timestamp: now)
    facade.recordSengenCorrection(key: key, payload: "這晚", timestamp: now + 1)
    #expect(facade.savePOMData(toURL: legacy))
    #expect(!locator.exists(at: legacy))
    let reopened = LXAssembly.LXFacade(pomDataURL: legacy, locator: locator)
    reopened.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(!reopened.legacyPOMEnabled)
    #expect(reopened.exactCorrection(for: key, timestamp: now + 2) == "這晚")
  }

  @Test("Sengen P1-D: corrupt split never rewrites legacy recovery files")
  func testSengenP1CorruptSplitPreservesOldData() throws {
    let locator = InMemoryUserDataLocator()
    let legacy = URL(fileURLWithPath: "/Sengen-corrupt-split.dat")
    let split = LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: legacy)
    let original = Data("[ ]".utf8)
    try locator.write(original, to: legacy)
    let corrupt = Data("invalid split data".utf8)
    try locator.write(corrupt, to: split)

    let retired = LXAssembly.LXFacade(pomDataURL: legacy, locator: locator)
    retired.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(!retired.legacyPOMEnabled)
    #expect(!retired.savePOMData(toURL: legacy))
    #expect(try locator.read(at: legacy) == original)
    #expect(try locator.read(at: split) == corrupt)
  }

  @Test("Sengen P1-D: valid separate memory is usable when old journal is corrupt")
  func testSengenP1RetiredLegacyReadOnly() throws {
    let locator = InMemoryUserDataLocator()
    let legacy = URL(fileURLWithPath: "/Sengen-retired-corrupt-journal.dat")
    let key = "sengen-exact-v2:ㄑㄩㄢˊ\tㄌㄧˋ"
    let now = Date().timeIntervalSince1970
    let original = LXAssembly.LXPerceptor(locator: locator)
    original.memorizePerception((key, "權利"), timestamp: now, saveCallback: {})
    original.memorizePerception((key, "權利"), timestamp: now + 1, saveCallback: {})
    try locator.write(JSONEncoder().encode(original.getSavableData()), to: legacy)
    let firstSplit = LXAssembly.LXFacade(pomDataURL: legacy, locator: locator)
    firstSplit.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(!firstSplit.legacyPOMEnabled)
    let corruptJournal = Data("broken journal".utf8)
    let journal = legacy.appendingPathExtension("journal")
    try locator.write(corruptJournal, to: journal)

    let reopened = LXAssembly.LXFacade(pomDataURL: legacy, locator: locator)
    reopened.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    #expect(!reopened.legacyPOMEnabled)
    #expect(reopened.exactCorrection(for: key, timestamp: now + 2) == "權利")
    #expect(try locator.read(at: journal) == corruptJournal)
    reopened.recordSengenConfirmedUsage(readings: ["ㄑㄩㄢˊ"], text: "權", timestamp: now + 2)
    #expect(reopened.savePOMData(toURL: legacy))
    #expect(try locator.read(at: journal) == corruptJournal)
  }

  @Test("Sengen P1: scheduled cleanup only removes old unused learned words")
  func testSengenP1ScheduledCleanup() throws {
    let suite = "SengenP1Cleanup-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(3, forKey: SengenRememberedWordSettings.cleanupDaysKey)
    let facade = LXAssembly.LXFacade(isCHS: false)
    facade.setOptions { $0.fetchSuggestionsFromPerceptionOverrideModel = true }
    let now = Date().timeIntervalSince1970
    let old = now - 4 * 86_400
    let entries = [
      (readings: ["ㄧˇ", "ㄕㄤˋ"], text: "已上", learned: old),
      (readings: ["ㄧˇ", "ㄒㄧㄚˋ"], text: "已下", learned: old),
      (readings: ["ㄧˇ", "ㄐㄧㄥ"], text: "已經", learned: now - 86_400),
    ]
    for (readings, text, learned) in entries {
      let key = "sengen-exact-v2:" + readings.joined(separator: "\t")
      facade.recordSengenCorrection(key: key, payload: text, timestamp: learned - 1)
      facade.recordSengenCorrection(key: key, payload: text, timestamp: learned)
    }
    let used = entries[1]
    facade.updateRememberedWordUsage(text: used.text, readings: used.readings, timestamp: now, saveCallback: {})
    #expect(facade.rememberedCorrections().first { $0.text == used.text }?.frequency == 1)
    #expect(!facade.cleanUnusedRememberedWords(timestamp: now, defaults: defaults))
    #expect(facade.rememberedCorrections().count == 3)

    defaults.set(true, forKey: SengenRememberedWordSettings.cleanupEnabledKey)
    #expect(facade.cleanUnusedRememberedWords(timestamp: now, defaults: defaults))
    #expect(Set(facade.rememberedCorrections().map(\.text)) == Set(["已下", "已經"]))
    #expect(!facade.cleanUnusedRememberedWords(timestamp: now + 60, defaults: defaults))
  }

  @Test("Sengen: protect the exact user phrase and its reading, not factory homophones")
  func testSengenExactUserPhrase() {
    let instance = LXAssembly.LXFacade(isCHS: false)
    instance.lxUserPhrases.replaceData(textData: "紀頤 ㄐㄧˋ-ㄧˊ -1.0")
    #expect(instance.containsSengenUserPhrase((["ㄐㄧˋ", "ㄧˊ"], "紀頤")))
    #expect(!instance.containsSengenUserPhrase((["ㄐㄧˋ", "ㄧˊ"], "祭儀")))
    #expect(!instance.containsSengenUserPhrase((["ㄐㄧˇ", "ㄧˊ"], "紀頤")))
  }

  @Test
  func testReplaceDataSavesToCorrectStore() {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let lxFacade = LXAssembly.LXFacade()
    let sample = "foo bar\n"

    lxFacade.replaceData(textData: sample, for: .thePhrases, save: true)
    #expect(lxFacade.retrieveData(from: .thePhrases).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theFilter, save: true)
    #expect(lxFacade.retrieveData(from: .theFilter).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theReplacements, save: true)
    #expect(lxFacade.retrieveData(from: .theReplacements).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theAssociates, save: true)
    #expect(lxFacade.retrieveData(from: .theAssociates).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theSymbols, save: true)
    #expect(lxFacade.retrieveData(from: .theSymbols).contains("foo bar"))
  }

  @Test
  func testAssociatedCandidateFacadePreservesExpansionAndDedupOrder() {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let lxFacade = LXAssembly.LXFacade()
    lxFacade.replaceData(
      textData: """
      (ㄉㄢˋ-ㄍㄠ,蛋糕) 起司蛋糕 泡芙
      蛋糕 泡芙 布丁
      糕 布丁 年糕
      """,
      for: .theAssociates,
      save: false
    )

    let pair = SengenComposition.CandidatePair(keyArray: ["ㄉㄢˋ", "ㄍㄠ"], value: "蛋糕")
    let expectedValues = ["起司蛋糕", "泡芙", "布丁", "年糕"]

    #expect(lxFacade.lxQuerier.associatedCandidates(forPairs: [pair]).map(\.value) == ["起司蛋糕", "泡芙", "布丁"])

    let expanded = lxFacade.lxQuerier.associatedCandidates(forPair: pair)
    #expect(expanded.map(\.value) == expectedValues)
    #expect(expanded.allSatisfy { $0.keyArray == [""] })
  }

  @Test
  func testCleanupInputTokenHashMapRemovesToTargetSize() {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    // Create 3500 dummy hashes
    instance.inputTokenHashesArray = Set((0 ..< 3_500).map { $0 })
    // Trigger cleanup via a simple unigram query
    _ = instance.unigramsFor(keyArray: ["ㄎㄜ"])
    #expect(instance.inputTokenHashesArray.isEmpty)
  }

  @Test
  func testQueryUserAddedKanjiByAPI() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    let testSingleCharUnigramSymbol = "・"
    let testReading = "ㄌㄧㄣ"
    let testReadingArray = [testReading]
    instance.insertTemporaryData(
      unigram: .init(
        keyArray: testReadingArray,
        value: testSingleCharUnigramSymbol
      ),
      isFiltering: false
    )
    do {
      let subQueried1 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: false
      ).map(\.current)
      #expect(subQueried1.contains(testSingleCharUnigramSymbol))
    }
    do {
      let subQueried2 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: true
      ).map(\.current)
      #expect(subQueried2.contains(testSingleCharUnigramSymbol))
    }
    do {
      let queried = instance.unigramsFor(keyArray: testReadingArray)
      let queriedValues = queried.map(\.current)
      #expect(queriedValues.contains(testSingleCharUnigramSymbol))
    }
  }

  @Test
  func testQueryUserAddedKanjiByRawString() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    let testSingleCharUnigramSymbol = "・"
    let testReading = "ㄌㄧㄣ"
    let testReadingArray = [testReading]
    let hdr = LXAssembly.LXConsolidator.kPragmaHeader
    let rawStr = "\(hdr)\n\(testSingleCharUnigramSymbol) \(testReading)\n"
    instance.lxUserPhrases.replaceData(textData: rawStr)
    do {
      let subQueried1 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: false
      ).map(\.current)
      #expect(subQueried1.contains(testSingleCharUnigramSymbol))
    }
    do {
      let subQueried2 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: true
      ).map(\.current)
      #expect(subQueried2.contains(testSingleCharUnigramSymbol))
    }
    do {
      let queried = instance.unigramsFor(keyArray: testReadingArray)
      let queriedValues = queried.map(\.current)
      #expect(queriedValues.contains(testSingleCharUnigramSymbol))
    }
  }

  @Test
  func testLXPlainBPMFDataQuery() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance1 = LXAssembly.LXFacade(isCHS: false).setOptions { config in
      config.isSCPCEnabled = true
    }
    var liu2 = instance1.unigramsFor(keyArray: ["ㄌㄧㄡˊ"]).map(\.current).prefix(3)
    var bao3 = instance1.unigramsFor(keyArray: ["ㄅㄠˇ"]).map(\.current).prefix(3)
    var jie2 = instance1.unigramsFor(keyArray: ["ㄐㄧㄝˊ"]).map(\.current).prefix(3)
    #expect(liu2 == ["劉", "流", "留"])
    #expect(bao3 == ["保", "寶", "飽"])
    #expect(jie2 == ["節", "潔", "傑"])
    let instance2 = LXAssembly.LXFacade(isCHS: true).setOptions { config in
      config.isSCPCEnabled = true
    }
    liu2 = instance2.unigramsFor(keyArray: ["ㄌㄧㄡˊ"]).map(\.current).prefix(3)
    bao3 = instance2.unigramsFor(keyArray: ["ㄅㄠˇ"]).map(\.current).prefix(3)
    jie2 = instance2.unigramsFor(keyArray: ["ㄐㄧㄝˊ"]).map(\.current).prefix(3)
    #expect(liu2 == ["刘", "流", "留"])
    #expect(bao3 == ["保", "宝", "饱"])
    #expect(jie2 == ["节", "洁", "杰"])
  }

  @Test
  func testETenDOSSequenceLookupStrategySeparatesConfiguredExactAndPartial() {
    let instance = LXAssembly.LXFacade(isCHS: false)
    let reading = "ㄅ"

    let exact = instance.lxQuerier.supplementalValues(for: reading, strategy: .exactMatch)
    let partial = instance.lxQuerier.supplementalValues(for: reading, strategy: .partialMatch)

    #expect(instance.lxQuerier.supplementalValues(for: reading, strategy: .configuredLookup) == exact)
    #expect(!exact.isEmpty)
    #expect(Set(partial).isSuperset(of: Set(exact)))
    #expect(partial.count > exact.count)

    _ = instance.setOptions { config in
      config.partialMatchEnabled = true
    }

    #expect(instance.lxQuerier.supplementalValues(for: reading, strategy: .configuredLookup) == partial)
  }

  @Test
  func testCassetteQuickSetLookupStrategyPreservesConfiguredBackendDefault() {
    let originalAsyncLoading = LXAssembly.LXFacade.asyncLoadingUserData
    LXAssembly.LXFacade.asyncLoadingUserData = false
    defer {
      LXAssembly.LXFacade.asyncLoadingUserData = originalAsyncLoading
      LXAssembly.LXFacade.lxCassette.clear()
    }

    func fetchQuickSetValues(
      from instance: LXAssembly.LXFacade,
      key: String,
      strategy: LXAssembly.LXFacade.SupplementalLookupStrategy
    )
      -> [String] {
      instance.lxQuerier.cassetteQuickSets(for: key, strategy: strategy)?
        .split(separator: "\t")
        .map(\.description) ?? []
    }

    guard let exactFixturePath = LXATestsData.getCINPath4Tests("cassette_exact_quick", ext: "cin") else {
      Issue.record("無法存取用以測試的資料。當前嘗試存取的檔案：cassette_exact_quick.cin")
      return
    }

    LXAssembly.LXFacade.loadCassetteData(path: exactFixturePath)
    let instance = LXAssembly.LXFacade()
    let exactFixtureExact = fetchQuickSetValues(from: instance, key: "a", strategy: .exactMatch)
    let exactFixtureConfigured = fetchQuickSetValues(from: instance, key: "a", strategy: .configuredLookup)
    let exactFixturePartial = fetchQuickSetValues(from: instance, key: "a", strategy: .partialMatch)

    #expect(exactFixtureConfigured == exactFixtureExact)
    #expect(exactFixtureExact == ["工"])
    #expect(exactFixturePartial.contains("式"))
    #expect(Set(exactFixturePartial).isSuperset(of: Set(exactFixtureExact)))

    guard let partialFixturePath = LXATestsData.getCINPath4Tests("cassette_partial_quick", ext: "cin") else {
      Issue.record("無法存取用以測試的資料。當前嘗試存取的檔案：cassette_partial_quick.cin")
      return
    }

    LXAssembly.LXFacade.loadCassetteData(path: partialFixturePath)
    let partialFixtureExact = fetchQuickSetValues(from: instance, key: "a", strategy: .exactMatch)
    let partialFixtureConfigured = fetchQuickSetValues(from: instance, key: "a", strategy: .configuredLookup)
    let partialFixturePartial = fetchQuickSetValues(from: instance, key: "a", strategy: .partialMatch)

    #expect(partialFixtureExact == ["工"])
    #expect(partialFixtureConfigured == partialFixturePartial)
    #expect(partialFixturePartial == ["工", "式", "芯"])
  }

  @Test
  func testUserPhrasePartialMatchViaLXQuerier() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    instance.lxUserPhrases.replaceData(textData: """
    年終 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0
    年糕 ㄋㄧㄢˊ-ㄍㄠ -4.0
    年 ㄋㄧㄢˊ -5.0
    """)

    // Exact match without partialMatchEnabled
    let exact = instance.lxQuerier.grams(for: [.singleKey("ㄋㄧㄢˊ")])
    #expect(exact.map(\.current).contains("年"))
    #expect(!exact.map(\.current).contains("年終"))
    #expect(!exact.map(\.current).contains("年糕"))

    // Enable partial match
    _ = instance.setOptions { config in
      config.partialMatchEnabled = true
    }

    let partial = instance.lxQuerier.grams(for: [.singleKey("ㄋㄧㄢˊ")])
    let partialValues = partial.map(\.current)
    #expect(partialValues.contains("年"))
    #expect(partialValues.contains("年終"))
    #expect(partialValues.contains("年糕"))

    // Verify keyArray is correct for partial match results
    let nianZhong = partial.first { $0.current == "年終" }
    #expect(nianZhong?.keyArray == ["ㄋㄧㄢˊ", "ㄓㄨㄥ"])
  }

  @Test
  func testUserPhrasePartialMatchRespectsSingleCharCap() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)

    instance.lxUserPhrases.replaceData(textData: """
    年終 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0
    年 ㄋㄧㄢˊ -1.0
    """)

    _ = instance.setOptions { config in
      config.partialMatchEnabled = true
    }

    let partial = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: true)
    let nian = partial.first { $0.current == "年" }
    let nianZhong = partial.first { $0.current == "年終" }

    // Single-char user phrase should be capped near factory top score
    #expect(nian != nil)
    // Multi-char partial match should retain original score
    #expect(nianZhong != nil)
    #expect(nianZhong?.probability == -3.0)
  }

  @Test
  func testPartialAndExactQueriesDoNotShareCacheEntry() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    instance.lxUserPhrases.replaceData(textData: """
    年終 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0
    年 ㄋㄧㄢˊ -5.0
    """)

    _ = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: false)
    let partialAfterExact = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: true)
    #expect(partialAfterExact.map(\.current).contains("年終"))

    _ = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: true)
    let exactAfterPartial = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: false)
    #expect(!exactAfterPartial.map(\.current).contains("年終"))
  }

  /// 臨時資料插入（就地加詞的即時生效機制）必須使**所有**查詢快取失效，
  /// 含替代讀音路徑以完整鍵陣列雜湊值定址、無法以 keyChain 枚舉的條目。
  ///
  /// 否則：同一讀音若在插入之前已被查過一次，插入後的熱重載會拿到過時結果——
  /// 就地加詞便無法在當前組字器內生效。
  @Test
  func testTemporaryDataInsertionInvalidatesAllQueryCaches() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    let singleReading: [SengenComposition.PossibleKey] = [.singleKey("ㄋㄧㄢˊ"), .singleKey("ㄓㄨㄥ")]
    let alternativeReading: [SengenComposition.PossibleKey] = [
      .multipleKeys(["ㄋㄧㄢˊ", "ㄋㄧㄢˇ"]), .singleKey("ㄓㄨㄥ"),
    ]
    // 先各查一輪，把兩種查詢路徑的快取條目都坐實。
    for keyArray in [singleReading, alternativeReading] {
      let before = instance.unigramsFor(keyArray: keyArray, partiallyMatch: false).map(\.current)
      #expect(!before.contains("花枝丸"))
    }

    instance.insertTemporaryData(
      unigram: .init(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], value: "花枝丸", score: 0),
      isFiltering: false
    )

    for keyArray in [singleReading, alternativeReading] {
      let after = instance.unigramsFor(keyArray: keyArray, partiallyMatch: false).map(\.current)
      #expect(after.contains("花枝丸"), "插入臨時資料後，既有快取一律失效、查詢應立刻含新詞。")
    }
  }

  /// 非同步重載不得在新資料就緒之前清空既有資料：
  /// 「舊資料已清空、新資料尚未讀入」的空窗期若被就地加詞觸發的組字器熱重載撞上，
  /// 組字器就會被重建成既沒有使用者詞語、也沒有臨時資料的狀態。
  /// 另：`filterPath` 為 nil 時不得動 `lxFiltered`（本次不重新載入濾除表）。
  @Test
  func testAsyncUserPhrasesReloadKeepsStoreUntilReplacementLands() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    instance.lxUserPhrases.replaceData(textData: "花枝丸 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0\n")
    instance.lxFiltered.replaceData(textData: "年終 ㄋㄧㄢˊ-ㄓㄨㄥ\n")
    let fetched = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], partiallyMatch: false)
      .map(\.current)
    #expect(fetched.contains("花枝丸"))
    #expect(!fetched.contains("年終"), "前提：濾除表已攔下「年終」")

    // 非同步重載（目標檔案不存在）：空窗期內既有的片語與濾除表都必須留著。
    instance.loadUserPhrasesData(path: "/nonexistent-vchewing-p226", filterPath: nil, async: true)
    let duringWindow = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], partiallyMatch: false)
      .map(\.current)
    #expect(duringWindow.contains("花枝丸"), "非同步重載的空窗期內，舊資料不應被提前清空。")
    #expect(!duringWindow.contains("年終"), "`filterPath` 為 nil 時，濾除表不應被清空。")

    // 同步載入（目標檔案不存在）：依既有語義不保留舊資料。
    instance.loadUserPhrasesData(path: "/nonexistent-vchewing-p226", filterPath: nil, async: false)
    let afterSyncLoad = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], partiallyMatch: false)
      .map(\.current)
    #expect(!afterSyncLoad.contains("花枝丸"), "同步載入時，新檔案不可讀即不保留舊資料。")
  }
}

nonisolated private struct JournalRemovalFailureLocator: UserDataLocator {
  let base = InMemoryUserDataLocator()
  let blockedJournal: URL
  var isBackedByFileSystem: Bool { false }
  func exists(at url: URL) -> Bool { base.exists(at: url) }
  func read(at url: URL) throws -> Data { try base.read(at: url) }
  func write(_ data: Data, to url: URL) throws { try base.write(data, to: url) }
  func append(_ data: Data, to url: URL) throws { try base.append(data, to: url) }
  func remove(at url: URL) throws {
    if url == blockedJournal { throw CocoaError(.fileWriteNoPermission) }
    try base.remove(at: url)
  }
  func byteSize(at url: URL) -> UInt64? { base.byteSize(at: url) }
}

extension LXFacadeTests {
  @Test func nativeClearRollsBackWhenJournalCannotBeRemoved() throws {
    let legacy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let split = LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: legacy)
    let journal = split.appendingPathExtension("journal")
    let locator = JournalRemovalFailureLocator(blockedJournal: journal)
    let facade = LXAssembly.LXFacade(pomDataURL: legacy, locator: locator)
    facade.loadPOMData(separateSengenMemory: true, enableLegacyPOM: false)
    let original = Data("[ ]".utf8)
    try locator.write(original, to: split)
    try locator.write(Data(), to: journal)
    #expect(throws: CocoaError.self) { try facade.clearNativeSengenMemory() }
    #expect(try locator.read(at: split) == original)
    #expect(locator.exists(at: journal))
    #expect(!facade.saveSengenMemory(toURL: legacy))
    #expect(!facade.legacyPOMEnabled)
  }
}
