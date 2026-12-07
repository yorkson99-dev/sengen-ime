import Foundation
import Testing
@testable import Shared

@MainActor
@Suite(.serialized)
struct SengenSymbolMenuFileTests {
  private func withFiles(_ body: (URL, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory.appendingPathComponent("old.txt"), directory.appendingPathComponent("new.txt"))
  }

  @Test func realFileParsingPreservesOrderAndGraphemes() throws {
    try withFiles { file, _ in
      try "單項\n分類=甲👨‍👩‍👧‍👦乙\n多=段=略過\n尾=\n\n".write(to: file, atomically: true, encoding: .utf8)
      let resources = SengenSymbolMenuResources()
      var calls = 0
      resources.registerFactoryRootLoader { calls += 1; return .init(name: "/", symbols: ["原"]) }
      let ticket = resources.beginUserMenuReload()
      resources.completeUserMenuReload(url: file, ticket: ticket, name: "自訂")
      #expect(calls == 0)
      let root = resources.root(merge: false)
      #expect(root.name == "自訂")
      #expect(root.members.map(\.name) == ["單項", "分類", "尾"])
      #expect(root.members[1].members.map(\.name) == ["甲", "👨‍👩‍👧‍👦", "乙"])
      #expect(root.members[1].members.allSatisfy { $0.previous === root.members[1] })
      #expect(resources.root(merge: true).members.map(\.name) == ["原", "自訂"])
      #expect(calls == 1)
    }
  }

  @Test func emptyFileFallbackIsLazy() throws {
    try withFiles { file, _ in
      try "\n==\n甲=乙=丙\n".write(to: file, atomically: true, encoding: .utf8)
      let resources = SengenSymbolMenuResources()
      var calls = 0
      resources.registerFactoryRootLoader { calls += 1; return .init(name: "/", symbols: ["原"]) }
      let ticket = resources.beginUserMenuReload()
      resources.completeUserMenuReload(url: file, ticket: ticket, name: "自訂")
      #expect(calls == 0)
      #expect(resources.factoryRootLoadState == .unloaded)
      #expect(resources.root(merge: false).members.map(\.name) == ["原"])
      #expect(calls == 1)
    }
  }

  @Test func newerRequestWinsAndDuplicateCompletionIsIgnored() throws {
    try withFiles { old, new in
      try "舊".write(to: old, atomically: true, encoding: .utf8)
      try "新".write(to: new, atomically: true, encoding: .utf8)
      let resources = SengenSymbolMenuResources()
      let first = resources.beginUserMenuReload()
      let second = resources.beginUserMenuReload()
      resources.completeUserMenuReload(url: old, ticket: first, name: "自訂")
      #expect(resources.userSupplied == nil)
      resources.completeUserMenuReload(url: new, ticket: second, name: "自訂")
      resources.completeUserMenuReload(url: old, ticket: first, name: "自訂")
      resources.completeUserMenuReload(url: old, ticket: second, name: "自訂")
      #expect(resources.root(merge: false).members.map(\.name) == ["新"])
    }
  }

  @Test func missingAndInvalidUTF8ClearCustomMenuWithoutFactoryLoad() throws {
    try withFiles { file, invalid in
      try Data([0xFF, 0xFE, 0xFF]).write(to: invalid)
      let resources = SengenSymbolMenuResources()
      var calls = 0
      resources.registerFactoryRootLoader { calls += 1; return .init(name: "/", symbols: ["原"]) }
      for url in [file, invalid] {
        resources.userSupplied = .init(name: "自訂", symbols: ["甲"])
        let ticket = resources.beginUserMenuReload()
        resources.completeUserMenuReload(url: url, ticket: ticket, name: "自訂")
        #expect(resources.userSupplied == nil)
        #expect(calls == 0)
      }
      #expect(resources.root(merge: false).members.map(\.name) == ["原"])
      #expect(calls == 1)
    }
  }

  @Test func explicitUserMenuReplacementInvalidatesPendingRead() throws {
    try withFiles { file, _ in
      try "舊".write(to: file, atomically: true, encoding: .utf8)
      let resources = SengenSymbolMenuResources()
      let ticket = resources.beginUserMenuReload()
      let replacement = CandidateNode(name: "自訂", symbols: ["新"])
      resources.userSupplied = replacement
      resources.completeUserMenuReload(url: file, ticket: ticket, name: "自訂")
      #expect(resources.root(merge: false) === replacement)
    }
  }
}
