// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import Carbon
import CryptoKit
import Darwin
import SystemConfiguration

private let modeID = identifier + ".IMECHT"

private func version(_ url: URL) throws -> SengenSetupVersion {
  // Read the plist directly rather than caching a Bundle at a replaceable path.
  let data = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
  guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        let v = info["CFBundleShortVersionString"] as? String,
        let b = info["CFBundleVersion"] as? String,
        let result = SengenSetupVersion(v, b) else { throw failure("無法安全比較已安裝版本。") }
  return result
}

private func offeredVersion() throws -> SengenSetupVersion {
  guard let info = Bundle.main.infoDictionary,
        let v = info["CFBundleShortVersionString"] as? String,
        let b = info["CFBundleVersion"] as? String,
        let result = SengenSetupVersion(v, b) else { throw failure("安裝管理程式缺少有效版號。") }
  return result
}

private func enabled() -> Bool {
  let query = [kTISPropertyInputSourceID as String: modeID] as CFDictionary
  guard let sources = TISCreateInputSourceList(query, false)?.takeRetainedValue() else { return false }
  return CFArrayGetCount(sources) > 0
}

@MainActor
private func openKeyboardSettings() {
  let destinations: [String]
  if #available(macOS 13.0, *) {
    destinations = ["com.apple.Keyboard-Settings.extension?InputSources", "com.apple.Keyboard-Settings.extension"]
  } else {
    destinations = ["com.apple.preference.keyboard?InputSources", "com.apple.preference.keyboard"]
  }
  for destination in destinations {
    if let url = URL(string: "x-apple.systempreferences:" + destination), NSWorkspace.shared.open(url) { return }
  }
}

