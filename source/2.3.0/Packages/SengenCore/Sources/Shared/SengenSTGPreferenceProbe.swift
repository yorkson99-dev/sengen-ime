// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

#if SENGEN_STG_BUILD
/// Synthetic reserved-key probe only; no user preference values are exported.
public enum SengenSTGPreferenceProbe {
  public enum Action: String { case write, read, cleanup, absent }
  nonisolated public static func parse(_ args: [String]) -> (Action, String)? {
    guard args.count == 3, args[0] == "--verify-stg-preferences",
          let action = Action(rawValue: args[1]), let nonce = UUID(uuidString: args[2]),
          nonce.uuidString.lowercased() == args[2] else { return nil }
    return (action, args[2])
  }

  nonisolated public static func perform(_ action: Action, nonce: String, defaults: UserDefaults, domain: String) -> Bool {
    let key = "SengenSTGIsolationProbeV1"
    func current() -> Any? { defaults.persistentDomain(forName: domain)?[key] }
    switch action {
    case .write:
      guard current() == nil else { return false }
      defaults.set(nonce, forKey: key)
      return defaults.synchronize() && (current() as? String) == nonce
    case .read:
      return (current() as? String) == nonce
    case .cleanup:
      guard (current() as? String) == nonce else { return false }
      defaults.removeObject(forKey: key)
      return defaults.synchronize() && current() == nil
    case .absent:
      return current() == nil
    }
  }
}
#endif
