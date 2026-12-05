// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import CoreFoundation
import Darwin
import Foundation

/// Current-user cleanup has no privilege escalation and never follows a symlink.
/// All roots are derived from the actual production storage and exact bundle IDs.
/// Arbitrary user-selected dictionary folders are NOT deletion roots.
struct SengenCleanupPlan {
  let home: URL
  let uid: uid_t
  let targets: [URL]
  let externalFolders: [String]
  let inspectionIssues: [String]

  private static let production = "dev.yorkson99.inputmethod.Sengen"
  private static let setup = "dev.yorkson99.Sengen.Setup"
  private static let memorySuffixes = ["", ".journal", ".sengen-memory-v1", ".sengen-memory-v1.journal", ".before-sengen-memory-v1"]
  private static let modes = ["cht", "chs", "dummy"]

  static func metadata(_ url: URL) throws -> stat? {
    var info = stat()
    if lstat(url.path, &info) == 0 { return info }
    let code = errno
    if code == ENOENT { return nil }
    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: "無法查核：" + url.path])
  }

  static func make(home: URL = files.homeDirectoryForCurrentUser.resolvingSymlinksInPath(),
                   uid: uid_t = getuid(), readPreferences: Bool = true) -> SengenCleanupPlan {
    let home = home.standardizedFileURL.resolvingSymlinksInPath()
    let ordinary = home.appendingPathComponent("Library")
    let contained = ordinary.appendingPathComponent("Containers/\(production)/Data/Library")
    var targets = [URL]()
    var issues = [String]()
    var external = Set<String>()
    let libraries = [ordinary, contained]
    let dataRoots = libraries.map { $0.appendingPathComponent("Application Support/Sengen") }
    for lib in libraries {
      let support = lib.appendingPathComponent("Application Support")
      for name in ["Sengen", "SengenFactoryData"] {
        targets.append(support.appendingPathComponent(name))
      }
      for mode in modes {
        for suffix in memorySuffixes {
          targets.append(support.appendingPathComponent("Sengen_override-model-data-\(mode).dat\(suffix)"))
        }
      }
      for path in ["Preferences/\(production).plist", "Caches/\(production)",
                   "Logs/Sengen", "Saved Application State/\(production).savedState",
                   "HTTPStorages/\(production)", "HTTPStorages/\(production).binarycookies"] {
        targets.append(lib.appendingPathComponent(path))
      }
      let prefs = lib.appendingPathComponent("Preferences/\(production).plist")
      if readPreferences {
        do {
          if try metadata(prefs) != nil {
            guard prefs.resolvingSymlinksInPath().path == prefs.path else { throw failure("偏好設定路徑含符號連結。") }
            let data = try Data(contentsOf: prefs)
            if let dictionary = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let path = dictionary["UserDataFolderSpecified"] as? String {
              external.insert(path)
            }
          }
        } catch { issues.append(prefs.path + "（無法查核自訂詞庫位置）") }
      }
      // Per-host preference files are accepted only for the exact production
      // domain followed by a UUID, never a similarly named app or STG.
      let byHost = lib.appendingPathComponent("Preferences/ByHost")
      do {
        if try metadata(byHost) != nil {
          guard byHost.resolvingSymlinksInPath().path == byHost.path else { throw failure("ByHost 路徑含符號連結。") }
          for name in try files.contentsOfDirectory(atPath: byHost.path) {
            let prefix = production + "."
            guard name.hasPrefix(prefix), name.hasSuffix(".plist") else { continue }
            let host = String(name.dropFirst(prefix.count).dropLast(".plist".count))
            if UUID(uuidString: host) != nil { targets.append(byHost.appendingPathComponent(name)) }
          }
        }
      } catch { issues.append(byHost.path + "（無法查核川源專屬主機偏好）") }
    }
    targets += [
      ordinary.appendingPathComponent("Application Support/SengenSetupBackups"),
      ordinary.appendingPathComponent("Preferences/\(setup).plist"),
      ordinary.appendingPathComponent("Caches/\(setup)"),
      ordinary.appendingPathComponent("Saved Application State/\(setup).savedState"),
      ordinary.appendingPathComponent("HTTPStorages/\(setup)"),
    ]
    if readPreferences, home == files.homeDirectoryForCurrentUser.resolvingSymlinksInPath(),
       let custom = UserDefaults(suiteName: production)?.string(forKey: "UserDataFolderSpecified") {
      external.insert(custom)
    }
    let externalFolders = external.compactMap { value -> String? in
      guard !value.isEmpty, value != "/" else { return nil }
      let path = URL(fileURLWithPath: (value as NSString).expandingTildeInPath).standardizedFileURL
      // A configured folder inside an already included dedicated data root is covered.
      if dataRoots.contains(where: { path.path == $0.path || path.path.hasPrefix($0.path + "/") }) { return nil }
      // Generic filenames such as userdata-cht.txt are not sufficient proof of
      // ownership outside the app's dedicated roots. Report, never delete them.
      return path.path
    }.sorted()
    return Self(home: home, uid: uid, targets: Array(Set(targets)).sorted { $0.path < $1.path },
                externalFolders: externalFolders, inspectionIssues: issues)
  }

  var existingPaths: [String] {
    targets.compactMap { url in
      do { return try Self.metadata(url) == nil ? nil : url.path }
      catch { return url.path + "（無法查核）" }
    }
  }

  // The running Setup itself may create UI state on first launch. Do not
  // mistake only that state for a prior product installation.
  var hasResiduals: Bool {
    existingPaths.contains { !$0.contains(Self.setup) } || !externalFolders.isEmpty || !inspectionIssues.isEmpty
  }

  private func preferenceDomainsSafe() -> Bool {
    let paths = targets.filter { url in
      url.path.contains("/Preferences/") &&
      (url.lastPathComponent.hasPrefix(Self.production + ".") || url.lastPathComponent == Self.setup + ".plist")
    }
    for url in paths {
      do {
        guard url.resolvingSymlinksInPath().path == url.path else { return false }
        if let info = try Self.metadata(url) {
          guard info.st_uid == uid, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                info.st_nlink == 1 else { return false }
        }
      } catch { return false }
    }
    return !inspectionIssues.contains { $0.contains("/Preferences/") }
  }

  var confirmation: String {
    let paths = existingPaths
    let shown = paths.isEmpty ? "目前未偵測到既有本機資料檔案。" : paths.joined(separator: "\n")
    let external = externalFolders.isEmpty ? "" :
      "\n\n以下自訂詞庫目錄不會自動刪除，因可能含其他程式或自行保存的檔案：\n" + externalFolders.joined(separator: "\n")
    return "將永久清除目前帳號的川源專屬詞庫、選字記憶、匯入／試收語料、偏好、快取、日誌及復原備份；不觸及其他帳號、唯音、STG、外部來源與自行匯出檔案。\n\n目前偵測到的項目：\n" + shown + external
  }

  /// Fail closed on symlink ancestors, symlinks in trees, hard-linked regular
  /// files, other owners, mount boundaries and unexpected file kinds.
  private func validateOwnedTree(_ url: URL, rootDevice: dev_t? = nil, budget: inout Int) throws {
    guard url.path.hasPrefix(home.path + "/"),
          url.resolvingSymlinksInPath().path == url.path,
          let info = try Self.metadata(url),
          info.st_uid == uid,
          rootDevice == nil || rootDevice == info.st_dev,
          budget > 0 else { throw failure("無法證明安全歸屬：" + url.path) }
    if rootDevice == nil {
      guard let parent = try Self.metadata(url.deletingLastPathComponent()), parent.st_dev == info.st_dev else {
        throw failure("不跨掛載點清除：" + url.path)
      }
    }
    budget -= 1
    let kind = info.st_mode & mode_t(S_IFMT)
    if kind == mode_t(S_IFDIR) {
      // Keep the validated parent's spelling; Foundation URL enumeration
      // may independently introduce /private aliases for directory entries.
      for name in try files.contentsOfDirectory(atPath: url.path) {
        try validateOwnedTree(url.appendingPathComponent(name), rootDevice: info.st_dev, budget: &budget)
      }
    } else if kind != mode_t(S_IFREG) || info.st_nlink != 1 {
      throw failure("不安全或非專屬檔案：" + url.path)
    }
  }

  /// Only called after the caller's explicit destructive confirmation and after
  /// all Sengen processes are stopped and the installed App has been removed.
  static func confirmedAbsent(_ url: URL) -> Bool {
    do { return try metadata(url) == nil }
    catch { return false }
  }

  func execute(clearDomains: Bool = true) -> [String] {
    var residual = inspectionIssues
    if clearDomains {
      guard uid == getuid(), home == files.homeDirectoryForCurrentUser.resolvingSymlinksInPath(),
            Self.confirmedAbsent(userApp), Self.confirmedAbsent(systemApp), runningSengen().isEmpty,
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.installer").isEmpty else {
        return ["川源仍在安裝或執行，未清除個人資料。"]
      }
      // Use the exact app preference domains. Never reset Apple HIToolbox or
      // global defaults and never terminate cfprefsd.
      if preferenceDomainsSafe() {
        let hosts: [CFString] = [kCFPreferencesAnyHost, kCFPreferencesCurrentHost]
        for domain in [Self.production, Self.setup] {
          let id = domain as CFString
          for host in hosts {
            if let keys = CFPreferencesCopyKeyList(id, kCFPreferencesCurrentUser, host), CFArrayGetCount(keys) > 0 {
              CFPreferencesSetMultiple(nil, keys, id, kCFPreferencesCurrentUser, host)
              if !CFPreferencesSynchronize(id, kCFPreferencesCurrentUser, host) {
                residual.append(domain + "（偏好網域同步未確認）")
              }
            }
          }
        }
      } else {
        residual.append("偏好網域含不安全路徑，未透過偏好服務清除。")
      }
    }
    for url in targets {
      do {
        if clearDomains && (!Self.confirmedAbsent(userApp) || !Self.confirmedAbsent(systemApp) || !runningSengen().isEmpty) {
          residual.append("川源在清除期間重新出現或無法確認，已停止後續清除。")
          break
        }
        guard try Self.metadata(url) != nil else { continue }
        var budget = 50_000
        try validateOwnedTree(url, budget: &budget)
        try files.removeItem(at: url)
        if try Self.metadata(url) != nil { residual.append(url.path) }
      } catch {
        residual.append(url.path + "（未安全清除：" + error.localizedDescription + "）")
      }
    }
    // A cancelled Installer may have left short-lived navigation markers.
    if clearDomains {
      let temp = URL(fileURLWithPath: "/private/tmp", isDirectory: true).resolvingSymlinksInPath()
      let prefix = "dev.yorkson99.Sengen.Setup.keyboard.\(uid)."
      do {
        for name in try files.contentsOfDirectory(atPath: temp.path) {
          let marker = temp.appendingPathComponent(name)
          guard name.hasPrefix(prefix) else { continue }
          let suffix = String(name.dropFirst(prefix.count))
          guard let separator = suffix.lastIndex(of: "."),
                SengenSetupVersion(String(suffix[..<separator]), String(suffix[suffix.index(after: separator)...])) != nil else { continue }
          do {
            if let info = try Self.metadata(marker) {
              guard marker.resolvingSymlinksInPath().path == marker.path,
                    info.st_uid == uid, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                    info.st_nlink == 1 else { throw failure("導覽請求不是安全專屬檔案。") }
              try files.removeItem(at: marker)
            }
          } catch { residual.append(marker.path + "（未清除）") }
        }
      } catch { residual.append("無法查核川源限時導覽請求。") }
    }
    residual += externalFolders.map { $0 + "（自訂詞庫目錄未自動清除）" }
    return Array(Set(residual)).sorted()
  }

  /// Synthetic fixture: no preference service or real account files are modified.
  static func selfTest() throws {
    let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let owned = root.appendingPathComponent("Library/Application Support/Sengen")
    let external = root.appendingPathComponent("Library/Application Support/SengenSTG")
    let memory = owned.deletingLastPathComponent().appendingPathComponent("Sengen_override-model-data-cht.dat.sengen-memory-v1.journal")
    try files.createDirectory(at: owned, withIntermediateDirectories: true)
    try files.createDirectory(at: external, withIntermediateDirectories: true)
    let sentinel = external.appendingPathComponent("keep.txt")
    try Data("keep".utf8).write(to: sentinel)
    try Data("memory".utf8).write(to: memory)
    let link = owned.appendingPathComponent("foreign")
    try files.createSymbolicLink(at: link, withDestinationURL: external)
    let plan = make(home: root, readPreferences: false)
    let first = plan.execute(clearDomains: false)
    guard !first.isEmpty, present(sentinel), present(owned), !present(memory) else { throw failure("清理隔離測試失敗。") }
    try files.removeItem(at: link)
    let second = plan.execute(clearDomains: false)
    guard second.isEmpty, !present(owned), present(sentinel) else { throw failure("清理精確範圍測試失敗。") }
    print("SETUP_CLEANUP_SELF_TEST_PASS")
  }
}

