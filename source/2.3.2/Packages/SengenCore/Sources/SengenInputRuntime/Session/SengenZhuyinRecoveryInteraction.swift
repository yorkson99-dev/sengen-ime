// SPDX-License-Identifier: LGPL-3.0-or-later
// T2-K.6/7: detached interaction policy. No event tap, preference writes,
// UI calls, client mutation or live registration.
import Foundation

public struct SengenZhuyinRecoveryInteraction {
  public enum Modifier: String, CaseIterable, Sendable {
    case control, option, command
    public static let defaultSelection: Self = .control
    public init?(preference: Int) {
      switch preference {
      case 0: self = .control
      case 1: self = .option
      case 2: self = .command
      default: return nil
      }
    }
  }
  public enum Event: Equatable, Sendable {
    // Adapter must supply real physical transitions, not inferred key ups.
    case pressed(Modifier, physicalKey: UInt16, exclusivelyHeld: Bool)
    case released(Modifier, physicalKey: UInt16, noModifiersHeld: Bool)
    case intervening
  }
  public enum Notice: String, Equatable, Sendable {
    case unavailable = "無法組字"
    case forced = "強制組字"
    case overflow = "超出上限"
  }
  private struct Press {
    let scope: SengenZhuyinRecoveryBuffer.Scope
    let modifier: Modifier
    let physicalKey: UInt16
  }
  private var press: Press?
  public init() {}
  public mutating func invalidate() { press = nil }

  // The caller provides only a currently verified English work scope;
  // configuration changes, ambiguity or missing scope cancel the gesture.
  // Returning true is a request to prepare, NOT authorization to replace.
  // This detector never consumes a keyboard event or changes Shift handling.
  public mutating func observe(_ event: Event, selection: Modifier,
      verifiedEnglishScope scope: SengenZhuyinRecoveryBuffer.Scope?) -> Bool {
    guard let scope else { invalidate(); return false }
    switch event {
    case let .pressed(modifier, key, exclusivelyHeld):
      guard press == nil, modifier == selection, exclusivelyHeld else {
        invalidate(); return false
      }
      press = Press(scope:scope, modifier:modifier, physicalKey:key)
      return false
    case let .released(modifier, key, noModifiersHeld):
      let prior = press
      invalidate()
      return noModifiersHeld && modifier == selection && prior?.scope == scope &&
        prior?.modifier == modifier && prior?.physicalKey == key
    case .intervening:
      invalidate(); return false
    }
  }

  // Shared K.2/3/4/6 seam: only a valid release requests detached replay.
  // The adapter retains responsibility for invalidating the buffer on document
  // events; the gesture never authorizes writing or consumes the request.
  @MainActor public mutating func prepareIfTriggered(
    _ event: Event, selection: Modifier,
    verifiedEnglishScope scope: SengenZhuyinRecoveryBuffer.Scope?,
    buffer: inout SengenZhuyinRecoveryBuffer,
    currentCaret: () -> SengenZhuyinRecoveryBuffer.Caret?,
    readback: (NSRange) -> String?,
    detachedPreview: (SengenZhuyinRecoveryBuffer.Request) -> SengenZhuyinRecoveryReplay.Result
  ) -> SengenZhuyinRecoveryReplay.Preparation? {
    guard observe(event, selection:selection, verifiedEnglishScope:scope), let scope else {
      return nil
    }
    return SengenZhuyinRecoveryReplay.prepare(buffer:&buffer, currentCaret:{
      guard let caret = currentCaret(), caret.scope == scope else { return nil }
      return caret
    }, readback:readback, detachedPreview:detachedPreview)
  }

  // K.7 labels are presentation decisions only. "Forced" must not appear
  // before an independently verified successful product replacement.
  @MainActor public static func notice(
    for preparation: SengenZhuyinRecoveryReplay.Preparation
  ) -> Notice? {
    switch preparation {
    case .overflow: return .overflow
    case .languageFailure(forceAvailable: true): return .unavailable
    default: return nil
    }
  }
  public static func completionNotice(mode: SengenZhuyinRecoveryBuffer.Mode,
      independentlyVerified: Bool) -> Notice? {
    mode == .forced && independentlyVerified ? .forced : nil
  }
}

/// Callback ordering for the delete hint. Ordinary dispatch remains outside
/// this type. It has no native client, writer, focus queries or timers.
@MainActor public struct SengenDeletedTailIngress {
  public typealias Replay = SengenDeletedTailReplay
  public enum HintEffect: Equatable { case unchanged, show, hide }
  public enum Trigger: Equatable {
    case ordinary
    case refuseOffer
    case retryOffer
    case replay(Replay.Plan)
  }
  private var replay = Replay()
  private var dispatched: (target: Replay.Deletion, repeated: Bool)?
  private var pending: (target: Replay.Deletion, repeated: Bool)?
  public var hasVisibleOffer: Bool { replay.isHintVisible }
  public var needsAfterRead: Bool { pending != nil }

  public init() {}

