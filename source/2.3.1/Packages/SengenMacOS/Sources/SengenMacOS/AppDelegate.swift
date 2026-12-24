// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import OSLog
// MARK: - AppDelegate

@objc(AppDelegate)
public final class AppDelegate: NSObject, NSApplicationDelegate {
  // MARK: Public

  public static let shared = AppDelegate()

  // MARK: Private

  private static var folderMonitor = NSMutex<FolderMonitor>(
    FolderMonitor(
      url: URL(fileURLWithPath: LXMgr.dataFolderPath(isDefaultFolder: false))
    )
  )
}

// MARK: - Private Functions

extension AppDelegate {
  private static func reloadOnFolderChangeHappens(forced: Bool) {
    // 拖 100ms 再重載，畢竟有些有特殊需求的使用者可能會想使用巨型自訂語彙檔案。
    asyncOnMain(after: 0.1) {
      // forced 用於剛剛切換了辭典檔案目錄的場合。
      // 先執行 initUserLexicons() 可以在目標辭典檔案不存在的情況下先行生成空白範本檔案。
      if PrefMgr.shared.shouldAutoReloadUserDataFiles || forced {
        vCLog("[FolderMonitor] Reloading user dictionaries.")
        LXMgr.initUserLexicons()
      }
      asyncOnMain(after: 0.1) {
        if PrefMgr.shared.phraseEditorAutoReloadExternalModifications {
          Broadcaster.shared.postEventForReloadingPhraseEditor()
        }
      }
    }
  }

  /// 在指定時間內暫時忽略使用者資料夾的檔案事件。
  func suppressUserDataMonitor(for interval: TimeInterval) {
    Self.folderMonitor.value.suppressEvents(for: interval)
  }
}

// MARK: - Public Functions

