// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import ApplicationServices
import Carbon
import SengenInputRuntime
import SengenIMKAdapter
import LexiconAssembly
import Shared

/// Independent field witness provider shared by isolated and private product beta lanes.
/// Existing AX authorization only. No permission prompt, AX text read,
/// global event tap, polling, persistent state or keyboard monitoring.
/// Private beta is not acceptance; real two-field/secure/continuity and timing
/// checks remain pending. AX notification delivery is not assumed atomic.
@MainActor final class SengenRecoveryAXAuthority {
  static let product = SengenRecoveryAXAuthority()

  /// Register the same guarded provider in the private product build.
  /// Existing accessibility trust only; never request or grant access here.
  func installForProductBeta(on host: SessionHost) {
    installForIsolatedValidation(on: host)
  }

  private var observer: AXObserver?
  private var deletedTailField: AXUIElement?
  private var app: AXUIElement?
  private var field: AXUIElement?
  private var fieldID = UUID()
  private var focusEpoch: UInt64 = 0
  private var pid: pid_t = 0
  private weak var session: InputSession?
  private var lifetime = SengenRecoveryFieldLifetime()
  private var lastSessionID:UUID?
  private var lastNative:SengenRecoveryFieldCandidate.Identity?
  private var lastModeEpoch:UInt64?
  private var lostContinuity=false
  private struct PreviewKey: Equatable {
    let session: UUID
    let epoch: UInt64
    let mode: UInt64
    let native: SengenRecoveryFieldCandidate.Identity
    let config: UInt64
  }
  private var previewKey: PreviewKey?
  private var previewScope: SengenZhuyinRecoveryBuffer.Scope?

  // Shared guarded registration. Product beta retains the same proof checks.
  func installForIsolatedValidation(on host:SessionHost) {
    host.recoveryFieldProof = { [weak self] active,candidate in
      guard let self else { return nil }
      if AXIsProcessTrusted(), let proof=self.prove(active,candidate) {return proof}
      return self.proveNativePreview(active,candidate)
    }
    host.recoveryTransactionFieldProof = { [weak self] active,candidate,scope in
      self?.verifies(active,candidate,scope:scope) == true
    }
    host.deletedTailSelectionObservation = { [weak self] active, start in
      guard let self, self.session === active else { return false }
      if !start { self.removeDeletedTailSelectionObserver(); return true }
      return self.observeDeletedTailSelection()
    }
    host.recoveryFieldObserverStop = { [weak self] active in
      guard let self, self.session === active else { return }
      self.stop()
    }
  }

  private static let callback: AXObserverCallback = { _, element, notification, context in
    guard let context, Thread.isMainThread else { return }
    let address = UInt(bitPattern: context)
    let elementAddress = UInt(bitPattern: Unmanaged.passUnretained(element).toOpaque())
    let isSelectionChange = CFEqual(notification, kAXSelectedTextChangedNotification as CFString)
    MainActor.assumeIsolated {
      guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
      let authority = Unmanaged<SengenRecoveryAXAuthority>.fromOpaque(pointer).takeUnretainedValue()
      if isSelectionChange, let elementPointer = UnsafeRawPointer(bitPattern: elementAddress) {
        let element = Unmanaged<AXUIElement>.fromOpaque(elementPointer).takeUnretainedValue()
        authority.deletedTailSelectionChanged(element)
        return
      }
      authority.focusChanged()
    }
  }

  private func focusChanged() {
    focusEpoch &+= 1
    field = nil
    lifetime.invalidate()
    session?.invalidateRecovery()
  }

