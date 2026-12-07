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
