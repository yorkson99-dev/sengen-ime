// SPDX-License-Identifier: LGPL-3.0-or-later
// T2-K.3: detached native typing host. Not connected to live key collection,
// replacement, or Esc. No client, no user-data locator, no live UI or POM.
import Foundation
import Shared
import SwiftExtension
import LexiconAssembly
import Tekkon

@MainActor
final class SengenZhuyinNativePreview {
  typealias Replay = SengenZhuyinRecoveryReplay
  let session: InputSession
  private var used = false
  private var completed = false
  private(set) var diagnosticReason = "notStarted"

  /// A value-only handoff from the actual detached parser. No references to
  /// the detached handler/lexicon, no live learning evidence, no client call.
  struct Handoff {
    let graph: SengenComposition.Assembler.RecoveryGraph?
    let composer: Tekkon.Composer
    let state: IMEState
    let composition: SengenRecoveryTransaction.Composition
  }

  func handoff() -> Handoff? {
    diagnosticReason = "handoffState"
    guard completed, !requiresSource || session.hasVerifiedRecoverySourceSnapshot,
          let handler = session.inputHandler,
          session.recoveryPreviewFailure == nil, session.state.type == .ofInputting,
          session.state.hasComposition, !session.state.data.isProvisional,
          !session.state.isCandidateContainer, session.state.textToCommit.isEmpty,
          handler.pendingExactCorrection == nil,
          handler.pendingSengenCharacterSelections.isEmpty,
          handler.pendingYukibaLocalSelections.isEmpty,
          handler.mixedAlphanumericalBuffer.isEmpty, handler.calligrapher.isEmpty,
          handler.strCodePointBuffer.isEmpty else { return nil }
    // Preview actual composition even when the eventual client uses a PCB.
    diagnosticReason = "handoffComposition"
    let rendered = IMEStateParsed(session.state).attributedString
    guard let composition = SengenRecoveryTransaction.Composition(
      text:rendered.string,selection:NSRange(session.state.u16MarkedRange)) else { return nil }
    diagnosticReason = "handoffGraph"
    let graph = handler.assembler.exportRecoveryGraph()
    guard handler.assembler.isEmpty || graph != nil else { return nil }
    diagnosticReason = "handoffReady"
    return Handoff(graph:graph,composer:handler.composer,state:session.state,composition:composition)
  }

  /// Import only composition values into an existing empty live handler.
  /// This is an engine-only operation: the caller must first establish
  /// independent source/selection parity and a verified native mark.
  static func canImportHandoff(_ handoff:Handoff, into handler:InputHandler) -> Bool {
    guard handler.assembler.isEmpty, handler.isComposerOrCalligrapherEmpty,
          handler.mixedAlphanumericalBuffer.isEmpty, handler.strCodePointBuffer.isEmpty,
          handler.pendingExactCorrection == nil,
          handler.pendingSengenCharacterSelections.isEmpty,
          handler.pendingYukibaLocalSelections.isEmpty,
          handler.pendingYukibaRejection == nil,
          handler.pendingYukibaSelectionEvidence.isEmpty else { return false }
    if let graph = handoff.graph { return handler.assembler.canImportRecoveryGraph(graph) }
    return true
  }

  static func importHandoff(_ handoff:Handoff, into handler:InputHandler) -> Bool {
    guard canImportHandoff(handoff,into:handler) else { return false }
    if let graph = handoff.graph {
      guard handler.assembler.importRecoveryGraph(graph) else { return false }
    }
    handler.composer = handoff.composer
    return true
  }

  private let requiresSource: Bool
  private let routeScope: ((InputSession) -> (() -> Void)?)?
  init(factory: FactoryDictionary, preferenceValues: [String: Any],
       source: LXAssembly.LXFacade? = nil,
       routeScope: ((InputSession) -> (() -> Void)?)? = nil) {
    requiresSource = source != nil
    self.routeScope = routeScope
    session = InputSession(recoveryPreviewFactory: factory, preferenceValues: preferenceValues,source:source)
  }

  // Preserve native physical key code, typed/unmodified byte, Shift and repeat.
  // This is an in-process KBEvent, never an NSEvent or OS event injection.
  static func event(for key: SengenZhuyinRecoveryBuffer.Key) -> KBEvent? {
    switch key.kind {
    case let .printable(byte, unmodified):
      let text = String(UnicodeScalar(byte))
      let raw = String(UnicodeScalar(unmodified))
      let event = KBEvent(with: .keyDown, modifierFlags: key.shifted ? .shift : [],
        characters: text, charactersIgnoringModifiers: raw,
        isARepeat: key.repeated, keyCode: key.code)
      // A printable byte is not proof that the physical key is replayable.
      // Reject OS/control/navigation keys and keypad events at this seam.
      guard event.text == text, event.inputTextIgnoringModifiers == raw,
            !event.isNumericPadKey, !event.isFunctionKey,
            !event.isReservedKey || event.isSpace else { return nil }
      return event
    case .backspace:
      guard key.code == KeyCode.kBackSpace.rawValue, !key.shifted else { return nil }
      let text = KBEvent.SpecialKey.backspace.unicodeScalar.description
      return KBEvent(with: .keyDown, modifierFlags: [], characters: text,
        charactersIgnoringModifiers: text, isARepeat: key.repeated, keyCode: key.code)
    }
  }

