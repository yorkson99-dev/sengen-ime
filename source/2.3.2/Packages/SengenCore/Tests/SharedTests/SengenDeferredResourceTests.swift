import Testing
@testable import Shared

@MainActor
@Suite(.serialized)
struct SengenDeferredResourceTests {
  enum FixtureError: Error { case unavailable }

  @Test func initialStateAndSingleLoad() throws {
    let slot = SengenDeferredResource<Int>()
    var calls = 0
    #expect(slot.state == .unloaded)
    #expect(slot.value == nil)
    for _ in 0..<3 {
      let value = try slot.resolve { calls += 1; return 42 }
      #expect(value == 42)
    }
    #expect(calls == 1)
    #expect(slot.state == .ready)
  }

  @Test func failedLoadCanRetry() throws {
    let slot = SengenDeferredResource<Int>()
    #expect(throws: FixtureError.self) { try slot.resolve { throw FixtureError.unavailable } }
    #expect(slot.state == .failed)
    #expect(slot.value == nil)
    #expect(try slot.resolve { 5 } == 5)
  }

  @Test func reentryCannotPublishPartialValue() throws {
    let slot = SengenDeferredResource<Int>()
    let result = try slot.resolve {
      #expect(slot.state == .loading)
      #expect(slot.value == nil)
      #expect(throws: SengenDeferredResource<Int>.LoadError.reentrant) { try slot.resolve { 99 } }
      return 8
    }
    #expect(result == 8)
    #expect(slot.value == 8)
  }

  @Test func invalidatedWorkCannotPublish() throws {
    let slot = SengenDeferredResource<Int>()
    #expect(throws: SengenDeferredResource<Int>.LoadError.invalidated) {
      try slot.resolve { slot.invalidate(); return 1 }
    }
    #expect(slot.state == .unloaded)
    #expect(slot.value == nil)
    #expect(try slot.resolve { 2 } == 2)
  }

  @Test func newerReplacementWins() {
    let slot = SengenDeferredResource<Int>()
    #expect(throws: SengenDeferredResource<Int>.LoadError.invalidated) {
      try slot.resolve { slot.replace(with: 9); return 1 }
    }
    #expect(slot.value == 9)
    #expect(slot.state == .ready)
  }

  @Test func explicitReleaseAllowsRebuild() throws {
    let slot = SengenDeferredResource<Int>()
    #expect(try slot.resolve { 1 } == 1)
    slot.invalidate()
    #expect(slot.value == nil)
    #expect(try slot.resolve { 2 } == 2)
  }

  @Test func symbolFactoryIsLazyAndCustomReplacementDoesNotLoadIt() {
    let resources = SengenSymbolMenuResources()
    var calls = 0
    resources.registerFactoryRootLoader {
      calls += 1
      return .init(name: "/", symbols: ["甲", "乙"])
    }
    #expect(resources.factoryRootLoadState == .unloaded)
    #expect(calls == 0)
    resources.registerFactoryRootLoader {
      calls += 1
      return .init(name: "/", symbols: ["甲", "乙"])
    }
    let custom = CandidateNode(name: "custom", symbols: ["丙"])
    resources.userSupplied = custom
    #expect(resources.root(merge: false) === custom)
    #expect(calls == 0)
    resources.useFactoryRootForEmptyUserMenu()
    #expect(calls == 0)
    let root = resources.root(merge: false)
    #expect(root.members.map(\.name) == ["甲", "乙"])
    #expect(root.members.allSatisfy { $0.previous === root })
    #expect(resources.root(merge: false) === root)
    #expect(calls == 1)
    resources.userSupplied = custom
    #expect(resources.root(merge: true).members.map(\.name) == ["甲", "乙", "custom"])
    resources.registerFactoryRootLoader { calls += 1; return .init(name: "unexpected") }
    #expect(resources.root(merge: false) === custom)
    #expect(calls == 1)
  }

  @Test func absentCustomFileAndExplicitReplacement() {
    let resources = SengenSymbolMenuResources()
    var calls = 0
    resources.registerFactoryRootLoader { calls += 1; return .init(name: "/", symbols: ["甲"]) }
    resources.useFactoryRootForEmptyUserMenu()
    resources.userSupplied = nil // missing/unreadable custom file clears fallback
    #expect(calls == 0)
    let root = resources.root(merge: true)
    #expect(root.members.map(\.name) == ["甲"])
    #expect(calls == 1)
    let replacement = CandidateNode(name: "/", symbols: ["乙"])
    resources.factoryRoot = replacement
    #expect(resources.root(merge: false) === replacement)
    #expect(calls == 1)
  }
}
