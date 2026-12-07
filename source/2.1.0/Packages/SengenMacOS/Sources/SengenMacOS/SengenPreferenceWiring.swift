// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation

// MARK: - Sengen runtime preference callbacks

enum SengenPreferenceWiring {
  static func wireUp() {
    PrefMgr.shared.didAskForSyncingLMPrefs = {
      if PrefMgr.shared.phraseReplacementEnabled {
        LXMgr.loadUserPhraseReplacement()
      }
      if PrefMgr.shared.associatedPhrasesEnabled {
        LXMgr.loadUserAssociatesData()
      }
      LXMgr.syncLMPrefs()
    }
    PrefMgr.shared.didAskForSyncingShiftKeyDetectorPrefs = {
      SessionUI.shared.resyncShiftKeyUpCheckerSettings()
    }
  }
}
