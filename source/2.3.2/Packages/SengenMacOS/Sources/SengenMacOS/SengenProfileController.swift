// Sengen IME — explicit per-user typing context selection.
// © 2026 川源文部院. SPDX-License-Identifier: MulanPSL-2.0

import Foundation
import Shared

@MainActor
enum SengenProfileController {
  typealias Profile = SengenProfileLexicon.Profile

  private static let settingKey = "SengenActiveCorpusProfile"

  static var savedProfile: Profile {
    guard let raw = UserDefaults.standard.string(forKey: settingKey),
          let result = Profile(rawValue: raw) else { return .general }
    return result
  }

  static var corpusDirectory: URL {
    LXMgr.appSupportURL
      .appendingPathComponent("Sengen/Corpora", isDirectory: true)
  }

  static func initialize() {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.checkedPath(corpusDirectory, under: LXMgr.appSupportURL) else {
        SengenProfileLexicon.invalidateConfiguration()
        return
      }
    #else
      guard LXMgr.permitsExternalDataURL(corpusDirectory) else {
        SengenProfileLexicon.invalidateConfiguration()
        return
      }
    #endif
    do {
      try SengenProfileLexicon.configure(
        directory: corpusDirectory,
        preferred: .general, unified: true
      )
    } catch {
      // Corrupted or redirected corpus files are never deleted silently.
      // Continue in the factory lexicon; do not compromise typing availability.
      vCLog("Sengen corpus configuration rejected: \(error.localizedDescription)")
    }
  }

  static func activate(_ profile: Profile, currentSession: InputSession? = nil) {
    SengenProfileLexicon.activate(profile)
    UserDefaults.standard.set(profile.rawValue, forKey: settingKey)
    // The active composition may have its own Homa query cache. Refresh the
    // current one; other sessions refresh naturally on the next new composition.
    _ = currentSession?.inputHandler?.updateUnigramData()
  }
}
