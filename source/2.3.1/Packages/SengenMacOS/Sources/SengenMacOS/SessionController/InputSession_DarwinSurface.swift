// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Carbon.HIToolbox
import ApplicationServices
import os
import SengenIMKAdapter
import SengenInputRuntime
import Shared
import SengenMacServices
import SwiftExtension

// MARK: - IMKInputSessionController + SessionClientProxy

/// Darwin 端的 IMK 客戶端 proxy 直接滿足跨平台的 SessionClientProxy 協定。
#if hasFeature(RetroactiveAttribute)
  extension IMKInputSessionController: @retroactive SessionClientProxy {}
#else
  extension IMKInputSessionController: SessionClientProxy {}
#endif

// MARK: - ControllerAddrSentinel

/// 對 controller 記憶體位址做生命週期核驗的輕量包裝。
/// 僅在 controller 存活時允許解讀其位址。
public struct ControllerAddrSentinel: Sendable {
  // MARK: Lifecycle

  init(addr: UInt) {
    self.addr = addr
  }

  // MARK: Internal

  let addr: UInt

  var unwrapped: UInt? {
    if OSUtils.isRunningUnitTests {
      guard addr == 0 else { return nil }
    } else {
      guard IMKControllerLifetimeTracker.shared().isAddressAlive(addr) else { return nil }
    }
    return addr
  }
}

// MARK: - InputSession 的 Darwin 專屬表面

extension InputSession {
  // MARK: Lifecycle

  public convenience init(controller inputController: IMKInputSessionController?) {
    var controllerAddr: UInt?
    var clientProxy: (any SessionClientProxy)?
    if let inputController {
      controllerAddr = UInt(bitPattern: Unmanaged.passUnretained(inputController).toOpaque())
      clientProxy = inputController as any SessionClientProxy
    }
    self.init(
      preallocated: (),
      manuallyAssignedClientProxy: clientProxy,
      controllerAddr: controllerAddr
    )
    vCLog("InputSession constructed. ID: \(id.uuidString)")
  }

  // MARK: Public

  /// IMKInputController 副本。
  public var inputController: IMKInputSessionController? {
    guard let addr = inputControllerAssignedAddr,
          IMKControllerLifetimeTracker.shared().isAddressAlive(addr),
          let opaque = UnsafeRawPointer(bitPattern: addr)
    else { return nil }
    return Unmanaged<IMKInputSessionController>.fromOpaque(opaque).takeUnretainedValue()
  }

  fileprivate func sengenTextBeforeCaret(allowRecentCommitFallback: Bool = true) -> String? {
    guard !host.isSecureInputActive() else { sengenRecentCommit = nil; return nil }
    let recent = allowRecentCommitFallback ? sengenRecentCommit : nil
    if allowRecentCommitFallback { sengenRecentCommit = nil }
    guard let controller = inputController, controller.hasClient() else { return nil }
    let selected = controller.clientSelectedRange()
    let marked = controller.clientMarkedRange()
    // The client may report the caret inside the pending Zhuyin mark.
    // The marked range start is the boundary before that new composition.
    let hasMark = marked.location != NSNotFound && marked.length > 0
    let boundary = hasMark ? marked.location : selected.location
    guard selected.length == 0, boundary != NSNotFound, boundary > 0 else {
      SengenInputFlowDiagnostics.record("context.caret.unavailable")
      return nil
    }
    let length = min(boundary, 24)
    let range = NSRange(location: boundary - length, length: length)
    if let text = controller.clientAttributedSubstring(fromRange: range)?.string, !text.isEmpty,
      allowRecentCommitFallback || text.utf16.count == length {
      SengenInputFlowDiagnostics.record("context.host.available")
      return text
    }
    if let recent, recent.caret == boundary,
       Date.timeIntervalSinceReferenceDate - recent.time < 15 {
      SengenInputFlowDiagnostics.record("context.fallback.used")
      return recent.suffix
    }
    SengenInputFlowDiagnostics.record("context.source.missing")
    return nil
  }

  /// 重新綁定至新的 IMKInputSessionController。
  public func reassign(to controller: IMKInputSessionController) {
    let newAddr = UInt(bitPattern: Unmanaged.passUnretained(controller).toOpaque())
    #if SENGEN_YUKIBA_RUNTIME
    SengenYukibaRuntime.invalidate()
    #endif
    reassign(toAddr: newAddr)
    inputHandler?.assembler.updateSengenPrecedingContext(nil)
    sengenPrecedingTextProvider = { [weak self] in self?.sengenTextBeforeCaret() }
    sengenVerifiedPrecedingTextProvider = { [weak self] in
      self?.sengenTextBeforeCaret(allowRecentCommitFallback: false)
    }
    sengenDidInsertText = { [weak self] text in
      guard let self, let controller = self.inputController else { return }
      #if SENGEN_YUKIBA_RUNTIME
      if !text.isEmpty, self.inputMode == .imeModeCHT, !self.isASCIIMode,
         !self.host.isSecureInputActive() {
        SengenYukibaRuntime.didSendFirstHomaCommit()
      }
      #endif
      self.sengenRecentCommit = nil
      let caret = controller.clientSelectedRange()
      guard caret.length == 0, caret.location != NSNotFound, caret.location > 0 else {
        SengenInputFlowDiagnostics.record("context.commit.caretUnavailable")
        return
      }
      SengenInputFlowDiagnostics.record("context.commit.cached")
      self.sengenRecentCommit = (String(text.suffix(12)), caret.location, Date.timeIntervalSinceReferenceDate)
    }
    replacementRangeProvider = { [weak self] in
      self?.inputController?.replacementRange() ?? .init(location: NSNotFound, length: NSNotFound)
    }
    sengenA2Status = { [weak self] in self?.inputController?.recoveryA2Status() ?? "idle" }
    sengenA2Discard = { [weak self] in self?.inputController?.recoveryA2Discard() }
    sengenA2Cancel = { [weak self] in self?.inputController?.recoveryA2Cancel() ?? false }
    deletedTailHintHide = { [weak self] in
      guard let self, self.isCurrentSession else { return }
      self.ui?.statusUI?.hide(ifTextHasPrefix: "重播：僅預覽 ")
      for preference in 0...2 {
        self.ui?.statusUI?.hide(ifTextHasPrefix: Self.deletedTailHintText(for: preference))
      }
    }
  }

