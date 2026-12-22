// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

#if SENGEN_STG_BUILD && SENGEN_STG_RUNTIME_TRIAL
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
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
// R48: one host process, one case, one runtime nonce. This is a local research
// gate, not an authentication boundary against malicious same-user software.
public enum SengenSTGK1CasePermit {
  nonisolated public static let filename = "SengenSTG-K1CasePermit.json"
  nonisolated public static let readyFilename = "SengenSTG-K1CaseReady.json"
  nonisolated public static let cases = ["commit-explicit", "commit-sentinel", "escape-zero", "escape-sentinel",
    "explicit", "return", "coordinate-short", "coordinate-long", "negative"]

  nonisolated private struct Ticket: Decodable {
    let schema: String
    let build: String
    let runtimeNonce: String
    let caseNonce: String
    let caseName: String
    let pid: Int32
    let bundlePath: String
    let issued: Int64
    let expires: Int64
  }
  nonisolated private struct RuntimeBinding: Decodable {
    let nonce: String
    let issued: Int64
    let expires: Int64
  }

  /// Returns a fixed refusal reason or "ok:" plus the case nonce (never logged).
  nonisolated public static func validate(_ data: Data, runtime: Data, build: String,
      caseName: String, pid: Int32, bundlePath: String, now: Int64) -> String {
    guard SengenSTGRuntimePermit.validate(runtime, build: build, now: now),
          let binding = try? JSONDecoder().decode(RuntimeBinding.self, from: runtime)
    else { return "runtime_invalid" }
    guard !data.isEmpty, data.count <= 4096,
          let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          Set(raw.keys) == Set(["schema","build","runtimeNonce","caseNonce","caseName","pid","bundlePath","issued","expires"]),
          let ticket = try? JSONDecoder().decode(Ticket.self, from: data),
          ticket.schema == "sengen.stg.k1.case.v1"
    else { return "ticket_format" }
    guard ticket.build == build else { return "ticket_build" }
    guard ticket.runtimeNonce == binding.nonce else { return "ticket_runtime_nonce" }
    guard let nonce = UUID(uuidString: ticket.caseNonce), nonce.uuidString.lowercased() == ticket.caseNonce,
          ticket.caseNonce != binding.nonce else { return "ticket_nonce" }
    guard cases.contains(caseName), ticket.caseName == caseName else { return "ticket_case" }
    guard pid > 1, ticket.pid == pid else { return "ticket_pid" }
    let parent = (bundlePath as NSString).deletingLastPathComponent
    guard bundlePath.hasPrefix("/"), bundlePath.utf8.count <= 2048,
          !bundlePath.hasSuffix("/"), !bundlePath.contains("//"),
          !bundlePath.split(separator: "/").contains("."), !bundlePath.split(separator: "/").contains(".."),
          (bundlePath as NSString).lastPathComponent == "SengenK1.app",
          (parent as NSString).lastPathComponent.hasPrefix("sengen-k1-client-native-r47-" + caseName + "-"),
          ticket.bundlePath == bundlePath else { return "ticket_path" }
    guard ticket.issued >= binding.issued, ticket.issued <= now, now < ticket.expires,
          ticket.expires <= binding.expires, ticket.expires - ticket.issued <= 180
    else { return "ticket_expired_or_window" }
    return "ok:" + ticket.caseNonce
  }

  nonisolated private static func readPrivate(_ url: URL, root: URL) -> Data? {
    guard SengenSTGStorage.checkedPath(url, under: root, allowMissing: false) else { return nil }
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    defer { _ = close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
          st.st_uid == getuid(), (st.st_mode & 0o777) == 0o600, st.st_nlink == 1,
          st.st_size > 0, st.st_size <= 4096 else { return nil }
    var bytes = [UInt8](repeating: 0, count: Int(st.st_size) + 1)
    let count = bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
    guard count == Int(st.st_size) else { return nil }
    return Data(bytes.prefix(count))
  }

  /// All actual I/O stays under the already checked STG container.
  /// Phase 0 validates, 1 acknowledges a verified F17 once, 2 rechecks that acknowledgment.
  nonisolated public static func authorize(root: URL, build: String, caseName: String,
      pid: Int32, bundlePath: String, phase: Int32, now: Int64) -> String {
    guard (0...2).contains(phase) else { return "ticket_phase" }
    let permit = root.appendingPathComponent(SengenSTGRuntimePermit.filename)
    let file = root.appendingPathComponent(filename)
    let ready = root.appendingPathComponent(readyFilename)
    guard let runtime = readPrivate(permit, root: root) else { return "runtime_unreadable" }
    guard let data = readPrivate(file, root: root) else { return "ticket_unreadable" }
    let result = validate(data, runtime: runtime, build: build, caseName: caseName,
      pid: pid, bundlePath: bundlePath, now: now)
    guard result.hasPrefix("ok:") else { return result }
    if phase == 2 {
      guard readPrivate(ready, root: root) == data else { return "ready_missing_or_changed" }
    }
    if phase == 1 {
      guard SengenSTGStorage.checkedPath(ready, under: root) else { return "ready_path" }
      let fd = open(ready.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
      guard fd >= 0 else { return "ready_exists_or_create_failed" }
      defer { _ = close(fd) }
      let count = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
      guard count == data.count, fsync(fd) == 0 else { return "ready_write_failed" }
    }
    return result
  }
}
#endif
