// SPDX-License-Identifier: MulanPSL-2.0
#if SENGEN_STG_BUILD && SENGEN_STG_RUNTIME_TRIAL
import Darwin
import Foundation
import Shared

/// Fixed synthetic data in a fresh private directory. No runtime wiring.
@MainActor
enum SengenSTGRuntimeDataProbe {
  static func run(support: URL) -> Bool {
    let owned = SengenSTGStorage.dataRoot(under: support)
    let directory = owned.appendingPathComponent("runtime-fixture-" + UUID().uuidString, isDirectory: true)
    let fm = FileManager.default
    guard SengenSTGStorage.dataFailure(under: support) == nil,
          SengenSTGStorage.checkedPath(directory, under: support) else { return false }
    do {
      if !fm.fileExists(atPath: owned.path) {
        try fm.createDirectory(at: owned, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      }
      try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    } catch {
      print("STG_DATA fixture=BLOCKED")
      return false
    }
    let result = checkFixture(directory)
    do {
      guard SengenSTGStorage.checkedTree(directory) else { throw CocoaError(.fileWriteNoPermission) }
      try fm.removeItem(at: directory)
      print("STG_DATA cleanup=PASS")
    } catch {
      print("STG_DATA cleanup=BLOCKED")
      return false
    }
    return result
  }

  private static func checkFixture(_ directory: URL) -> Bool {
    let locator = DiskUserDataLocator()
    let legacyPrefs = FileManager.realHomeDir.appendingPathComponent(
      "Library/Preferences/dev.yorkson99.inputmethod.Sengen.plist"
    )
    let descriptor = open(legacyPrefs.path, O_RDONLY | O_NOFOLLOW)
    if descriptor >= 0 {
      close(descriptor)
      print("STG_DATA prod_read_open=UNEXPECTED_ACCESS")
      return false
    }
    let denied = errno == EACCES || errno == EPERM
    print("STG_DATA prod_read_open=\(denied ? "DENIED" : "UNCONFIRMED") errno=\(errno)")
    guard denied else { return false }
    do {
      let phrases = directory.appendingPathComponent("userdata-cht.txt")
      let content = Data("紫霷 ㄗˇ-ㄧㄤˊ -8\n".utf8)
      try locator.write(content, to: phrases)
      guard try locator.read(at: phrases) == content else { return false }
      let facade = LXAssembly.LXFacade(locator: locator)
      facade.loadUserPhrasesData(path: phrases.path, filterPath: nil, async: false)
      let readings = ["ㄗˇ", "ㄧㄤˊ"]
      guard facade.lxQuerier.grams(for: readings).contains(where: { $0.current == "紫霷" }) else {
        print("STG_DATA dictionary=FAIL")
        return false
      }
      print("STG_DATA dictionary=PASS")

      let memory = directory.appendingPathComponent("legacy-memory")
      let key = "sengen-exact-v2:ㄓㄜˋ\tㄨㄢˇ\tㄊㄤ"
      let time = Date().timeIntervalSince1970
      guard facade.loadNativeSengenMemory(fromLegacyURL: memory) else {
        print("STG_DATA memory_load=FAIL")
        return false
      }
      facade.recordSengenCorrection(key: key, payload: "這碗湯", timestamp: time - 1)
      facade.recordSengenCorrection(key: key, payload: "這碗湯", timestamp: time)
      let reopened = LXAssembly.LXFacade(locator: locator)
      guard facade.saveNativeSengenMemory(toLegacyURL: memory),
            reopened.loadNativeSengenMemory(fromLegacyURL: memory),
            reopened.rememberedCorrections().contains(where: { $0.text == "這碗湯" }) else {
        print("STG_DATA memory_roundtrip=FAIL")
        return false
      }
      print("STG_DATA memory_roundtrip=PASS")

      let corpora = directory.appendingPathComponent("Corpora", isDirectory: true)
      try SengenProfileLexicon.configure(directory: corpora, preferred: .general)
      let fixture = SengenProfileLexicon.Source(id: "s95-fixture", fingerprint: "s95-synthetic",
        terms: [.init(value: "紫霷", readings: readings, occurrences: 5, isProperName: true)], contexts: [])
      _ = try SengenProfileLexicon.importSource(fixture, into: .general)
      try SengenProfileLexicon.configure(directory: corpora, preferred: .general)
      guard SengenProfileLexicon.importedSources.contains(fixture),
            SengenProfileLexicon.unigrams(readings: readings).contains(where: { $0.current == "紫霷" }) else {
        print("STG_DATA corpus_roundtrip=FAIL")
        return false
      }
      print("STG_DATA corpus_roundtrip=PASS")
      return true
    } catch {
      print("STG_DATA fixture=FAIL cocoa=\((error as NSError).code)")
      return false
    }
  }
}
#endif