  /// 該函式的回饋結果決定了輸入法會攔截且捕捉哪些類型的輸入裝置操作事件。
  ///
  /// 一個客體應用會與輸入法共同確認某個輸入裝置操作事件是否可以觸發輸入法內的某個方法。預設情況下，
  /// 該函式僅響應 Swift 的「`NSEvent.EventTypeMask = [.keyDown]`」，也就是 ObjC 當中的「`NSKeyDownMask`」。
  /// 如果您的輸入法「僅攔截」鍵盤按鍵事件處理的話，IMK 會預設啟用這些對滑鼠的操作：當組字區存在時，
  /// 如果使用者用滑鼠點擊了該文字輸入區內的組字區以外的區域的話，則該組字區的顯示內容會被直接藉由
  /// 「`commitComposition(_ message)`」遞交給客體。
  /// - Parameter sender: 呼叫了該函式的客體（無須使用）。
  /// - Returns: 返回一個 uint，其中承載了與系統 NSEvent 操作事件有關的掩碼集合（詳見 NSEvent.h）。
  public func recognizedEvents() -> UInt {
    let events: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .keyUp]
    return UInt(events.rawValue)
  }

  public func showPreferences() {
    resetInputHandler()
    clearInlineDisplay()
    SengenPreferences.show()
    NSApp.popup()
  }

  // MARK: - IMKInputController surface

  public func updateComposition() {
    inputController?.updateComposition()
  }

  public func cancelComposition() {
    inputController?.cancelComposition()
  }

  public func compositionAttributes(at range: NSRange) -> NSMutableDictionary {
    inputController?.compositionAttributes(at: range) ?? .init()
  }

  public func mark(forStyle style: Int, at range: NSRange) -> [AnyHashable: Any] {
    inputController?.mark(forStyle: style, at: range) ?? [:]
  }

  public func doCommand(by aSelector: Selector, command infoDictionary: [AnyHashable: Any]) {
    inputController?.doCommand(by: aSelector, command: infoDictionary)
  }

  public func menu() -> NSMenu? { inputController?.menu() }

  public func delegate() -> Any? { inputController?.delegate() }

  public func setDelegate(_ newDelegate: Any?) { inputController?.setDelegate(newDelegate) }

  public func server() -> IMKServer { inputController!.server() }

  /// 共用的 NSAlert 副本、用於在輸入法切換失敗時提示使用者修改系統偏好設定。
  public var sharedAlertForInputModeToggling: NSAlert {
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = "i18n:InputMode.TargetInputModeActivationRequired".i18n
    alert
      .informativeText =
      "i18n:InfoMessage.ProceedingToSystemPreferences".i18n
    alert.addButton(withTitle: "i18n:Common.OK".i18n)
    return alert
  }
}

#if SENGEN_STG_RUNTIME_TRIAL
// Only the bundled synthetic client can request this exact K.1 transaction.
@MainActor private enum SengenK1Acceptance {
  static let hostID = "dev.yorkson99.sengen.stg.acceptance"
  static let prefix = "甲😀"
  static let suffix = "右界"
  static let original = "a"
  static let replacement = "ㄚ"

  struct Evidence {
    let session: UUID
    let identifier: String
    let pid: pid_t
    let pointer: ObjectIdentifier
    let deadline: UInt64
  }

  static var pending: Evidence?
  static let logger = Logger(subsystem: "dev.yorkson99.inputmethod.SengenSTG", category: "K1Acceptance")

  static func trace(_ stage: String) {
    logger.notice("\(stage, privacy: .public)")
  }

  static func client(_ session: InputSession, requireASCII: Bool = true)
    -> (IMKInputSessionController, String, pid_t)? {
    guard !session.host.isSecureInputActive() else { trace("secure"); return nil }
    guard session.isActivated, !requireASCII || session.isASCIIMode
    else { trace("session_mode"); return nil }
    guard let active = NSWorkspace.shared.frontmostApplication, active.bundleIdentifier == hostID
    else { trace("foreground"); return nil }
    guard let controller = session.inputController, controller.hasClient(),
          controller.clientBundleIdentifier() == hostID
    else { trace("client_bundle"); return nil }
    guard let identifier = controller.clientUniqueIdentifierString(), !identifier.isEmpty
    else { trace("client_identifier"); return nil }
    return (controller, identifier, active.processIdentifier)
  }

  // Read-only capability matrix for the fixed synthetic host. A failed marked-range
  // query must not conceal other API results. Never use these observations to arm
  // a transaction, infer an empty mark, learn a word, or read a real document.
  static func probeReadCapabilities(_ session: InputSession, expectedPrefix: String,
                                    expectedTotal: Int, phase: String) {
    guard let (controller, identifier, pid) = client(session, requireASCII: false) else { return }
    let ascii = session.isASCIIMode
    func sameScope() -> Bool {
      guard session.isASCIIMode == ascii
      else { trace("matrix_\(phase)_scope_mode"); return false }
      guard let (again, stableID, stablePID) = client(session, requireASCII: false)
      else { trace("matrix_\(phase)_scope_client_unavailable"); return false }
      let sameController = again === controller
      let sameIdentifier = stableID == identifier
      let samePID = stablePID == pid
      if !sameController || !sameIdentifier || !samePID {
        trace("matrix_\(phase)_scope_detail controller=\(sameController) identifier=\(sameIdentifier) pid=\(samePID)")
      }
      return sameController && sameIdentifier && samePID
    }
    let caret = expectedPrefix.utf16.count
    let range = NSRange(location: 0, length: caret)
    guard caret > 0, caret <= 24, expectedTotal >= caret, expectedTotal <= 64,
          sameScope() else { trace("matrix_\(phase)_scope_rejected"); return }
    let selected = controller.clientSelectedRange()
    guard sameScope() else { trace("matrix_\(phase)_scope_changed"); return }
    let marked = controller.clientMarkedRange()
    guard sameScope() else { trace("matrix_\(phase)_scope_changed"); return }
    let length = controller.clientLength()
    guard sameScope() else { trace("matrix_\(phase)_scope_changed"); return }
    var actual = NSRange(location: NSNotFound, length: NSNotFound)
    let plain = controller.clientString(fromRange: range, actualRange: &actual)
    guard sameScope() else { trace("matrix_\(phase)_scope_changed"); return }
    let attributed = controller.clientAttributedSubstring(fromRange: range)?.string
    guard sameScope() else { trace("matrix_\(phase)_scope_changed"); return }
    let selectedAfter = controller.clientSelectedRange()
    guard sameScope() else { trace("matrix_\(phase)_scope_changed"); return }
    let markedAfter = controller.clientMarkedRange()
    guard sameScope() else { trace("matrix_\(phase)_scope_changed"); return }
    let expectedSelection = NSRange(location: caret, length: 0)
    let plainMatches = plain?.utf16.elementsEqual(expectedPrefix.utf16) == true
    let attributedMatches = attributed?.utf16.elementsEqual(expectedPrefix.utf16) == true
    let markState = marked.length == NSNotFound ? "unknown" :
      (marked.length == 0 ? "empty_reported" :
        (marked.location == NSNotFound ? "invalid" : "present"))
    // Only metadata and equality flags from a known synthetic fixture are logged.
    trace("matrix_\(phase) selected=\(selected == expectedSelection) stable_selection=\(selectedAfter == selected) mark=\(markState) stable_mark=\(markedAfter == marked) length=\(length == expectedTotal) plain_available=\(plain != nil) plain_exact_range=\(actual == range) plain_match=\(plainMatches) attributed_available=\(attributed != nil) attributed_match=\(attributedMatches)")
  }

