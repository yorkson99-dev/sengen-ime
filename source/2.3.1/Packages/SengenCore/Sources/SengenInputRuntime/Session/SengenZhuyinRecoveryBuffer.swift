// SPDX-License-Identifier: LGPL-3.0-or-later
// T2-K.2: bounded, transient recovery evidence. No IMK mutation or language decoding.
import Foundation

/// The adapter must establish a fresh work epoch only at a reliable boundary,
/// invalidate on all uncertain events, and supply synchronous verified reads.
/// A bundle identifier or cached recent commit alone is not client evidence.
public struct SengenZhuyinRecoveryBuffer {
  public static let maximumEvents = 256

  public struct Scope: Equatable, Sendable {
    public let session: UUID
    public let client: UUID
    public let work: UUID
    public let configuration: UUID

    public init(session: UUID, client: UUID, work: UUID, configuration: UUID) {
      self.session = session
      self.client = client
      self.work = work
      self.configuration = configuration
    }
  }

  public struct Caret: Equatable, Sendable {
    public let scope: Scope
    public let location: Int

    /// Fail closed for unknown ranges, marked text, selection, secure input,
    /// unsupported clients and a mode other than English direct input.
    public init?(scope: Scope, selected: NSRange, marked: NSRange,
                 secure: Bool, english: Bool, verifiedClient: Bool) {
      guard !secure, english, verifiedClient, selected.length == 0,
            selected.location >= 0, selected.location < NSNotFound,
            marked.length == 0, marked.location >= 0 else { return nil }
      self.scope = scope
      location = selected.location
    }
  }

