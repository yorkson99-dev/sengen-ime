// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Shared
import Testing

struct SengenExperimentalFeaturesTests {
  @Test func retiredModelPreferenceDoesNotAffectAdjacentKey() throws {
    let name = "SengenExperimentalFeaturesTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let adjacent = SengenExperimentalFeatures.adjacentKey
    let retiredKey = "SengenMacBERTTrialEnabled"
    defaults.set(true, forKey: adjacent)
    #expect(SengenExperimentalFeatures.isEnabled(adjacent, defaults: defaults))
    defaults.set(false, forKey: adjacent)
    defaults.set(true, forKey: retiredKey)
    #expect(!SengenExperimentalFeatures.isEnabled(adjacent, defaults: defaults))
  }
}