  static func snapshot(_ session: InputSession, text: String, caret: Int) -> Evidence? {
    guard let (controller, identifier, pid) = client(session) else { return nil }
    let selected = NSRange(location: caret, length: 0)
    guard controller.clientSelectedRange() == selected else { trace("selection"); return nil }
    let marked = controller.clientMarkedRange()
    guard marked.length != NSNotFound else { trace("marked_range_unknown"); return nil }
    guard marked.length == 0 else { trace("existing_mark"); return nil }
    guard controller.clientLength() == text.utf16.count else { trace("length"); return nil }
    let range = NSRange(location: 0, length: text.utf16.count)
    var actual = NSRange(location: NSNotFound, length: 0)
    guard let read = controller.clientString(fromRange: range, actualRange: &actual)
    else { trace("substring_unavailable"); return nil }
    guard actual == range else { trace("substring_range"); return nil }
    guard read.utf16.elementsEqual(text.utf16) else { trace("substring_mismatch"); return nil }
    guard let (again, stableID, stablePID) = client(session), again === controller,
          stableID == identifier, stablePID == pid,
          controller.clientSelectedRange() == selected, controller.clientMarkedRange().length == 0
    else { trace("snapshot_changed"); return nil }
    return Evidence(session: session.id, identifier: identifier, pid: pid,
                    pointer: ObjectIdentifier(controller),
                    deadline: DispatchTime.now().uptimeNanoseconds + 2_000_000_000)
  }

  static func observePassThrough(_ session: InputSession, event: KBEvent,
                                handle: () -> Bool) -> Bool {
    let isFixtureKey = event.keyCode == 0 && event.text == original &&
      !event.isHoldingAny([.shift, .control, .option, .command])
    if isFixtureKey {
      probeReadCapabilities(session, expectedPrefix: prefix,
                            expectedTotal: (prefix + suffix).utf16.count, phase: "english_before")
    }
    let before = isFixtureKey
      ? snapshot(session, text: prefix + suffix, caret: prefix.utf16.count) : nil
    pending = nil
    let handled = handle()
    if !handled { pending = before }
    if before != nil { trace(handled ? "event_consumed" : "pass_through_armed") }
    return handled
  }

  static func readOnlyAfterEvent(_ session: InputSession) {
    pending = nil
    let ascii = session.isASCIIMode
    let expected = prefix + (ascii ? original : "你")
    probeReadCapabilities(session, expectedPrefix: expected,
                          expectedTotal: (expected + suffix).utf16.count,
                          phase: ascii ? "english_after" : "chinese_committed")
  }

  static func replace(_ session: InputSession) {
    let old = pending
    pending = nil
    let caret = prefix.utf16.count + original.utf16.count
    if !session.isASCIIMode {
      // F16 in the existing synthetic host after the fixed ordinary "你" commit.
      // This arm is read-only even when a previous ASCII transaction was pending.
      probeReadCapabilities(session, expectedPrefix: prefix + "你",
                            expectedTotal: (prefix + "你" + suffix).utf16.count,
                            phase: "chinese_committed")
      return
    }
    probeReadCapabilities(session, expectedPrefix: prefix + original,
                          expectedTotal: (prefix + original + suffix).utf16.count,
                          phase: "english_after")
    guard let old else { trace("no_evidence"); return }
    guard DispatchTime.now().uptimeNanoseconds <= old.deadline else { trace("expired"); return }
    guard let after = snapshot(session, text: prefix + original + suffix, caret: caret)
    else { trace("post_read_rejected"); return }
    guard after.session == old.session, after.identifier == old.identifier,
          after.pid == old.pid, after.pointer == old.pointer,
          let (controller, identifier, pid) = client(session),
          identifier == old.identifier, pid == old.pid, ObjectIdentifier(controller) == old.pointer
    else { trace("scope_changed"); return }
    trace("replacement_dispatch")
    controller.clientMarkedTextSetup(with: NSAttributedString(string: replacement),
      selectionRange: NSRange(location: replacement.utf16.count, length: 0),
      replacementRange: NSRange(location: prefix.utf16.count, length: original.utf16.count))
  }
}
#endif

// MARK: - NSEvent 入口