private let systemBackupBase = URL(fileURLWithPath: "/Library/Application Support", isDirectory: true)

/// Read-only display of known shared recovery directories / package receipts.
/// An unreadable scope is reported as unresolved, never treated as absent.
func systemResiduePaths() -> [String] {
  var paths = [String]()
  do {
    for entry in try files.contentsOfDirectory(at: systemBackupBase, includingPropertiesForKeys: nil)
    where entry.lastPathComponent.hasPrefix("Sengen-Uninstall-Recovery.") {
      paths.append(entry.path)
    }
  } catch { paths.append(systemBackupBase.path + "（無法查核共用川源備份）") }
  for name in ["dev.yorkson99.pkg.Sengen.plist", "dev.yorkson99.pkg.Sengen.bom"] {
    let url = URL(fileURLWithPath: "/var/db/receipts/" + name)
    do { if try SengenCleanupPlan.metadata(url) != nil { paths.append(url.path) } }
    catch { paths.append(url.path + "（無法查核）") }
  }
  return paths.sorted()
}

/// Shared cleanup is restricted to the root-created private recovery-directory
/// contract and the exact product receipt. Never delete any user's home data.
/// All candidate backups are checked before deletion. Root's only dynamic inputs
/// are its own directory entries, never user-supplied paths.
func systemResiduePurgeShell() -> String {
  """
  purge_sengen_system_residue() {
    base='/Library/Application Support'
    target='/Library/Input Methods/Sengen.app'
    test ! -e "$target" && test ! -L "$target" || return 31
    test ! -L "$base" && test "$(/usr/bin/stat -f %u "$base")" = 0 || return 32
    if /bin/ps -axo comm= | /usr/bin/grep -Fx '/usr/sbin/installer' >/dev/null; then return 33; fi
    if /usr/bin/pgrep -x Installer >/dev/null 2>&1; then return 33; fi
    valid_sengen_backup() {
      d="$1"
      name="${d##*/}"
      case "$name" in
        Sengen-Uninstall-Recovery.[[:alnum:]][[:alnum:]][[:alnum:]][[:alnum:]][[:alnum:]][[:alnum:]]) ;;
        *) return 34 ;;
      esac
      test -d "$d" && test ! -L "$d" && test "$(/usr/bin/stat -f '%u:%Lp' "$d")" = '0:700' || return 35
      test "$(/bin/ls -A "$d")" = 'Sengen.app' || return 36
      app="$d/Sengen.app"
      plist="$app/Contents/Info.plist"
      test -d "$app" && test ! -L "$app" && test ! -L "$app/Contents" && test ! -L "$plist" || return 37
      test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = 'dev.yorkson99.inputmethod.Sengen' || return 38
      test "$(/usr/libexec/PlistBuddy -c 'Print :TISInputSourceID' "$plist")" = 'dev.yorkson99.inputmethod.Sengen' || return 39
    }
    for d in "$base"/Sengen-Uninstall-Recovery.*; do
      if test ! -e "$d" && test ! -L "$d"; then continue; fi
      valid_sengen_backup "$d" || return 40
    done
    receipt='dev.yorkson99.pkg.Sengen'
    if /usr/sbin/pkgutil --pkg-info "$receipt" >/dev/null 2>&1; then
      /usr/sbin/pkgutil --files "$receipt" | /usr/bin/grep -Fx 'Library/Input Methods/Sengen.app' >/dev/null || return 41
    fi
    for d in "$base"/Sengen-Uninstall-Recovery.*; do
      if test ! -e "$d" && test ! -L "$d"; then continue; fi
      valid_sengen_backup "$d" || return 42
      /bin/rm -rf -- "$d" || return 43
      test ! -e "$d" && test ! -L "$d" || return 44
    done
    if /usr/sbin/pkgutil --pkg-info "$receipt" >/dev/null 2>&1; then
      /usr/sbin/pkgutil --forget "$receipt" || return 45
    fi
    test ! -e "/var/db/receipts/$receipt.plist" && test ! -e "/var/db/receipts/$receipt.bom" || return 46
    echo ROOT_PURGE_PASS
  }
  """
}

@MainActor
func purgeSystemResidueBeforePersonalRemoval(_ window: SengenSetupWindow) throws -> Bool {
  let residue = systemResiduePaths()
  guard !residue.isEmpty else { return true }
  let script = """
  set -eu
  test "$(/usr/bin/stat -f %u /dev/console)" = '\(getuid())'
  \(systemResiduePurgeShell())
  purge_sengen_system_residue
  """
  let result = try window.run(sengenAdministratorCommand(script), title: "清除共用川源殘留",
    detail: "需要管理員授權清除已確認的系統安裝備份與 PKG 收據。拒絕授權時不會解除個人安裝或清除個人資料。")
  if result.cancelled { return false }
  guard result.status == 0, systemResiduePaths().isEmpty else {
    throw failure("共用備份或收據未完整清除。個人資料尚未清除。\n" + result.detail + "\n" + systemResiduePaths().joined(separator: "\n"))
  }
  return true
}
