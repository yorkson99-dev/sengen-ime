// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

#if SENGEN_STG_BUILD
/// Fail-closed path contract, not a substitute for the macOS sandbox.
public enum SengenSTGStorage {
  nonisolated public struct Failure {
    public let stage: String
    public let reason: String
    public let depth: Int
    public let type: String
    public let domain: String
    public let code: Int
    public init(_ stage: String, _ reason: String, depth: Int = 0, type: String = "none", error: NSError? = nil) {
      self.stage = stage
      self.reason = reason
      self.depth = depth
      self.type = type
      self.domain = error.map { $0.domain == NSCocoaErrorDomain ? "cocoa" : ($0.domain == NSPOSIXErrorDomain ? "posix" : "other") } ?? "none"
      self.code = error?.code ?? 0
    }
    public var line: String {
      "stage=\(stage) reason=\(reason) depth=\(depth) type=\(type) domain=\(domain) code=\(code)"
    }
  }

  nonisolated private static func fileType(_ attrs: [FileAttributeKey: Any]) -> String {
    switch attrs[.type] as? FileAttributeType {
    case .typeDirectory: return "directory"
    case .typeRegular: return "regular"
    case .typeSymbolicLink: return "symlink"
    default: return "other"
    }
  }

  nonisolated public static func supportResult(realHome: URL, observedSupport: URL?) -> (url: URL?, classification: String, failure: Failure?) {
    guard realHome.isFileURL else { return (nil, "invalid_home", Failure("checkedSupport", "non_file_home")) }
    guard let observedSupport, observedSupport.isFileURL else { return (nil, "unavailable", Failure("LXMgr", "foundation_url_unavailable")) }
    let home = realHome.standardizedFileURL.resolvingSymlinksInPath()
    let expected = home.appendingPathComponent("Library/Containers/dev.yorkson99.inputmethod.SengenSTG/Data/Library/Application Support", isDirectory: true)
    let observed = observedSupport.standardizedFileURL.path
    let ordinary = home.appendingPathComponent("Library/Application Support").path
    let prod = home.appendingPathComponent("Library/Containers/dev.yorkson99.inputmethod.Sengen/Data/Library/Application Support").path
    let classification = observed == expected.path ? "exact_stg" : (observed == ordinary ? "ordinary" : (observed == prod ? "prod" : "other"))
    guard classification == "exact_stg" else { return (nil, classification, Failure("checkedSupport", "foundation_path_mismatch")) }
    if let failure = pathFailure(expected, under: home, allowMissing: false) { return (nil, classification, failure) }
    do {
      let attrs = try FileManager.default.attributesOfItem(atPath: expected.path)
      guard fileType(attrs) == "directory" else { return (nil, classification, Failure("checkedSupport", "support_not_directory", depth: expected.pathComponents.count - home.pathComponents.count, type: fileType(attrs))) }
    } catch { return (nil, classification, Failure("checkedSupport", "attributes_failed", depth: expected.pathComponents.count - home.pathComponents.count, error: error as NSError)) }
    return (expected, classification, nil)
  }

  nonisolated public static func checkedSupport(realHome: URL, observedSupport: URL) -> URL? {
    supportResult(realHome: realHome, observedSupport: observedSupport).url
  }

  /// Resolve only the app-owned child of the verified container support directory.
  nonisolated public static func dataRoot(under support: URL) -> URL {
    support.appendingPathComponent("SengenSTG", isDirectory: true)
  }

  /// Recheck real STG file accesses, including files created after preflight.
  nonisolated public static func permitsDataAccess(_ url: URL, realHome: URL) -> Bool {
    guard Bundle.main.bundleIdentifier == "dev.yorkson99.inputmethod.SengenSTG",
          let observed = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
          let support = checkedSupport(realHome: realHome, observedSupport: observed) else { return false }
    let prefix = dataRoot(under: support).standardizedFileURL.pathComponents
    let candidate = url.standardizedFileURL.pathComponents
    return candidate.count >= prefix.count && candidate.prefix(prefix.count).elementsEqual(prefix)
      && checkedPath(url, under: support)
  }

