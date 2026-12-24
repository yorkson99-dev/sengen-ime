// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SwiftExtension

// MARK: - 狀態調度 (State Handling)

extension SessionProtocol {
  /// 覆寫 SessionCoreProtocol 的 debugLogCondition，
  /// 使用 Session 自身的 prefs 來判斷是否啟用 debug log。
  var debugLogCondition: Bool {
    prefs.isDebugModeEnabled
  }

  public func updateCompositionBufferDisplay() {
    let display: Bool? = switch state.type {
    case .ofDeactivated: nil // macOS 不處理這個狀態。
    case .ofAbortion, .ofCommitting, .ofEmpty: false
    case .ofInputting: true
    case .ofMarking: true
    case .ofAssociates, .ofCandidates, .ofSymbolTable: true
    }
    guard let display else { return }
    if display {
      setInlineDisplayWithCursor()
    } else {
      clearInlineDisplay()
    }
    updatePopupDisplayWithCursor()
  }

  /// 浮動組字窗當下是否應顯示。此亦為「該視窗是否應對『收合所有面板』之請求免疫」之
  /// 唯一判準：該請求為一過性、且其落地得經數拍延遲，不得收掉當下仍要求顯示之視窗。
  /// 非現行 Session 者不主張顯示——切換客體時殘骸須能被收掉。
  public var isPopupCompositionBufferDesired: Bool {
    isCurrentSession && state.hasComposition && clientMitigationLevel >= 2
  }

  /// 將上述判準同步給浮動組字窗。狀態若逕行歸零（不經 `switchState`，如啟用路徑），
  /// 便不會有 `updateCompositionBufferDisplay()` 之呼叫，須由歸零之處手動同步。
  public func syncPopupCompositionBufferRetention() {
    ui?.pcb?.isRetainedOnCloseRequest = isPopupCompositionBufferDesired
  }

  /// 浮動組字窗的顯示判定
  public func updatePopupDisplayWithCursor() {
    guard isCurrentSession else { return }
    let isPCBDesired = isPopupCompositionBufferDesired
    syncPopupCompositionBufferRetention()
    if isPCBDesired {
      updateVerticalTypingStatus()
      // 浮動組字窗（PCB）顯示時，若打字模式提示（statusUI）仍在顯示則將其收起：
      // 提示為一過性、組字開始時任務已完成；PCB 於 activation 之後才出現、顯示當下的
      // 抬升避讓鞭長莫及，直接收起可避免提示窗擋住 PCB（含 PCB 字級放大之場合）。
      if ui?.statusUI?.isShown == true {
        ui?.statusUI?.hide()
      }
      ui?.pcb?.isTypingDirectionVertical = isVerticalTyping
      ui?.pcb?.sync(
        accent: clientAccentColor,
        locale: localeForFontFallbacks
      )
      ui?.pcb?.show(
        state: state, at: lineHeightRect(zeroCursor: true).origin
      )
    } else {
      ui?.pcb?.hide()
    }
  }

  /// 如果當前狀態含有「組字結果內容」、或者有選字窗內容、或者存在正在輸入的字根/讀音，則在組字區內顯示游標。
  public func setInlineDisplayWithCursor() {
    var attrStr: NSAttributedString = attributedStringSecured.value
    // 防禦：當狀態處於組字中（hasComposition）但內文組字區內容為空時，
    // 使用 guarded placeholder 填補，避免 inline display 為空導致
    // IMK 誤判 composition 已結束、將 keyboard event 洩漏給客體應用。
    // doSetMarkedText 的快取機制會確保相同 placeholder 不會觸發重複的 setMarkedText 呼叫。
    if attrStr.string.isEmpty, state.hasComposition {
      attrStr = IMEStateParsed(state).attributedStringPlaceholder
    }
    // 包括早期版本的騰訊 QQNT 在內，有些客體的 client.setMarkedText() 無法正常處理 .thick 下劃線。
    mitigation: if clientMitigationLevel == 1 {
      guard state.type == .ofMarking || state.isCandidateContainer else { break mitigation }
      if !prefs
        .disableSegmentedThickUnderlineInMarkingModeForManagedClients { break mitigation }
      let neo = NSMutableAttributedString(attributedString: attributedStringSecured.value)
      let rangeNeo = NSRange(location: 0, length: neo.string.utf16.count)
      // 不能用 .thick，否則會看不到游標；setAttributes 會替換掉既有的 attributes。
      neo.setAttributes(IMEStateParsed.AttrStrULStyle.single.getDict(), range: rangeNeo)
      attrStr = neo
    }
    doSetMarkedText(attrStr)
  }

  /// 在處理某些「沒有組字區內容顯示」且「不需要攔截某些按鍵處理」的狀態時使用的函式，會清空螢幕上顯示的組字區。
  public func clearInlineDisplay() {
    doSetMarkedText(NSAttributedString(string: ""))
  }