  /// Initial ordinary Zhuyin lane. Special modes and live native-provider
  /// equivalence remain unapproved; do not activate recovery in production.
  func replay(_ keys: [SengenZhuyinRecoveryBuffer.Key]) -> Replay.Result {
    func refuse(_ reason:String) -> Replay.Result {
      diagnosticReason = reason
      return .init(outcome:.unsafe,attempted:0)
    }
    guard !used, let handler = session.inputHandler, session.isRecoveryPreview,
          session.clientProxy == nil, session.ui == nil, !session.isActivated else {
      return refuse("previewLifecycle")
    }
    guard session.recoveryPreviewFailure == nil else { return refuse("snapshotInitialization") }
    guard !requiresSource || session.hasVerifiedRecoverySourceSnapshot else { return refuse("snapshotValidation") }
    // Preserve ordinary live-mode parity: do not silently switch a user with
    // a different parser or mixed input mode to a different composition graph.
    guard handler.typingMode == .bopomofoKeyblock, !handler.prefs.useSCPCTypingMode else {
      return refuse("typingModeUnsupported")
    }
    guard !handler.prefs.mixedAlphanumericalEnabled else { return refuse("mixedModeUnsupported") }
    diagnosticReason = "replayKeys"
    used = true
    let result = Replay.run(keys: keys, step: { key in
      guard let event = Self.event(for: key) else { diagnosticReason = "keyEventRejected"; return .unsafe }
      session.recoveryPreviewAllowsAbort = key.kind == .backspace
      defer { session.recoveryPreviewAllowsAbort = false }
      // On the product source lane use the actual runtime route per key.
      // Its local cleanup never touches live provider/cache/worker state.
      let cleanup: (() -> Void)?
      if requiresSource {
        guard session.hasVerifiedRecoverySourceSnapshot else { diagnosticReason = "snapshotBeforeKey"; return .unsafe }
        guard let begin = routeScope, let end = begin(session) else { diagnosticReason = "nativeRouteUnavailable"; return .unsafe }
        cleanup = end
      } else { cleanup = nil }
      defer { cleanup?() }
      let handled = handler.triageInput(event: session.sengenNativeLayoutEvent(event))
      session.settleProvisionalStateIfNeeded()
      if requiresSource && !session.hasVerifiedRecoverySourceSnapshot { diagnosticReason = "snapshotAfterKey"; return .unsafe }
      if let failure = session.recoveryPreviewFailure { diagnosticReason = "previewStateRejected"; return failure }
      guard handled else { diagnosticReason = "keyNotHandled"; return .languageFailure }
      return .accepted
    }, finish: {
      diagnosticReason = "finishState"
      if let failure = session.recoveryPreviewFailure { return failure }
      guard session.state.type == .ofInputting, session.state.hasComposition,
            !session.state.data.isProvisional, !session.state.displayedText.isEmpty,
            !session.state.isCandidateContainer else { return .languageFailure }
      return .accepted
    })
    completed = result.outcome == .ready
    if completed { diagnosticReason = "replayReady" }
    return result
  }
}

struct SengenRecoverySelectionOffer {
  let request:SengenZhuyinRecoveryBuffer.Request
  let composition:SengenRecoveryTransaction.Composition
  let identity:SengenRecoveryFieldCandidate.Identity
  let revision:UInt64
  let expiry:TimeInterval
  let showsPreview:Bool
  let modifierPreference:Int
}

extension InputSession {
  public var recoverySelectionOfferScope:SengenZhuyinRecoveryBuffer.Scope? {
    guard let offer=sengenRecoverySelectionOffer, let concrete=prefs as? PrefMgr,
      concrete.zhuyinRecoveryShowsPreview==offer.showsPreview,
      concrete.zhuyinRecoveryModifier==offer.modifierPreference,
      ProcessInfo.processInfo.systemUptime<=offer.expiry else {return nil}
    return offer.request.scope
  }
  public var recoverySelectionOfferIdentity:SengenRecoveryFieldCandidate.Identity? {
    recoverySelectionOfferScope == nil ? nil : sengenRecoverySelectionOffer?.identity
  }
  public func discardRecoverySelectionOffer() {
    sengenRecoverySelectionOffer=nil
    sengenRecoverySelectionGesture.invalidate()
  }