  public struct Key: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
      case printable(UInt8, unmodified: UInt8)
      case backspace
    }
    public let code: UInt16
    public let kind: Kind
    public let shifted: Bool
    public let repeated: Bool

    /// Adapter admits actual printable key-down or verified backspace only.
    /// Other modifiers, dead keys, IME commits and paste are not replay keys.
    public init?(code: UInt16, kind: Kind, shifted: Bool = false, repeated: Bool = false) {
      switch kind {
      case let .printable(byte, unmodified):
        guard (32...126).contains(byte), (32...126).contains(unmodified) else { return nil }
      case .backspace:
        guard !shifted else { return nil }
      }
      self.code = code
      self.kind = kind
      self.shifted = shifted
      self.repeated = repeated
    }
  }

  public enum Mode: Equatable, Sendable { case normal, forced }
  public enum State: Equatable, Sendable { case inactive, collecting, overflow, invalidated }
  public enum Decision: Equatable, Sendable {
    case unavailable, unsafe, overflow, replay(Request)
  }
  public struct Request: Equatable, Sendable {
    public let scope: Scope
    public let range: NSRange
    public let keys: [Key]
    public let original: String
    public let mode: Mode
    fileprivate let id: UUID
  }

  public private(set) var state: State = .inactive
  private var scope: Scope?
  private var start = 0
  private var keys: [Key] = []
  private var visible: [UInt8] = []
  private var pendingForce = false
  private var requestID: UUID?
  public var eventCount: Int { keys.count }
  // Only the adapter's already verified captured span may be read back.
  // Never ask the host for arbitrary preceding text.
  public var captureRange: NSRange? {
    state == .collecting ? range(for:visible.count) : nil
  }

  public init() {}

  /// Never restart the same epoch, even after overflow or an unsafe event.
  /// A new UUID is not itself proof of a boundary; the adapter owns that proof.
  @discardableResult public mutating func begin(at caret: Caret) -> Bool {
    guard scope?.work != caret.scope.work else { return false }
    clearEvidence()
    scope = caret.scope
    start = caret.location
    state = .collecting
    return true
  }

  /// A new physical edit invalidates a ready/forced request before its readback.
  public mutating func cancelRequest() {
    pendingForce = false
    requestID = nil
  }

  public mutating func invalidate() {
    clearEvidence()
    // Overflow remains latched until a verified new work epoch.
    if state != .overflow { state = .invalidated }
  }

  private mutating func clearEvidence() {
    keys = []
    visible = []
    pendingForce = false
    requestID = nil
  }

  private func range(for count: Int) -> NSRange? {
    guard count >= 0, count <= Self.maximumEvents + 1,
          start >= 0, start < NSNotFound - count else { return nil }
    return NSRange(location: start, length: count)
  }

  private func matches(_ caret: Caret?, bytes: [UInt8], readback: (NSRange) -> String?) -> Bool {
    guard let caret, caret.scope == scope, let r = range(for: bytes.count),
          caret.location == r.location + r.length else { return false }
    // No client read of unrelated preceding text, including an empty span.
    if bytes.isEmpty { return true }
    return readback(r)?.utf8.elementsEqual(bytes) == true
  }

  /// Called only once the application has applied the original event and its
  /// before/after snapshots have been verified. An asynchronous pass-through
  /// event cannot be treated as confirmed until the adapter obtains readback.
  @discardableResult public mutating func record(
    _ key: Key, before: Caret?, after: Caret?,
    beforeRead: (NSRange) -> String?, afterRead: (NSRange) -> String?
  ) -> Bool {
    guard state == .collecting else { return false }
    pendingForce = false
    requestID = nil
    guard matches(before, bytes: visible, readback: beforeRead) else { invalidate(); return false }
    var next = visible
    switch key.kind {
    case let .printable(byte, _): next.append(byte)
    case .backspace:
      // Never delete anything outside the verified capture range.
      guard !next.isEmpty else { invalidate(); return false }
      next.removeLast()
    }
    guard matches(after, bytes: next, readback: afterRead) else { invalidate(); return false }
    guard keys.count < Self.maximumEvents else {
      clearEvidence()
      state = .overflow
      return false
    }
    keys.append(key) // Retain overwritten and deleted events, not just the visible suffix.
    visible = next
    return true
  }

  /// Request a fresh detached replay. This does not authorize replacement.
  /// Only the same verified epoch can take the second, forced path.
  public mutating func request(at caret: Caret?, readback: (NSRange) -> String?) -> Decision {
    if state == .overflow {
      guard let caret, caret.scope == scope else { return .unsafe }
      return .overflow
    }
    guard state == .collecting else { return .unavailable }
    guard matches(caret, bytes: visible, readback: readback) else { invalidate(); return .unsafe }
    guard !visible.isEmpty, !keys.isEmpty, let scope, let range = range(for: visible.count) else {
      pendingForce = false
      requestID = nil
      return .unavailable
    }
    let mode: Mode = pendingForce ? .forced : .normal
    pendingForce = false
    let id = UUID()
    requestID = id
    return .replay(.init(scope: scope, range: range, keys: keys,
                         original: String(decoding: visible, as: UTF8.self), mode: mode, id: id))
  }

  /// Immediately before any mutation the adapter must re-read the client.
  /// Also checks the current one-shot request, not a stale copied value.
  public mutating func revalidate(_ request: Request, at caret: Caret?,
                                  readback: (NSRange) -> String?) -> Bool {
    guard state == .collecting, request.id == requestID,
          request.scope == scope, request.range == range(for: visible.count),
          request.keys == keys, request.original.utf8.elementsEqual(visible) else { return false }
    guard matches(caret, bytes: visible, readback: readback) else { invalidate(); return false }
    return true
  }

  /// Only a native language-preview failure may arm the second attempt.
  /// Safety/transport/commit failures must invalidate instead.
  @discardableResult public mutating func languageFailed(
    _ request: Request, at caret: Caret?, readback: (NSRange) -> String?
  ) -> Bool {
    guard revalidate(request, at: caret, readback: readback) else { return false }
    requestID = nil
    pendingForce = request.mode == .normal
    return pendingForce
  }

  /// Consume the evidence after a successful preview, with a final readback.
  /// The adapter still owns atomic replacement, postcondition and Esc recovery.
  public mutating func consume(_ request: Request, at caret: Caret?,
                               readback: (NSRange) -> String?) -> Bool {
    guard revalidate(request, at: caret, readback: readback) else { return false }
    invalidate()
    return true
  }
}