  func stop() {
    session?.cancelDeletedTailOffer()
    removeDeletedTailSelectionObserver()
    if let observer {
      CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),CFRunLoopMode.commonModes)
      if let app {
        AXObserverRemoveNotification(observer,app,kAXFocusedUIElementChangedNotification as CFString)
      }
    }
    if observer != nil { lostContinuity=true }
    observer=nil; app=nil; field=nil; pid=0; session=nil
    focusEpoch &+= 1
    lifetime.invalidate()
  }

  isolated deinit { stop() }

  private func observe(_ active:InputSession,pid newPID:pid_t) -> Bool {
    guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { stop();return false }
    if observer != nil && pid == newPID && session === active { return true }
    stop()
    let application = AXUIElementCreateApplication(newPID)
    var next: AXObserver?
    guard AXObserverCreate(newPID,Self.callback,&next) == .success, let next,
          AXObserverAddNotification(next,application,kAXFocusedUIElementChangedNotification as CFString,
                                    Unmanaged.passUnretained(self).toOpaque()) == .success else { return false }
    observer=next;app=application;pid=newPID;session=active
    focusEpoch &+= 1
    CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(next),CFRunLoopMode.commonModes)
    return true
  }

  private func configuration(_ active:InputSession) -> UInt64? {
    guard let prefs = active.prefs as? PrefMgr else { return nil }
    var h=Hasher()
    h.combine(prefs.zhuyinRecoveryModifier)
    h.combine(prefs.zhuyinRecoveryShowsPreview)
    h.combine(prefs.keyboardParser)
    h.combine(prefs.basicKeyboardLayout)
    h.combine(prefs.alphanumericalKeyboardLayout)
    h.combine(prefs.pinyinTypingEnabled)
    h.combine(prefs.cassetteEnabled)
    h.combine(prefs.useSCPCTypingMode)
    h.combine(prefs.mixedAlphanumericalEnabled)
    h.combine(prefs.shareAlphanumericalModeStatusAcrossClients)
    h.combine(active.inputHandler?.currentLM.sengenYukibaReadOnlyRevision)
    return UInt64(bitPattern:Int64(h.finalize()))
  }

  private func witness(_ active:InputSession,_ candidate:SengenRecoveryFieldCandidate,
                       startObserver:Bool) -> SengenRecoveryFieldLifetime.Witness? {
    guard active.isActivated,active.isCurrentSession,!IsSecureEventInputEnabled(),
          let controller=active.inputController else { stop();return nil }
    if startObserver {
      // Reestablishing an observer after lost permission/unknown focus is
      // not itself a real new work boundary.
      if lostContinuity, lastSessionID==active.id,
         lastNative?.pid==candidate.identity.pid,
         lastNative?.generation==candidate.identity.generation,
         lastNative?.epoch==candidate.identity.epoch,
         lastModeEpoch==active.sengenRecoveryModeEpoch { return nil }
      guard observe(active,pid:candidate.pid) else { return nil }
    } else {
      guard observer != nil,pid==candidate.pid,session===active else { return nil }
    }
    let serial=focusEpoch
    // The independent AX field and focus epoch still furnish identity.
    // A tagged deleted-tail sample only substitutes callback metadata.
    let metadataCandidate = candidate.identifier == "sengen:deleted-tail-ax-v1"
      ? controller.recoveryIndependentDeletedTailEvidence() : controller.recoveryTransactionEvidence()
    guard let metadata=metadataCandidate,
          (metadata["pid"] as? NSNumber)?.int32Value==candidate.pid,
          (metadata["generation"] as? NSNumber)?.uint64Value==candidate.generation,
          (metadata["epoch"] as? NSNumber)?.uint64Value==candidate.epoch,
          metadata["identifier"] as? String==candidate.identifier,
          (metadata["location"] as? NSNumber)?.intValue==candidate.location,
          (metadata["length"] as? NSNumber)?.intValue==candidate.documentLength,
          let observed=controller.recoveryFocusedFieldWitness(metadata),
          let raw=observed["field"], CFGetTypeID(raw as CFTypeRef)==AXUIElementGetTypeID(),
          serial==focusEpoch else { lifetime.invalidate();return nil }
    let current = raw as! AXUIElement
    if field.map({ CFEqual($0,current) }) != true {
      // A real independent identity change invalidates the old scope, even
      // when native PID/controller/identifier and text coordinates match.
      active.cancelDeletedTailOffer()
      field=current;fieldID=UUID();focusEpoch &+= 1
      lifetime.invalidate()
    }
    lastSessionID=active.id;lastNative=candidate.identity
    lastModeEpoch=active.sengenRecoveryModeEpoch;lostContinuity=false
    return .init(field:fieldID,focusEpoch:focusEpoch,modeEpoch:active.sengenRecoveryModeEpoch)
  }

  func prove(_ active:InputSession,_ candidate:SengenRecoveryFieldCandidate) -> SengenRecoveryFieldProof? {
    guard active.isASCIIMode,let prefs=active.prefs as? PrefMgr,
          let witness=witness(active,candidate,startObserver:true),
          let config=configuration(active) else { lifetime.invalidate();return nil }
    return lifetime.admit(session:active.id,candidate:candidate,witness:witness,
                          configuration:config,modifier:prefs.zhuyinRecoveryModifier)
  }

  /// No Accessibility permission required. Exact native callback evidence
  /// only authorizes a read-only replay. It is not an independent field witness.
  private func proveNativePreview(_ active:InputSession,_ candidate:SengenRecoveryFieldCandidate)
    -> SengenRecoveryFieldProof? {
    guard active.isActivated,active.isCurrentSession,active.isASCIIMode,
      !IsSecureEventInputEnabled(),let prefs=active.prefs as? PrefMgr,
      let config=configuration(active),let controller=active.inputController,
      let data=controller.recoveryCallbackEvidence(),
      (data["pid"] as? NSNumber)?.int32Value==candidate.pid,
      (data["generation"] as? NSNumber)?.uint64Value==candidate.generation,
      (data["epoch"] as? NSNumber)?.uint64Value==candidate.epoch,
      data["identifier"] as? String==candidate.identifier,
      (data["location"] as? NSNumber)?.intValue==candidate.location,
      (data["length"] as? NSNumber)?.intValue==candidate.documentLength else {return nil}
    let key=PreviewKey(session:active.id,epoch:active.sengenRecoveryEpoch,
      mode:active.sengenRecoveryModeEpoch,native:candidate.identity,config:config)
    let boundary=previewKey != key || previewScope == nil
    if boundary {
      previewKey=key
      previewScope = .init(session:active.id,client:UUID(),work:UUID(),configuration:UUID())
    }
    guard let scope=previewScope,
      let caret=SengenZhuyinRecoveryBuffer.Caret(scope:scope,
        selected:NSRange(location:candidate.location,length:0),
        marked:NSRange(location:NSNotFound,length:0),secure:false,english:true,verifiedClient:true),
      let snapshot=SengenZhuyinRecoveryCapture.Snapshot(caret:caret,documentLength:candidate.documentLength) else {return nil}
    return .init(candidate:candidate,snapshot:snapshot,newWorkBoundary:boundary,
      modifierPreference:prefs.zhuyinRecoveryModifier,permitsReplacement:false)
  }

  func verifies(_ active:InputSession,_ candidate:SengenRecoveryFieldCandidate,
                scope:SengenZhuyinRecoveryBuffer.Scope) -> Bool {
    guard let witness=witness(active,candidate,startObserver:false),
          let config=configuration(active) else { lifetime.invalidate();return false }
    return lifetime.verifies(session:active.id,candidate:candidate,witness:witness,
                             configuration:config,expected:scope)
  }
}