extension SessionProtocol {
  private static func systemOwnsShortcut(_ code: UInt16, option: Bool, shift: Bool) -> Bool? {
    var list: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&list) == noErr,
          let entries = list?.takeRetainedValue() as? [[String: Any]] else { return nil }
    let mask = Int(cmdKey | shiftKey | optionKey | controlKey)
    let wanted = Int(option ? optionKey : controlKey) | (shift ? Int(shiftKey) : 0)
    return entries.contains { entry in
      guard (entry[kHISymbolicHotKeyEnabled as String] as? NSNumber)?.boolValue == true,
            (entry[kHISymbolicHotKeyCode as String] as? NSNumber)?.intValue == Int(code),
            let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? NSNumber else { return false }
      return (modifiers.intValue & mask) == wanted
    }
  }

  /// 接受所有鍵鼠事件為 NSEvent，讓輸入法判斷是否要處理、該怎樣處理。
  /// 然後再交給 InputHandler.handleEvent() 分診。
  /// - Parameters:
  ///   - event: 裝置操作輸入事件，可能會是 nil。
  ///   - sender: 呼叫了該函式的客體（無須使用）。
  /// - Returns: 回「`true`」以將該按鍵已攔截處理的訊息傳遞給 IMK；回「`false`」則放行、不作處理。
  public func handleNSEvent(
    _ event: NSEvent?
  )
    -> Bool {
    #if SENGEN_YUKIBA_RUNTIME
    if event?.type != .keyUp { SengenYukibaRuntime.invalidate(preserveNative:event?.type == .keyDown) }
    let s8KeyStart = DispatchTime.now().uptimeNanoseconds
    #endif
    // 就這傳入的 NSEvent 都還有可能是 nil，Apple InputMethodKit 團隊到底在搞三小。
    guard let event else {
      resetInputHandler(forceComposerCleanup: true)
      return false
    }
    guard let newEvent = event.copyAsKBEvent else { return false }
    // Check reservations only for eligible chords. No global monitor.
    let letterChord = event.type == .keyDown && newEvent.isHoldingAny([.control, .option])
      && !isASCIIMode && inputMode == .imeModeCHT && inputHandler?.shortcutLetter(newEvent) != nil
    if letterChord {
      let reserved = Self.systemOwnsShortcut(event.keyCode, option: newEvent.isOptionHeld, shift: false)
      // A missing Carbon list is not a positive match. Only accept an already
      // delivered Option letter in marked text in this case.
      if reserved ?? !(newEvent.isOptionHeld && state.type == .ofInputting) { return false }
    }
    if event.type == .keyDown, newEvent.isHoldingAny([.command, .control, .option]),
       newEvent.isMainAreaNumKey, !isASCIIMode, inputMode == .imeModeCHT {
      let flags = newEvent.keyModifierFlags
      if flags.contains(.command) { return false }
      let key = flags.subtracting(.shift)
      let preference = (prefs as? PrefMgr)?.zhuyinRecoveryModifier ?? 0
      if (key == .control && preference == 0) || key == .option {
        if Self.systemOwnsShortcut(event.keyCode, option: key == .option, shift: flags.contains(.shift)) ?? true {
          return false
        }
      }
    }
    #if SENGEN_STG_RUNTIME_TRIAL
      if event.type == .keyDown {
        if let session = self as? InputSession,
           NSWorkspace.shared.frontmostApplication?.bundleIdentifier == SengenK1Acceptance.hostID {
          if event.keyCode == KeyCode.kF17.rawValue {
            SengenK1Acceptance.readOnlyAfterEvent(session)
            return true
          }
          if event.keyCode == KeyCode.kF16.rawValue {
            SengenK1Acceptance.replace(session)
            return true
          }
          if session.isASCIIMode {
            return SengenK1Acceptance.observePassThrough(session, event: newEvent) {
              handleEvent(newEvent)
            }
          }
        }
        SengenK1Acceptance.pending = nil
      }
    #endif
    if event.type == .keyDown, [53, 115, 119, 123, 124, 125, 126].contains(event.keyCode) {
      inputHandler?.assembler.updateSengenPrecedingContext(nil)
      (self as? InputSession)?.sengenRecentCommit = nil
    }
    if event.type == .keyDown, newEvent.isHoldingAny([.control, .command, .option]) {
      (self as? InputSession)?.sengenRecentCommit = nil
    }
    #if SENGEN_YUKIBA_RUNTIME
    let canCapture = event.type == .keyDown &&
      ![53,115,119,123,124,125,126].contains(event.keyCode) &&
      (!newEvent.isHoldingAny([.control,.command,.option]) || (letterChord && state.type == .ofInputting))
    let observedAssembler = SengenYukibaRuntime.nativePrimaryEnabled ? inputHandler?.assembler : nil
    let beforeRequests=observedAssembler?.totalAssemblyRequests ?? 0
    let beforeHoma=observedAssembler?.totalAssemblyHomaRuns ?? 0
    let beforeAdoptions=observedAssembler?.totalEventPrimaryAdoptions ?? 0
    let beforeLight=observedAssembler?.totalExclusiveLightAdoptions ?? 0
    let beforeBase=observedAssembler?.totalExclusiveBaseRuns ?? 0
    let beforeFailures=observedAssembler?.totalExclusiveFailures ?? 0
    let beforeMemoryMisses=observedAssembler?.totalExclusiveMemoryMisses ?? 0
    let nativeAssembler = canCapture
      ? (self as? InputSession).flatMap { SengenYukibaRuntime.beginNativeMemoryEvent($0,keyStart:s8KeyStart) } : nil
    if nativeAssembler==nil {SengenYukibaRuntime.clearNativeCache()}
    defer { nativeAssembler?.primaryEventRouteProvider=nil }
    let captureFacade = canCapture
      ? (self as? InputSession).flatMap { SengenYukibaRuntime.beginHomaCapture($0) } : nil
    let handled = handleEvent(newEvent)
    if let nativeAssembler {
      SengenInputFlowDiagnostics.record("yukiba.native.event attempts=\(nativeAssembler.primaryEventAttempts) adopted=\(nativeAssembler.primaryEventAdoptions) homa_runs=\(nativeAssembler.primaryEventHomaRuns)")
      if nativeAssembler.primaryEventHomaRuns>0 || nativeAssembler.primaryEventAdoptions==0 {
        SengenYukibaRuntime.clearNativeCache()
      }
      nativeAssembler.primaryEventRouteProvider=nil
    }
    if SengenYukibaRuntime.nativePrimaryEnabled,event.type == .keyDown {
      if let observedAssembler,observedAssembler === inputHandler?.assembler {
        let requests=observedAssembler.totalAssemblyRequests &- beforeRequests
        let homa=observedAssembler.totalAssemblyHomaRuns &- beforeHoma
        let adopted=observedAssembler.totalEventPrimaryAdoptions &- beforeAdoptions
        let outcome=nativeAssembler == nil ? "no_provider" : observedAssembler.lastPrimaryRoute.rawValue
        if observedAssembler.yukibaExclusiveEnabled {
          let light=observedAssembler.totalExclusiveLightAdoptions &- beforeLight
          let base=observedAssembler.totalExclusiveBaseRuns &- beforeBase
          let failures=observedAssembler.totalExclusiveFailures &- beforeFailures
          let memoryMisses=observedAssembler.totalExclusiveMemoryMisses &- beforeMemoryMisses
          SengenInputFlowDiagnostics.record("yukiba.exclusive.primary rejection=\(observedAssembler.lastPrimaryRejection.rawValue) filtered=\(observedAssembler.lastPrimaryFilteredGrams)")
          SengenInputFlowDiagnostics.record("yukiba.exclusive.coverage observed=1 requests=\(requests) contextual=\(adopted-light) light=\(light) base_attempts=\(base) failures=\(failures) memory_misses=\(memoryMisses) homa_runs=\(homa) outcome=\(observedAssembler.lastExclusiveOutcome.rawValue)")
        } else {
          SengenInputFlowDiagnostics.record("yukiba.native.coverage observed=1 requests=\(requests) adopted=\(adopted) homa_runs=\(homa) outcome=\(outcome)")
        }
      } else {
        SengenInputFlowDiagnostics.record("yukiba.native.coverage observed=0 reason=assembler_changed_or_missing")
        SengenInputFlowDiagnostics.record("yukiba.exclusive.coverage observed=0 reason=assembler_changed_or_missing")
      }
    }
    let homaFinished=DispatchTime.now().uptimeNanoseconds
    let captured = captureFacade?.sengenYukibaEndHomaCapture()
    if event.type == .keyDown {
      SengenYukibaRuntime.noteFirstHomaKey(start: s8KeyStart, eventTimestamp: event.timestamp)
    }
    if !SengenYukibaRuntime.nativePrimaryEnabled,handled,canCapture,let active=self as? InputSession {
      let sameFacade = captureFacade != nil && captureFacade === active.inputHandler?.currentLM
      let shared=sameFacade ? captured : nil
      if !SengenYukibaRuntime.trySharedProduct(active,keyStart:s8KeyStart,sharedCapture:shared) {
        SengenYukibaRuntime.schedule(active,keyStart:s8KeyStart,sharedCapture:shared,homaFinished:homaFinished)
      }
    }
    return handled
    #else
    return handleEvent(newEvent)
    #endif
  }

  /// 專門用來就地切換繁簡模式的函式。
  /// This method is non-ObjC, requiring an ObjC wrapper.
  public func toggleInputMode() {
    defer { isASCIIMode = false }
    let nowMode = IMEApp.currentInputMode
    guard nowMode != .imeModeNULL else { return }
    modeCheck: for neta in TISInputSource.allRegisteredInstancesOfThisInputMethod {
      guard !neta.isActivated else { continue }
      osCheck: if #unavailable(macOS 12) {
        neta.activate()
        if !neta.isActivated {
          break osCheck
        }
        break modeCheck
      }
      let alert = (self as? InputSession)?.sharedAlertForInputModeToggling ?? NSAlert()
      let result = alert.runModal()
      NSApp.popup()
      if result == NSApplication.ModalResponse.alertFirstButtonReturn {
        neta.activate()
      }
      return
    }
    let status = "i18n:NotificationSwitch.Revolver".i18n
    asyncOnMain(bypassAsync: OSUtils.isRunningUnitTests) {
      SessionHost.shared.notify(
        nowMode.reversed.localizedDescription + "\n" + status
      )
    }
    clientProxy?.clientSelectMode(withModeIdentifier: nowMode.reversed.rawValue)
  }
}

