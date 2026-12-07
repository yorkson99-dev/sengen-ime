// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

public enum SengenRememberedWordSettings {
  public static let showLabelKey = "SengenShowRememberedWordLabel"
  public static let limitConfirmationKey = "SengenLimitLongMemoryConfirmationToThirtyMinutes"
  public static let cleanupEnabledKey = "SengenCleanUnusedRememberedWords"
  public static let cleanupDaysKey = "SengenUnusedRememberedWordCleanupDays"
  public static let defaultCleanupDays = 3
  public static let allowedCleanupDays = 1...30

  /// Inactivity is measured from the later of learning and last confirmed
  /// use. Never delete a pending memory or a row with invalid timestamps.
  public static func isInactive(learnedAt: Double?, lastUsedAt: Double?,
    now: Double, days: Int) -> Bool {
    guard allowedCleanupDays.contains(days), now.isFinite,
      let learnedAt, learnedAt.isFinite, now >= learnedAt else { return false }
    if let lastUsedAt {
      guard lastUsedAt.isFinite, lastUsedAt >= learnedAt, now >= lastUsedAt else { return false }
    }
    let age = now - (lastUsedAt ?? learnedAt)
    return age.isFinite && age >= Double(days) * 86_400
  }

  public static func showsLabel(defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: showLabelKey) == nil || defaults.bool(forKey: showLabelKey)
  }

  /// No new preference for days: the existing cleanup policy supplies the cap.
  public static func manualConfirmationSeconds(defaults: UserDefaults = .standard) -> Double {
    if defaults.object(forKey: limitConfirmationKey) == nil || defaults.bool(forKey: limitConfirmationKey) {
      return 1_800
    }
    let days = defaults.bool(forKey: cleanupEnabledKey) ? cleanupDays(defaults: defaults) : 1
    return Double(days) * 86_400
  }

  public static func cleanupDays(defaults: UserDefaults = .standard) -> Int {
    let days = defaults.integer(forKey: cleanupDaysKey)
    return allowedCleanupDays.contains(days) ? days : defaultCleanupDays
  }
}