extension AppDelegate {
  public func applicationWillFinishLaunching(_: Notification) {
    let launchStart = DispatchTime.now().uptimeNanoseconds
    SengenAppearanceSettings.applyDockPolicy()
    if !UserDefaults.standard.bool(forKey: "SengenNewZhuyinDefaultsV1") {
      let prefs = PrefMgr.shared
      var clients = prefs.clientsIMKTextInputIncapable
      clients["com.openai.chat"] = false
      clients["com.openai.codex"] = false
      prefs.clientsIMKTextInputIncapable = clients
      prefs.candidateKeys = "123456789"
      prefs.useHorizontalCandidateList = false
      prefs.candidateWindowShowOnlyOneLine = true
      prefs.showModeDescriptionOnActivatingServer = true
      prefs.spaceKeyBehaviorAgainstICB = 1
      prefs.halfWidthPunctuationEnabled = false
      UserDefaults.standard.set(true, forKey: "SengenNewZhuyinDefaultsV1")
    }
    // 「rear」是唯音以字詞為參照的命名：游標停在詞尾，對應微軟新注音的選字習慣。
    // 首次套用時也修正舊版川源測試設定中已儲存的 false，之後不再覆蓋使用者設定。
    if !UserDefaults.standard.bool(forKey: "SengenMicrosoftCandidateCursorV1") {
      PrefMgr.shared.useRearCursorMode = true
      UserDefaults.standard.set(true, forKey: "SengenMicrosoftCandidateCursorV1")
    }
    if !UserDefaults.standard.bool(forKey: "SengenShiftHintV2") {
      PrefMgr.shared.showModeDescriptionOnActivatingServer = false
      PrefMgr.shared.showNotificationsWhenTogglingShift = true
      UserDefaults.standard.set(true, forKey: "SengenShiftHintV2")
    }
    // Once-only reset requested for the rare-character toggle; later user choices persist.
    if !UserDefaults.standard.bool(forKey: "SengenRareCandidatesOptInV1") {
      PrefMgr.shared.cns11643Enabled = false
      UserDefaults.standard.set(true, forKey: "SengenRareCandidatesOptInV1")
    }
    PrefMgr.shared.fixOddPreferences()

    // 先註冊允許的 selector 白名單，再啟用最終完整性檢查。
    // （檔案層級的 private let 惰性初期化技巧無法在 Swift 中自動觸發。）
    CandidateTextService.registerAllowedSelectors
    CandidateTextService.enableFinalSanityCheck()
    let setupEnd = DispatchTime.now().uptimeNanoseconds

    // 將不需要阻塞啟動流程的初期化工作延後至下一個 RunLoop 迭代。
    asyncOnMain {
      // 安全代理檢查（行程掃描）與語音引擎預熱無需在啟動瞬間完成。
      let scanStart = DispatchTime.now().uptimeNanoseconds
      SecurityAgentHelper.shared.timer?.fire()
      let scanEnd = DispatchTime.now().uptimeNanoseconds
      SpeechSputnik.shared.refreshStatus()
      let speechEnd = DispatchTime.now().uptimeNanoseconds
      Logger(subsystem: "dev.yorkson99.inputmethod.Sengen", category: "InputFlow")
        .debug("cold_phase=launch setup_ms=\(Double(setupEnd - launchStart) / 1e6, privacy: .public) queue_ms=\(Double(scanStart - setupEnd) / 1e6, privacy: .public) scan_ms=\(Double(scanEnd - scanStart) / 1e6, privacy: .public) speech_ms=\(Double(speechEnd - scanEnd) / 1e6, privacy: .public)")
    }

    // 一旦發現與使用者漸退模組的觀察行為有關的崩潰標記被開啟：
    // 如果有開啟 Debug 模式的話，就將既有的漸退記憶資料檔案更名＋打上當時的時間戳。
    // 如果沒有開啟 Debug 模式的話，則將漸退記憶資料直接清空。
    if PrefMgr.shared.failureFlagForPOMObservation {
      PrefMgr.shared.failureFlagForPOMObservation = false
      asyncOnMain {
        LXMgr.relocateWreckedPOMData()
      }
    }

    // 核心辭典連線、磁帶載入、使用者語模初期化：
    // 延後至下一個 RunLoop 迭代以避免阻塞 applicationWillFinishLaunching。
    asyncOnMain {
      #if SENGEN_YUKIBA_RUNTIME
      let s8SourceStart = DispatchTime.now().uptimeNanoseconds
      #endif
      LXMgr.connectCoreDB()
      #if SENGEN_YUKIBA_RUNTIME
      let s8CoreReady = DispatchTime.now().uptimeNanoseconds
      #endif
      LXMgr.loadCassetteData()
      LXMgr.initUserLexicons()
      #if SENGEN_YUKIBA_RUNTIME
      SengenYukibaRuntime.sourceInitializationScheduled(
        coreMs: Double(s8CoreReady - s8SourceStart) / 1_000_000,
        userSourceMs: Double(DispatchTime.now().uptimeNanoseconds - s8CoreReady) / 1_000_000
      )
      #endif
      Self.folderMonitor.withLock { lockedMonitor in
        lockedMonitor.folderDidChange = { Self.reloadOnFolderChangeHappens(forced: false) }
        if LXMgr.userDataFolderExists { lockedMonitor.startMonitoring() }
      }
    }
  }

  public func applicationWillTerminate(_: Notification) {
    #if SENGEN_YUKIBA_RUNTIME
    SengenYukibaRuntime.invalidate()
    #endif
    // 確保應用終止時停止所有已啟動的 security-scoped 資源
    BookmarkManager.shared.stopAllSecurityScopedAccesses()
  }

  public func updateDirectoryMonitorPath() {
    let newPath = LXMgr.dataFolderPath(isDefaultFolder: false)
    Self.folderMonitor.withLock { lockedMonitor in
      lockedMonitor.stopMonitoring()
      lockedMonitor = FolderMonitor(
        url: URL(fileURLWithPath: newPath)
      )
      lockedMonitor.folderDidChange = { Self.reloadOnFolderChangeHappens(forced: false) }
      if LXMgr.userDataFolderExists { // 沒有資料夾的話，FolderMonitor 會崩潰。
        lockedMonitor.startMonitoring()
        Self.reloadOnFolderChangeHappens(forced: true)
      }
    }
  }