// MARK: - R54 recovery ingress
extension InputSession {
  /// The ordinary event dispatcher remains authoritative. Recovery only
  /// observes actual English pass-through after independent field proof.
  /// The product beta registers a guarded provider; unavailable proof still refuses replacement.
  public func handleRecoveryAwareNSEvent(_ event: NSEvent?) -> Bool {
    // R64: diagnostics must be visible even when capture/probe guards refuse.
    // Only modifier callbacks emit D1 Swift logs. No document, key sequence,
    // controller identity or address is logged. Normal dispatch is unchanged.
    let diagnostic = event?.type == .flagsChanged
    func trace(_ stage: String) {
      guard diagnostic else { return }
      os_log("SengenRecoveryD1 swift stage=%{public}@",log:.default,type:.default,stage)
    }
    trace("ingress")
    if sengenRecoveryD1IngressActive || sengenA2Active || !isASCIIMode ||
        inputMode != .imeModeCHT || !isActivated || !isCurrentSession || host.isSecureInputActive() {
      cancelDeletedTailOffer()
    }
    if sengenRecoveryD1IngressActive {
      trace("reentry")
      sengenRecoveryD1.reset(reason:.reentry)
      return false
    }
    if sengenA2Active {
      // Recursion guard is callback-local only; defer always releases it.
      sengenRecoveryD1IngressActive=true
      defer {sengenRecoveryD1IngressActive=false}
      if !isActivated || !isCurrentSession || host.isSecureInputActive() ||
         sengenA2Status() != "editing" {
        // Only an actual dispatch/lifetime failure exits A2. Diagnostic
        // readback results never change this state.
        exitA2AfterUncertain()
        if isActivated,isCurrentSession,!host.isSecureInputActive() {
          showStatusHint("重播：組字未核實，請確認文字",duration:3)
        }
        return false
      } else if event?.type == .keyDown,event?.keyCode == 53,
        event?.modifierFlags.intersection([.shift,.control,.option,.command,.function]).isEmpty == true {
        return cancelA2Composition()
      }
      return handleNSEvent(event)
    }
    guard isASCIIMode, inputMode == .imeModeCHT else {
      trace("notASCII")
      sengenRecoveryD1.reset(reason:.mode)
      return handleNSEvent(event)
    }
    guard let event, isActivated, isCurrentSession, !host.isSecureInputActive(),
          !isServingIMEItself, let concrete = prefs as? PrefMgr else {
      // Evaluate only local state for diagnostics, never read host text here.
      if diagnostic {
        if host.isSecureInputActive() { trace("secure") }
        else {
          trace("ineligible active=\(isActivated) current=\(isCurrentSession) self=\(isServingIMEItself) prefs=\(prefs is PrefMgr)")
        }
      }
      cancelDeletedTailOffer()
      sengenRecoveryD1.reset(reason:.ineligible)
      return handleNSEvent(event)
    }
    sengenRecoveryD1IngressActive = true
    defer { sengenRecoveryD1IngressActive = false }
    let revision = sengenRecoveryD1.revision
    let preference = concrete.zhuyinRecoveryModifier
    let flags = event.modifierFlags.intersection([.shift,.control,.option,.command,.function])
    let fullFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    var key: SengenRecoveryD1Capture.Key?
    var trigger = false
    let passiveModifier = event.type == .flagsChanged && [54,55,56,58,59,60,61,62].contains(event.keyCode)
    trace("eligible")
    let observesBackspace = event.type == .keyDown && event.keyCode == 51 && fullFlags.isEmpty
    // Ordinary input, navigation and unsupported events do not wait for
    // a pending native read. Invalidate first, then use the old dispatcher.
    let mightConfirm = event.type == .flagsChanged && passiveModifier
    var deletedOfferOwnsGesture = false
    if observesBackspace || mightConfirm || event.type == .keyUp {
      deletedOfferOwnsGesture = deletedTailIngress.hasVisibleOffer || deletedTailLocalOffer.hasVisibleOffer
      observeDispatchedDeletedTail(preference: preference)
      if observesBackspace { prepareDeletedTailBackspace(event, preference: preference) }
    } else {
      cancelDeletedTailOffer()
    }
    if event.type == .flagsChanged {
      let target: NSEvent.ModifierFlags?
      switch (preference,event.keyCode) {
      case (0,59),(0,62): target = .control
      case (1,58),(1,61): target = .option
      case (2,54),(2,55): target = .command
      default: target = nil
      }
      if let target {
        if flags.contains(target) {
          if flags == target {
            sengenRecoveryD1.modifierPressed(event.keyCode,exclusive:true)
            trace("modifierPress")
          } else { sengenRecoveryD1.ignoreModifierTransition(allReleased:false); trace("chord") }
        } else if flags.isEmpty {
          trigger = sengenRecoveryD1.modifierReleased(event.keyCode,exclusive:true)
          trace(trigger ? "modifierReleaseMatched" : "modifierReleaseUnmatched")
        } else { sengenRecoveryD1.ignoreModifierTransition(allReleased:false); trace("chord") }
      } else if passiveModifier {
        sengenRecoveryD1.ignoreModifierTransition(allReleased:flags.isEmpty)
        trace("otherModifier")
      } else { sengenRecoveryD1.reset(reason:.otherModifier); trace("otherModifier") }
    } else if event.type == .keyDown {
      let deletesEnglish = event.keyCode == 51 && fullFlags.isEmpty
      let hadPreview = sengenRecoveryD1.hasPendingConfirmation
      if deletesEnglish { sengenRecoveryD1.cancelPreviewForDeletion() }
      else { sengenRecoveryD1.cancelGesture() }
      if hadPreview || deletesEnglish {
        // 與預覽顯示同一佇列；只收起舊預覽，不影響正常輸入與其他提示。
        asyncOnMain(bypassAsync: OSUtils.isRunningUnitTests) { [weak self] in
          guard let self, self.isCurrentSession else { return }
          self.ui?.statusUI?.hide(ifTextHasPrefix: "重播：")
        }
      }
      if let kb = event.copyAsKBEvent, (fullFlags.isEmpty || fullFlags == .shift),
         !kb.isNumericPadKey, !kb.isFunctionKey {
        if event.keyCode == 51, fullFlags.isEmpty {
          key = .init(code:event.keyCode,kind:.backspace,repeated:event.isARepeat)
        } else if (!kb.isReservedKey || kb.isSpace),
          let raw=event.charactersIgnoringModifiers,raw.utf8.count == 1,
          let value=event.characters,value.utf8.count == 1,
          let byte=value.utf8.first,let unmodified=raw.utf8.first {
          key = .init(code:event.keyCode,kind:.printable(byte,unmodified:unmodified),
                      shifted:fullFlags == .shift,repeated:event.isARepeat)
        }
      }
      if key == nil { sengenRecoveryD1.reset(reason:.unsupportedKey) }
    } else if event.type == .keyUp {
      sengenRecoveryD1.cancelGesture()
    } else { sengenRecoveryD1.reset(reason:.otherEvent) }
    let handled=handleNSEvent(event)
    guard revision == sengenRecoveryD1.revision, isActivated, isCurrentSession,
          isASCIIMode, inputMode == .imeModeCHT, !host.isSecureInputActive(),
          concrete.zhuyinRecoveryModifier == preference else {
      if diagnostic {
        if host.isSecureInputActive() { trace("postDispatchSecure") }
        else {
          trace("postDispatchRejected revision=\(revision == sengenRecoveryD1.revision) active=\(isActivated) current=\(isCurrentSession) ascii=\(isASCIIMode) cht=\(inputMode == .imeModeCHT) preference=\(concrete.zhuyinRecoveryModifier == preference)")
        }
      }
      // Do not overwrite the actual reason if a real boundary already reset it.
      if revision == sengenRecoveryD1.revision { sengenRecoveryD1.reset(reason:.dispatchChanged) }
      cancelDeletedTailOffer()
      return handled
    }
    if observesBackspace {
      if deletedTailLocalOffer.isActive {
        if handled { cancelDeletedTailOffer() }
        else {
          let effect = deletedTailLocalOffer.recordBackspace(repeated:event.isARepeat,handled:false)
          if deletedTailLocalOffer.isActive { applyDeletedTailHint(effect) }
          else { cancelDeletedTailOffer(force:true) }
        }
      } else {
        let effect = deletedTailIngress.afterBackspace(handled: handled)
        applyDeletedTailHint(effect)
        if !deletedTailIngress.needsAfterRead { cancelDeletedTailOffer() }
      }
    }
    if trigger, !handled, deletedTailLocalOffer.hasVisibleOffer || deletedTailLocalOffer.ownsPartialTrigger ||
      deletedTailLocalOffer.fullDeletionPlan != nil || deletedTailLocalOffer.deletedPastStart {
      let recovery = performLocalDeletedTailRecovery()
      trace("deletedTailLocalResult=\(recovery)")
      resolveDeletedTailAttempt(recovery)
      if recovery == "writePending" { return true }
      return handled
    }
    if trigger, !handled, deletedOfferOwnsGesture || deletedTailIngress.hasVisibleOffer {
      let target = deletedTailIngress.targetForTrigger()
      let read = target.flatMap { readDeletedTailEvidence(range: $0.range, preference: preference) }
      let generation = deletedTailHintGeneration
      let result = deletedTailIngress.trigger(proof: read?.proof, readback: read?.text)
      guard case let .replay(plan) = result else {
        resolveDeletedTailAttempt(result == .retryOffer ? "writeEvidenceUnavailable" : "readMismatch")
        return handled
      }
      let recovery = prepareDeletedTailRecovery(plan, generation: generation, arm: {
        guard let controller = self.inputController,
              let fresh = self.readDeletedTailEvidence(range:plan.target.range, preference:preference),
              plan.target.matches(caret:fresh.proof.snapshot.caret,
                documentLength:fresh.proof.snapshot.documentLength,readback:fresh.text),
              self.deletedTailHintGeneration == generation
        else { return false }
        return controller.recoveryDeletedTailArm(plan.target.range, original:plan.target.text,
          expectedEvidence:fresh.evidence, verified:{
            self.deletedTailHintGeneration == generation &&
            self.host.recoveryTransactionFieldProof?(self,fresh.proof.candidate,plan.target.scope) == true
          })
      })
      trace("deletedTailResult=\(recovery)")
      resolveDeletedTailAttempt(recovery)
      if recovery == "writePending" { return true }
      return handled
    }
    if let key { _ = sengenRecoveryD1.record(key,handled:handled) }
    else if handled && event.type != .keyUp && !passiveModifier { sengenRecoveryD1.reset(reason:.handled) }
    if diagnostic {
      trace("dispatch handled=\(handled) trigger=\(trigger) events=\(sengenRecoveryD1.eventCount) boundary=\(sengenRecoveryD1.lastBoundary.rawValue)")
    }
    if trigger, !handled {
      guard let controller=inputController else { trace("controllerMissing"); return handled }
      trace("probeCall")
      guard let expected=sengenRecoveryD1.expected else {
        let reason=sengenRecoveryD1.overflow ? "overflow" : "noCapture"
        trace("probeResult=\(reason)")
        showStatusHint(sengenRecoveryD1.overflow ? "超出上限" : "重播：沒有可用鍵序",duration:1.5)
        return handled
      }
      guard let raw=controller.recoverySimplePrecedingText(expected.utf16.count,exactLength:true),
        let text=raw["text"] as? String,let loc=raw["location"] as? NSNumber,
        let len=raw["length"] as? NSNumber,text.utf8.elementsEqual(expected.utf8),
        revision==sengenRecoveryD1.revision,isCurrentSession,isActivated,!host.isSecureInputActive() else {
        sengenRecoveryD1.cancelRequest()
        let reason=controller.recoveryD1Probe(expected,eventCount:sengenRecoveryD1.eventCount) ?? "readUnavailable"
        trace("probeResult=readRefused fallback=\(reason)")
        if isCurrentSession,isActivated,!host.isSecureInputActive() {
          showStatusHint("重播：前文讀取未通過",duration:1.5)
        }
        return handled
      }
      trace("probeResult=readExact")
      let result=prepareA2Recovery(range:NSRange(location:loc.intValue,length:len.intValue),text:text,
        diagnostic:{ trace($0) },
        arm:{ range,original in controller.recoveryA2Arm(range,original:original) })
      trace("transactionResult=\(result)")
      if result=="writePending" {return true}
      if result != "preview",isCurrentSession,isActivated,!host.isSecureInputActive() {
        let messages=[
          "readMismatch":"重播：原文不符",
          "languageFailure":"無法組字",
          "replayRefused":"重播：預演未通過",
          "writeEvidenceUnavailable":"重播：無法核對替換範圍",
          "writeRefused":"重播：替換未通過",
          "writeUncertain":"重播：文字可能已變更，請確認原文"
        ]
        showStatusHint(messages[result] ?? "重播：未通過",duration:result=="writeUncertain" ? 3 : 1.5)
      }
    } else if diagnostic { trace("probeNotRequested") }
    return handled
  }

