import Foundation
import Shared
import Testing

struct SengenRememberedWordSettingsTests {
  @Test func inactivityUsesLastConfirmedUseAndNeverPending() {
    let learned=1_800_000_000.0, day=86_400.0
    for days in [1,3,14,30] {
      let age=Double(days)*day
      #expect(!SengenRememberedWordSettings.isInactive(learnedAt: learned,lastUsedAt:nil,now:learned+age-1,days:days))
      #expect(SengenRememberedWordSettings.isInactive(learnedAt: learned,lastUsedAt:nil,now:learned+age,days:days))
      let used=learned+2*day
      #expect(!SengenRememberedWordSettings.isInactive(learnedAt: learned,lastUsedAt:used,now:used+age-1,days:days))
      #expect(SengenRememberedWordSettings.isInactive(learnedAt: learned,lastUsedAt:used,now:used+age,days:days))
    }
    #expect(!SengenRememberedWordSettings.isInactive(learnedAt:nil,lastUsedAt:nil,now:learned+day,days:1))
    #expect(!SengenRememberedWordSettings.isInactive(learnedAt:learned,lastUsedAt:learned-1,now:learned+day,days:1))
    #expect(!SengenRememberedWordSettings.isInactive(learnedAt:learned,lastUsedAt:learned+day,now:learned,days:1))
    #expect(!SengenRememberedWordSettings.isInactive(learnedAt:learned,lastUsedAt:.nan,now:learned+day,days:1))
    #expect(!SengenRememberedWordSettings.isInactive(learnedAt:learned,lastUsedAt:nil,now:.infinity,days:1))
    #expect(!SengenRememberedWordSettings.isInactive(learnedAt:learned,lastUsedAt:nil,now:learned+day,days:0))
  }

  @Test func manualConfirmationWindowFollowsCleanupPolicy() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = SengenRememberedWordSettings.self
    #expect(settings.manualConfirmationSeconds(defaults: defaults) == 1800)
    defaults.set(false, forKey: settings.limitConfirmationKey)
    #expect(settings.manualConfirmationSeconds(defaults: defaults) == 86400)
    defaults.set(true, forKey: settings.cleanupEnabledKey)
    #expect(settings.manualConfirmationSeconds(defaults: defaults) == 259200)
    for days in [1, 3, 30] {
      defaults.set(days, forKey: settings.cleanupDaysKey)
      #expect(settings.manualConfirmationSeconds(defaults: defaults) == Double(days) * 86400)
    }
    defaults.set(31, forKey: settings.cleanupDaysKey)
    #expect(settings.manualConfirmationSeconds(defaults: defaults) == 259200)
    defaults.set(false, forKey: settings.cleanupEnabledKey)
    #expect(settings.manualConfirmationSeconds(defaults: defaults) == 86400)
    defaults.set(true, forKey: settings.limitConfirmationKey)
    #expect(settings.manualConfirmationSeconds(defaults: defaults) == 1800)
  }

  @Test func rememberedWordDefaultsAndOverrides() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(SengenRememberedWordSettings.showsLabel(defaults: defaults))
    #expect(SengenRememberedWordSettings.cleanupDays(defaults: defaults) == 3)
    defaults.set(false, forKey: SengenRememberedWordSettings.showLabelKey)
    defaults.set(14, forKey: SengenRememberedWordSettings.cleanupDaysKey)
    #expect(!SengenRememberedWordSettings.showsLabel(defaults: defaults))
    #expect(SengenRememberedWordSettings.cleanupDays(defaults: defaults) == 14)
    for days in [1, 30] {
      defaults.set(days, forKey: SengenRememberedWordSettings.cleanupDaysKey)
      #expect(SengenRememberedWordSettings.cleanupDays(defaults: defaults) == days)
    }
    defaults.set(31, forKey: SengenRememberedWordSettings.cleanupDaysKey)
    #expect(SengenRememberedWordSettings.cleanupDays(defaults: defaults) == 3)
    defaults.set(0, forKey: SengenRememberedWordSettings.cleanupDaysKey)
    #expect(SengenRememberedWordSettings.cleanupDays(defaults: defaults) == 3)
  }
}
