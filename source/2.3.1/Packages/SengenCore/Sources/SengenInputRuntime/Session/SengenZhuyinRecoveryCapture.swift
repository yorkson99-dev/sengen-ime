// SPDX-License-Identifier: LGPL-3.0-or-later
// T2-K.2/3/4/6: deferred pass-through confirmation. Native adapters must
// independently prove field/work identity before creating a Snapshot.
// No polling, OS events, client mutation, persistence or diagnostic text.
import Foundation

public struct SengenZhuyinRecoveryCapture {
  public typealias Buffer = SengenZhuyinRecoveryBuffer
  public typealias Interaction = SengenZhuyinRecoveryInteraction
  public struct Snapshot: Equatable, Sendable {
    public let caret: Buffer.Caret
    public let documentLength: Int
    public init?(caret: Buffer.Caret, documentLength: Int) {
      guard documentLength >= caret.location, documentLength < NSNotFound else { return nil }
      self.caret = caret
      self.documentLength = documentLength
    }
  }
  private struct Pending {
    let key: Buffer.Key
    let before: Snapshot
    let beforeRange: NSRange
    let beforeText: String?
  }
  // A label is not a write capability. The second tap must create a fresh
  // replay request for the same verified source and show the identical result.
  private struct PreviewConfirmation {
    let request: Buffer.Request
    let composition: SengenRecoveryTransaction.Composition
    let revision: UInt64
    let expiry: TimeInterval
  }
  public static let previewDuration: TimeInterval = 8
  private var previewConfirmation: PreviewConfirmation?
  private var buffer = Buffer()
  private var interaction = Interaction()
  private var pending: Pending?
  private var last: Snapshot?
  public var state: Buffer.State { buffer.state }
  public var eventCount: Int { buffer.eventCount }
  public var captureRange: NSRange? { buffer.captureRange }
  public var awaitsReadback: Bool { pending != nil }
  /// An unchanged key-up may precede application insertion. Keep the pending
  /// event, never confirm it on unchanged coordinates or synthesize text.
  public func awaitingUnchangedSnapshot(_ snapshot:Snapshot)->Bool {
    pending?.before == snapshot
  }
  public var verifiedWork: Buffer.Scope? { last?.caret.scope }

  public mutating func cancelGestureAndRequest() {
    previewConfirmation = nil
    interaction.invalidate()
    buffer.cancelRequest()
  }
  public init() {}

  // Must be an independently proved new work boundary; never mint a new
  // work UUID just because a read or language operation failed.
  @discardableResult public mutating func begin(at snapshot: Snapshot) -> Bool {
    guard buffer.begin(at:snapshot.caret) else { return false }
    pending = nil
    previewConfirmation = nil
    interaction.invalidate()
    last = snapshot
    return true
  }

  public mutating func invalidate() {
    previewConfirmation = nil
    pending = nil
    last = nil
    interaction.invalidate()
    buffer.invalidate()
  }

  // Stage only a real unhandled English event. beforeText was captured before
  // dispatch by the adapter, restricted to captureRange. An unhandled return
  // is NOT evidence that the application inserted anything.
  @discardableResult public mutating func stagePassed(
    _ key: Buffer.Key, before: Snapshot?, beforeText: String?, handled: Bool
  ) -> Bool {
    previewConfirmation = nil
    interaction.invalidate()
    buffer.cancelRequest()
    if buffer.state == .overflow { return false }
    guard !handled, pending == nil, let before, before == last,
          let range = buffer.captureRange,
          (range.length == 0 || beforeText?.utf8.count == range.length) else {
      invalidate(); return false
    }
    pending = Pending(key:key,before:before,beforeRange:range,
                      beforeText:range.length == 0 ? nil : beforeText)
    return true
  }

  // Called only on the next synchronously verified callback for the same
  // field. A stale/ambiguous or not-yet-applied event is refused, never polled.
  @discardableResult public mutating func confirm(
    _ after: Snapshot?, readback: (NSRange) -> String?
  ) -> Bool {
    guard let item = pending else { return false }
    pending = nil
    guard let after, after.caret.scope == item.before.caret.scope else {
      invalidate(); return false
    }
    let delta = item.key.kind == .backspace ? -1 : 1
    guard after.documentLength == item.before.documentLength + delta else {
      invalidate(); return false
    }
    let recorded = buffer.record(item.key,before:item.before.caret,after:after.caret,
      beforeRead:{ $0 == item.beforeRange ? item.beforeText : nil },afterRead:readback)
    if recorded || buffer.state == .overflow { last = after }
    else { invalidate() }
    return recorded
  }

  // No write or preview while a pass-through event is unresolved. The
  // snapshot must still be the same verified document/caret at release.
  @MainActor public mutating func prepare(
    _ event: Interaction.Event, selection: Interaction.Modifier,
    current: () -> Snapshot?, readback: (NSRange) -> String?,
    detachedPreview: (Buffer.Request) -> SengenZhuyinRecoveryReplay.Result
  ) -> SengenZhuyinRecoveryReplay.Preparation? {
    guard pending == nil, let snapshot = current(), let last,
          snapshot.caret.scope == last.caret.scope,
          buffer.state == .overflow || snapshot == last else {
      invalidate(); return nil
    }
    switch event {
    case let .pressed(modifier, _, exclusivelyHeld) where modifier != selection || !exclusivelyHeld:
      cancelGestureAndRequest()
    case .intervening:
      cancelGestureAndRequest()
    default: break
    }
    let result = interaction.prepareIfTriggered(event,selection:selection,
      verifiedEnglishScope:snapshot.caret.scope,buffer:&buffer,currentCaret:{
        guard current() == snapshot else { return nil }
        return snapshot.caret
      },readback:readback,detachedPreview:detachedPreview)
    if case .released = event, result == nil { cancelGestureAndRequest() }
    return result
  }

  // Called only after a complete, freshly verified detached replay. A first
  // tap stores a bounded preview and revokes that request. A second matching
  // tap consumes the preview authorization; the transaction must still
  // consume the new buffer request and verify all native postconditions.
  mutating func confirmPreview(_ request: Buffer.Request,
    composition: SengenRecoveryTransaction.Composition,revision: UInt64,
    now: TimeInterval) -> Bool {
    if let prior = previewConfirmation, now.isFinite, now <= prior.expiry,
      prior.revision == revision, prior.request.scope == request.scope,
      prior.request.range == request.range, prior.request.keys == request.keys,
      prior.request.original.utf8.elementsEqual(request.original.utf8),
      prior.composition.text.utf16.elementsEqual(composition.text.utf16),
      prior.composition.selection == composition.selection {
      previewConfirmation = nil
      return true
    }
    previewConfirmation = .init(request:request,composition:composition,
      revision:revision,expiry:now + Self.previewDuration)
    buffer.cancelRequest()
    return false
  }

  // One-shot authorization still requires the same live field and the
  // adapter's independent transaction postcondition. No write is performed.
  public mutating func consume(_ request: Buffer.Request, current: Snapshot?,
                               readback: (NSRange) -> String?) -> Bool {
    guard pending == nil, let current, current == last else {
      invalidate(); return false
    }
    let consumed = buffer.consume(request,at:current.caret,readback:readback)
    if consumed { previewConfirmation = nil; last = nil; interaction.invalidate() }
    return consumed
  }
}