  public func handleRecoveryAwareCommitComposition() {
    cancelDeletedTailOffer()
    guard !sengenRecoveryD1IngressActive else {return}
    if sengenA2Active {
      sengenRecoveryD1IngressActive=true
      defer {sengenRecoveryD1IngressActive=false}
      // Host requested normal composition closure. Only an established
      // live mark can use normal commit; unknown never gets another write.
      if sengenA2Status()=="editing",isActivated,isCurrentSession,!host.isSecureInputActive() {
        commitComposition()
      } else {exitA2AfterUncertain()}
    } else {commitComposition()}
  }
}


extension InputSession {
  private static func deletedTailHintText(for preference: Int) -> String {
    let key = preference == 1 ? "Option" : (preference == 2 ? "Command" : "Control")
    return "按 \(key) 重播"
  }

  private func applyDeletedTailHint(_ effect: SengenDeletedTailIngress.HintEffect) {
    switch effect {
    case .unchanged: break
    case .hide: cancelDeletedTailOffer()
    case .show:
      // Visibility is a presentation preference, not recovery authority.
      guard (prefs as? PrefMgr)?.zhuyinRecoveryShowsDeleteHint == true else { return }
      let generation = deletedTailHintGeneration
      let modifier = (prefs as? PrefMgr)?.zhuyinRecoveryModifier ?? 0
      showStatusHint(Self.deletedTailHintText(for: modifier), duration: 0, shouldShow: { [weak self] in
        guard let self else { return false }
        return self.isCurrentSession && self.isActivated && !self.host.isSecureInputActive() &&
          (self.prefs as? PrefMgr)?.zhuyinRecoveryShowsDeleteHint == true &&
          self.deletedTailHintGeneration == generation &&
          (self.deletedTailIngress.hasVisibleOffer || self.deletedTailLocalOffer.hasVisibleOffer)
      })
    }
  }