  /// 遞交組字區內容。
  /// 注意：必須在 IMK 的 commitComposition 函式當中也間接或者直接執行這個處理。
  public func commit(text: String, clearDisplayBeforeCommit: Bool) {
    guard !text.isEmpty else { return }
    if let preview = self as? InputSession, preview.isRecoveryPreview {
      preview.failRecoveryPreview(.unsafe); return
    }
    // WeChat 相容所需。
    let a2=(self as? InputSession)?.sengenA2Active == true
    let prepared=preparedCommitText(text)
    let text=prepared.text,buffer=prepared.buffer,replaced=prepared.replaced

    let activeSession=self as? InputSession
    // Commit-time replacements also go through the ordinary CHT eligibility
    // rule. Do not apply it to explicit code-point entry or the A2 transaction.
    if !a2, let activeSession, !activeSession.isASCIIMode, activeSession.inputMode == .imeModeCHT,
       let handler=activeSession.inputHandler, handler.currentTypingMethod == .vChewingFactory,
       !handler.currentLM.config.isCassetteEnabled, prefs.kanjiConversionPreferences == 0,
       !handler.currentLM.sengenCandidateSurfaceIsAllowed(buffer) {
      return
    }
    let clientEpoch = activeSession?.clientPresentationEpoch
    let originalProxy=clientProxy
    let originalClient=activeSession?.clientProxyObjectIdentifier
    let originalAddress=activeSession?.inputControllerAssignedAddr
    if clearDisplayBeforeCommit && !a2 {
      clearInlineDisplay()
    }
    let presentationEpoch=activeSession?.sengenA2PresentationEpoch
    let memoryConfirmation:(() -> Bool)?
    if !a2,let activeSession,let originalProxy,originalProxy.hasClient(),
      (state.type == .ofCommitting || state.type == .ofEmpty),
      !activeSession.host.isSecureInputActive(),!replaced,buffer==text {
      memoryConfirmation=activeSession.inputHandler?.prepareYukibaCommitConfirmation(buffer)
    } else {memoryConfirmation=nil}
    let pilot=a2 ? nil : activeSession?.corpusPilotSnapshot(buffer)
    func doCommit(_ theBuffer: String) {
      // A stale ordinary queued display/commit may not enter the A2 lease;
      // a vanished A2 lease must not fall through into ordinary insertion.
      if let activeSession {
        guard activeSession.sengenA2PresentationEpoch==presentationEpoch else {return}
        if !a2,activeSession.sengenA2Active {return}
        if a2,(!activeSession.sengenA2Active || activeSession.sengenA2Status() != "editing") {
          activeSession.abandonA2()
          return
        }
      }
      if let ctl = clientProxy {
        if !a2, let activeSession {
          guard activeSession.clientPresentationEpoch == clientEpoch,
                activeSession.inputControllerAssignedAddr == originalAddress,
                let originalProxy, ctl === originalProxy, ctl.hasClient()
          else { return }
        }
        ctl.clientTextInsertion(with: theBuffer, replacementRange: a2 ? NSRange(location:NSNotFound,length:0) : replacementRange())
        if a2,let activeSession {
          let result=activeSession.sengenA2Status()
          if result != "commitDispatched" {
            activeSession.exitA2AfterUncertain()
            activeSession.showStatusHint("重播：送出未核實，請確認文字",duration:3)
            return
          }
          activeSession.sengenA2Active=false
          activeSession.sengenA2Discard()
          // Native insertion dispatched once, not yet independently verified.
          // Do not clear the host mark or publish an unverified commit/cache.
          recentMarkedText=(nil,nil)
          return
        }
        if let activeSession,let originalProxy,let memoryConfirmation,
          ctl === originalProxy,ctl.hasClient(),
          activeSession.clientProxyObjectIdentifier==originalClient,
          activeSession.inputControllerAssignedAddr==originalAddress,
          !activeSession.host.isSecureInputActive() {
          activeSession.sengenMemoryPromotionOnCommit=memoryConfirmation()
        }
        activeSession?.sengenDidInsertText?(theBuffer)
        if let active=self as? InputSession,let pilot,!active.host.isSecureInputActive(),
          !active.isASCIIMode,active.inputMode == .imeModeCHT,ctl.hasClient() {
          active.corpusPilotInstance.submit(pilot)
        }
      }
    }

    asyncOnMain(bypassAsync: a2 || !isServingIMEItself || OSUtils.isRunningUnitTests) {
      doCommit(buffer)
    }
  }

  func preparedCommitText(_ input:String) -> (text:String,buffer:String,replaced:Bool) {
    let phE=prefs.phraseReplacementEnabled && input.count>1
    var text=input.trimmingCharacters(in:.newlines)
    var replaced=false
    if phE,let queried=inputHandler?.currentLM.lxQuerier.replacementValue(for:text) {
      replaced=true;text=queried
    }
    var buffer=host.kanjiConversionIfRequired(text)
    if phE,!replaced,let queried=inputHandler?.currentLM.lxQuerier.replacementValue(for:buffer) {
      buffer=host.kanjiConversionIfRequired(queried)
    }
    return (text,buffer,replaced)
  }