  public func selfUninstall() {
    #if SENGEN_STG_BUILD
      return // Dedicated STG lifecycle tool only; never use legacy guidance.
    #endif
    let content = String(
      format: "i18n:InfoMessage.UninstallConfirmation".i18n
    )
    let alert = NSAlert()
    alert.messageText = "i18n:Uninstaller.Title".i18n
    alert.informativeText = content
    alert.addButton(withTitle: "i18n:Common.OK".i18n)
    if #available(macOS 11, *) {
      alert.buttons.forEach { button in
        button.hasDestructiveAction = true
      }
    }
    alert.addButton(withTitle: "i18n:Common.NotNow".i18n)
    let result = alert.runModal()
    NSApp.popup()
    guard result == NSApplication.ModalResponse.alertFirstButtonReturn else { return }
    Uninstaller.showUninstallFailureGuidance()
    // Open Finder to reveal the three relevant locations so the user can remove them manually.
    FileOpenMethod.finder.open(url: URL(fileURLWithPath: LXMgr.dataFolderPath(isDefaultFolder: false)))
    FileOpenMethod.finder.open(url: LXMgr.appSupportURL)
    FileOpenMethod.finder.open(url: Bundle.main.bundleURL)
  }

  /// 檢查該程式本身的記憶體佔用量。
  /// - Returns: 記憶體佔用量（MiB）。
  ///
  /// 自 macOS 26（Liquid Glass）起，Activity Monitor 显示的「記憶體」
  /// （`phys_footprint`）在 Apple Silicon 上會納入 WindowServer / GPU
  /// 共享表面等系統渲染開銷，容易在液態玻璃啟用時出現假性偏高。
  /// 因此自盡閥值改以「匿名私有記憶體」（`task_vm_info.internal`）為
  /// 主要指標——該值只含 heap / stack / SQLite private cache 等真正
  /// 由本程序獨佔的記憶體，不會被 graphics / neural engine RAM 欺騙。
  @discardableResult
  public func checkMemoryUsage() -> Double {
    // 先釋放 malloc zone 中未使用的頁面，讓後續讀到的值更貼近
    // 真正佔用的物理記憶體。這對自盡機制至關重要，否則 allocator
    // 可能保留大量空閒區而造成假高值。
    NSApplication.purgeMallocZones()

    func sample() -> Double {
      guard let bytes = NSApplication.memoryFootprintAnonymous else { return 0 }
      return (Double(bytes) / 1_024 / 1_024).rounded(toPlaces: 1)
    }

    let currentMemorySize = sample()
    // 若第一次看起來超標，延遲短暫再測一次，避免因瞬間峰值就發起
    // 自殺。第二次的數值將決定是否發動。
    if currentMemorySize >= 1_536 {
      asyncOnMain(after: 0.25) { [weak self] in
        guard let self = self else { return }
        let secondSample = sample()
        if secondSample >= 1_536 {
          self.memoryExceededNotification(size: secondSample)
        }
      }
    }

    return currentMemorySize
  }

  private func memoryExceededNotification(size: Double) {
    vCLog("WARNING: EXCESSIVE PRIVATE MEMORY (\(size)MB).")
    asyncOnMain(after: 0.3) {
      NSApp.terminate(self)
    }
  }

  /// 以此取代 `MainMenu.xib`。
  public func buildNSAppMainMenu() -> NSMenu {
    NSMenu(title: "MainMenu").appendItems {
      NSMenu.buildSubMenu(verbatim: "vChewing") {
        NSMenu.Item.separator()
        NSMenu.Item("Close")?
          .act(#selector(NSWindow.performClose(_:)))
          .hotkey("w", mask: [.command])
      }

      NSMenu.buildSubMenu(verbatim: "Edit") {
        NSMenu.Item("Undo")?
          .act(#selector(UndoManager.undo))
          .hotkey("z", mask: [.command])
        NSMenu.Item("Redo")?
          .act(#selector(UndoManager.redo))
          .hotkey("Z", mask: [.command, .shift])
        NSMenu.Item.separator()
        NSMenu.Item("Cut")?
          .act(#selector(NSText.cut(_:)))
          .hotkey("x", mask: [.command])
        NSMenu.Item("Copy")?
          .act(#selector(NSText.copy(_:)))
          .hotkey("c", mask: [.command])
        NSMenu.Item("Paste")?
          .act(#selector(NSText.paste(_:)))
          .hotkey("v", mask: [.command])
        NSMenu.Item("Select All")?
          .act(#selector(NSText.selectAll(_:)))
          .hotkey("a", mask: [.command])
        NSMenu.Item.separator()
      }
    }
  }
}