  /// Invoke the ordinary detached native engine from the session-owned capture.
  /// Only a trusted adapter may supply a verified Snapshot and bounded readback.
  /// Ready does not mutate the live handler or document. The detached engine
  /// still lacks approved production provider/personalization equivalence.
  @MainActor public func prepareRecoveryNative(
    _ event: SengenZhuyinRecoveryInteraction.Event,
    selection: SengenZhuyinRecoveryInteraction.Modifier,
    current: () -> SengenZhuyinRecoveryCapture.Snapshot?,
    readback: (NSRange) -> String?,
    transactionIO: ((SengenZhuyinRecoveryBuffer.Scope,
                      SengenRecoveryFieldCandidate.Identity) -> SengenRecoveryTransactionIO?)? = nil
  ) -> SengenZhuyinRecoveryReplay.Preparation? {
    guard !isRecoveryPreview, isActivated, isASCIIMode, inputMode == .imeModeCHT,
          !host.isSecureInputActive(),
          let concrete = prefs as? PrefMgr, let source = inputHandler?.currentLM,
          let route = host.recoveryNativeEventScope else {
      invalidateRecovery()
      return nil
    }
    // Work on a local value: IMK reads can synchronously reenter the adapter.
    // A lifecycle invalidation must never resurrect an old capture.
    let epoch = sengenRecoveryEpoch
    let showsPreview = concrete.zhuyinRecoveryShowsPreview
    let modifierPreference = concrete.zhuyinRecoveryModifier
    var capture = sengenRecoveryCapture
    var finishedPreview: SengenZhuyinNativePreview?
    let prepared = capture.prepare(event,selection:selection,current:current,
      readback:readback,detachedPreview:{ request in
        // Snapshot only registered preferences, never arbitrary user defaults.
        let values = Dictionary(uniqueKeysWithValues:UserDef.allCases.compactMap { key in
          concrete.store.object(forKey:key.rawValue).map { (key.rawValue,$0) }
        })
        let preview = SengenZhuyinNativePreview(factory:source.factory,
                                                preferenceValues:values,source:source,routeScope:route)
        let result = preview.replay(request.keys)
        if result.outcome == .ready { finishedPreview=preview }
        return result
      })
    guard epoch == sengenRecoveryEpoch else { return nil }
    guard concrete.zhuyinRecoveryShowsPreview == showsPreview,
          concrete.zhuyinRecoveryModifier == modifierPreference else {
      invalidateRecovery()
      return nil
    }
    sengenRecoveryCapture = capture
    if case let .ready(request)? = prepared {
      guard let preview=finishedPreview, let handoff=preview.handoff(),
            let identity=sengenRecoveryNativeIdentity else {
        invalidateRecovery()
        return .unsafe
      }
      guard let transactionIO else {
        // Permission-free first stage. An explicit live selection of the
        // original bytes is required for the alternate write lane.
        sengenRecoveryCapture.cancelGestureAndRequest()
        sengenRecoverySelectionOffer = .init(request:request,composition:handoff.composition,
          identity:identity,revision:source.sengenYukibaReadOnlyRevision,
          expiry:ProcessInfo.processInfo.systemUptime+SengenZhuyinRecoveryCapture.previewDuration,
          showsPreview:showsPreview,modifierPreference:modifierPreference)
        sengenRecoverySelectionGesture.invalidate()
        showStatusHint(showsPreview ? "重播："+handoff.composition.text+"（選取原文後再按）"
          : "重播：請選取原英文後再按",
          duration:SengenZhuyinRecoveryCapture.previewDuration)
        return prepared
      }
      discardRecoverySelectionOffer()
      // Direct mode omits only the visible preview and extra tap. The same
      // detached replay and single-use transaction request are mandatory.
      if showsPreview && !sengenRecoveryCapture.confirmPreview(request,
        composition:handoff.composition,revision:source.sengenYukibaReadOnlyRevision,
        now:ProcessInfo.processInfo.systemUptime) {
        // Native status label only: keep ASCII and the document unchanged.
        // No transaction adapter is created and no live handoff is imported.
        showStatusHint("重播："+handoff.composition.text+"（再按一次確認）",
          duration:SengenZhuyinRecoveryCapture.previewDuration)
        return prepared
      }
      guard concrete.zhuyinRecoveryShowsPreview == showsPreview,
            concrete.zhuyinRecoveryModifier == modifierPreference,
            let io=transactionIO(request.scope,identity),
            startVerifiedRecovery(request:request,handoff:handoff,preview:preview,
                                  current:current,readback:readback,io:io) == .verified else {
        invalidateRecovery()
        return .unsafe
      }
    } else if prepared != nil {
      discardRecoverySelectionOffer()
      // The former second-tap force path must not bypass a successful preview.
      sengenRecoveryCapture.cancelGestureAndRequest()
    }
    return prepared
  }
}