// R63 D1: passive diagnostic capture, NOT evidence of insertion or a write capability.
// No client reads per key; retain original events and expected ASCII only in memory.
public struct SengenRecoveryD1Capture {
  public typealias Key = SengenZhuyinRecoveryBuffer.Key
  private var keys: [Key] = []
  private var visible: [UInt8] = []
  private var pressed: UInt16?
  private var gestureBlocked = false
  private var work: UUID?
  private var requestID: UUID?
  private struct Confirmation {
    let request: SengenZhuyinRecoveryBuffer.Request
    let composition: SengenRecoveryTransaction.Composition
    let sourceRevision: UInt64
    let modifierPreference: Int
    let expiry: TimeInterval
  }
  private var confirmation: Confirmation?
  private var offeredPreviewInWork = false
  private var replayEditedTail = false
  public var hasPendingConfirmation: Bool { confirmation != nil }
  public private(set) var revision: UInt64 = 0
  public private(set) var overflow = false
  public enum Boundary: String, Sendable {
    case initial, lifecycle, reentry, mode, ineligible, chord, otherModifier
    case unsupportedKey, otherEvent, dispatchChanged, handled, outsideDeletion, overflow
    case deletedTailPreview
  }
  public private(set) var lastBoundary: Boundary = .initial
  public var eventCount: Int { overflow ? SengenZhuyinRecoveryBuffer.maximumEvents + 1 : keys.count }
  public var expected: String? {
    !overflow && !visible.isEmpty ? String(decoding: visible, as: UTF8.self) : nil
  }
  public init() {}
  public mutating func reset(reason: Boundary = .lifecycle) {
    lastBoundary = reason
    keys.removeAll(keepingCapacity: false)
    visible.removeAll(keepingCapacity: false)
    pressed = nil
    gestureBlocked = false
    work = nil
    requestID = nil
    confirmation = nil
    offeredPreviewInWork = false
    replayEditedTail = false
    overflow = false
    revision &+= 1
  }
  /// A deleted-tail preview owns its own keys. Normal English replay must not
  /// inherit deleted physical events or a previous confirmation from it.
  public mutating func endReadOnlyDeletedTailPreview() {
    reset(reason:.deletedTailPreview)
  }
  public mutating func cancelGesture() {
    if pressed != nil { gestureBlocked = true }
    pressed = nil
    cancelRequest()
  }
  /// Non-text modifier transitions revoke a pending gesture/preview, not the
  /// captured tail. A new gesture is eligible only after all modifiers release.
  public mutating func ignoreModifierTransition(allReleased: Bool) {
    cancelGesture()
    gestureBlocked = !allReleased
  }
  public mutating func modifierPressed(_ key: UInt16, exclusive: Bool) {
    guard !gestureBlocked else { return }
    guard exclusive else { pressed = nil; gestureBlocked = true; confirmation = nil; return }
    if let prior = pressed {
      // Repeated callback for the same physical key is idempotent.
      if prior != key { pressed = nil; gestureBlocked = true; confirmation = nil }
      return
    }
    pressed = key
  }
  public mutating func modifierReleased(_ key: UInt16, exclusive: Bool) -> Bool {
    let valid = exclusive && !gestureBlocked && pressed == key
    pressed = nil
    gestureBlocked = !exclusive
    return valid
  }

  /// A request describes only a verified current tail, never a field identity
  /// or a native write capability. No historical caret or unique client ID.
  public mutating func request(session: UUID, range: NSRange, text: String)
    -> SengenZhuyinRecoveryBuffer.Request? {
    requestID = nil
    guard !overflow, let expected, !keys.isEmpty,
          expected.utf8.elementsEqual(text.utf8), range.length == visible.count,
          range.location >= 0, range.location < NSNotFound - range.length else {
      confirmation = nil
      return nil
    }
    let id = UUID()
    requestID = id
    let currentWork = work ?? UUID()
    work = currentWork
    let scope = SengenZhuyinRecoveryBuffer.Scope(session:session,client:session,work:currentWork,configuration:session)
    return .init(scope:scope,range:range,keys:keys,original:expected,mode:.normal,id:id)
  }

  /// A preview is value-only; a new request and exact read are required on
  /// every confirmation. Matching preview alone never authorizes mutation.
  public mutating func confirm(_ request: SengenZhuyinRecoveryBuffer.Request,
    composition: SengenRecoveryTransaction.Composition, sourceRevision: UInt64,
    modifierPreference: Int, now: TimeInterval) -> Bool {
    guard request.id == requestID, now.isFinite else { confirmation = nil; return false }
    if let prior=confirmation, now <= prior.expiry, prior.sourceRevision == sourceRevision,
       prior.modifierPreference == modifierPreference,
       prior.request.scope == request.scope, prior.request.range == request.range,
       prior.request.keys == request.keys, prior.request.original.utf8.elementsEqual(request.original.utf8),
       prior.composition.text.utf16.elementsEqual(composition.text.utf16),
       prior.composition.selection == composition.selection {
      confirmation = nil
      return true
    }
    offeredPreviewInWork = true
    confirmation = .init(request:request,composition:composition,sourceRevision:sourceRevision,
      modifierPreference:modifierPreference,expiry:now+8)
    requestID = nil
    return false
  }

  public mutating func consume(_ request: SengenZhuyinRecoveryBuffer.Request) -> Bool {
    guard !overflow, let work, request.id == requestID, request.scope.work == work,
          request.keys == keys, request.original.utf8.elementsEqual(visible) else { return false }
    reset()
    return true
  }

  public mutating func cancelRequest() { requestID = nil; confirmation = nil }

