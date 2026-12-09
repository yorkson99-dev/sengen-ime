// (c) 2026 Sengen IME contributors.
// SPDX-License-Identifier: LGPL-3.0-or-later

/// Synchronous, owner-actor resource slot. Never call a heavy loader on the key path.
/// Caller owns serialization (Shared is MainActor-isolated in the product).
public final class SengenDeferredResource<Value> {
  public enum State: Equatable {
    case unloaded, loading, ready, failed
  }

  public enum LoadError: Error, Equatable {
    case reentrant, invalidated
  }

  public private(set) var state: State = .unloaded
  public private(set) var value: Value?
  private var generation: UInt64 = 0

  public init() {}

  public func resolve(using loader: () throws -> Value) throws -> Value {
    if state == .ready, let value { return value }
    guard state != .loading else { throw LoadError.reentrant }
    let ticket = generation
    state = .loading
    do {
      let loaded = try loader()
      guard generation == ticket else { throw LoadError.invalidated }
      value = loaded
      state = .ready
      return loaded
    } catch {
      if generation == ticket {
        value = nil
        state = .failed
      }
      throw error
    }
  }

  public func replace(with value: Value) {
    generation &+= 1
    self.value = value
    state = .ready
  }

  /// Caller must establish that the resource is rebuildable and not in use.
  public func invalidate() {
    generation &+= 1
    value = nil
    state = .unloaded
  }
}