extension InputSession {
  /// R70: reuse the detached engine and its one-shot request.
  /// The controller owns the first range; normal inline display publishes it.
  @MainActor public func prepareA2Recovery(range:NSRange,text:String,
    diagnostic:(String)->Void = { _ in },
    arm:(NSRange,String)->Bool
  ) -> String {
    guard !isRecoveryPreview,isActivated,isCurrentSession,isASCIIMode,inputMode == .imeModeCHT,
      !host.isSecureInputActive(),let concrete=prefs as? PrefMgr,let source=inputHandler?.currentLM,
      let route=host.recoveryNativeEventScope,
      let request=sengenRecoveryD1.request(session:id,range:range,text:text) else {
      sengenRecoveryD1.cancelRequest(); return "readMismatch"
    }
    let epoch=sengenRecoveryEpoch
    let expectedRevision=sengenRecoveryD1.revision
    let showsPreview=concrete.zhuyinRecoveryShowsPreview, modifier=concrete.zhuyinRecoveryModifier
    let sourceRevision=source.sengenYukibaReadOnlyRevision
    func valid()->Bool {
      epoch==sengenRecoveryEpoch && expectedRevision==sengenRecoveryD1.revision &&
        isActivated && isCurrentSession && isASCIIMode && !host.isSecureInputActive() &&
        concrete.zhuyinRecoveryShowsPreview==showsPreview &&
        concrete.zhuyinRecoveryModifier==modifier &&
        source.sengenYukibaReadOnlyRevision==sourceRevision
    }
    let values=Dictionary(uniqueKeysWithValues:UserDef.allCases.compactMap { key in
      concrete.store.object(forKey:key.rawValue).map { (key.rawValue,$0) }
    })
    let detached=SengenZhuyinNativePreview(factory:source.factory,preferenceValues:values,
      source:source,routeScope:route)
    diagnostic("snapshot=\(detached.session.recoverySnapshotDiagnostic)")
    guard let previewKeys = sengenRecoveryD1.previewKeys(for: request) else {
      sengenRecoveryD1.cancelRequest();return "replayRefused"
    }
    let result=detached.replay(previewKeys)
    diagnostic("replay outcome=\(result.outcome) attempted=\(result.attempted) reason=\(detached.diagnosticReason)")
    guard valid(),result.outcome == .ready,result.attempted==previewKeys.count else {
      if !valid() { diagnostic("previewSourceChanged") }
      sengenRecoveryD1.cancelRequest()
      return result.outcome == .languageFailure ? "languageFailure" : "replayRefused"
    }
    guard let handoff=detached.handoff(),valid() else {
      diagnostic("handoffRefused reason=\(detached.diagnosticReason)")
      sengenRecoveryD1.cancelRequest();return "replayRefused"
    }
    diagnostic("handoffReady")
    if showsPreview && !sengenRecoveryD1.confirm(request,composition:handoff.composition,
      sourceRevision:sourceRevision,modifierPreference:modifier,now:ProcessInfo.processInfo.systemUptime) {
      showStatusHint("重播："+handoff.composition.text+"（再按一次確認）",duration:8)
      return "preview"
    }
    guard valid(),state.type == .ofEmpty,clientMitigationLevel < 2,
      let handler=inputHandler, SengenZhuyinNativePreview.canImportHandoff(handoff,into:handler),
      arm(request.range,request.original),valid() else {
      sengenA2Discard();sengenRecoveryD1.cancelRequest();return "writeEvidenceUnavailable"
    }
    let retryCapture = sengenRecoveryD1.retrySnapshot()
    guard sengenRecoveryD1.consume(request),
          SengenZhuyinNativePreview.importHandoff(handoff,into:handler) else {
      sengenA2Discard();return "writeRefused"
    }
    sengenA2Active=true
    sengenA2RetryCapture=retryCapture
    state=getMitigatedState(handoff.state)
    recentMarkedText=(nil,nil)
    sengenRecentCommit=nil
    setVerifiedRecoveryMode(false)
    guard sengenA2Active,epoch==sengenRecoveryEpoch,isCurrentSession,isActivated,
      !host.isSecureInputActive() else {
      if epoch==sengenRecoveryEpoch {abandonA2()}
      return "writeRefused"
    }
    // Ordinary inline presentation owns the first and all later marks.
    setInlineDisplayWithCursor()
    guard sengenA2Active,sengenA2Status()=="editing",epoch==sengenRecoveryEpoch else {
      // The host may already have changed. No retry, restoration, or clear.
      if epoch==sengenRecoveryEpoch {exitA2AfterUncertain()}
      return "writeUncertain"
    }
    // 重播已接管正常組字，不再等待預覽標籤原定的八秒。
    // 與 showStatusHint 使用相同主執行緒佇列，先顯示後收起，避免舊預覽晚到。
    // 只收起重播提示，不影響注/A或其他狀態提示，也不讀寫宿主文字。
    asyncOnMain(bypassAsync: OSUtils.isRunningUnitTests) { [weak self] in
      guard let self, self.isCurrentSession else { return }
      self.ui?.statusUI?.hide(ifTextHasPrefix: "重播：")
    }
    // Do not measure the host mark/candidate anchor in the dispatch callback.
    // The next ordinary composition event updates the popup; polling is diagnostic only.
    return "writePending"
  }