  private func prepareDeletedTailBackspace(_ event: NSEvent, preference: Int) {
    if deletedTailLocalOffer.isActive { return }
    if !AXIsProcessTrusted() {
      beginLocalDeletedTailOffer(event)
      return
    }
    if let target = deletedTailIngress.expectedBeforeNextBackspace() {
      let read = readDeletedTailEvidence(range: target.range, preference: preference)
      let effect = deletedTailIngress.beforeBackspace(repeated:event.isARepeat,mayStart:false,
        keys:nil,proof:read?.proof,readback:read?.text)
      applyDeletedTailHint(effect)
    } else if !event.isARepeat, state.type == .ofEmpty,
      let keys = sengenRecoveryD1.keysBeforeOrdinaryBackspace(),
      let raw = inputController?.recoveryIndependentDeletedTailEvidence(),
      let location = (raw["location"] as? NSNumber)?.intValue, location >= keys.count,
      let read = readDeletedTailEvidence(range:NSRange(location:location-keys.count,length:keys.count),
        preference:preference),
      host.deletedTailSelectionObservation?(self, true) == true {
      deletedTailWatchingSelection = true
      let effect = deletedTailIngress.beforeBackspace(repeated:false,mayStart:true,
        keys:keys,proof:read.proof,readback:read.text)
      applyDeletedTailHint(effect)
    } else if !deletedTailWatchingSelection {
      // Some hosts do not supply AX field notifications despite permission.
      beginLocalDeletedTailOffer(event)
    }
  }

  private func localDeletedTailAnchor(_ data:[String:Any]) -> SengenDeletedTailLocalOffer.Anchor? {
    guard let pid = (data["pid"] as? NSNumber)?.int32Value,
          let generation = (data["generation"] as? NSNumber)?.uint64Value,
          let epoch = (data["epoch"] as? NSNumber)?.uint64Value,
          let identifier = data["identifier"] as? String,
          let location = (data["location"] as? NSNumber)?.intValue else { return nil }
    return .init(pid:pid,generation:generation,epoch:epoch,identifier:identifier,caret:location,
      documentLength:(data["documentLength"] as? NSNumber)?.intValue)
  }

  private func beginLocalDeletedTailOffer(_ event:NSEvent) {
    guard !deletedTailLocalOffer.isActive, !event.isARepeat, state.type == .ofEmpty,
          let keys = sengenRecoveryD1.keysBeforeOrdinaryBackspace() else { return }
    let evidence = inputController?.recoveryDeletedTailLocalEvidence()
    let anchor = evidence.flatMap { localDeletedTailAnchor($0) }
    // Retain the exact start for nonempty ordinary reconversion only.
    let raw = inputController?.recoverySimplePrecedingText(keys.count,exactLength:true)
    let text = raw?["text"] as? String
    let endMatches = raw.flatMap { value -> Bool? in
      guard let loc = (value["location"] as? NSNumber)?.intValue,
            let len = (value["length"] as? NSNumber)?.intValue,
            loc >= 0, len == keys.count, loc < NSNotFound-len else { return nil }
      return loc+len == anchor?.caret
    } == true
    // Fixed diagnostic only; never include text, keys, field ID, or position.
    let startEvidence: String
    if anchor == nil { startEvidence = "anchorMissing" }
    else if raw == nil { startEvidence = "exactReadUnavailable" }
    else if !endMatches { startEvidence = "caretMismatch" }
    else {
      let matches = text.map { value in
        keys.compactMap { key -> UInt8? in
          if case let .printable(byte, _) = key.kind { return byte }
          return nil
        }.elementsEqual(value.utf8)
      } ?? false
      startEvidence = matches ? "verified" : "textMismatch"
    }
    os_log("SengenRecoveryD1 deletedTailStart=%{public}@", log: .default, type: .default, startEvidence)
    // Display does not require native evidence. Only the future write does.
    let start = (raw?["length"] as? NSNumber)?.intValue == keys.count &&
      (anchor == nil || endMatches) ? (raw?["location"] as? NSNumber)?.intValue : nil
    _ = deletedTailLocalOffer.begin(keys:keys,anchor:endMatches ? anchor : nil,
      readback:text,start:start)
  }

