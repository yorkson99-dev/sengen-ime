// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

open class CandidateNode {
  // MARK: Lifecycle

  public init(name: String, members: [CandidateNode] = [], previous: CandidateNode? = nil) {
    self.name = name
    self.members = members
    members.forEach { $0.previous = self }
    self.previous = previous
  }

  public init(name: String, symbols: [String]) {
    self.name = name
    self.members = symbols.map { CandidateNode(name: $0, symbols: []) }
    members.forEach { $0.previous = self }
  }

  // MARK: Public

  public static var factoryRoot: CandidateNode {
    get { symbolResources.factoryRoot }
    set { symbolResources.factoryRoot = newValue }
  }

  public static var userSupplied: CandidateNode? {
    get { symbolResources.userSupplied }
    set { symbolResources.userSupplied = newValue }
  }

  /// Register the built-in tree without constructing any of its nodes.
  public static func registerFactoryRootLoader(_ loader: @escaping () -> CandidateNode) {
    symbolResources.registerFactoryRootLoader(loader)
  }

  /// Keep an empty custom file's existing built-in fallback lazy.
  public static func useFactoryRootForEmptyUserMenu() {
    symbolResources.useFactoryRootForEmptyUserMenu()
  }

  /// The caller schedules the read on the same owner actor as the menu.
  public static func beginUserMenuReload() -> UInt64 {
    symbolResources.beginUserMenuReload()
  }

  public static func completeUserMenuReload(url: URL, ticket: UInt64, name: String) {
    symbolResources.completeUserMenuReload(url: url, ticket: ticket, name: name)
  }

  public static var factoryRootLoadState: SengenDeferredResource<CandidateNode>.State {
    symbolResources.factoryRootLoadState
  }

  public static var root: CandidateNode {
    symbolResources.root(merge: !PrefMgr.sharedSansDidSetOps.replaceSymbolMenuNodeWithUserSuppliedData)
  }

  public var name: String
  public var members: [CandidateNode]
  public weak var previous: CandidateNode?

  // MARK: Private

  private static let symbolResources = SengenSymbolMenuResources()
}

/// Serial-owner state, separately constructible for tests without touching product globals.
final class SengenSymbolMenuResources {
  private let emptyFactoryRoot = CandidateNode(name: "/")
  private let factoryResource = SengenDeferredResource<CandidateNode>()
  private var factoryLoader: (() -> CandidateNode)?
  private var storedUserMenu: CandidateNode?
  private var usesFactoryForEmptyUserMenu = false
  private var userMenuGeneration: UInt64 = 0

  var factoryRoot: CandidateNode {
    get {
      if let value = factoryResource.value { return value }
      guard let factoryLoader else { return emptyFactoryRoot }
      return (try? factoryResource.resolve(using: factoryLoader)) ?? emptyFactoryRoot
    }
    set { factoryResource.replace(with: newValue) }
  }

  var userSupplied: CandidateNode? {
    get { usesFactoryForEmptyUserMenu ? factoryRoot : storedUserMenu }
    set {
      userMenuGeneration &+= 1
      usesFactoryForEmptyUserMenu = false
      storedUserMenu = newValue
    }
  }

  func registerFactoryRootLoader(_ loader: @escaping () -> CandidateNode) {
    guard factoryResource.state != .loading,
          factoryResource.value?.members.isEmpty != false else { return }
    factoryResource.invalidate()
    factoryLoader = loader
  }

  func useFactoryRootForEmptyUserMenu() {
    userMenuGeneration &+= 1
    storedUserMenu = nil
    usesFactoryForEmptyUserMenu = true
  }

  func beginUserMenuReload() -> UInt64 {
    userMenuGeneration &+= 1
    return userMenuGeneration
  }

  func completeUserMenuReload(url: URL, ticket: UInt64, name: String) {
    guard url.isFileURL, ticket == userMenuGeneration else { return }
    do {
      let lines = try String(contentsOfFile: url.path, encoding: .utf8).split(separator: "\n")
      var members = [CandidateNode]()
      for line in lines.lazy.filter({ !$0.isEmpty }) {
        let fields = line.split(separator: "=")
        switch fields.count {
        case 1: members.append(.init(name: String(fields[0])))
        case 2:
          members.append(.init(name: String(fields[0]), symbols: fields[1].map(\.description)))
        default: break
        }
      }
      if members.isEmpty {
        useFactoryRootForEmptyUserMenu()
      } else {
        userSupplied = .init(name: name, members: members)
      }
    } catch {
      userSupplied = nil
    }
  }

  var factoryRootLoadState: SengenDeferredResource<CandidateNode>.State {
    factoryResource.state
  }

  func root(merge: Bool) -> CandidateNode {
    guard let userSupplied else { return factoryRoot }
    guard merge else { return userSupplied }
    return CandidateNode(
      name: "/",
      members: factoryRoot.members + [userSupplied],
      previous: nil
    )
  }
}