  /// The explicit deleted-tail offer is the confirmation. Unlike ordinary
  /// D1, replay the preserved pre-deletion keys, not the surviving text.
  /// The caller must freshly prove the exact target and arm a native lease.
  @MainActor public func prepareDeletedTailRecovery(_ plan:SengenDeletedTailReplay.Plan,
    generation:UInt64, arm:@escaping ()->Bool) -> String {
    guard plan.target.scope.session == id else { return "replayRefused" }
    return prepareCallbackDeletedTailRecovery(keys:plan.keys,generation:generation,arm:{ arm() })
  }

  /// The callback-local lane shares the detached engine, not AX authority.
  /// Its native arm must independently compare the callback anchor and text.
  @MainActor public func prepareCallbackDeletedTailRecovery(keys:[SengenZhuyinRecoveryBuffer.Key],
    generation:UInt64, arm:(() -> Bool)?) -> String {
    guard !isRecoveryPreview, isActivated, isCurrentSession, isASCIIMode,
      inputMode == .imeModeCHT, !host.isSecureInputActive(), state.type == .ofEmpty,
      !sengenA2Active, clientMitigationLevel < 2,
      deletedTailHintGeneration == generation, !keys.isEmpty,
      keys.count <= SengenZhuyinRecoveryBuffer.maximumEvents,
      let concrete = prefs as? PrefMgr, let source = inputHandler?.currentLM,
      let route = host.recoveryNativeEventScope else { return "replayRefused" }
    let epoch = sengenRecoveryEpoch
    let modifier = concrete.zhuyinRecoveryModifier
    let previewEnabled = concrete.zhuyinRecoveryShowsPreview
    if arm == nil && !previewEnabled { return "localStartUnverified" }
    let sourceRevision = source.sengenYukibaReadOnlyRevision
    func valid() -> Bool {
      deletedTailHintGeneration == generation && sengenRecoveryEpoch == epoch &&
        isActivated && isCurrentSession && isASCIIMode && inputMode == .imeModeCHT &&
        !host.isSecureInputActive() && state.type == .ofEmpty &&
        concrete.zhuyinRecoveryModifier == modifier &&
        source.sengenYukibaReadOnlyRevision == sourceRevision
    }
    let values = Dictionary(uniqueKeysWithValues:UserDef.allCases.compactMap { key in
      concrete.store.object(forKey:key.rawValue).map { (key.rawValue,$0) }
    })
    let detached = SengenZhuyinNativePreview(factory:source.factory,preferenceValues:values,
      source:source,routeScope:route)
    let result = detached.replay(keys)
    guard result.outcome == .ready, result.attempted == keys.count, valid(),
          let handoff = detached.handoff(), valid()
    else { return result.outcome == .languageFailure ? "languageFailure" : "replayRefused" }
    // No native lease, import, IME-mode change, or write for a read-only offer.
    guard let arm else {
      guard concrete.zhuyinRecoveryShowsPreview else { return "localStartUnverified" }
      showStatusHint("重播：僅預覽 "+handoff.composition.text,duration:3,shouldShow:{ [weak self] in
        guard let self else { return false }
        return self.isCurrentSession && self.isActivated && !self.host.isSecureInputActive() &&
          self.deletedTailHintGeneration == generation && self.sengenRecoveryEpoch == epoch &&
          (self.prefs as? PrefMgr)?.zhuyinRecoveryShowsPreview == true
      })
      return "readOnlyPreview"
    }
    guard let handler = inputHandler,
          SengenZhuyinNativePreview.canImportHandoff(handoff,into:handler)
    else { return "replayRefused" }
    guard arm(), valid() else { sengenA2Discard(); return "writeEvidenceUnavailable" }
    guard SengenZhuyinNativePreview.importHandoff(handoff,into:handler) else {
      sengenA2Discard(); return "writeRefused"
    }
    sengenRecoveryD1.reset()
    sengenA2Active = true
    sengenA2RetryCapture = nil
    state = getMitigatedState(handoff.state)
    recentMarkedText = (nil,nil)
    sengenRecentCommit = nil
    setVerifiedRecoveryMode(false)
    guard sengenA2Active, epoch == sengenRecoveryEpoch, isActivated, isCurrentSession,
          !host.isSecureInputActive() else {
      if epoch == sengenRecoveryEpoch { abandonA2() }
      return "writeRefused"
    }
    setInlineDisplayWithCursor()
    guard sengenA2Active, sengenA2Status() == "editing", epoch == sengenRecoveryEpoch else {
      if epoch == sengenRecoveryEpoch { exitA2AfterUncertain() }
      return "writeUncertain"
    }
    return "writePending"
  }