extension SengenRecoveryAXAuthority {
  private func observeDeletedTailSelection() -> Bool {
    guard !IsSecureEventInputEnabled(), AXIsProcessTrusted(), let observer, let field else { return false }
    if let watched = deletedTailField, CFEqual(watched,field) { return true }
    removeDeletedTailSelectionObserver()
    guard AXObserverAddNotification(observer,field,kAXSelectedTextChangedNotification as CFString,
      Unmanaged.passUnretained(self).toOpaque()) == .success else { return false }
    deletedTailField = field
    return true
  }

  private func removeDeletedTailSelectionObserver() {
    guard let watched = deletedTailField else { return }
    deletedTailField = nil
    if let observer {
      AXObserverRemoveNotification(observer,watched,kAXSelectedTextChangedNotification as CFString)
    }
  }

  /// This notification is a revocation signal only. It never verifies
  /// text, publishes a new offer, or turns an uncertain edit into a write.
  private func deletedTailSelectionChanged(_ element: AXUIElement) {
    guard let active = session, let watched = deletedTailField, CFEqual(element,watched) else { return }
    guard active.isCurrentSession, active.isActivated, !IsSecureEventInputEnabled(),
      let field, CFEqual(field,watched) else { active.cancelDeletedTailOffer(); return }
    let attributes = [kAXSelectedTextRangeAttribute,kAXNumberOfCharactersAttribute] as CFArray
    var values: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(watched,attributes,.stopOnError,&values) == .success,
      let snapshots = values as? [Any], snapshots.count == 2,
      CFGetTypeID(snapshots[0] as CFTypeRef) == AXValueGetTypeID(),
      let length = (snapshots[1] as? NSNumber)?.intValue
    else { active.cancelDeletedTailOffer(); return }
    let rangeValue = snapshots[0] as! AXValue
    var selected = CFRange()
    guard AXValueGetType(rangeValue) == .cfRange,
      AXValueGetValue(rangeValue,.cfRange,&selected),
      selected.location >= 0, selected.length == 0,
      length >= selected.location else { active.cancelDeletedTailOffer(); return }
    let position = selected.location
    if let pending = active.deletedTailIngress.expectedDuringOrAfterDispatch() {
      if let prior = active.deletedTailIngress.priorTargetWhileAwaitingRead(),
         NSMaxRange(prior.range) == position, prior.documentLength == length { return }
      switch pending {
      case let .withinTail(target):
        if NSMaxRange(target.range) == position, target.documentLength == length { return }
      case let .afterTail(previous):
        if position <= previous.range.location, length <= previous.documentLength,
          previous.range.location-position == previous.documentLength-length,
          position < previous.range.location || position == 0 { return }
      }
    } else if let target = active.deletedTailIngress.expectedBeforeNextBackspace(),
      NSMaxRange(target.range) == position, target.documentLength == length {
      return
    }
    active.cancelDeletedTailOffer()
  }
}