  /// Called before ordinary dispatch. A non-repeat backspace can open a
  /// run only with the live, independently verified original text.
  public mutating func beforeBackspace(repeated: Bool, mayStart: Bool,
    keys: [SengenZhuyinRecoveryBuffer.Key]?, proof: SengenRecoveryFieldProof?,
    readback: String?) -> HintEffect {
    guard dispatched == nil, pending == nil else { return dismiss() }
    if !replay.isActive {
      guard !repeated, mayStart, let keys, let proof, proof.permitsReplacement, let readback,
            replay.begin(keys:keys,caret:proof.snapshot.caret,
              documentLength:proof.snapshot.documentLength,readback:readback)
      else { return .unchanged }
    } else {
      guard let current = replay.verifiedTail(), let proof, proof.permitsReplacement,
            let readback, current.matches(caret:proof.snapshot.caret,
              documentLength:proof.snapshot.documentLength,readback:readback)
      else { return dismiss() }
    }
    guard let target = replay.expectedAfterDeletion() else { return dismiss() }
    dispatched = (target,repeated)
    return .unchanged
  }

  /// Records merely that the event passed through. It says nothing about
  /// the resulting text until a later, trusted native callback verifies it.
  public mutating func afterBackspace(handled: Bool) -> HintEffect {
    guard let target = dispatched else { return .unchanged }
    dispatched = nil
    guard !handled else { return dismiss() }
    pending = target
    return .unchanged
  }

  public func expectedBeforeNextBackspace() -> Replay.Target? {
    guard dispatched == nil, pending == nil else { return nil }
    return replay.verifiedTail()
  }

  public func expectedAfterDispatch() -> Replay.Deletion? { pending?.target }
  public func expectedDuringOrAfterDispatch() -> Replay.Deletion? {
    pending?.target ?? dispatched?.target
  }

  public func priorTargetWhileAwaitingRead() -> Replay.Target? {
    guard pending != nil || dispatched != nil else { return nil }
    return replay.verifiedTail()
  }

  /// Nil or preview-only proof closes an offer; equality of native IDs or
  /// string snippets without independently verified scope is insufficient.
  public mutating func verifyAfterDispatch(proof: SengenRecoveryFieldProof?,
    readback: String?) -> HintEffect {
    guard let work = pending else { return .unchanged }
    pending = nil
    let wasVisible = hasVisibleOffer
    guard let proof, proof.permitsReplacement, let readback,
          work.target.verifiedTarget(caret:proof.snapshot.caret,
            documentLength:proof.snapshot.documentLength,readback:readback) != nil
    else { return dismiss() }
    switch replay.verifyDeletion(caret:proof.snapshot.caret,
      documentLength:proof.snapshot.documentLength,readback:readback,repeated:work.repeated) {
    case .show: return .show
    case .keep: return .unchanged
    case .hidden: return wasVisible ? .hide : .unchanged
    }
  }

  public func targetForTrigger() -> Replay.Target? {
    guard dispatched == nil, pending == nil else { return nil }
    return replay.currentTarget()
  }

  /// Missing evidence is retryable, not permission to perform a write.
  /// A definite scope/caret/text conflict immediately revokes the offer.
  public mutating func trigger(proof: SengenRecoveryFieldProof?,
    readback: String?) -> Trigger {
    guard hasVisibleOffer else { return .ordinary }
    guard let target = targetForTrigger(), let proof else { return .retryOffer }
    let caret = proof.snapshot.caret
    guard target.scope == caret.scope,
          NSMaxRange(target.range) == caret.location,
          target.documentLength == proof.snapshot.documentLength else {
      _ = dismiss()
      return .refuseOffer
    }
    guard proof.permitsReplacement, let readback else { return .retryOffer }
    guard let plan = replay.plan(caret:caret,
      documentLength:proof.snapshot.documentLength,readback:readback) else {
      _ = dismiss()
      return .refuseOffer
    }
    return .replay(plan)
  }

  /// A focus/caret/ordinary input boundary must call this before continuing
  /// normal dispatch. There is nothing to verify, no I/O and no key result.
  @discardableResult public mutating func dismiss() -> HintEffect {
    let result: HintEffect = hasVisibleOffer ? .hide : .unchanged
    replay.dismiss()
    pending = nil
    dispatched = nil
    return result
  }
}