  /// Only failures proved to occur before a host write may keep an offer.
  /// An owned gesture never falls back to the shortened ordinary D1 buffer.
  private func resolveDeletedTailAttempt(_ recovery: String) {
    if recovery == "readOnlyPreview" { return }
    let retryable = recovery == "writeEvidenceUnavailable" || recovery == "languageFailure"
    if !retryable {
      cancelDeletedTailOffer(force:true)
      if recovery != "writePending" { sengenRecoveryD1.reset(reason:.ineligible) }
    }
    guard recovery != "writePending", isCurrentSession, isActivated, !host.isSecureInputActive() else { return }
    let message: String
    switch recovery {
    case "writeUncertain": message = "重播：文字可能已變更，請確認原文"
    case "writeEvidenceUnavailable": message = "重播：暫時無法核對欄位，可重試"
    case "localStartUnverified": message = "重播：這個欄位在刪除前無法核對原文"
    case "languageFailure": message = "重播：原鍵序無法組字"
    default: message = "重播：欄位或原文已變更，已取消"
    }
    showStatusHint(message,duration:1.5)
  }

  private func performLocalDeletedTailRecovery() -> String {
    if deletedTailLocalOffer.deletedPastStart { return "readMismatch" }
    // Preserve the stronger native path when an original binding exists.
    if let plan = deletedTailLocalOffer.fullDeletionPlan, let controller = inputController {
      let generation = deletedTailHintGeneration
      return prepareCallbackDeletedTailRecovery(keys:plan.keys,generation:generation,arm:{
        self.deletedTailHintGeneration == generation &&
          controller.recoveryArmDeletedInsertion(plan.range)
      })
    }
    if deletedTailLocalOffer.ownsPartialTrigger {
      let generation = deletedTailHintGeneration
      let count = deletedTailLocalOffer.survivingText.utf16.count
      guard let controller = inputController,
            let raw = controller.recoverySimplePrecedingText(count,exactLength:true),
            deletedTailHintGeneration == generation,
            let start = (raw["location"] as? NSNumber)?.intValue,
            (raw["length"] as? NSNumber)?.intValue == count,
            let text = raw["text"] as? String,
            let plan = deletedTailLocalOffer.partialPlan(start:start,readback:text)
      else { return "readMismatch" }
      return prepareCallbackDeletedTailRecovery(keys:plan.keys,generation:generation,arm:{
        self.deletedTailHintGeneration == generation &&
          controller.recoveryA2Arm(plan.range,original:plan.original)
      })
    }
    guard let controller = inputController,
          let evidence = controller.recoveryDeletedTailLocalEvidence(),
          let anchor = localDeletedTailAnchor(evidence) else {
      if case .unverifiedStart = deletedTailLocalOffer.attempt(current:nil,readback:nil) {
        return previewLocalDeletedTailWithoutWriting()
      }
      return "writeEvidenceUnavailable"
    }
    let surviving = deletedTailLocalOffer.survivingText
    let readback: String?
    if surviving.isEmpty { readback = "" }
    else {
      let raw = controller.recoverySimplePrecedingText(surviving.utf16.count,exactLength:true)
      if let loc = (raw?["location"] as? NSNumber)?.intValue,
         let len = (raw?["length"] as? NSNumber)?.intValue,
         loc >= 0, len == surviving.utf16.count, loc < NSNotFound-len,
         loc+len == anchor.caret {
        readback = raw?["text"] as? String
      } else { readback = nil }
    }
    let generation = deletedTailHintGeneration
    let plan: SengenDeletedTailLocalOffer.Plan
    switch deletedTailLocalOffer.attempt(current:anchor,readback:readback) {
    case .ready(let authorized): plan = authorized
    case .retry: return "writeEvidenceUnavailable"
    case .invalid: return "readMismatch"
    case .unverifiedStart: return previewLocalDeletedTailWithoutWriting()
    }
    return prepareCallbackDeletedTailRecovery(keys:plan.keys,generation:generation,arm:{
      self.deletedTailHintGeneration == generation &&
      controller.recoveryDeletedTailLocalArm(plan.range, original:plan.original, expectedEvidence:evidence)
    })
  }

  private func previewLocalDeletedTailWithoutWriting() -> String {
    guard let keys = deletedTailLocalOffer.keysForReadOnlyPreview else { return "localStartUnverified" }
    let outcome = prepareCallbackDeletedTailRecovery(keys:keys,generation:deletedTailHintGeneration,arm:nil)
    // Keep the separate deleted-tail offer, but never let its old edit history
    // reach the next independent English capture, even if preview failed.
    sengenRecoveryD1.endReadOnlyDeletedTailPreview()
    return outcome
  }

  private func observeDispatchedDeletedTail(preference: Int) {
    guard let pending = deletedTailIngress.expectedAfterDispatch() else { return }
    // A key-up may arrive before the host applies the deletion.
    if let prior = deletedTailIngress.priorTargetWhileAwaitingRead(),
       let unchanged = readDeletedTailEvidence(range:prior.range, preference:preference),
       prior.matches(caret:unchanged.proof.snapshot.caret,
         documentLength:unchanged.proof.snapshot.documentLength,readback:unchanged.text) { return }
    let read = readDeletedTailEvidence(range:pending.rangeToRead, preference:preference)
    let effect = deletedTailIngress.verifyAfterDispatch(proof:read?.proof,readback:read?.text)
    applyDeletedTailHint(effect)
    if deletedTailIngress.expectedBeforeNextBackspace() == nil { cancelDeletedTailOffer() }
  }

  /// Nil/empty ranges use only independent caret/length metadata.
  /// Never read text outside the captured tail or peer selection.
  private func readDeletedTailEvidence(range: NSRange?, preference: Int)
    -> (proof: SengenRecoveryFieldProof, text: String, evidence: [String: Any])? {
    guard isActivated, isCurrentSession, isASCIIMode, !host.isSecureInputActive(),
      let controller = inputController, let data = controller.recoveryIndependentDeletedTailEvidence(),
      (data["markedLength"] as? NSNumber)?.intValue == 0,
      let pid = (data["pid"] as? NSNumber)?.int32Value,
      let generation = (data["generation"] as? NSNumber)?.uint64Value,
      let epoch = (data["epoch"] as? NSNumber)?.uint64Value,
      let id = data["identifier"] as? String,
      let position = (data["location"] as? NSNumber)?.intValue,
      let length = (data["length"] as? NSNumber)?.intValue,
      let candidate = SengenRecoveryFieldCandidate(pid:pid,generation:generation,epoch:epoch,
        identifier:id,location:position,documentLength:length),
      let proof = host.recoveryFieldProof?(self,candidate), proof.permitsReplacement,
      proof.matches(candidate,session:self.id,preference:preference)
    else { return nil }
    if let range, NSMaxRange(range) != position { return nil }
    guard let range, range.length != 0 else { return (proof,"",data) }
    let verify = { self.host.recoveryTransactionFieldProof?(self,candidate,proof.snapshot.caret.scope) == true }
    guard let text = controller.recoveryReadTransactionRange(range,expectedEvidence:data,verified:verify)
    else { return nil }
    return (proof,text,data)
  }
}