  /// A failed/unknown mark must not be blindly cleared, restored or committed.
  /// Return to direct input in the same live session; no permanent key lock.
  public func exitA2AfterUncertain() {
    guard sengenA2Active else {return}
    abandonA2()
    if isActivated,isCurrentSession,!host.isSecureInputActive() {
      setVerifiedRecoveryMode(true)
      toggleCandidateUIVisibility(false)
      showTooltip(nil)
    }
  }

  @discardableResult public func cancelA2Composition() -> Bool {
    guard sengenA2Active else {return false}
    let epoch=sengenRecoveryEpoch
    let retryCapture=sengenA2RetryCapture
    let dispatched=sengenA2Cancel()
    guard epoch==sengenRecoveryEpoch else {return dispatched}
    let wasActive=sengenA2Active
    exitA2AfterUncertain()
    if dispatched {
      // Keep only passive keyboard history after explicit Esc in the same
      // live session. The next replay must freshly verify restored English.
      noteRecoveryModeTransition()
      if wasActive, epoch==sengenRecoveryEpoch, isActivated, isCurrentSession,
         isASCIIMode, let retryCapture {
        sengenRecoveryD1.restoreRetrySnapshot(retryCapture)
      }
    } else {
      showStatusHint("重播：還原未核實，請確認文字",duration:3)
    }
    toggleCandidateUIVisibility(false)
    showTooltip(nil)
    return dispatched
  }

  // Do not use the ordinary isASCIIMode setter here: it resets the handler
  // and sends an empty/committing state. A verified recovery remains the
  // same field work through the mode transition and can still Esc.
  private func setVerifiedRecoveryMode(_ ascii:Bool) {
    if prefs.shareAlphanumericalModeStatusAcrossClients {
      Self.isASCIIModeForAllClients=ascii
    } else { isASCIIModeForThisClient=ascii }
    setKeyLayout()
  }

  private func startVerifiedRecovery(request:SengenZhuyinRecoveryBuffer.Request,
    handoff:SengenZhuyinNativePreview.Handoff,preview:SengenZhuyinNativePreview,
    current:()->SengenZhuyinRecoveryCapture.Snapshot?,readback:(NSRange)->String?,
    io:SengenRecoveryTransactionIO,selectedOffer:Bool=false,
    simpleIO:Bool=false,validOverride:(()->Bool)?=nil,consumeOverride:(()->Bool)?=nil) -> SengenRecoveryTransaction.Result {
    typealias T = SengenRecoveryTransaction
    let epoch=sengenRecoveryEpoch
    guard let handler=inputHandler, let source=sengenRecoveryNativeIdentity,
          let recoveryPrefs=prefs as? PrefMgr,
          state.type == .ofEmpty, isActivated, isCurrentSession,isASCIIMode,
          !host.isSecureInputActive() else { return .refused }
    let showsPreview=recoveryPrefs.zhuyinRecoveryShowsPreview
    let modifierPreference=recoveryPrefs.zhuyinRecoveryModifier
    func valid() -> Bool {
      recoveryPrefs.zhuyinRecoveryShowsPreview==showsPreview &&
        recoveryPrefs.zhuyinRecoveryModifier==modifierPreference &&
        epoch==sengenRecoveryEpoch && isActivated && isCurrentSession && isASCIIMode &&
        !host.isSecureInputActive() && inputHandler===handler && state.type == .ofEmpty &&
        preview.session.matchesRecoverySource(handler.currentLM) &&
        (validOverride?() ?? true) &&
        SengenZhuyinNativePreview.canImportHandoff(handoff,into:handler)
    }
    // Honor existing app mitigation: the PCB owns the real composition;
    // its native mark is only the same placeholder ordinary typing uses.
    let parsed=IMEStateParsed(handoff.state)
    let placeholder = clientBundleIdentifier.hasSuffix(".Discord") || clientBundleIdentifier.hasPrefix("org.mozilla.")
      ? parsed.getAttributedStringPlaceholder("_") : parsed.attributedStringPlaceholder
    let nativeMark:T.Composition
    if clientMitigationLevel >= 2 {
      guard let mark=T.Composition(text:placeholder.string,selection:NSRange(location:0,length:0)) else {return .refused}
      nativeMark=mark
    } else {nativeMark=handoff.composition}
    guard valid(), let before=io.read(request.range), before.identity==source, valid() else { return .refused }
    var capture=sengenRecoveryCapture
    var transaction=T()
    let result=transaction.start(request:request,before:before,composition:nativeMark,selectedOriginal:selectedOffer,
      consume:{
        guard valid() else { return false }
        if let consumeOverride { return consumeOverride() }
        if selectedOffer {
          guard let offer=sengenRecoverySelectionOffer,offer.request==request,
            ProcessInfo.processInfo.systemUptime<=offer.expiry else {return false}
          discardRecoverySelectionOffer()
          capture.invalidate()
          return true
        }
        return capture.consume(request,current:current(),readback:readback)
      },read:{ range in
        guard valid() else { return nil }
        return io.read(range)
      },replace:{ range,composition in
        guard valid() else { return }
        io.replace(range,composition)
      })
    guard epoch==sengenRecoveryEpoch else { return .uncertain }
    sengenRecoveryCapture=capture
    guard result == .verified,valid(),
          SengenZhuyinNativePreview.importHandoff(handoff,into:handler) else {
      if simpleIO && (result == .uncertain || result == .verified) {
        sengenRecoveryTransaction=transaction
        sengenRecoveryUsesSimpleIO=true
        blockSimpleRecovery("initialWriteUncertain")
      } else {invalidateRecovery()}
      return result == .verified ? .uncertain : result
    }
    // The only adoption point. The mark has already passed independent
    // native postconditions; no second client write or normal commit here.
    sengenRecoveryTransaction=transaction
    sengenRecoveryUsesSimpleIO=simpleIO
    if simpleIO {sengenRecoveryLastResult="initialWriteVerified"}
    recoverySelectionAuthorizedScope=selectedOffer ? request.scope : nil
    state=handoff.state
    recentMarkedText=(NSAttributedString(string:nativeMark.text),nativeMark.selection)
    sengenRecentCommit=nil
    setVerifiedRecoveryMode(false)
    updatePopupDisplayWithCursor()
    if request.mode == .forced && epoch==sengenRecoveryEpoch && isCurrentSession {
      showStatusHint("強制組字",duration:0.7)
    }
    return epoch==sengenRecoveryEpoch ? .verified : .uncertain
  }

