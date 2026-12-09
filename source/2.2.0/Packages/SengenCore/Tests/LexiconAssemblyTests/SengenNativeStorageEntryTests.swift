// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Testing
@testable import LexiconAssembly

@Suite(.serialized)
struct SengenNativeStorageEntryTests {
  private let key = "sengen-exact-v2:ㄓㄜˋ\tㄨㄢˇ\tㄊㄤ"

  @Test func nativeOpenSaveRestartAndClearKeepLegacySource() throws {
    let locator = InMemoryUserDataLocator()
    let url = URL(fileURLWithPath: "/sengen-native-entry-\(UUID().uuidString)/pom.json")
    let legacy = Data("[]".utf8)
    try locator.write(legacy, to: url)
    let split = LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: url)
    let now = Date().timeIntervalSince1970
    let facade = LXAssembly.LXFacade(locator: locator)
    #expect(facade.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(!facade.legacyPOMEnabled)
    #expect(locator.exists(at: split))
    facade.memorizeSengenPerception((key, "這碗湯"), timestamp: now - 1,
      shortLongSengen: false, saveCallback: {})
    facade.memorizeSengenPerception((key, "這碗湯"), timestamp: now,
      shortLongSengen: false, saveCallback: {})
    #expect(facade.saveNativeSengenMemory(toLegacyURL: url))
    #expect(try locator.read(at: url) == legacy)
    let reopened = LXAssembly.LXFacade(locator: locator)
    #expect(reopened.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(reopened.sengenPerceptor.exactCorrection(for: key, timestamp: now + 1) == "這碗湯")
    try reopened.clearNativeSengenMemory()
    let cleared = LXAssembly.LXFacade(locator: locator)
    #expect(cleared.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(cleared.sengenPerceptor.exactCorrection(for: key, timestamp: now + 2) == nil)
    #expect(try locator.read(at: url) == legacy)
  }

  @Test func migrationCopiesOnlyNativeRowsAndNeverRewritesSource() throws {
    let locator = InMemoryUserDataLocator()
    let url = URL(fileURLWithPath: "/sengen-native-migration-\(UUID().uuidString)/pom.json")
    let now = Date().timeIntervalSince1970
    let old = LXAssembly.LXPerceptor()
    old.memorizePerception((key, "這碗湯"), timestamp: now - 1, saveCallback: {})
    old.memorizePerception((key, "這碗湯"), timestamp: now, saveCallback: {})
    // Use a historical row from the same Codable format so exclusive
    // filtering in LXPerceptor cannot silently remove the fixture first.
    let json = #"{"k":"()&()&(ㄅㄚ,芭)","p":{"ovr":{"芭":{"cnt":2,"ts":\#(now)}}}}"#
    let legacyRow = try JSONDecoder().decode(LXAssembly.LXPerceptor.KeyPerceptionPair.self,
      from: Data(json.utf8))
    let source = try JSONEncoder().encode(old.getSavableData() + [legacyRow])
    try locator.write(source, to: url)
    let facade = LXAssembly.LXFacade(locator: locator)
    #expect(facade.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(facade.sengenPerceptor.getSavableData().map(\.key) == [key])
    #expect(facade.sengenPerceptor.exactCorrection(for: key, timestamp: now + 1) == "這碗湯")
    #expect(locator.exists(at: url.appendingPathExtension("before-sengen-memory-v1")))
    #expect(try locator.read(at: url) == source)
    try facade.clearNativeSengenMemory()
    let reopened = LXAssembly.LXFacade(locator: locator)
    #expect(reopened.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(reopened.sengenPerceptor.getSavableData().isEmpty)
    #expect(try locator.read(at: url) == source)
  }

  @Test func nativePathSwitchFlushesOriginalAndDoesNotImportIntoDestination() throws {
    let locator=InMemoryUserDataLocator()
    let root=URL(fileURLWithPath:"/sengen-switch-\(UUID().uuidString)")
    let a=root.appendingPathComponent("a.json"),b=root.appendingPathComponent("b.json")
    let legacy=Data("[]".utf8)
    try locator.write(legacy,to:a);try locator.write(legacy,to:b)
    let facade=LXAssembly.LXFacade(locator:locator)
    let now=Date().timeIntervalSince1970
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:a))
    facade.memorizeSengenPerception((key,"這碗湯"),timestamp:now-1,
      shortLongSengen:false,saveCallback:{})
    facade.memorizeSengenPerception((key,"這碗湯"),timestamp:now,
      shortLongSengen:false,saveCallback:{})
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:b))
    #expect(facade.exactCorrection(for:key,timestamp:now+1)==nil)
    #expect(!facade.saveSengenMemory(toURL:a))
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:a))
    #expect(facade.exactCorrection(for:key,timestamp:now+1)=="這碗湯")
    #expect(try locator.read(at:a)==legacy)
    #expect(try locator.read(at:b)==legacy)
    let corrupt=Data("invalid".utf8)
    try locator.write(corrupt,to:LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL:b))
    #expect(!facade.loadNativeSengenMemory(fromLegacyURL:b))
    #expect(facade.exactCorrection(for:key,timestamp:now+1)==nil)
    #expect(!facade.saveSengenMemory(toURL:b))
    #expect(try locator.read(at:LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL:b))==corrupt)
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:a))
    #expect(facade.exactCorrection(for:key,timestamp:now+1)=="這碗湯")
  }

  @Test func wholeContextKeepsGeneralFragmentForExactMissOrDecay() throws {
    let locator=InMemoryUserDataLocator()
    let url=URL(fileURLWithPath:"/sengen-whole-fallback-\(UUID().uuidString)/pom.json")
    let facade=LXAssembly.LXFacade(locator:locator)
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:url))
    facade.setOptions {$0.fetchSuggestionsFromPerceptionOverrideModel=true;$0.bypassUserPhrasesData=false}
    let keys=["ㄑㄩㄢˊ","ㄌㄧˋ"]
    let now=Date().timeIntervalSince1970
    let general="sengen-exact-v2:ㄑㄩㄢˊ\tㄌㄧˋ"
    let contextual="sengen-exact-v3:ㄑㄩㄢˊ\tㄌㄧˋ\n行使"
    facade.memorizeSengenPerception((general,"權利"),timestamp:now-1,shortLongSengen:false,saveCallback:{})
    facade.memorizeSengenPerception((general,"權利"),timestamp:now,shortLongSengen:false,saveCallback:{})
    facade.recordSengenVerifiedManualCorrection(key:contextual,payload:"權力",commitID:UUID(),timestamp:now)
    #expect(facade.sengenNativeExactMemory(readings:keys,precedingContext:"行使",timestamp:now+599) == .temporary("權力"))
    #expect(facade.sengenNativeExactMemory(readings:keys,precedingContext:"行使",timestamp:now+600) == .none)
    let fragments=facade.sengenNativeMemoryFragments(readings:keys,precedingContext:"行使",timestamp:now+900)
    #expect(fragments.contains{$0.contextual && $0.surface=="權力" && !$0.learned && $0.weight>0 && $0.weight<1})
    #expect(fragments.contains{!$0.contextual && $0.surface=="權利" && $0.learned})
    #expect(facade.sengenNativeExactMemory(readings:keys,precedingContext:"行使",timestamp:now+1800) == .learned("權利"))
  }

  @Test func contextualFragmentKeepsSameSpanGeneralFallback() throws {
    let locator=InMemoryUserDataLocator()
    let url=URL(fileURLWithPath:"/sengen-context-fallback-\(UUID().uuidString)/pom.json")
    let facade=LXAssembly.LXFacade(locator:locator)
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:url))
    facade.setOptions {$0.fetchSuggestionsFromPerceptionOverrideModel=true;$0.bypassUserPhrasesData=false}
    let keys=["ㄑㄩㄢˊ","ㄌㄧˋ","ㄈㄢˋ"]
    let now=Date().timeIntervalSince1970
    for (memory,surface) in [("sengen-exact-v2:ㄑㄩㄢˊ\tㄌㄧˋ","權利"),
      ("sengen-exact-v3:ㄑㄩㄢˊ\tㄌㄧˋ\n行使","權力")] {
      facade.memorizeSengenPerception((memory,surface),timestamp:now-1,shortLongSengen:false,saveCallback:{})
      facade.memorizeSengenPerception((memory,surface),timestamp:now,shortLongSengen:false,saveCallback:{})
    }
    let fragments=facade.sengenNativeMemoryFragments(readings:keys,precedingContext:"行使",timestamp:now+1)
    #expect(fragments.filter{$0.start==0 && $0.end==2}.count==2)
    #expect(fragments.contains{$0.contextual && $0.surface=="權力"})
    #expect(fragments.contains{!$0.contextual && $0.surface=="權利"})
    #expect(facade.sengenNativeMemoryFragments(readings:keys,precedingContext:"其他",timestamp:now+1)
      .filter{$0.start==0 && $0.end==2}.map(\.surface)==["權利"])
  }

  @Test func nativeCommitTokenIsTransientAndBoundToStore() throws {
    let locator=InMemoryUserDataLocator()
    let url=URL(fileURLWithPath:"/sengen-token-\(UUID().uuidString)/pom.json")
    let facade=LXAssembly.LXFacade(locator:locator)
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:url))
    facade.setOptions {$0.fetchSuggestionsFromPerceptionOverrideModel=true;$0.bypassUserPhrasesData=false}
    let now=Date().timeIntervalSince1970
    let id=UUID()
    let wrong=url.appendingPathExtension("wrong")
    #expect(facade.beginSengenCommit(id:id,timestamp:now,legacyURL:wrong)==nil)
    #expect(!facade.prepareNativeSengenManagement(atLegacyURL:wrong))
    #expect(throws:CocoaError.self) {try facade.clearNativeSengenMemory(atLegacyURL:wrong)}
    let token=try #require(facade.beginSengenCommit(id:id,timestamp:now,legacyURL:url))
    #expect(facade.beginSengenCommit(id:UUID(),timestamp:now,legacyURL:url)==nil)
    #expect(!facade.prepareNativeSengenManagement(atLegacyURL:url))
    #expect(throws:CocoaError.self) {try facade.clearNativeSengenMemory(atLegacyURL:url)}
    facade.recordSengenVerifiedManualCorrection(key:key,payload:"這碗湯",commitID:id,timestamp:now)
    try #require(facade.finishSengenCommit(token,changed:true))
    #expect(!facade.finishSengenCommit(token,changed:true))
    let token2=try #require(facade.beginSengenCommit(id:UUID(),timestamp:now,legacyURL:url))
    try #require(facade.loadNativeSengenMemory(fromLegacyURL:url))
    #expect(!facade.finishSengenCommit(token2,changed:true))
  }

  @Test func mismatchedDestinationAndCorruptNativeStoreFailClosed() throws {
    let locator = InMemoryUserDataLocator()
    let url = URL(fileURLWithPath: "/sengen-native-guard-\(UUID().uuidString)/pom.json")
    let other = url.deletingLastPathComponent().appendingPathComponent("other.json")
    let legacy = Data("[]".utf8)
    try locator.write(legacy, to: url)
    let facade = LXAssembly.LXFacade(locator: locator)
    #expect(facade.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(!facade.saveNativeSengenMemory(toLegacyURL: other))
    #expect(!locator.exists(at: other))
    #expect(!locator.exists(at: LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: other)))
    let split = LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL: url)
    let corrupt = Data("not a snapshot".utf8)
    try locator.write(corrupt, to: split)
    facade.invalidateNativeSengenStorage()
    #expect(!facade.loadNativeSengenMemory(fromLegacyURL: url))
    #expect(!facade.legacyPOMEnabled)
    #expect(!facade.saveNativeSengenMemory(toLegacyURL: url))
    #expect(try locator.read(at: split) == corrupt)
    #expect(try locator.read(at: url) == legacy)
  }
}