  /// Passive value snapshot for an explicit Esc retry. It carries only
  /// bounded input history, never a request, gesture, work ID or confirmation.
  func retrySnapshot() -> Self {
    var snapshot = Self()
    snapshot.keys = keys
    snapshot.visible = visible
    snapshot.overflow = overflow
    snapshot.offeredPreviewInWork = offeredPreviewInWork
    snapshot.replayEditedTail = replayEditedTail
    return snapshot
  }

  /// Re-arm capture, not native replacement. The next trigger still needs
  /// fresh exact host readback, request, preview and normal arm checks.
  mutating func restoreRetrySnapshot(_ snapshot: Self) {
    reset()
    guard !snapshot.overflow, snapshot.expected != nil else { return }
    keys = snapshot.keys
    visible = snapshot.visible
    offeredPreviewInWork = snapshot.offeredPreviewInWork
    replayEditedTail = snapshot.replayEditedTail
  }

  /// 明確取消英文預覽後的實體退格：保留原始歷史及上限，
  /// 但下一次預演應使用實際仍留在英文尾段的原始按鍵。
  public mutating func cancelPreviewForDeletion() {
    // 早到的 keyUp 等回呼可能已取消 confirmation，但舊標籤仍曾顯示。
    if offeredPreviewInWork { replayEditedTail = true }
    cancelGesture()
  }

  /// 僅供已核對的當前 request 預演；不改 consume 的完整歷史驗證。
  public func previewKeys(for request: SengenZhuyinRecoveryBuffer.Request) -> [Key]? {
    guard !overflow, request.id == requestID, request.scope.work == work,
          request.keys == keys, request.original.utf8.elementsEqual(visible) else { return nil }
    guard replayEditedTail else { return request.keys }
    return keysMatchingVisible()
  }

  /// Value-only snapshot of the keys that actually produced the current
  /// ASCII tail. By itself this is not proof of the client or field.
  public func keysBeforeOrdinaryBackspace() -> [Key]? {
    guard !overflow, !offeredPreviewInWork, !visible.isEmpty else { return nil }
    return keysMatchingVisible()
  }

  private func keysMatchingVisible() -> [Key]? {
    var retained: [Key] = []
    var bytes: [UInt8] = []
    for key in keys {
      switch key.kind {
      case let .printable(byte, _): retained.append(key); bytes.append(byte)
      case .backspace:
        guard !retained.isEmpty else { return nil }
        retained.removeLast(); bytes.removeLast()
      }
    }
    guard !retained.isEmpty, bytes == visible else { return nil }
    return retained
  }

  @discardableResult public mutating func record(_ key: Key, handled: Bool) -> Bool {
    cancelGesture()
    guard !handled else { reset(reason:.handled); return false }
    guard !overflow else { return false }
    if keys.count >= SengenZhuyinRecoveryBuffer.maximumEvents {
      keys.removeAll(keepingCapacity: false)
      visible.removeAll(keepingCapacity: false)
      overflow = true
      lastBoundary = .overflow
      return false
    }
    switch key.kind {
    case let .printable(byte, _): visible.append(byte)
    case .backspace:
      guard !visible.isEmpty else { reset(reason:.outsideDeletion); return false }
      visible.removeLast()
    }
    keys.append(key)
    return true
  }
}

/// Sidecar for a run of ordinary backspaces. It never consumes a key,
/// keeps native clients, or authorizes a replacement. The adapter must
/// supply live, independently verified field/readback evidence after dispatch.
public struct SengenDeletedTailReplay {
  public typealias Buffer = SengenZhuyinRecoveryBuffer

  public struct Target: Equatable, Sendable {
    public let scope: Buffer.Scope
    public let range: NSRange
    public let text: String
    public let documentLength: Int

    public func matches(caret: Buffer.Caret, documentLength: Int, readback: String) -> Bool {
      caret.scope == scope && caret.location == NSMaxRange(range) &&
        self.documentLength == documentLength && text.utf8.elementsEqual(readback.utf8)
    }
  }

  public enum Deletion: Equatable, Sendable {
    case withinTail(Target)
    /// No host substring may be requested. Only collapsed-caret and
    /// document-length metadata in the same independently verified field.
    case afterTail(Target)

    public var rangeToRead: NSRange? {
      guard case let .withinTail(target) = self, target.range.length > 0 else { return nil }
      return target.range
    }

