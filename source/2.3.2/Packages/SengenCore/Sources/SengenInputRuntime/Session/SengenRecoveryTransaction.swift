// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

/// Recovery writes are explicit, synchronous, and one shot. The adapter must
/// independently prove document identity and range readback for every snapshot.
/// Neither this policy nor the detached engine is a native write capability.
public struct SengenRecoveryTransaction {
  public typealias Buffer = SengenZhuyinRecoveryBuffer
  public typealias Identity = SengenRecoveryFieldCandidate.Identity
  public struct Evidence: Equatable, Sendable {
    public let scope: Buffer.Scope
    public let identity: Identity
    public let range: NSRange
    public let text: String
    public let selection: NSRange
    public let marked: NSRange
    public let documentLength: Int
    public let localExtentOnly: Bool
    public init?(scope: Buffer.Scope, identity: Identity, range: NSRange,
                 text: String, selection: NSRange, marked: NSRange,
                 documentLength: Int, localExtentOnly:Bool=false) {
      guard documentLength >= 0, documentLength < NSNotFound,
            range.location >= 0, range.length > 0, range.length <= documentLength,
            range.location <= documentLength - range.length,
            text.utf16.count == range.length,
            selection.location >= 0, selection.length >= 0,
            selection.length <= documentLength,
            selection.location <= documentLength - selection.length,
            marked.length == 0 || (marked.location >= 0 && marked == range) else { return nil }
      if localExtentOnly {
        // This extent is the proven local range end, never a document total.
        guard selection.length==0,documentLength==range.location+range.length,
          (marked.length==0 ? selection.location==documentLength :
            selection.location>=range.location && selection.location<=documentLength) else {return nil}
      }
      self.scope = scope; self.identity = identity; self.range = range; self.text = text
      self.selection = selection; self.marked = marked; self.documentLength = documentLength
      self.localExtentOnly = localExtentOnly
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.scope == rhs.scope && lhs.identity == rhs.identity && lhs.range == rhs.range &&
      lhs.text.utf16.elementsEqual(rhs.text.utf16) && lhs.selection == rhs.selection &&
      lhs.marked == rhs.marked && lhs.localExtentOnly == rhs.localExtentOnly && lhs.documentLength == rhs.documentLength
    }
  }
  public struct Composition: Equatable, Sendable {
    public let text: String
    public let selection: NSRange // relative to the mark, never document coordinates
    public init?(text: String, selection: NSRange) {
      let n = text.utf16.count
      guard n > 0, n <= 1024, selection.length == 0,
            selection.location >= 0, selection.location <= n else { return nil }
      self.text = text; self.selection = selection
    }
  }
  public enum State: Equatable, Sendable { case idle, writing, editing, restoring, closed, uncertain }
  public enum Result: Equatable, Sendable { case refused, verified, uncertain }
  public private(set) var state: State = .idle
  private var original: Evidence?
  private var owned: Evidence?
  public init() {}
  public var ownedEvidence: Evidence? { state == .editing ? owned : nil }

  /// Renew ownership after ordinary engine dispatch only from a verified
  /// previous mark and the actual intended native composition. No write.
  public mutating func observeEdit(before:Evidence, composition:Composition,
                                   read:(NSRange)->Evidence?) -> Result {
    guard state == .editing, let prior = owned, prior == before,
          let expected = Self.expectedMark(from:prior,composition:composition) else {
      close(); return .refused
    }
    guard read(expected.range) == expected else { quarantine(); return .uncertain }
    owned=expected
    return .verified
  }

  /// Exact original evidence must have no mark and a caret at its end.
  private static func originalMatches(_ evidence: Evidence, _ request: Buffer.Request, selectedOriginal:Bool) -> Bool {
    evidence.scope == request.scope && evidence.range == request.range &&
    evidence.text.utf16.elementsEqual(request.original.utf16) && evidence.marked.length == 0 &&
    evidence.selection == (selectedOriginal ? evidence.range : NSRange(location:evidence.range.location + evidence.range.length,length:0))
  }
  private static func expectedMark(from old: Evidence, composition: Composition) -> Evidence? {
    let n = composition.text.utf16.count
    let base = old.documentLength - old.range.length
    guard base < NSNotFound - n else { return nil }
    let range = NSRange(location:old.range.location,length:n)
    return Evidence(scope:old.scope,identity:old.identity,range:range,text:composition.text,
      selection:NSRange(location:range.location + composition.selection.location,length:0),
      marked:range,documentLength:base+n,localExtentOnly:old.localExtentOnly)
  }