private func fingerprint(_ url: URL) -> String? {
  guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
  return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func signedBundle(_ url: URL) throws -> Bool {
  let check = Process()
  check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
  check.arguments = ["--verify", "--deep", "--strict", url.path]
  try check.run()
  check.waitUntilExit()
  return check.terminationStatus == 0
}

private func verifiedArchive() throws -> URL {
  guard let archive = setupResourceURL("SengenPayload.zip"),
        let expected = Bundle.main.infoDictionary?["SengenPayloadSHA256"] as? String,
        fingerprint(archive) == expected,
        try signedBundle(Bundle.main.bundleURL) else { throw failure("安裝管理程式或內附輸入法的完整性檢查失敗。") }
  return archive
}

private func verifiedSystemPackage() throws -> URL {
  guard let package = setupResourceURL("Sengen.pkg"),
        let expected = Bundle.main.infoDictionary?["SengenPackageSHA256"] as? String,
        fingerprint(package) == expected,
        try signedBundle(Bundle.main.bundleURL) else {
    throw failure("內附系統安裝套件或安裝管理程式的完整性檢查失敗。")
  }
  return package
}

private let systemHandoffGuide = """
將關閉川源安裝管理程式，並開啟 macOS 原生安裝程式，為這台電腦的所有使用者安裝川源。安裝需要管理員授權，支援時可使用 Touch ID。

請先完成目前的組字。確認後，如目前使用川源，Setup 將嘗試切換至 ABC；若已使用其他輸入法則保持不變。再依 macOS 安裝程式的指示完成安裝。

安裝完成後，請先閱讀原生安裝程式的完成頁並結束安裝程式。鍵盤設定將於安裝程式退出後嘗試自動開啟；若未開啟，請開啟「系統設定」→「鍵盤」→「文字輸入」→「編輯」，按左下角「＋」，選擇川源繁體並加入，再從選單列切換使用。舊版 macOS 請在「系統偏好設定」→「鍵盤」→「輸入方式」加入。

每個使用者可自行啟用川源；個人詞庫、記憶及偏好仍分開保存。若其他帳號已有個人版，請先確認並移除重複安裝。若選單未顯示，請重新加入該輸入來源，必要時登出再登入。
"""

// Only after explicit user confirmation, Setup may select an already-enabled
// ABC in the foreground login account. No enabling/disabling or privileged
// mutation before administrator authorization.
private func requestKeyboardNavigation(offered: SengenSetupVersion) throws -> URL {
  let uid = getuid()
  let directory = URL(fileURLWithPath: "/private/tmp", isDirectory: true).resolvingSymlinksInPath()
  let marker = directory.appendingPathComponent("dev.yorkson99.Sengen.Setup.keyboard.\(uid).\(offered.raw).\(offered.build)")
  if present(marker) {
    let attrs = try files.attributesOfItem(atPath: marker.path)
    guard marker.resolvingSymlinksInPath().path == marker.path,
          attrs[.type] as? FileAttributeType == .typeRegular,
          (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == uid,
          (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else {
      throw failure("無法安全建立一次性鍵盤導覽請求。")
    }
    try files.removeItem(at: marker)
  }
  let fd = open(marker.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
  guard fd >= 0 else { throw failure("無法建立鍵盤導覽請求。") }
  let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  do {
    // Empty file: the fixed version/build is in its name. Root need not read
    // user-controlled content, even if the entry is changed after validation.
    try handle.close()
    return marker
  } catch {
    try? handle.close()
    try? files.removeItem(at: marker)
    throw error
  }
}

// Only the current non-root GUI account can change its selected source.
private func requireConsoleAccount() throws {
  guard getuid() != 0, getuid() == geteuid(),
    let account=getpwuid(getuid()),
    SCDynamicStoreCopyConsoleUser(nil,nil,nil) as String? == String(cString:account.pointee.pw_name)
  else {throw failure("請以目前登入桌面的 Mac 帳號開啟安裝管理程式。")}
}

private func selectABCForUpdateIfNeeded(onSwitch: ((String) -> Void)? = nil) throws {
  try requireConsoleAccount()
  guard let current=TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
    let originalID = inputID(current) else {throw failure("無法確認目前使用的輸入法。")}
  if !isSengenSource(current) {return}
  let abcID="com.apple.keylayout.ABC"
  let matches=try allSources(false).filter {inputID($0)==abcID}
  try requireConsoleAccount()
  guard matches.count==1,let abc=matches.first,
    TISSelectInputSource(abc)==noErr,
    let selected=TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
    inputID(selected)==abcID else {
    throw failure("無法確認已切換至 ABC。請手動切換至其他輸入法，再重試。")
  }
  try requireConsoleAccount()
  onSwitch?(originalID)
}

// This loop is before any bundle replacement or privileged removal.
// Returning/cancelling does not undo a deliberate foreground selection.
@MainActor
private func prepareUpdateSource(_ window:SengenSetupWindow,
  beforeSelection:(() throws -> Void)?=nil,
  onSwitch:((String) -> Void)?=nil)->SengenSetupWindow.Step {
  while true {
    do {try requireConsoleAccount();try beforeSelection?();try selectABCForUpdateIfNeeded(onSwitch:onSwitch);return .proceed}
    catch {
      switch window.confirmStep(title:"尚未切換輸入法",
        detail:error.localizedDescription+"\n\n請先完成組字，再重試。尚未替換任何川源程式。",action:"重試") {
      case .proceed: continue
      case .back: return .back
      case .cancel: return .cancel
      }
    }
  }
}

private func checkSystemHandoff(offered: SengenSetupVersion, installed: SengenSetupVersion?) throws {
  guard !present(userApp) else {
    throw failure("目前帳號已有個人安裝。請先使用 Setup 解除安裝（保留個人資料），再選擇所有使用者安裝，避免同一識別碼重複安裝。")
  }
  if let installed {
    guard offered >= installed, try validatedInstallation(systemApp),
          try version(systemApp) == installed else { throw failure("系統安裝身分或版本已變更，請重新開啟管理程式。") }
  } else {
    guard !present(systemApp) else { throw failure("已出現系統安裝，請重新開啟管理程式。") }
  }
}

@MainActor
private func handoffSystem(_ window: SengenSetupWindow, offered: SengenSetupVersion, installed: SengenSetupVersion?) throws -> SengenSetupWindow.Step {
  try checkSystemHandoff(offered: offered, installed: installed)
  let package = try verifiedSystemPackage()
  // Keep a verified copy independent of the Setup bundle's lifetime (including
  // App Translocation). Installer may read it after this process has exited.
  let directory = files.temporaryDirectory.resolvingSymlinksInPath()
    .appendingPathComponent("SengenSystemInstall-" + UUID().uuidString, isDirectory: true)
  try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  var handedOff = false
  defer { if !handedOff { try? files.removeItem(at: directory) } }
  let stagedPackage = directory.appendingPathComponent("Sengen.pkg")
  try files.copyItem(at: package, to: stagedPackage)
  guard let expected = Bundle.main.infoDictionary?["SengenPackageSHA256"] as? String,
        fingerprint(stagedPackage) == expected else { throw failure("交接套件的完整性檢查失敗。") }
  while true {
    try checkSystemHandoff(offered: offered, installed: installed)
    let sourceStep=prepareUpdateSource(window)
    guard sourceStep == .proceed else {return sourceStep}
    try requireConsoleAccount()
    try checkSystemHandoff(offered: offered, installed: installed)
    guard fingerprint(stagedPackage)==expected else {throw failure("交接套件的完整性已變更。")}
    guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          inputID(current) != nil, !isSengenSource(current) else {
      switch window.confirmStep(title:"輸入來源已變更",detail:"尚未交接安裝，請完成組字後重試。",action:"重試") {
      case .proceed: continue
      case .back: return .back
      case .cancel: return .cancel
      }
    }
    // An explicit interactive handoff requests one best-effort GUI navigation.
    let navigation = try? requestKeyboardNavigation(offered: offered)
    window.close()
    if NSWorkspace.shared.open(stagedPackage) {
      handedOff=true
      break
    }
    if let navigation {try? files.removeItem(at:navigation)}
    switch window.confirmStep(title:"無法開啟 macOS 安裝程式",
      detail:"尚未確認交接安裝。可重試或返回選擇安裝方式。",action:"重試") {
    case .proceed: continue
    case .back: return .back
    case .cancel: return .cancel
    }
  }
  // Return straight through setup() and the normal entry point. No waiting
  // window, receipt monitor, TIS change, completion claim or background helper.
  // The OS temporary directory owns subsequent cleanup of the staged copy.
  return .proceed
}

@MainActor
private func chooseInstallScope(_ window:SengenSetupWindow,offered:SengenSetupVersion,
  installed:SengenSetupVersion?,selected:inout SengenSetupWindow.InstallScope,
  allowBack:Bool) throws -> SengenSetupWindow.Step {
  // A fresh install begins at scope; an existing/residual menu is page one.
  let scopePage = allowBack ? 2 : 1
  while true {
    let choice=window.chooseScope(detail:"僅為目前使用者安裝：通常不需管理員授權，由川源直接完成。\n\n為所有使用者安裝：使用 macOS 原生安裝程式，需要管理員授權。每個帳號仍須自行啟用輸入法。",
      selected:selected,allowBack:allowBack,page:scopePage)
    switch choice {
    case .back: return .back
    case .cancel: return .cancel
    case .personal:
      selected = .personal
      window.setPage(scopePage + 1, total: scopePage + 2)
      let step=window.confirmStep(title:installed != nil ? "遷移至個人安裝" : "確認個人安裝",
        detail:installed != nil
          ? "將備份並移除舊式系統安裝，再部署至目前帳號。需要管理員授權，並會影響其他帳號。個人資料保留。請先完成組字；授權後才處理輸入來源。"
          : "將川源安裝至目前帳號，保留個人資料。",action:installed != nil ? "遷移" : "安裝")
      if step == .back {continue}
      if step == .cancel {return .cancel}
      let result=try deploy(window,offered:offered,installed:installed,migrate:installed != nil)
      if result == .back {continue}
      return result
    case .system:
      selected = .system
      // The last Setup page hands off to Installer, or reviews an existing
      // installation. The external Installer owns its own navigation.
      window.setPage(scopePage + 1, total: scopePage + 1)
      if installed == offered, (try? signedBundle(systemApp)) == true {
        if !enabled() {
          finishActivation(window, replacing: false, forceReview: true)
        } else {
          _ = window.ask(title: "已安裝此版本", detail: "目前已為所有使用者安裝此版本，無須重新安裝。", action: "完成", secondary: nil)
        }
        return .proceed
      }
      let step=window.confirmStep(title:"為所有使用者安裝",detail:systemHandoffGuide,
        action:"開啟安裝程式",tutorial:true)
      if step == .back {continue}
      if step == .cancel {return .cancel}
      let result=try handoffSystem(window,offered:offered,installed:installed)
      if result == .back {continue}
      return result
    }
  }
}

private func verifyPayload(_ url: URL, offered: SengenSetupVersion) throws {
  guard try validatedInstallation(url), try version(url) == offered,
        let expected = Bundle.main.infoDictionary?["SengenAppSHA256"] as? String,
        fingerprint(url.appendingPathComponent("Contents/MacOS/Sengen")) == expected,
        try signedBundle(url) else { throw failure("輸入法身分、版號、指紋或簽章驗證失敗。") }
}

// A unique, private recovery directory outside the input-method discovery tree.
func recoveryDirectory() throws -> URL {
  let library = userApp.deletingLastPathComponent().deletingLastPathComponent()
  let base = library.appendingPathComponent("Application Support/SengenSetupBackups")
  guard base.resolvingSymlinksInPath().path == base.path else { throw failure("備份路徑含符號連結。") }
  try files.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  let dir = base.appendingPathComponent(UUID().uuidString)
  try files.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  return dir
}

private func withOperationLock(_ operation: () throws -> Void) throws {
  let path = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("dev.yorkson99.Sengen.Setup.lock").path
  let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
  guard fd >= 0 else { throw failure("無法取得安裝管理鎖。") }
  defer { close(fd) }
  var status = stat()
  guard fstat(fd, &status) == 0, status.st_uid == getuid(), (status.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
        flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw failure("已有安裝管理作業正在進行。") }
  defer { _ = flock(fd, LOCK_UN) }
  try operation()
}

@MainActor
private func stagePayload(_ window: SengenSetupWindow, offered: SengenSetupVersion) throws -> URL {
  let archive = try verifiedArchive()
  let parent = userApp.deletingLastPathComponent()
  guard parent.resolvingSymlinksInPath().path == parent.path else { throw failure("個人輸入法目錄含符號連結。") }
  try files.createDirectory(at: parent, withIntermediateDirectories: true)
  // Hidden, same-volume staging. It does not register a second input source.
  let stage = parent.appendingPathComponent(".SengenSetup-" + UUID().uuidString)
  try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  do {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    process.arguments = ["-x", "-k", archive.path, stage.path]
    let result = try window.run(process, title: "準備川源輸入法", detail: "正在解壓縮並核對新版輸入法。此階段尚未替換既有安裝。")
    guard result.status == 0 else { throw failure("無法解壓縮輸入法。\n" + result.detail) }
    try verifyPayload(stage.appendingPathComponent("Sengen.app"), offered: offered)
    return stage
  } catch {
    try? files.removeItem(at: stage)
    throw error
  }
}

// Only a verified personal update may undo its own temporary ABC selection.
// 不啟用未啟用的來源、不跨帳號、不重試、不回滾已驗證的安裝。
private func restoreAfterPersonalUpdate(originalID: String, offered: SengenSetupVersion) throws -> Bool {
  try requireConsoleAccount()
  guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        let currentID = inputID(current) else { throw failure("無法確認目前輸入來源。") }
  guard currentID == "com.apple.keylayout.ABC" else { return false }
  guard !present(systemApp), try validatedInstallation(userApp),
        try version(userApp) == offered else { throw failure("無法確認新版川源。") }
  let matches = try allSources(false).filter { inputID($0) == originalID && isSengenSource($0) }
  guard matches.count == 1, let source = matches.first,
        let flag = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable),
        CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(flag).takeUnretainedValue()) else {
    throw failure("原川源輸入來源尚未可用。")
  }
  try requireConsoleAccount()
  guard let latest = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        inputID(latest) == "com.apple.keylayout.ABC" else { return false }
  guard TISSelectInputSource(source) == noErr,
        let selected = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        inputID(selected) == originalID else { throw failure("無法確認已切回川源。") }
  try requireConsoleAccount()
  return true
}

@MainActor
private func finishActivation(_ window: SengenSetupWindow, replacing: Bool, forceReview: Bool = false, registrationFailed: Bool = false, selectionRestored: Bool = false) {
  window.showLastPage()
  let isEnabled = enabled()
  let outcome = SengenSetupOutcome.activation(registrationFailed: registrationFailed, isEnabled: isEnabled)
  if forceReview || !isEnabled || registrationFailed {
    let status = registrationFailed
      ? "程式已安全安裝，但 macOS 尚未確認輸入來源註冊。"
      : isEnabled
        ? "川源程式已安裝，macOS 回報川源繁體已啟用。"
        : "川源程式已安裝，請加入輸入方式。"
    let accepted = window.ask(title: registrationFailed ? "已安裝，尚未確認註冊" : (isEnabled ? "安裝完成，確認輸入方式" : "安裝完成，啟用川源"),
      detail: status + "\n\n請先閱讀引導。點選「開啟設定」後，本安裝管理程式將關閉。請在「系統設定」→「鍵盤」→「文字輸入」→「編輯」，按左下角「＋」，選擇川源繁體並加入。\n\n若清單已有川源但選單列找不到，請移除該輸入來源再加入；必要時登出再登入。",
      action: "開啟設定", secondary: "稍後設定", tutorial: true, outcome: outcome)
    if accepted {
      // Stop the tutorial and hide the only Setup window before handing off.
      // Returning through setup() exits the process; no activation polling.
      window.close()
      openKeyboardSettings()
    }
    return
  }
  _ = window.ask(title: replacing ? "川源更新完成" : "川源安裝完成",
    detail: "已核對安裝檔案，macOS 回報川源繁體已啟用。" + (selectionRestored ? "已自動切回川源。" : "請從選單列切換使用。") + "\n\n若選單列未顯示川源，請在鍵盤設定重新加入；更新後如仍載入舊版，請登出再登入。",
    action: "完成", secondary: nil, outcome: outcome)
}

@MainActor
private func deploy(_ window: SengenSetupWindow, offered: SengenSetupVersion, installed: SengenSetupVersion?, migrate: Bool) throws -> SengenSetupWindow.Step {
  // Recheck after explicit confirmation; no implicit downgrade even during repair/migration.
  if let installed, offered < installed { throw failure("此安裝管理程式較舊，不允許降版。") }
  if migrate {
    guard !present(userApp), try validatedInstallation(systemApp),
          try version(systemApp) == installed else { throw failure("舊式安裝狀態已變更。") }
  } else if let installed {
    guard !present(systemApp), try validatedInstallation(userApp),
          try version(userApp) == installed else { throw failure("個人安裝狀態已變更。") }
  } else {
    guard !present(systemApp), !present(userApp) else { throw failure("安裝位置已變更。") }
  }
  let stage = try stagePayload(window, offered: offered)
  defer { try? files.removeItem(at: stage) }
  let stagedApp = stage.appendingPathComponent("Sengen.app")
  let snapshot:SourceSnapshot
  var autoSwitchedFrom: String?
  if !migrate,installed != nil {
    var original:SourceSnapshot?
    let step=prepareUpdateSource(window,beforeSelection:{
      if original==nil {original=try SourceSnapshot()}
    },onSwitch:{ id in
      autoSwitchedFrom = id
    })
    guard step == .proceed else {return step}
    guard let original else {throw failure("無法確認原輸入來源。")}
    snapshot=original
    try requireConsoleAccount()
    guard !present(systemApp),try validatedInstallation(userApp),
      try version(userApp)==installed else {throw failure("個人安裝狀態已變更。")}
  } else {
    snapshot=try SourceSnapshot()
  }
  var systemRecovery: String?
  var personalRecovery: URL?
  var installedNew = false
  do {
    if migrate {
      guard let recovery = try removeSystem(window: window, snapshot: snapshot) else { return .cancel }
      systemRecovery = recovery
    } else if installed != nil {
      try stopForReplacement()
      let backup = try recoveryDirectory().appendingPathComponent("Sengen.app")
      guard try validatedInstallation(userApp), try version(userApp) == installed,
            !present(systemApp) else { throw failure("原安裝已變更。") }
      try files.moveItem(at: userApp, to: backup)
      personalRecovery = backup
    }
    guard !present(userApp), !present(systemApp) else { throw failure("偵測到重複安裝，停止部署。") }
    try files.moveItem(at: stagedApp, to: userApp)
    installedNew = true
    try verifyPayload(userApp, offered: offered)
  } catch {
    var detail = error.localizedDescription
    // Move the unverified new bundle out of the discoverable tree before rollback.
    if installedNew, present(userApp) {
      do { try files.moveItem(at: userApp, to: stage.appendingPathComponent("Failed.app")) }
      catch { detail += "\n無法移開未驗證的新 App：" + error.localizedDescription }
    }
    if let backup = personalRecovery, !present(userApp) {
      do { try files.moveItem(at: backup, to: userApp); try snapshot.restore() }
      catch { detail += "\n舊版復原未完成：" + error.localizedDescription + "\n備份：" + backup.path }
    }
    if let backup = systemRecovery, !present(userApp), !present(systemApp) {
      do { try restoreSystem(backup, window: window); _ = TISRegisterInputSource(systemApp as CFURL); try snapshot.restore() }
      catch { detail += "\n系統舊版復原未完成：" + error.localizedDescription + "\n備份：" + backup }
    }
    throw failure(detail)
  }
  // The payload is now verified; registration and enabling are a separate UI state.
  var registrationFailed = false
  if installed == nil || migrate || !enabled() {
    registrationFailed = TISRegisterInputSource(userApp as CFURL) != noErr
  }
  if migrate && !snapshot.enabled.isEmpty {
    // A failed TIS restoration must not delete an otherwise verified installation.
    do { try snapshot.restore(restoreSelection:false) }
    catch {
      window.showAdditionalPageBeforeLast()
      _ = window.ask(title: "遷移完成，請檢查輸入方式", detail: "原程式已備份，新版已安裝。macOS 尚未完全復原原先的輸入來源，請重新加入川源。\n" + error.localizedDescription, action: "繼續", secondary: nil, outcome: .attention)
    }
  }
  var selectionRestored = false
  if !migrate, installed != nil, !registrationFailed,
     let originalID = autoSwitchedFrom, originalID == snapshot.selected {
    // 成功安裝與切換來源是分開的結果；若不可用，完成頁仍提供手動切換。
    selectionRestored = (try? restoreAfterPersonalUpdate(originalID: originalID, offered: offered)) == true
  }
  finishActivation(window, replacing: installed != nil, forceReview: installed == nil || migrate, registrationFailed: registrationFailed, selectionRestored: selectionRestored)
  return .proceed
}

@MainActor
private func completeRemovalReport(_ window: SengenSetupWindow, plan: SengenCleanupPlan) {
  window.showLastPage()
  guard SengenCleanupPlan.confirmedAbsent(userApp), SengenCleanupPlan.confirmedAbsent(systemApp),
        runningSengen().isEmpty else {
    _ = window.ask(title: "未確認川源已移除", detail: "安裝位置或執行狀態已變更，未清除個人資料。請關閉安裝程式並重新確認。", action: "完成", secondary: nil)
    return
  }
  var residual = plan.execute()
  residual += systemResiduePaths()
  do {
    if try allSources(false).contains(where: isUsableSengenSource) {
      residual.append("macOS 仍列有川源輸入來源，請在鍵盤設定移除。")
    }
  } catch { residual.append("無法查核 macOS 輸入來源狀態。") }
  if residual.isEmpty {
    _ = window.ask(title: "已完整移除川源",
      detail: "已移除程式及目前帳號可確認的川源專屬資料、記憶、詞庫、設定及備份。其他帳號、使用者自行匯出的檔案及系統備份不受影響。",
      action: "完成", secondary: nil)
  } else {
    _ = window.ask(title: "仍有待處理項目",
      detail: "已清除可安全確認的川源資料。以下項目尚未清除或無法查核，請保留此清單，不會自動刪除其他資料。\n\n" + Array(Set(residual)).sorted().joined(separator: "\n"),
      action: "完成", secondary: nil)
  }
}

@MainActor
private func confirmFullRemoval(_ window: SengenSetupWindow, plan: SengenCleanupPlan, system: Bool) -> Bool {
  let shared = systemResiduePaths()
  let scope = system ? "\n\n系統程式及共用復原備份／收據的移除需管理員授權，並影響其他帳號可用的程式；不清除其他帳號的個人資料。" :
    (shared.isEmpty ? "" : "\n\n已偵測共用川源備份／收據，須先取得管理員授權清除。拒絕授權時不會解除個人安裝或清除個人資料。")
  return window.ask(title: "確認完整移除？", detail: plan.confirmation + scope + "\n\n這些資料將無法透過川源復原。確定永久清除？", action: "完整移除", secondary: "取消")
}

@MainActor
private func remove(_ window: SengenSetupWindow, system: Bool, offered: SengenSetupVersion, installed: SengenSetupVersion?) throws {
  let path = system ? systemApp.path : userApp.path
  let scope = system ? "\n\n此為系統級安裝，需要管理員授權，將影響其他 Mac 帳號可用的程式，但不清除其他帳號個人資料。" : ""
  window.setPage(2, total: 4)
  let mode = window.chooseRemovalScope(detail: "請選擇是否保留個人詞庫、選字記憶及偏好設定。\n\n" + path + scope)
  if mode == .cancel { return }
  let full = mode == .complete
  window.setPage(3, total: 4)
  var plan: SengenCleanupPlan?
  if full {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.installer").isEmpty else {
      throw failure("請先關閉 macOS 安裝程式，再執行完整移除。")
    }
    guard let installed, installed <= offered else { throw failure("已安裝版本較新，請使用新版 Setup 完整移除，以免遺漏新版資料。") }
    let proposed = SengenCleanupPlan.make()
    guard confirmFullRemoval(window, plan: proposed, system: system) else { return }
    plan = proposed
  } else {
    guard window.ask(title: "解除安裝川源輸入法？",
      detail: "將移除以下川源安裝，並保留個人詞庫、選字記憶及偏好設定。\n\n" + path + scope,
      action: "解除安裝") else { return }
  }
  let recovery: String
  if system {
    guard !present(userApp), try validatedInstallation(systemApp), try version(systemApp) == installed else { throw failure("安裝位置或版本已變更。") }
    guard let saved = try removeSystem(window: window, snapshot: SourceSnapshot(), purge: full) else { return }
    recovery = saved
  } else {
    guard !present(systemApp), try validatedInstallation(userApp), try version(userApp) == installed else { throw failure("安裝位置或版本已變更。") }
    if full, try !purgeSystemResidueBeforePersonalRemoval(window) { return }
    recovery = try removePersonal().path
  }
  if let plan {
    completeRemovalReport(window, plan: plan)
  } else {
    window.showLastPage()
    _ = window.ask(title: "已解除安裝川源", detail: "個人詞庫、選字記憶及偏好設定均保留。\n\n程式復原備份：\n" + recovery + "\n\n若選單仍顯示川源，請在鍵盤設定移除該輸入來源。", action: "完成", secondary: nil)
  }
}

@MainActor
private func clearResidual(_ window: SengenSetupWindow) throws {
  guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.installer").isEmpty else {
    throw failure("請先關閉 macOS 安裝程式，再清除殘留資料。")
  }
  guard SengenCleanupPlan.confirmedAbsent(userApp), SengenCleanupPlan.confirmedAbsent(systemApp) else { throw failure("川源已重新安裝，請使用解除安裝功能。") }
  let plan = SengenCleanupPlan.make()
  window.setPage(2, total: 3)
  guard confirmFullRemoval(window, plan: plan, system: false) else { return }
  guard try purgeSystemResidueBeforePersonalRemoval(window) else { return }
  guard !present(userApp), !present(systemApp) else { throw failure("安裝狀態已變更。") }
  try stopInputMethod()
  completeRemovalReport(window, plan: plan)
}