/// Advisory capture for hosts without Accessibility. A visible hint is never
/// write authority. A one-shot plan also requires exact callback-local
/// identity, expected collapsed caret and surviving ASCII readback.
public struct SengenDeletedTailLocalOffer {
  public typealias Key = SengenZhuyinRecoveryBuffer.Key
  public struct Anchor: Equatable, Sendable {
    public let pid: Int32
    public let generation: UInt64
    public let epoch: UInt64
    public let identifier: String
    public let caret: Int
    public let documentLength: Int?
    public init?(pid:Int32,generation:UInt64,epoch:UInt64,identifier:String,caret:Int,
                 documentLength: Int? = nil) {
      guard pid > 0, generation > 0, epoch > 0, !identifier.isEmpty,
            identifier.utf16.count <= 1024, caret >= 0, caret < NSNotFound,
            documentLength.map({ $0 >= caret && $0 < NSNotFound }) ?? true else { return nil }
      self.pid=pid; self.generation=generation; self.epoch=epoch
      self.identifier=identifier; self.caret=caret; self.documentLength=documentLength
    }
    func sameBinding(_ other:Self)->Bool {
      pid==other.pid && generation==other.generation && epoch==other.epoch && identifier==other.identifier
    }
  }
  public struct Plan {
    public let keys:[Key]
    public let range:NSRange
    public let original:String
  }
  private var keys:[Key] = []
  private var bytes:[UInt8] = []
  private var anchor:Anchor?
  private var originalStart: Int?
  private var verifiedOriginal = false
  public var deletedPastStart: Bool { removed > bytes.count }
  public var fullDeletionPlan: Plan? {
    guard isActive, presses > 0, removed == bytes.count, verifiedOriginal,
          let start = originalStart, anchor == nil else { return nil }
    return .init(keys: keys, range: NSRange(location: start, length: 0), original: "")
  }
  public var ownsPartialTrigger: Bool { presses > 0 && removed > 0 && removed < bytes.count }

  // A nonempty prefix can use ordinary callback-local reconversion.
  // The offset constrains the range but does not identify the field.
  public func partialPlan(start: Int, readback: String) -> Plan? {
    guard ownsPartialTrigger, verifiedOriginal, originalStart == start,
          survivingText.utf8.elementsEqual(readback.utf8) else { return nil }
    return .init(keys: keys, range: NSRange(location: start, length: bytes.count - removed),
                 original: readback)
  }
  private var removed = 0
  private var presses = 0
  public var isActive:Bool { !keys.isEmpty }
  public var hasVisibleOffer:Bool { isActive && presses >= 2 }
  /// A read-only preview must not grant or infer a replacement target.
  public var keysForReadOnlyPreview:[Key]? { hasVisibleOffer && verifiedOriginal ? keys : nil }
  public var survivingText:String { String(decoding:bytes.prefix(max(0,bytes.count-removed)),as:UTF8.self) }
  public init() {}

  @discardableResult public mutating func begin(keys:[Key],anchor:Anchor?,readback:String?,start:Int? = nil) -> Bool {
    dismiss()
    guard !keys.isEmpty, keys.count <= SengenZhuyinRecoveryBuffer.maximumEvents else { return false }
    let bytes = keys.compactMap { key -> UInt8? in
      if case let .printable(byte,_) = key.kind { return byte }
      return nil
    }
    guard bytes.count == keys.count else { return false }
    self.keys=keys; self.bytes=bytes

    verifiedOriginal = readback.map { bytes.elementsEqual($0.utf8) } ?? false
    if verifiedOriginal, let start, start >= 0, start < NSNotFound - bytes.count,
       anchor == nil || anchor?.caret == start + bytes.count {
      originalStart = start
    }
    if verifiedOriginal, let anchor, anchor.caret >= bytes.count {
      self.anchor=anchor
    }
    return true
  }

  public mutating func recordBackspace(repeated:Bool,handled:Bool) -> SengenDeletedTailIngress.HintEffect {
    guard isActive else { return .unchanged }
    let wasVisible = hasVisibleOffer
    guard !handled, removed < SengenZhuyinRecoveryBuffer.maximumEvents else {
      dismiss(); return wasVisible ? .hide : .unchanged
    }
    removed += 1
    if !repeated { presses=min(2,presses+1) }
    return !wasVisible && hasVisibleOffer ? .show : .unchanged
  }

  public enum Attempt {
    case ready(Plan)
    case retry
    case invalid
    case unverifiedStart
  }

  /// Only the anchor proven before the first deletion may authorize a
  /// later attempt. Never reconstruct it from post-deletion metadata.
  public mutating func attempt(current:Anchor?,readback:String?) -> Attempt {
    guard hasVisibleOffer else { return .invalid }
    guard let anchor else { return .unverifiedStart }
    guard let current else { return .retry }
    guard anchor.sameBinding(current), current.caret == max(0,anchor.caret-removed) else {
      dismiss()
      return .invalid
    }
    // A zero-length insertion has no remaining text to cross-check. It
    // needs the original and current native document length as well.
    if let before = anchor.documentLength, let after = current.documentLength {
      guard before - after == anchor.caret - current.caret else {
        dismiss()
        return .invalid
      }
    } else if survivingText.isEmpty {
      return anchor.documentLength == nil ? .unverifiedStart : .retry
    }
    guard let readback else { return .retry }
    guard survivingText.utf8.elementsEqual(readback.utf8), current.caret >= readback.utf16.count else {
      dismiss()
      return .invalid
    }
    return .ready(.init(keys:keys,range:NSRange(location:current.caret-readback.utf16.count,
      length:readback.utf16.count),original:readback))
  }

  public mutating func takePlan(current:Anchor?,readback:String?) -> Plan? {
    defer { dismiss() }
    guard case let .ready(plan) = attempt(current:current,readback:readback) else { return nil }
    return plan
  }

  public mutating func dismiss() { self = .init() }
}
