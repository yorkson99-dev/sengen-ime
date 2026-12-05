// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

public enum SengenExperimentalFeatures {
  public static let adjacentKey = "SengenAdjacentKeyCorrectionEnabled"
  /// Explicit research opt-in; existing P1 remains default until S8.7-E.
  public static let shortLongMemoryKey = "SengenShortLongMemoryTrialEnabled"

  public static func isEnabled(_ feature: String, defaults: UserDefaults = .standard) -> Bool {
    #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
    if feature == shortLongMemoryKey { return true }
    #endif
    return defaults.bool(forKey: feature)
  }
}