  /// An explicit native selection is a new, user-directed write boundary.
  /// The original offer never authorizes a range replacement by itself.
  /// Require the same exact selected bytes/range, session and fresh replay.
  public func confirmSelectedRecovery(_ event:SengenZhuyinRecoveryInteraction.Event,
    selection:SengenZhuyinRecoveryInteraction.Modifier,io:SengenRecoveryTransactionIO) -> Bool? {
    guard let offer=sengenRecoverySelectionOffer, recoverySelectionOfferScope==offer.request.scope,
      isActivated,isCurrentSession,isASCIIMode,!host.isSecureInputActive(),
      let concrete=prefs as? PrefMgr,let source=inputHandler?.currentLM,
      concrete.zhuyinRecoveryShowsPreview==offer.showsPreview,
      concrete.zhuyinRecoveryModifier==offer.modifierPreference,
      source.sengenYukibaReadOnlyRevision==offer.revision,
      let route=host.recoveryNativeEventScope,let before=io.read(offer.request.range),
      before.identity==offer.identity,before.selection==offer.request.range,
      before.marked.length==0,before.text.utf8.elementsEqual(offer.request.original.utf8) else {
      discardRecoverySelectionOffer();return nil
    }
    guard sengenRecoverySelectionGesture.observe(event,selection:selection,
      verifiedEnglishScope:offer.request.scope) else {
      if case .released = event {discardRecoverySelectionOffer()}
      return nil
    }
    let epoch=sengenRecoveryEpoch
    let values=Dictionary(uniqueKeysWithValues:UserDef.allCases.compactMap { key in
      concrete.store.object(forKey:key.rawValue).map{(key.rawValue,$0)}
    })
    let preview=SengenZhuyinNativePreview(factory:source.factory,preferenceValues:values,
      source:source,routeScope:route)
    let result=preview.replay(offer.request.keys)
    guard epoch==sengenRecoveryEpoch,
      concrete.zhuyinRecoveryShowsPreview==offer.showsPreview,
      concrete.zhuyinRecoveryModifier==offer.modifierPreference,
      result.outcome == .ready,let handoff=preview.handoff(),
      handoff.composition.text.utf16.elementsEqual(offer.composition.text.utf16),
      handoff.composition.selection==offer.composition.selection,
      io.read(offer.request.range)==before else {
      invalidateRecovery();return false
    }
    let applied=startVerifiedRecovery(request:offer.request,handoff:handoff,preview:preview,
      current:{nil},readback:{_ in nil},io:io,selectedOffer:true)
    if applied != .verified {invalidateRecovery()}
    return applied == .verified
  }

  public var recoveryOwnedEvidence:SengenRecoveryTransaction.Evidence? {
    sengenRecoveryTransaction.ownedEvidence
  }

