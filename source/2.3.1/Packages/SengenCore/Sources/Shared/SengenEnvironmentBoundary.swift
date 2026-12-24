// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

/// PROD must never adopt the reserved STG container as an external data source.
/// This is a path policy, not an inode or operating-system sandbox guarantee.
public enum SengenEnvironmentBoundary {
  nonisolated public static func permitsProductionPath(_ url: URL, realHome: URL) -> Bool {
    guard url.isFileURL, realHome.isFileURL else { return false }
    let reserved = realHome.standardizedFileURL
      .appendingPathComponent("Library/Containers/dev.yorkson99.inputmethod.SengenSTG")
    func components(_ value: URL) -> [String] {
      value.standardizedFileURL.pathComponents.map { $0.precomposedStringWithCanonicalMapping.lowercased() }
    }
    let roots = [components(reserved), components(reserved.resolvingSymlinksInPath())]
    func blocked(_ value: URL) -> Bool {
      let path = components(value)
      return roots.contains { path.starts(with: $0) }
    }
    var cursor = url.standardizedFileURL
    // Checking existing ancestors also catches a symlink followed by a missing tail.
    while true {
      if blocked(cursor) || blocked(cursor.resolvingSymlinksInPath()) { return false }
      let parent = cursor.deletingLastPathComponent()
      if parent.path == cursor.path || cursor.path == "/" { return true }
      cursor = parent
    }
  }
}