@MainActor
private func setup() throws {
  let window = SengenSetupWindow(title: "川源輸入法安裝管理程式", detail: "", action: "安裝")
  defer { window.close() }
  do {
    try requireConsoleAccount()
    let offered = try offeredVersion()
    let user = try validatedInstallation(userApp)
    let system = try validatedInstallation(systemApp)
    guard !(user && system) else { throw failure("個人與系統目錄皆有川源，為避免重複識別碼與錯誤移除，請先由維護工具處理。此次未變更任何設定。") }
    let installedURL = user ? userApp : systemApp
    let installed = user || system ? try version(installedURL) : nil
    let info = "已安裝版本：" + (installed?.description ?? "尚未安裝") + "\n安裝器版本：" + offered.description + "\n\n"
    var selectedScope:SengenSetupWindow.InstallScope = .personal
    // Only pre-transaction Back results can return to this menu.
    while true {
      let choice: SengenSetupWindow.Choice
      var deployAllowed = false
      var activationOnly = false
      if let installed {
        if offered < installed {
          activationOnly = !enabled() && ((try? signedBundle(installedURL)) == true)
          window.setPage(1, total: activationOnly ? 2 : 1)
          choice = window.choose(title: "已安裝較新版本", detail: info + "目前版本比此安裝器提供的版本新，無須更新。" + (activationOnly ? "\n川源尚未啟用，可開啟設定加入輸入方式。" : ""), action: activationOnly ? "啟用" : "完成", secondary: activationOnly ? "關閉" : nil, allowRemoval: true)
        } else if system {
          deployAllowed = true
          window.setPage(1, total: selectedScope == .system ? 3 : 4)
          choice = window.choose(title: installed < offered ? "更新川源輸入法" : "川源輸入法已安裝", detail: info + (installed < offered ? "可更新現有系統安裝，或遷移至目前帳號。" : "目前為所有使用者安裝，可變更安裝方式。") + "\n個人資料保留。", action: installed < offered ? "更新" : "安裝方式", allowRemoval: true)
        } else if installed < offered {
          deployAllowed = true
          window.setPage(1, total: 3)
          choice = window.choose(title: "更新川源輸入法", detail: info + "更新會保留個人詞庫、選字記憶及偏好設定。確認完成組字後，如目前使用川源，將自動嘗試切換至 ABC，更新成功後再嘗試切回川源。", action: "更新", allowRemoval: true)
        } else if try !signedBundle(installedURL) {
          deployAllowed = true
          window.setPage(1, total: 3)
          choice = window.choose(title: "川源需要修復", detail: info + "已安裝的 App 未通過簽章完整性檢查，可使用本安裝器修復，個人資料保留。", action: "修復", allowRemoval: true)
        } else {
          activationOnly = !enabled()
          window.setPage(1, total: activationOnly ? 2 : 1)
          choice = window.choose(title: "川源輸入法已安裝", detail: info + "已安裝此版本，無須更新。" + (activationOnly ? "\n川源尚未啟用，可開啟設定加入輸入方式。" : ""), action: activationOnly ? "啟用" : "完成", secondary: activationOnly ? "關閉" : nil, allowRemoval: true)
        }
      } else {
        let plan = SengenCleanupPlan.make()
        let hasResiduals=plan.hasResiduals || !systemResiduePaths().isEmpty
        if hasResiduals {
          window.setPage(1, total: selectedScope == .system ? 3 : 4)
          let residualChoice = window.choose(title: "安裝川源輸入法", detail: info + "偵測到先前保留的川源資料。可重新安裝使用，或清除殘留資料。", action: "安裝", secondary: nil, allowRemoval: true, alternateTitle: "清除殘留資料")
          switch residualChoice {
          case .cancel: return
          case .remove: try withOperationLock { try clearResidual(window) }; return
          case .primary: break
          }
        }
        var step:SengenSetupWindow.Step = .cancel
        try withOperationLock {
          step=try chooseInstallScope(window,offered:offered,installed:nil,selected:&selectedScope,allowBack:hasResiduals)
        }
        if step == .back {continue}
        return
      }
      switch choice {
      case .cancel: return
      case .remove: try withOperationLock { try remove(window, system: system, offered: offered, installed: installed) };return
      case .primary:
        if activationOnly {
          try withOperationLock {
            guard try validatedInstallation(installedURL), try version(installedURL) == installed,
                  try signedBundle(installedURL), !(present(userApp) && present(systemApp)) else {
              throw failure("安裝狀態已變更，請重新開啟管理程式。")
            }
            let registrationFailed = TISRegisterInputSource(installedURL as CFURL) != noErr
            finishActivation(window, replacing: false, forceReview: true, registrationFailed: registrationFailed)
          }
          return
        }
        guard deployAllowed else { return }
        var step:SengenSetupWindow.Step = .cancel
        try withOperationLock {
          if system {
            step=try chooseInstallScope(window,offered:offered,installed:installed,selected:&selectedScope,allowBack:true)
          } else {
            window.setPage(2, total: 3)
            step=window.confirmStep(title:"確認更新或修復",detail:"請先完成目前組字。確認後將保留個人資料；若目前使用川源，Setup 將嘗試切換至 ABC，更新成功後再嘗試切回川源。",
              action:"繼續")
            if step == .proceed {
              step=try deploy(window,offered:offered,installed:installed,migrate:false)
            }
          }
        }
        if step == .back {continue}
        return
      }
    }
  } catch {
    _ = window.ask(title: "未能完成作業", detail: error.localizedDescription, action: "完成", secondary: nil, outcome: .failed)
  }
}