  /// IMK 有如下限制：
  /// 1. 內文組字區要想顯示游標的話，所有下劃線的粗細必須相等。
  /// 2. 如果所有線段粗細相等的話，給 client().setMarkedText() 塞入的 selectionRange 的長度必須得是 0。
  /// 不然的話，游標會頑固地出現在內文組字區的正前方（文字輸入順序上的前方）。
  /// 3. 從 macOS 14 開始，粗細相等的相鄰下劃線會顯示成一整個線段。該行為改變恐怕是 macOS 故意所為。
  ///
  /// 於是乎，此處特地針對 .ofInputtingState 專門將內文組字區的 marker 設定到 cursor 的位置。
  /// 這是一招隔山打牛的方法，讓此時的 selectionRange 的長度必定是 0。
  public func getMitigatedState(_ givenState: State) -> State {
    var givenState = givenState
    if givenState.type == .ofInputting, clientMitigationLevel < 2 {
      givenState.data.marker = givenState.data.cursor
    }
    return givenState
  }

  /// 把 setMarkedText 包裝一下，按需啟用 GCD。
  /// - Remark: 內文組字區該在哪裡出現，得由客體軟體來作主。
  /// - Parameters:
  ///   - string: 要設定顯示的內容，必須得是 NSAttributedString（否則不顯示下劃線）且手動定義過下劃線。
  ///   警告：replacementRange 不要亂填，否則會在 Microsoft Office 等軟體內出現故障。
  ///   該功能是給某些想設計「重新組字」功能的輸入法設計的，但一字多音的漢語在注音/拼音輸入這方面不適用這個輸入法特性。
  public func doSetMarkedText(_ string: NSAttributedString, allowAsync: Bool = true) {
    let a2=(self as? InputSession)?.sengenA2Active == true
    if a2,string.string.isEmpty,let active=self as? InputSession {
      // An empty composition is deletion, not Esc cancellation. Use the
      // established mark exactly once; never fall back to restoring English.
      if active.sengenA2Status() == "editing", let clientProxy {
        clientProxy.clientMarkedTextSetup(with:string,selectionRange:NSRange(location:0,length:0),
          replacementRange:NSRange(location:NSNotFound,length:0))
        if active.sengenA2Active, active.sengenA2Status() == "emptyDispatched" {
          active.abandonA2()
          return
        }
      }
      if active.sengenA2Active {
        active.exitA2AfterUncertain()
        active.showStatusHint("重播：組字未核實，請確認文字",duration:3)
      }
      return
    }
    let isRecentMarkEmpty = recentMarkedText.text?.string.isEmpty ?? true
    if string.string.isEmpty, isRecentMarkEmpty {
      // No-op.
      return
    }
    // 唯音用不到 replacementRange，所以不用檢查 replacementRange 的異動情況。
    let range = attributedStringSecured.range
    let isSameText = recentMarkedText.text.map { string.isEqual(to: $0) } ?? false
    guard !(isSameText && recentMarkedText.selectionRange == range && !(a2 && (self as? InputSession)?.sengenA2Status() == "armed"))
    else { return }
    recentMarkedText = (string, range)
    // 得複製一份，因為 NSAttributedString 不支援 Sendable 特性。
    let newString = string.copy() as? NSAttributedString ?? .init(string: string.string)
    let presentationEpoch=(self as? InputSession)?.sengenA2PresentationEpoch
    let clientEpoch = (self as? InputSession)?.clientPresentationEpoch
    var async = allowAsync && !OSUtils.isRunningUnitTests
    async = !a2 && async && (isServingIMEItself || !isActivated)
    asyncOnMain(bypassAsync: !async) { [weak self] in
      guard let this = self else { return }
      if let active=this as? InputSession {
        guard active.sengenA2PresentationEpoch==presentationEpoch else {return}
        if !a2,active.sengenA2Active {return}
        if a2,(!active.sengenA2Active || !["armed","editing"].contains(active.sengenA2Status())) {
          active.abandonA2()
          return
        }
      }
      if !a2, let active = this as? InputSession {
        guard active.clientPresentationEpoch == clientEpoch else { return }
        guard this.clientProxy?.hasClient() == true else {
          if this.recentMarkedText.text?.isEqual(to: newString) == true,
             this.recentMarkedText.selectionRange == range {
            this.recentMarkedText = (nil, nil)
          }
          return
        }
      }
      if let clientProxy = this.clientProxy {
        clientProxy.clientMarkedTextSetup(
          with: newString,
          selectionRange: range,
          replacementRange: a2 ? NSRange(location:NSNotFound,length:0) : this.replacementRange()
        )
        if a2,let active=this as? InputSession,active.sengenA2Active,
           active.sengenA2Status() != "editing" {
          active.exitA2AfterUncertain()
          active.showStatusHint("重播：組字未核實，請確認文字",duration:3)
        }
      }
    }
  }
}
