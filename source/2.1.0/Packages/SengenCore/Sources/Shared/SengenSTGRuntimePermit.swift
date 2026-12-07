// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

#if SENGEN_STG_BUILD && SENGEN_STG_RUNTIME_TRIAL
/// A deliberate local test gate, not an authentication or sandbox boundary.
public enum SengenSTGRuntimePermit {
  nonisolated public static let filename = "SengenSTG-RuntimePermit.json"
  nonisolated private struct Permit: Decodable {
    let schema: String
    let bundleID: String
    let build: String
    let nonce: String
    let issued: Int64
    let expires: Int64
  }

  nonisolated public static func validate(_ data: Data, build: String, now: Int64) -> Bool {
    guard data.count <= 4096, now >= 0,
          let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          Set(raw.keys) == Set(["schema", "bundleID", "build", "nonce", "issued", "expires"]),
          let permit = try? JSONDecoder().decode(Permit.self, from: data),
          permit.schema == "sengen.stg.runtime.permit.v1",
          permit.bundleID == "dev.yorkson99.inputmethod.SengenSTG",
          permit.build == build, !build.isEmpty,
          let nonce = UUID(uuidString: permit.nonce), nonce.uuidString.lowercased() == permit.nonce,
          permit.issued >= 0, permit.issued <= now, now < permit.expires,
          permit.expires - permit.issued <= 900 else { return false }
    return true
  }

  nonisolated public static func allowsStartup(realHome: URL, bundle: URL, executable: URL?,
                                               support: URL, observedLibrary: URL?, build: String, args: [String], now: Int64) -> Bool {
    guard args.isEmpty, realHome.isFileURL, bundle.isFileURL, let executable, executable.isFileURL else { return false }
    let expected = realHome.standardizedFileURL.resolvingSymlinksInPath()
      .appendingPathComponent("Library/Input Methods/Sengen STG.app", isDirectory: true)
    guard bundle.standardizedFileURL.path == expected.path,
          expected.resolvingSymlinksInPath().path == expected.path,
          executable.standardizedFileURL.path == expected.appendingPathComponent("Contents/MacOS/SengenSTG").path,
          executable.resolvingSymlinksInPath().path == executable.standardizedFileURL.path,
          SengenSTGStorage.checkedSupport(realHome: realHome, observedSupport: support) != nil,
          SengenSTGStorage.dataFailure(under: support) == nil,
          SengenSTGStorage.preferencesFailure(under: support, observedLibrary: observedLibrary) == nil else { return false }
    let dataRoot = SengenSTGStorage.dataRoot(under: support)
    let permit = dataRoot.appendingPathComponent(filename)
    guard SengenSTGStorage.checkedPath(permit, under: dataRoot, allowMissing: false),
          let attrs = try? FileManager.default.attributesOfItem(atPath: permit.path),
          attrs[.type] as? FileAttributeType == .typeRegular,
          (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600,
          (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
          let size = (attrs[.size] as? NSNumber)?.intValue, size > 0, size <= 4096,
          let data = try? Data(contentsOf: permit), data.count == size else { return false }
    return validate(data, build: build, now: now)
  }
}
#endif
