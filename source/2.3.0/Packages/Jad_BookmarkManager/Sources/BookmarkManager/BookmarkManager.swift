// SPDX-License-Identifier: MIT
// Security-scoped bookmark creation/resolution adapted from Darren Ford,
// Copyright (c) 2024 Darren Ford, dagronf/Bookmark, MIT.
// https://github.com/dagronf/Bookmark/blob/b3f372a0569a3c0347f8b484de3cfa387b1a8758/Sources/Bookmark/Bookmark.swift
// Sengen compatibility and scope-lifetime adapter, 2026.
// See Bookmark-DarrenFord-MIT.txt in ThirdPartyNotices/licenses.
#if os(macOS)
import Foundation
import Darwin
import Shared
import SwiftExtension

private enum ScopedBookmark {
  static func create(_ url: URL) throws -> Data {
    try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  static func resolve(_ bytes: Data) throws -> (url: URL, stale: Bool) {
    var stale = false
    let url = try URL(resolvingBookmarkData: bytes, options: [.withSecurityScope, .withoutUI],
                      relativeTo: nil, bookmarkDataIsStale: &stale)
    return (url, stale)
  }
}

public final class BookmarkManager {
  public static let shared = BookmarkManager()
  private var active: [URL: URL] = [:]
  private var override: URL?
  private var loaded: StoreVersion?
  internal private(set) var bookmarkReloadGeneration = 0

  private struct StoreVersion: Equatable {
    let path: String
    let size: UInt64
    let modified: Date
    let inode: UInt64
  }

  public var activeSecurityScopedAccessURLs: [URL] { Array(active.values) }

  deinit {
    let urls = Array(active.values)
    mainSync { urls.forEach { $0.stopAccessingSecurityScopedResource() } }
  }

  private func permits(_ url: URL) -> Bool {
    #if SENGEN_STG_BUILD
    return false
    #else
    guard Bundle.main.bundleIdentifier != "dev.yorkson99.inputmethod.SengenSTG",
          let account = getpwuid(getuid()), let home = account.pointee.pw_dir,
          SengenBookmarkArchive.localURL(url) != nil else { return false }
    return SengenEnvironmentBoundary.permitsProductionPath(url, realHome: URL(fileURLWithPath: String(cString: home)))
    #endif
  }

  private var store: URL? {
    let result = override ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .last?.appendingPathComponent("Bookmarks.dict")
    guard let result, permits(result) else { return nil }
    return result
  }

  private func version(_ url: URL) throws -> StoreVersion? {
    do {
      let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
      guard attrs[.type] as? FileAttributeType == .typeRegular,
            (attrs[.referenceCount] as? NSNumber)?.intValue == 1,
            let size = (attrs[.size] as? NSNumber)?.uint64Value,
            size <= UInt64(SengenBookmarkArchive.maxBytes),
            let modified = attrs[.modificationDate] as? Date,
            let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value else {
        throw CocoaError(.fileReadCorruptFile)
      }
      return StoreVersion(path: url.path, size: size, modified: modified, inode: inode)
    } catch let error as NSError {
      if error.domain == NSCocoaErrorDomain &&
         (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) { return nil }
      throw error
    }
  }

  private func read(_ url: URL, expected: StoreVersion) throws -> [URL: Data] {
    let bytes = try Data(contentsOf: url)
    guard try version(url) == expected, let records = SengenBookmarkArchive.decode(bytes) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return records
  }

  private func write(_ values: [URL: Data], at url: URL, replacing expected: StoreVersion?) throws {
    let bytes = try SengenBookmarkArchive.encode(values)
    guard permits(url), try version(url) == expected else { throw CocoaError(.fileWriteUnknown) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try bytes.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    loaded = nil
  }

  public func saveBookmark(for url: URL) {
    guard let destination = store, permits(url), let key = SengenBookmarkArchive.localURL(url) else { return }
    do {
      let prior = try version(destination)
      var records: [URL: Data] = [:]
      if let prior { records = try read(destination, expected: prior) }
      records[key] = try ScopedBookmark.create(url)
      try write(records, at: destination, replacing: prior)
    } catch {
      // A damaged or unreadable legacy file is never replaced with an empty map.
      NSLog("Sengen bookmark save failed; existing store retained where possible.")
    }
  }

  public func loadBookmarks() {
    guard let destination = store else { return }
    do {
      guard let prior = try version(destination) else {
        stopAllSecurityScopedAccesses()
        return
      }
      if loaded == prior { return }
      var records = try read(destination, expected: prior)
      stopAllSecurityScopedAccesses()
      bookmarkReloadGeneration += 1
      var refreshed = false
      for (key, data) in records.sorted(by: { $0.key.path < $1.key.path }) {
        guard permits(key), let result = try? ScopedBookmark.resolve(data), permits(result.url),
              let canonical = SengenBookmarkArchive.localURL(result.url) else { continue }
        if active[canonical] == nil {
          guard result.url.startAccessingSecurityScopedResource() else { continue }
          active[canonical] = result.url
        }
        if result.stale, let granted = active[canonical],
           let updated = try? ScopedBookmark.create(granted) {
          records[key] = updated
          refreshed = true
        }
      }
      if refreshed {
        // Refresh only after successfully obtaining access. Preserve the other entries.
        try write(records, at: destination, replacing: prior)
        loaded = try version(destination)
      } else {
        loaded = prior
      }
    } catch {
      loaded = nil
      NSLog("Sengen bookmark load failed.")
    }
  }

  public func stopAllSecurityScopedAccesses() {
    for url in active.values { url.stopAccessingSecurityScopedResource() }
    active.removeAll()
    loaded = nil
  }

  public func stopAccessingSecurityScopedResource(for url: URL) {
    guard let key = SengenBookmarkArchive.localURL(url),
          let grant = active.removeValue(forKey: key) else { return }
    grant.stopAccessingSecurityScopedResource()
    loaded = nil
  }

  public func setBookmarksURLOverride(_ url: URL?) {
    stopAllSecurityScopedAccesses()
    override = url
  }
}
#endif
