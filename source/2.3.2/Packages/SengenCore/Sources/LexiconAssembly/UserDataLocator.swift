// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenPersonalization
import SwiftExtension
#if SENGEN_STG_BUILD
import Shared
#endif

// MARK: - DiskUserDataLocator

/// ``UserDataLocator`` 之檔案系統後端——生產環境之唯一實作。
public final class DiskUserDataLocator: UserDataLocator, @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated public init() {}

  // MARK: Public

  nonisolated public var isBackedByFileSystem: Bool { true }

  nonisolated public func exists(at url: URL) -> Bool {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir) else { return false }
    #endif
    return FileManager.default.fileExists(atPath: url.path)
  }

  nonisolated public func read(at url: URL) throws -> Data {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir) else { throw CocoaError(.fileReadNoPermission) }
    #endif
    return try Data(contentsOf: url)
  }

  nonisolated public func write(_ data: Data, to url: URL) throws {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir) else { throw CocoaError(.fileWriteNoPermission) }
    #endif
    try data.write(to: url, options: .atomic)
  }

  /// - Note: 一律走 `SwiftExtension` 為 macOS 10.9 鋪的 `FileHandle` 相容層
  ///   （`seekToEOF()`／`writeData(_:)`／`closeTheFile()`）——拋錯之新式 API 起自 macOS 10.15.4，
  ///   於 legacy 側之建置目標會直接以 availability 錯誤擋下。
  nonisolated public func append(_ data: Data, to url: URL) throws {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir) else { throw CocoaError(.fileWriteNoPermission) }
    #endif
    if !FileManager.default.fileExists(atPath: url.path) {
      _ = FileManager.default.createFile(atPath: url.path, contents: nil)
    }
    let fileHandle = try FileHandle(forWritingTo: url)
    defer { try? fileHandle.closeTheFile() }
    _ = try fileHandle.seekToEOF()
    try fileHandle.writeData(data)
  }

  nonisolated public func remove(at url: URL) throws {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir) else { throw CocoaError(.fileWriteNoPermission) }
    #endif
    if FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
  }

  nonisolated public func byteSize(at url: URL) -> UInt64? {
    #if SENGEN_STG_BUILD
      guard SengenSTGStorage.permitsDataAccess(url, realHome: FileManager.realHomeDir) else { return nil }
    #endif
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
      return nil
    }
    return (attributes[.size] as? NSNumber)?.uint64Value
  }
}

// MARK: - InMemoryUserDataLocator

/// ``UserDataLocator`` 之記憶體後端：不觸及磁碟、不跨行程，且可逐測試用例各持一份。
///
/// 這是「以語意開關檔案系統」在測試側的著陸點：測試用例只要在起手處把
/// `LXAssembly.userDataLocator` 換成自己的一顆實例，整條使用者資料路徑就不會再碰硬碟。
public final class InMemoryUserDataLocator: UserDataLocator, @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated public init() {}

  // MARK: Public

  nonisolated public var isBackedByFileSystem: Bool { false }

  /// 當前全部路徑之快照（排序後，供診斷與斷言使用）。
  nonisolated public var sortedPaths: [String] {
    storage.withLockRead { $0.keys.sorted() }
  }

  nonisolated public func exists(at url: URL) -> Bool {
    storage.withLockRead { $0[url.path] != nil }
  }

  nonisolated public func read(at url: URL) throws -> Data {
    let path = url.path
    guard let data = storage.withLockRead({ $0[path] }) else {
      throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path])
    }
    return data
  }

  nonisolated public func write(_ data: Data, to url: URL) throws {
    let path = url.path
    storage.withLock { $0[path] = data }
  }

  nonisolated public func append(_ data: Data, to url: URL) throws {
    let path = url.path
    storage.withLock { dict in
      var existing = dict[path] ?? Data()
      existing.append(data)
      dict[path] = existing
    }
  }

  nonisolated public func remove(at url: URL) throws {
    let path = url.path
    storage.withLock { $0[path] = nil }
  }

  nonisolated public func byteSize(at url: URL) -> UInt64? {
    storage.withLockRead { $0[url.path].map { UInt64($0.count) } }
  }

  // MARK: Private

  private let storage: NSMutex<[String: Data]> = NSMutex([:])
}