  /// Call once after consuming the replay request. Preflight reads are not
  /// mutation; even an accepted API return is not a successful transaction.
  public mutating func start(request: Buffer.Request, before: Evidence,
    composition: Composition, selectedOriginal:Bool=false, consume: () -> Bool,
    read: (NSRange) -> Evidence?, replace: (NSRange, Composition) -> Void) -> Result {
    guard state == .idle else { return .refused }
    state = .closed
    guard Self.originalMatches(before,request,selectedOriginal:selectedOriginal),
          let expected = Self.expectedMark(from:before,composition:composition),
          read(before.range) == before, consume(), read(before.range) == before else { return .refused }
    state = .writing
    replace(before.range,composition)
    guard read(expected.range) == expected else { state = .uncertain; return .uncertain }
    original = before; owned = expected; state = .editing
    return .verified
  }

  /// Before a normal edit, independently read the last owned mark. The caller
  /// must also verify the same live engine and a real intended composition.
  /// Only an exact subsequent mark can renew ownership. No arbitrary adoption.
  public mutating func edit(composition: Composition, read: (NSRange) -> Evidence?,
    replace: (NSRange, Composition) -> Void) -> Result {
    guard state == .editing, let previous = owned else { return .refused }
    guard let expected = Self.expectedMark(from:previous,composition:composition),
          read(previous.range) == previous else { close(); return .refused }
    state = .writing
    replace(previous.range,composition)
    guard read(expected.range) == expected else { quarantine(); return .uncertain }
    owned = expected; state = .editing
    return .verified
  }

  /// Esc only acts on the independently verified current owned mark, not a
  /// stale original range. No fallback insertion, synthetic key or undo.
  public mutating func restore(read: (NSRange) -> Evidence?,
    restore: (NSRange, String) -> Void) -> Result {
    guard state == .editing, let old = original, let mark = owned else { return .refused }
    guard read(mark.range) == mark else { close(); return .refused }
    state = .restoring
    restore(mark.range,old.text)
    guard let actual = read(old.range), actual.scope == old.scope,
          actual.identity == old.identity, actual.range == old.range,
          actual.text.utf16.elementsEqual(old.text.utf16),
          actual.selection == NSRange(location:old.range.location+old.range.length,length:0),
          actual.marked.length == 0, actual.localExtentOnly == old.localExtentOnly,
          actual.documentLength == old.documentLength else {
      quarantine(); return .uncertain
    }
    close(); return .verified
  }

  /// Verify final insertion before the live engine may clear its composition.
  public mutating func finish(text:String,read:(NSRange)->Evidence?,
                              insert:(NSRange,String)->Bool) -> Result {
    guard state == .editing, let mark=owned, mark.localExtentOnly else {return .refused}
    let n=text.utf16.count
    guard n>0,n<=1024,mark.range.location<NSNotFound-n,
      let expected=Evidence(scope:mark.scope,identity:mark.identity,
        range:NSRange(location:mark.range.location,length:n),text:text,
        selection:NSRange(location:mark.range.location+n,length:0),
        marked:NSRange(location:NSNotFound,length:0),documentLength:mark.range.location+n,
        localExtentOnly:true),read(mark.range)==mark else {return .refused}
    state = .writing
    let dispatched=insert(mark.range,text)
    guard dispatched,read(expected.range)==expected else {quarantine();return .uncertain}
    close();return .verified
  }

  public mutating func close() { original = nil; owned = nil; state = .closed }
  private mutating func quarantine() { original = nil; owned = nil; state = .uncertain }
}

/// Synchronous callback-local I/O. The platform must revalidate independent
/// scope for every read and dispatch; no stored controller/client reference.
@MainActor public struct SengenRecoveryTransactionIO {
  public let read: (NSRange) -> SengenRecoveryTransaction.Evidence?
  public let replace: (NSRange,SengenRecoveryTransaction.Composition) -> Void
  public let restore: (NSRange,String) -> Void
  public let finish: (NSRange,String) -> Bool
  public init(read:@escaping (NSRange)->SengenRecoveryTransaction.Evidence?,
              replace:@escaping (NSRange,SengenRecoveryTransaction.Composition)->Void,
              restore:@escaping (NSRange,String)->Void,
              finish:@escaping (NSRange,String)->Bool = { _,_ in false }) {
    self.read=read;self.replace=replace;self.restore=restore;self.finish=finish
  }
}