  public func observeVerifiedRecoveryEdit(before:SengenRecoveryTransaction.Evidence,
                                          io:SengenRecoveryTransactionIO) {
    guard !isASCIIMode, isActivated,isCurrentSession,!host.isSecureInputActive(),
          state.hasComposition, inputHandler != nil else { invalidateRecovery();return }
    let epoch=sengenRecoveryEpoch
    let rendered=attributedStringSecured
    guard let composition=SengenRecoveryTransaction.Composition(text:rendered.value.string,
                                                             selection:rendered.range) else {
      invalidateRecovery();return
    }
    var transaction=sengenRecoveryTransaction
    let result=transaction.observeEdit(before:before,composition:composition,read:io.read)
    guard epoch==sengenRecoveryEpoch else { return }
    if result == .verified { sengenRecoveryTransaction=transaction }
    else { invalidateRecovery() }
  }

  public func blockSimpleRecovery(_ reason:String) {
    sengenRecoveryWriteBlocked=true
    sengenRecoveryLastResult=reason
    if isCurrentSession,isActivated,!host.isSecureInputActive() {
      showStatusHint("重播：未核實文字，請確認原文",duration:3)
    }
  }

  func editVerifiedSimpleRecovery(text:String,selection:NSRange) -> Bool {
    guard sengenRecoveryUsesSimpleIO,!sengenRecoveryWriteBlocked,
          let io=sengenRecoveryCallbackIO,
          let mark=recoveryOwnedEvidence,
          let composition=SengenRecoveryTransaction.Composition(text:text,selection:selection) else {
      if !sengenRecoveryWriteBlocked {blockSimpleRecovery("editRefused")}
      return false
    }
    let epoch=sengenRecoveryEpoch
    if mark.text.utf16.elementsEqual(text.utf16),
       mark.selection==NSRange(location:mark.range.location+selection.location,length:0) {
      guard io.read(mark.range)==mark,epoch==sengenRecoveryEpoch else {
        if epoch==sengenRecoveryEpoch {blockSimpleRecovery("editReadRefused")}
        return false
      }
      return true
    }
    var transaction=sengenRecoveryTransaction
    let result=transaction.edit(composition:composition,read:io.read,replace:io.replace)
    guard epoch==sengenRecoveryEpoch else {return false}
    sengenRecoveryTransaction=transaction
    guard result == .verified else {
      blockSimpleRecovery(result == .uncertain ? "editUncertain":"editRefused")
      return false
    }
    sengenRecoveryLastResult="editVerified"
    return true
  }

  func finishVerifiedSimpleRecovery(text:String) -> Bool {
    guard sengenRecoveryUsesSimpleIO,!sengenRecoveryWriteBlocked,
      let io=sengenRecoveryCallbackIO,isActivated,isCurrentSession,!host.isSecureInputActive() else {
      if !sengenRecoveryWriteBlocked {blockSimpleRecovery("commitRefused")}
      return false
    }
    let epoch=sengenRecoveryEpoch
    let prepared=preparedCommitText(text)
    var transaction=sengenRecoveryTransaction
    let result=transaction.finish(text:prepared.buffer,read:io.read,insert:io.finish)
    guard epoch==sengenRecoveryEpoch else {return false}
    sengenRecoveryTransaction=transaction
    guard result == .verified else {
      blockSimpleRecovery(result == .uncertain ? "commitUncertain":"commitRefused")
      return false
    }
    sengenRecoveryLastResult="commitVerified"
    // Verified committed text is no longer a mark. Skip any redundant empty
    // mark write; the ordinary state machine may now clear its local graph.
    sengenRecoveryUsesSimpleIO=false
    recentMarkedText=(nil,nil)
    invalidateRecovery()
    sengenDidInsertText?(prepared.buffer)
    return true
  }

  public func restoreVerifiedRecovery(io:SengenRecoveryTransactionIO) -> SengenRecoveryTransaction.Result {
    guard isActivated,isCurrentSession,!isASCIIMode,!host.isSecureInputActive(),
          let handler=inputHandler, sengenRecoveryTransaction.ownedEvidence != nil else { return .refused }
    let epoch=sengenRecoveryEpoch
    var transaction=sengenRecoveryTransaction
    let result=transaction.restore(read:io.read,restore:io.restore)
    guard epoch==sengenRecoveryEpoch else { return .uncertain }
    guard result == .verified else {
      if sengenRecoveryUsesSimpleIO {
        sengenRecoveryTransaction=transaction
        blockSimpleRecovery(result == .uncertain ? "restoreUncertain":"restoreRefused")
      } else {invalidateRecovery()}
      return result
    }
    sengenRecoveryLastResult="restoreVerified"
    sengenRecoveryUsesSimpleIO=false
    // Exact restoration was verified. Do not run ordinary Esc/commit.
    handler.clear()
    state = .ofEmpty()
    recentMarkedText=(nil,nil)
    sengenRecentCommit=nil
    invalidateRecovery()
    noteRecoveryModeTransition()
    setVerifiedRecoveryMode(true)
    toggleCandidateUIVisibility(false)
    showTooltip(nil)
    return .verified
  }
}
