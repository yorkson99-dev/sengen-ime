// SPDX-License-Identifier: MulanPSL-2.0
import Foundation
import Testing
@testable import SengenMacOS

@Suite(.serialized)
struct SengenP1RetirementTests {
  @MainActor
  @Test("P1: fresh installations split memory and disable legacy POM by default")
  func defaultPolicy() throws {
    let suite = "Sengen-P1-Defaults-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let policy = LXMgr.sengenMemoryPolicy(defaults: defaults)
    #expect(policy.separate)
    #expect(!policy.enableLegacy)
  }

  @MainActor
  @Test("Native retirement: old overrides cannot restore POM")
  func overrides() throws {
    let suite = "Sengen-P1-Overrides-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "SengenDisableLegacyPOM")
    #expect(!LXMgr.sengenMemoryPolicy(defaults: defaults).enableLegacy)
    defaults.set(false, forKey: "SengenSeparateMemoryStorage")
    #expect(LXMgr.sengenMemoryPolicy(defaults: defaults).separate)
    defaults.set(true, forKey: "SengenDisableLegacyPOM")
    #expect(!LXMgr.sengenMemoryPolicy(defaults: defaults).enableLegacy)
  }
}

extension SengenP1RetirementTests {
  @MainActor
  @Test func lexiconRollbackRestoresContentsAndOriginalAbsence() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let existing = root.appendingPathComponent("native")
    let missing = root.appendingPathComponent("native.journal")
    let other = root.appendingPathComponent("lexicon-not-yet-created")
    let originals = Data("original".utf8)
    try originals.write(to: existing)
    var reloaded = false
    var invalidated = false
    #expect(throws: CocoaError.self) {
      try SengenLexiconManagement.withLexiconBackup(files: [existing, missing, other],
        at: root.appendingPathComponent("backup"), reload: { reloaded = true },
        invalidate: { invalidated = true }) {
        try Data().write(to: existing)
        try Data().write(to: missing)
        throw CocoaError(.fileWriteUnknown)
      }
    }
    #expect(try Data(contentsOf: existing) == originals)
    #expect(!FileManager.default.fileExists(atPath: missing.path))
    #expect(!FileManager.default.fileExists(atPath: other.path))
    #expect(reloaded && !invalidated)
  }

  @MainActor
  @Test func lexiconRollbackReloadFailureIsNotReportedAsRestored() throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:root)}
    let file=root.appendingPathComponent("native"),data=Data("original".utf8)
    try data.write(to:file)
    var invalidated=false
    do {
      try SengenLexiconManagement.withLexiconBackup(files:[file],
        at:root.appendingPathComponent("backup"),
        reload:{throw CocoaError(.fileReadCorruptFile)},invalidate:{invalidated=true}) {
          try Data().write(to:file)
          throw CocoaError(.fileWriteUnknown)
        }
      Issue.record("Expected the reload failure")
    } catch {
      #expect((error as NSError).domain=="SengenLexicon")
      #expect((error as NSError).code==3)
    }
    #expect(invalidated)
    #expect(try Data(contentsOf:file)==data)
  }

  @MainActor
  @Test func lexiconBackupRefusesDanglingSymlinkBeforeMutation() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let link = root.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("absent"))
    var mutated = false
    #expect(throws: CocoaError.self) {
      try SengenLexiconManagement.withLexiconBackup(files: [link],
        at: root.appendingPathComponent("backup"), reload: {}, invalidate: {}) { mutated = true }
    }
    #expect(!mutated)
  }
}