    public func verifiedTarget(caret: Buffer.Caret, documentLength: Int, readback: String) -> Target? {
      switch self {
      case let .withinTail(target):
        return target.matches(caret:caret,documentLength:documentLength,readback:readback) ? target : nil
      case let .afterTail(previous):
        guard caret.scope == previous.scope, readback.isEmpty,
              caret.location <= previous.range.location, documentLength >= caret.location,
              documentLength <= previous.documentLength,
              previous.range.location-caret.location == previous.documentLength-documentLength,
              caret.location < previous.range.location || caret.location == 0
        else { return nil }
        return .init(scope:previous.scope,range:NSRange(location:caret.location,length:0),
          text:"",documentLength:documentLength)
      }
    }
  }

  public struct Plan: Equatable, Sendable {
    public let target: Target
    public let keys: [Buffer.Key]
  }

  public enum Hint: Equatable, Sendable { case hidden, show, keep }
  private struct Capture {
    let scope: Buffer.Scope
    let start: Int
    let original: [UInt8]
    let keys: [Buffer.Key]
    let initialDocumentLength: Int
    var emptyTarget: Target?
    var removed = 0
    var presses = 0
  }
  private var capture: Capture?

  public init() {}
  public var isActive: Bool { capture != nil }
  public var isHintVisible: Bool { (capture?.presses ?? 0) >= 2 }

  /// Call before forwarding the first physical backspace, never from a
  /// current inline composition or from dismissal of an existing preview.
  @discardableResult public mutating func begin(keys: [Buffer.Key], caret: Buffer.Caret,
    documentLength: Int, readback: String) -> Bool {
    dismiss()
    guard !keys.isEmpty, keys.count <= Buffer.maximumEvents,
          caret.location >= keys.count, documentLength >= caret.location,
          documentLength < NSNotFound else { return false }
    let bytes = keys.compactMap { key -> UInt8? in
      if case let .printable(byte, _) = key.kind { return byte }
      return nil
    }
    guard bytes.count == keys.count, bytes.elementsEqual(readback.utf8) else { return false }
    capture = .init(scope:caret.scope,start:caret.location-keys.count,original:bytes,
      keys:keys,initialDocumentLength:documentLength)
    return true
  }

  /// Within the captured tail exactly one ASCII byte must disappear.
  /// Once empty, continued ordinary backspace may only move the independently
  /// verified empty insertion point; older deleted text is never replayed.
  public func expectedAfterDeletion() -> Deletion? {
    guard let c = capture else { return nil }
    if let empty = c.emptyTarget { return .afterTail(empty) }
    return .withinTail(target(c, removed:c.removed+1))
  }

  @discardableResult public mutating func verifyDeletion(caret: Buffer.Caret,
    documentLength: Int, readback: String, repeated: Bool) -> Hint {
    guard let verified = expectedAfterDeletion()?.verifiedTarget(
             caret:caret,documentLength:documentLength,readback:readback),
          var current = capture else { dismiss(); return .hidden }
    let wasVisible = isHintVisible
    if current.removed < current.original.count { current.removed += 1 }
    if verified.range.length == 0 { current.emptyTarget = verified }
    if !repeated { current.presses = min(current.presses+1,2) }
    capture = current
    if wasVisible { return .keep }
    return isHintVisible ? .show : .hidden
  }

  public func currentTarget() -> Target? {
    guard isHintVisible else { return nil }
    return verifiedTail()
  }

  func verifiedTail() -> Target? {
    guard let c = capture else { return nil }
    return c.emptyTarget ?? target(c,removed:c.removed)
  }

  /// Read-only authorization candidate. The native adapter owns consumption
  /// after a write is attempted; no lease or target survives across retries.
  func plan(caret: Buffer.Caret, documentLength: Int, readback: String) -> Plan? {
    guard let c = capture, let current = currentTarget(),
          current.matches(caret:caret,documentLength:documentLength,readback:readback)
    else { return nil }
    return .init(target:current,keys:c.keys)
  }

  /// Consumes the offer exactly once, even on refusal. On a mismatch the
  /// adapter must neither write nor retry through ordinary replay.
  public mutating func takePlan(caret: Buffer.Caret, documentLength: Int,
    readback: String) -> Plan? {
    defer { dismiss() }
    return plan(caret:caret,documentLength:documentLength,readback:readback)
  }

  /// Close on focus, caret or selection changes, ordinary editing, Escape,
  /// uncertainty. Waiting alone does not cancel the snapshot. Ordinary dispatcher still owns those events.
  public mutating func dismiss() { capture = nil }

  private func target(_ c: Capture, removed: Int) -> Target {
    let bytes = c.original.prefix(c.original.count-removed)
    return .init(scope:c.scope,range:NSRange(location:c.start,length:bytes.count),
      text:String(decoding:bytes,as:UTF8.self),documentLength:c.initialDocumentLength-removed)
  }
}