  nonisolated public static func dataFailure(under support: URL) -> Failure? {
    let data = dataRoot(under: support)
    if let failure = pathFailure(data, under: support) { return failure }
    do {
      let attrs = try FileManager.default.attributesOfItem(atPath: data.path)
      let type = fileType(attrs)
      guard type == "directory" else { return Failure("checkedPath", "data_not_directory", depth: 1, type: type) }
    } catch {
      let error = error as NSError
      if error.domain == NSCocoaErrorDomain &&
          (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) { return nil }
      return Failure("checkedPath", "attributes_failed", depth: 1, error: error)
    }
    return treeResult(data)
  }

  nonisolated public static func preferencesFailure(under support: URL, observedLibrary: URL?) -> Failure? {
    let library = support.deletingLastPathComponent()
    guard let observedLibrary, observedLibrary.isFileURL,
          observedLibrary.standardizedFileURL.path == library.path else {
      return Failure("LXMgr", "foundation_library_mismatch")
    }
    let prefs = library.appendingPathComponent("Preferences", isDirectory: true)
    let plist = prefs.appendingPathComponent("dev.yorkson99.inputmethod.SengenSTG.plist")
    if let failure = pathFailure(prefs, under: library, allowMissing: false) { return failure }
    return pathFailure(plist, under: library)
  }

  /// Every actual access rejects symbolic links and multiply-linked regular files.
  nonisolated public static func pathFailure(_ candidate: URL, under root: URL, allowMissing: Bool = true) -> Failure? {
    guard candidate.isFileURL, root.isFileURL else { return Failure("checkedPath", "non_file_url") }
    let base = root.standardizedFileURL
    let path = candidate.standardizedFileURL
    let prefix = base.pathComponents
    let parts = path.pathComponents
    guard parts.count >= prefix.count, parts.prefix(prefix.count).elementsEqual(prefix) else { return Failure("checkedPath", "outside_root") }
    guard base.resolvingSymlinksInPath().path == base.path else { return Failure("checkedPath", "linked_root", type: "symlink") }
    var current = base
    let tail = Array(parts.dropFirst(prefix.count))
    for index in 0...tail.count {
      if index > 0 { current.appendPathComponent(tail[index - 1]) }
      do {
        let attrs = try FileManager.default.attributesOfItem(atPath: current.path)
        let type = fileType(attrs)
        if type == "directory" { continue }
        guard index == tail.count, index > 0, type == "regular" else { return Failure("checkedPath", "invalid_component", depth: index, type: type) }
        guard (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else { return Failure("checkedPath", "invalid_link_count", depth: index, type: type) }
      } catch {
        let error = error as NSError
        if allowMissing && index > 0 && error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) { return nil }
        return Failure("checkedPath", "attributes_failed", depth: index, error: error)
      }
    }
    return nil
  }

  nonisolated public static func checkedPath(_ candidate: URL, under root: URL, allowMissing: Bool = true) -> Bool {
    pathFailure(candidate, under: root, allowMissing: allowMissing) == nil
  }

  nonisolated public static func treeResult(_ root: URL, limit: Int = 4096) -> Failure? {
    guard limit > 0 else { return Failure("checkedTree", "entry_limit") }
    if let failure = pathFailure(root, under: root, allowMissing: false) { return failure }
    var pending = [root]
    var count = 0
    let rootDepth = root.standardizedFileURL.pathComponents.count
    while let directory = pending.popLast() {
      do {
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
        for entry in entries {
          count += 1
          let depth = entry.standardizedFileURL.pathComponents.count - rootDepth
          guard count <= limit else { return Failure("checkedTree", "entry_limit", depth: depth) }
          if let failure = pathFailure(entry, under: root, allowMissing: false) { return failure }
          let attrs = try FileManager.default.attributesOfItem(atPath: entry.path)
          if fileType(attrs) == "directory" { pending.append(entry) }
        }
      } catch {
        return Failure("checkedTree", "enumeration_failed", depth: directory.standardizedFileURL.pathComponents.count - rootDepth, error: error as NSError)
      }
    }
    return nil
  }

  nonisolated public static func checkedTree(_ root: URL, limit: Int = 4096) -> Bool {
    treeResult(root, limit: limit) == nil
  }
}
#endif