private func selfTest() throws {
  try SengenSetupVersion.selfTest()
  try SengenCleanupPlan.selfTest()
  let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
  let fixture = root.appendingPathComponent("Sengen.app")
  try files.createDirectory(at: fixture.appendingPathComponent("Contents"), withIntermediateDirectories: true)
  defer { try? files.removeItem(at: root) }
  let plist = fixture.appendingPathComponent("Contents/Info.plist")
  let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": identifier, "TISInputSourceID": identifier, "CFBundleShortVersionString": "2.0.0-rc.5", "CFBundleVersion": "14"], format: .xml, options: 0)
  try data.write(to: plist)
  guard try validatedInstallation(fixture), try version(fixture) == SengenSetupVersion("2.0.0-rc.5", "14") else { throw failure("測試 App 身分失敗。") }
  let link = root.appendingPathComponent("Linked.app")
  try files.createSymbolicLink(at: link, withDestinationURL: fixture)
  var rejected = false
  do { _ = try validatedInstallation(link) } catch { rejected = true }
  guard rejected else { throw failure("未拒絕符號連結。") }
  print("SETUP_SAFETY_SELF_TEST_PASS")
}

switch Array(CommandLine.arguments.dropFirst()) {
case ["--verify-ui-assets"]:
  guard sengenSetupArtworkIsValid() else { exit(EXIT_FAILURE) }
  print("SETUP_ARTWORK_DECODE_PASS")
case ["--verify-payload"]:
  do {
    _ = try verifiedArchive()
    _ = try verifiedSystemPackage()
    guard sengenVerifiedTutorialURL() != nil else { throw failure("啟用教學影片完整性檢查失敗。") }
    print("SETUP_TUTORIAL_VERIFY_PASS")
    print("SETUP_ARCHIVE_VERIFY_PASS")
    print("SETUP_SYSTEM_PKG_VERIFY_PASS")
  }
  catch { fputs("\(error)\n", stderr); exit(EXIT_FAILURE) }
case ["--self-test"]:
  do { try selfTest() } catch { fputs("\(error)\n", stderr); exit(EXIT_FAILURE) }
case ["--preview-ui"]:
  MainActor.assumeIsolated { sengenPreviewSetup(destructive: false) }
case ["--preview-remove"]:
  MainActor.assumeIsolated { sengenPreviewSetup(destructive: true) }
case ["--preview-scope"]:
  MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.activate(ignoringOtherApps: true)
    let window = SengenSetupWindow(title: "選擇安裝方式", detail: "", action: "繼續")
    defer { window.close() }
    let scope = window.chooseScope(detail: "介面預覽：不會安裝程式或開啟系統安裝器。")
    if scope == .system {
      _ = window.ask(title: "為所有使用者安裝", detail: systemHandoffGuide, action: "開啟安裝程式", secondary: "返回", tutorial: true)
    }
    print("PREVIEW_SCOPE_NO_ACTION")
  }
case []:
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  app.activate(ignoringOtherApps: true)
  do { try MainActor.assumeIsolated { try setup() } }
  catch { fputs("Setup blocked: \(error)\n", stderr); exit(EXIT_FAILURE) }
default: exit(EXIT_FAILURE)
}
