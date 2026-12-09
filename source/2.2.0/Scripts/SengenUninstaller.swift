// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import Carbon
import Darwin

let identifier = "dev.yorkson99.inputmethod.Sengen"
let files = FileManager.default
let userApp = files.homeDirectoryForCurrentUser.resolvingSymlinksInPath().appendingPathComponent("Library/Input Methods/Sengen.app")
let systemApp = URL(fileURLWithPath: "/Library/Input Methods/Sengen.app")

func validatedInstallation(_ url: URL) throws -> Bool {
  let path = url.path
  guard files.fileExists(atPath: path) || (try? files.destinationOfSymbolicLink(atPath: path)) != nil else {
    return false
  }
  let plist = url.appendingPathComponent("Contents/Info.plist")
  guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path,
        plist.standardizedFileURL.path == plist.resolvingSymlinksInPath().path,
        let data = try? Data(contentsOf: plist),
        let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        info["CFBundleIdentifier"] as? String == identifier,
        info["TISInputSourceID"] as? String == identifier else {
    throw failure("無法確認這是川源輸入法。請檢查位置：\(path)")
  }
  return true
}

func failure(_ message: String) -> NSError {
  NSError(domain: identifier + ".Setup", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

func inputID(_ source: TISInputSource) -> String? {
  guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
  return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
}

func isSengenSource(_ source: TISInputSource) -> Bool {
  guard let id = inputID(source) else { return false }
  return id == identifier || id.hasPrefix(identifier + ".")
}

/// A mode-based IMK registration can remain enabled as a parent record even
/// when it cannot be selected. It is distinct from an enabled keyboard mode.
func isUsableSengenSource(_ source: TISInputSource) -> Bool {
  guard isSengenSource(source) else { return false }
  guard inputID(source) == identifier,
        let type = TISGetInputSourceProperty(source, kTISPropertyInputSourceType),
        let selectable = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable)
  else { return true }
  let kind = Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue()
  let canSelect = Unmanaged<CFBoolean>.fromOpaque(selectable).takeUnretainedValue()
  return !CFEqual(kind, kTISTypeKeyboardInputMethodModeEnabled) || CFBooleanGetValue(canSelect)
}

func allSources(_ includeDisabled: Bool) throws -> [TISInputSource] {
  guard let sources = TISCreateInputSourceList(nil, includeDisabled)?.takeRetainedValue() else {
    throw failure("無法查詢 macOS 輸入來源。")
  }
  return (sources as NSArray).map { $0 as! TISInputSource }
}

struct SourceSnapshot {
  let selected: String
  let enabled: [String]

  init() throws {
    guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let id = inputID(current) else { throw failure("無法確認目前輸入來源。") }
    selected = id
    enabled = try allSources(false).filter(isUsableSengenSource).compactMap(inputID)
  }

  func restore(restoreSelection:Bool=true) throws {
    // Restore only previously enabled Sengen sources, parent before mode.
    for id in enabled.sorted() {
      if try allSources(false).contains(where: { inputID($0) == id }) { continue }
      guard let source = try allSources(true).first(where: { inputID($0) == id }),
            TISEnableInputSource(source) == noErr else { throw failure("無法復原川源輸入來源。") }
    }
    if restoreSelection && (selected == identifier || selected.hasPrefix(identifier + ".")) {
      guard let source = try allSources(false).first(where: { inputID($0) == selected }),
            TISSelectInputSource(source) == noErr else { throw failure("無法復原原先選取的川源。") }
    }
  }
}

func stopInputMethod() throws {
  guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        inputID(current) != nil else {
    throw failure("無法確認目前使用的輸入法。")
  }
  if isSengenSource(current) {
    let abcID = "com.apple.keylayout.ABC"
    let filter = [kTISPropertyInputSourceID as String: abcID] as CFDictionary
    guard let matches = TISCreateInputSourceList(filter, false)?.takeRetainedValue(),
          let source = (matches as NSArray).firstObject,
          TISSelectInputSource((source as! TISInputSource)) == noErr,
          let selected = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          inputID(selected) == abcID else {
      throw failure("無法切換至 ABC。請先手動切換到其他輸入法。")
    }
  }

  // Refresh TIS objects and give macOS time to apply each disable.
  for _ in 0..<12 {
    let sources = try allSources(false).filter(isUsableSengenSource)
    if sources.isEmpty { break }
    for source in sources {
      _ = TISDisableInputSource(source)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
  }

  let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
  for process in running where !process.isTerminated {
    guard process.terminate() else { throw failure("川源目前無法正常結束。") }
  }
  let deadline = Date().addingTimeInterval(5)
  while running.contains(where: { !$0.isTerminated }), Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
  }
  guard NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else {
    throw failure("川源仍在執行。請登出後重新登入，再執行解除安裝。")
  }
  // A registered mode may stay listed until macOS notices that the bundle
  // has moved. Require a different current source and a stopped server;
  // filesystem removal below is reversible even if the mode stays cached.
  guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        inputID(current) != nil, !isSengenSource(current) else {
    throw failure("無法確認目前選取的不是川源，未移除程式。")
  }
}

// Root never executes a user-supplied executable or arbitrary cleanup path.
// A root-owned, exclusive, short-lived ticket opens only AFTER authorization.
// The original GUI process handles TIS in its own login session, and root waits
// for an exact acknowledgement before removing the fixed system installation.
struct RemovalTicket {
  // Foundation canonicalizes the macOS /private/tmp alias to /tmp.
  // Normalize the trusted parent, while still rejecting symlink ticket entries.
  let url = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
    .resolvingSymlinksInPath().appendingPathComponent("sengen-remove-" + UUID().uuidString)
  let uid = getuid()

  private func owned(_ path: URL, by uid: UInt32, type: FileAttributeType) -> Bool {
    guard path.resolvingSymlinksInPath().path == path.path,
          let attrs = try? files.attributesOfItem(atPath: path.path),
          (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == uid,
          attrs[.type] as? FileAttributeType == type else { return false }
    return true
  }

  var authorized: Bool {
    guard owned(url, by: 0, type: .typeDirectory),
          let attrs = try? files.attributesOfItem(atPath: url.path),
          let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue,
          permissions & 0o022 == 0 else { return false }
    return owned(url.appendingPathComponent("authorized"), by: 0, type: .typeRegular)
      && owned(url.appendingPathComponent("ack"), by: uid, type: .typeRegular)
  }

  func acknowledge(_ ready: Bool) throws {
    guard authorized else { throw failure("解除安裝授權交易已失效。") }
    let handle = try FileHandle(forWritingTo: url.appendingPathComponent("ack"))
    defer { try? handle.close() }
    try handle.truncate(atOffset: 0)
    try handle.write(contentsOf: Data((ready ? "READY" : "ABORT").utf8))
  }

  func command(purge: Bool = false) -> Process {
    let script = """
    set -eu
    target='/Library/Input Methods/Sengen.app'
    plist="$target/Contents/Info.plist"
    ticket=\(sengenShellQuote(url.path))
    uid='\(uid)'
    personal=\(sengenShellQuote(userApp.path))
    \(purge ? systemResiduePurgeShell() : "")
    test "$uid" != 0
    test "$(/usr/bin/stat -f %u /dev/console)" = "$uid"
    validate_target() {
      test ! -L '/Library/Input Methods'
      test ! -L "$target"
      test ! -L "$target/Contents"
      test ! -L "$plist"
      test -d "$target"
      test ! -e "$personal"
      test ! -L "$personal"
      test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = 'dev.yorkson99.inputmethod.Sengen'
      test "$(/usr/libexec/PlistBuddy -c 'Print :TISInputSourceID' "$plist")" = 'dev.yorkson99.inputmethod.Sengen'
    }
    validate_target
    no_installer() {
      if /bin/ps -axo comm= | /usr/bin/grep -Fx '/usr/sbin/installer' >/dev/null; then
        echo 'macOS 安裝程序仍在執行；請先結束安裝作業。' >&2
        exit 23
      fi
    }
    no_other_sengen() {
      if /bin/ps -ww -axo uid=,comm= | /usr/bin/awk -v uid="$uid" -v executable="$target/Contents/MacOS/Sengen" '$1 != uid && index($0, executable) { found=1 } END { exit found ? 0 : 1 }'; then
        echo '其他登入帳號仍在使用系統川源，未移除。' >&2
        exit 24
      fi
    }
    no_installer
    no_other_sengen
    umask 022
    /bin/mkdir -m 755 "$ticket"
    trap '/bin/rm -f -- "$ticket/authorized" "$ticket/ack"; /bin/rmdir -- "$ticket"' EXIT
    /usr/bin/touch "$ticket/ack"
    /bin/chmod 600 "$ticket/ack"
    /usr/sbin/chown "$uid" "$ticket/ack"
    /usr/bin/touch "$ticket/authorized"
    count=0
    while test "$count" -lt 60; do
      answer=$(/usr/bin/head -c 16 "$ticket/ack")
      if test "$answer" = READY; then
        test "$(/usr/bin/stat -f %u /dev/console)" = "$uid"
        validate_target
        no_installer
        no_other_sengen
        # Preserve the verified App outside the Input Methods tree.
        recovery=$(/usr/bin/mktemp -d '/Library/Application Support/Sengen-Uninstall-Recovery.XXXXXX')
        /bin/mv -- "$target" "$recovery/Sengen.app"
        echo "RECOVERY_PATH=$recovery/Sengen.app"
        test ! -e "$target"
        # Full removal uses the same authorized transaction, after READY.
        \(purge ? "purge_sengen_system_residue || echo ROOT_PURGE_INCOMPLETE" : "")
        exit 0
      fi
      if test "$answer" = ABORT; then
        echo '解除安裝未完成：輸入來源停用未經確認。' >&2
        exit 20
      fi
      /bin/sleep 1
      count=$((count + 1))
    done
    echo '解除安裝逾時：未收到原視窗的停用確認；未移除系統 App。' >&2
    exit 21
    """
    return sengenAdministratorCommand(script)
  }
}


func present(_ url: URL) -> Bool {
  files.fileExists(atPath: url.path) || (try? files.destinationOfSymbolicLink(atPath: url.path)) != nil
}

func runningSengen() -> [NSRunningApplication] {
  NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { !$0.isTerminated }
}

// Updates do not disable or re-enable input sources. Require a non-Sengen source
// to avoid losing an active composition before asking the old server to quit.
func stopForReplacement() throws {
  guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        inputID(current) != nil, !isSengenSource(current) else {
    throw failure("請先切換到 ABC 或其他輸入法，完成目前的組字，再重試。")
  }
  for process in runningSengen() {
    guard process.terminate() else { throw failure("川源無法正常結束，未替換程式。") }
  }
  let deadline = Date().addingTimeInterval(5)
  while !runningSengen().isEmpty && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
  }
  guard runningSengen().isEmpty else { throw failure("舊版川源仍在運作，未替換程式。") }
  guard let current=TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        inputID(current) != nil,!isSengenSource(current) else {
    throw failure("目前輸入來源已變更，未替換程式。")
  }
}

@MainActor
func removeSystem(window: SengenSetupWindow, snapshot: SourceSnapshot, purge: Bool = false) throws -> String? {
  let ticket = RemovalTicket()
  var attemptedMutation = false
  var stopError: Error?
  let result = try window.run(ticket.command(purge: purge), title: "處理舊式系統安裝",
    detail: "請完成 macOS 管理員授權。授權前不會停用川源或修改任何輸入設定。") {
      guard !attemptedMutation, ticket.authorized else { return }
      attemptedMutation = true
      do {
        try stopInputMethod()
        try ticket.acknowledge(true)
      } catch {
        stopError = error
        try? ticket.acknowledge(false)
      }
    }
  if result.cancelled && !attemptedMutation { return nil }
  if result.status != 0 || !attemptedMutation || present(systemApp) {
    var detail = stopError?.localizedDescription ?? result.detail
    if attemptedMutation, (try? validatedInstallation(systemApp)) == true {
      do { try snapshot.restore() }
      catch { detail += "\n輸入來源復原未完成：" + error.localizedDescription }
    }
    throw failure("未能完成系統安裝移除。\n" + detail)
  }
  guard let line = result.detail.split(separator: "\n").first(where: { $0.hasPrefix("RECOVERY_PATH=") }) else {
    throw failure("系統 App 已搬移，但無法取得復原路徑。請保留 /Library/Application Support 中的 Sengen-Uninstall-Recovery 備份。")
  }
  return String(line.dropFirst("RECOVERY_PATH=".count))
}

// Explicit recovery uses only the root-created backup, with a fixed destination.
// It is called only after a failed migration and requires another system authorization.
@MainActor
func restoreSystem(_ recovery: String, window: SengenSetupWindow) throws {
  let url = URL(fileURLWithPath: recovery)
  let parent = url.deletingLastPathComponent()
  guard url.lastPathComponent == "Sengen.app",
        parent.deletingLastPathComponent().path == "/Library/Application Support",
        parent.lastPathComponent.hasPrefix("Sengen-Uninstall-Recovery."),
        !present(userApp), !present(systemApp) else { throw failure("復原位置或安裝狀態不安全。備份：" + recovery) }
  let script = """
  set -eu
  backup=\(sengenShellQuote(recovery))
  target='/Library/Input Methods/Sengen.app'
  personal=\(sengenShellQuote(userApp.path))
  test ! -e "$personal"
  test ! -L "$personal"
  test ! -L '/Library/Input Methods'
  test ! -e "$target"
  test ! -L "$target"
  test ! -L "$backup"
  test ! -L "$(dirname "$backup")"
  test "$(/usr/bin/stat -f %u "$(dirname "$backup")")" = 0
  test ! -L "$backup/Contents"
  test ! -L "$backup/Contents/Info.plist"
  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$backup/Contents/Info.plist")" = 'dev.yorkson99.inputmethod.Sengen'
  test "$(/usr/libexec/PlistBuddy -c 'Print :TISInputSourceID' "$backup/Contents/Info.plist")" = 'dev.yorkson99.inputmethod.Sengen'
  /bin/mv -- "$backup" "$target"
  """
  let result = try window.run(sengenAdministratorCommand(script), title: "復原舊版川源", detail: "請授權 macOS 將原系統安裝復原。個人資料維持不變。")
  guard result.status == 0, try validatedInstallation(systemApp) else {
    throw failure("未完成舊版復原。請保留備份：" + recovery)
  }
}

@MainActor
func removePersonal() throws -> URL {
  let snapshot = try SourceSnapshot()
  let backup = try recoveryDirectory()
  let saved = backup.appendingPathComponent("Sengen.app")
  do {
    try stopInputMethod()
    guard try validatedInstallation(userApp), !present(systemApp) else { throw failure("安裝位置已變更。") }
    try files.moveItem(at: userApp, to: saved)
    guard !present(userApp), try validatedInstallation(saved) else { throw failure("無法確認移除結果。") }
    return saved
  } catch {
    if !present(userApp), present(saved) { try? files.moveItem(at: saved, to: userApp) }
    var detail = error.localizedDescription
    if (try? validatedInstallation(userApp)) == true {
      do { try snapshot.restore() } catch { detail += "\n輸入來源復原未完成：" + error.localizedDescription }
    } else { detail += "\n請保留復原位置：" + saved.path }
    throw failure(detail)
  }
}
