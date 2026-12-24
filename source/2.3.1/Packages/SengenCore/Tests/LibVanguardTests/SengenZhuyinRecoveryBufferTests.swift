// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Testing
@testable import SengenInputRuntime

@MainActor
struct SengenZhuyinRecoveryBufferTests {
  typealias B = SengenZhuyinRecoveryBuffer
  private func check(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
  }
  private struct Fixture {
    var buffer = B()
    let scope = B.Scope(session: UUID(), client: UUID(), work: UUID(), configuration: UUID())
    var bytes: [UInt8] = []
    let start = 17
    init() { _ = buffer.begin(at: caret()) }
    func caret(_ location: Int? = nil, scope other: B.Scope? = nil) -> B.Caret {
      B.Caret(scope: other ?? scope, selected: NSRange(location: location ?? start + bytes.count, length: 0),
              marked: NSRange(location: NSNotFound, length: 0), secure: false, english: true, verifiedClient: true)!
    }
    func reader(_ bytes: [UInt8]) -> (NSRange) -> String? {
      let origin = start
      return { $0.location == origin && $0.length == bytes.count ? String(decoding: bytes, as: UTF8.self) : nil }
    }
    mutating func event(_ key: B.Key) -> Bool {
      let before = caret(), old = reader(bytes)
      switch key.kind {
      case let .printable(byte, _): bytes.append(byte)
      case .backspace: if !bytes.isEmpty { bytes.removeLast() }
      }
      let after = caret(), new = reader(bytes)
      return buffer.record(key, before: before, after: after, beforeRead: old, afterRead: new)
    }
    mutating func add(_ byte: UInt8) -> Bool {
      event(B.Key(code: 0, kind: .printable(byte, unmodified: byte))!)
    }
    mutating func request() -> B.Decision {
      let c = caret(), r = reader(bytes)
      return buffer.request(at: c, readback: r)
    }
    mutating func fail(_ request: B.Request) -> Bool {
      let c = caret(), r = reader(bytes)
      return buffer.languageFailed(request, at: c, readback: r)
    }
    mutating func consume(_ request: B.Request) -> Bool {
      let c = caret(), r = reader(bytes)
      return buffer.consume(request, at: c, readback: r)
    }
  }

  @Test func d1PassiveCaptureDoesNotAuthorizeWrites() {
    var d = SengenRecoveryD1Capture()
    for byte in "su3".utf8 {
      check(d.record(B.Key(code:0,kind:.printable(byte,unmodified:byte))!,handled:false))
    }
    check(d.expected == "su3"); check(d.eventCount == 3)
    check(d.record(B.Key(code:51,kind:.backspace)!,handled:false))
    check(d.expected == "su"); check(d.eventCount == 4)
    d.modifierPressed(59,exclusive:true)
    check(!d.modifierReleased(62,exclusive:true))
    d.modifierPressed(59,exclusive:true)
    check(d.modifierReleased(59,exclusive:true))
    check(!d.modifierReleased(59,exclusive:true))
    let rev=d.revision
    check(!d.record(B.Key(code:0,kind:.printable(97,unmodified:97))!,handled:true))
    check(d.expected == nil); check(d.revision != rev)
    for _ in 0..<B.maximumEvents { check(d.record(B.Key(code:0,kind:.printable(97,unmodified:97))!,handled:false)) }
    check(!d.record(B.Key(code:0,kind:.printable(97,unmodified:97))!,handled:false))
    check(d.overflow); check(d.expected == nil); check(d.eventCount == 257)
    check(!d.record(B.Key(code:51,kind:.backspace)!,handled:false))
    check(d.lastBoundary == .overflow)
    d.reset(); check(!d.overflow); check(d.eventCount == 0)
    check(d.lastBoundary == .lifecycle)
    d.reset(reason:.unsupportedKey); check(d.lastBoundary == .unsupportedKey)
    check(!d.record(B.Key(code:51,kind:.backspace)!,handled:false))
    check(d.lastBoundary == .outsideDeletion)
    check(!d.record(B.Key(code:0,kind:.printable(97,unmodified:97))!,handled:true))
    check(d.lastBoundary == .handled)
  }

  @Test func issue106NonTextModifiersPreserveTailAndCancelChord() {
    var d = SengenRecoveryD1Capture()
    for byte in "su3".utf8 {
      check(d.record(B.Key(code:0,kind:.printable(byte,unmodified:byte))!,handled:false))
    }
    let revision = d.revision
    d.modifierPressed(59,exclusive:true)
    d.ignoreModifierTransition(allReleased:false)
    d.modifierPressed(59,exclusive:true)
    check(!d.modifierReleased(59,exclusive:true))
    d.ignoreModifierTransition(allReleased:true)
    check(d.expected == "su3")
    check(d.revision == revision)
    check(d.eventCount == 3)
    d.modifierPressed(59,exclusive:true)
    check(d.modifierReleased(59,exclusive:true))
    d.reset(reason:.unsupportedKey)
    check(d.expected == nil)
  }

  @Test func issue106EscapeRetryRetainsHistoryWithoutReusingAuthorization() throws {
    var d = SengenRecoveryD1Capture()
    let session = UUID(), range = NSRange(location: 7, length: 3)
    for byte in "su3".utf8 {
      check(d.record(B.Key(code:0,kind:.printable(byte,unmodified:byte))!,handled:false))
    }
    let initialResult = d.request(session:session,range:range,text:"su3")
    let initial = try #require(initialResult)
    let composition = try #require(SengenRecoveryTransaction.Composition(
      text:"你",selection:NSRange(location:1,length:0)))
    check(!d.confirm(initial,composition:composition,sourceRevision:1,modifierPreference:0,now:1))
    let confirmedResult = d.request(session:session,range:range,text:"su3")
    let confirmed = try #require(confirmedResult)
    check(d.confirm(confirmed,composition:composition,sourceRevision:1,modifierPreference:0,now:2))
    let retained = d.retrySnapshot()
    check(d.consume(confirmed))
    check(d.expected == nil)
    d.restoreRetrySnapshot(retained)
    check(d.expected == "su3")
    check(!d.hasPendingConfirmation)
    check(!d.consume(confirmed))
    check(d.request(session:session,range:range,text:"bad") == nil)
    d.modifierPressed(59,exclusive:true)
    check(d.modifierReleased(59,exclusive:true))
    let freshResult = d.request(session:session,range:range,text:"su3")
    let fresh = try #require(freshResult)
    check(fresh != confirmed)
    check(fresh.scope.work != confirmed.scope.work)
    check(fresh.keys == confirmed.keys)
    check(!d.confirm(fresh,composition:composition,sourceRevision:1,modifierPreference:0,now:3))
    d.reset(reason:.lifecycle)
    check(d.expected == nil)
  }

  @Test func d2DuplicateGestureAndSingleUseTailRequest() {
    var d=SengenRecoveryD1Capture()
    for byte in "su3".utf8 { check(d.record(B.Key(code:0,kind:.printable(byte,unmodified:byte))!,handled:false)) }
    d.modifierPressed(59,exclusive:true); d.modifierPressed(59,exclusive:true)
    check(d.modifierReleased(59,exclusive:true)); check(!d.modifierReleased(59,exclusive:true))
    d.modifierPressed(59,exclusive:true); d.modifierPressed(62,exclusive:true)
    d.modifierPressed(62,exclusive:true)
    check(!d.modifierReleased(62,exclusive:true))
    let session=UUID(),range=NSRange(location:7,length:3)
    check(d.request(session:session,range:range,text:"bad") == nil)
    check(d.request(session:session,range:NSRange(location:7,length:2),text:"su3") == nil)
    guard let first=d.request(session:session,range:range,text:"su3"),
      let composition=SengenRecoveryTransaction.Composition(text:"你",selection:NSRange(location:1,length:0))
      else {Issue.record("missing D2 request");return}
    check(!d.confirm(first,composition:composition,sourceRevision:1,modifierPreference:0,now:1))
    check(!d.consume(first))
    guard let second=d.request(session:session,range:range,text:"su3") else {Issue.record("missing confirmation");return}
    check(d.confirm(second,composition:composition,sourceRevision:1,modifierPreference:0,now:2))
    check(d.consume(second));check(!d.consume(second));check(d.eventCount == 0)
  }

  @Test func d2PreviewInvalidationAndGestureCancellation() {
    var d=SengenRecoveryD1Capture()
    let session=UUID(),r=NSRange(location:0,length:1)
    let a=B.Key(code:0,kind:.printable(97,unmodified:97))!
    let c=SengenRecoveryTransaction.Composition(text:"你",selection:NSRange(location:1,length:0))!
    check(d.record(a,handled:false))
    d.modifierPressed(59,exclusive:true);d.cancelGesture();d.modifierPressed(59,exclusive:true)
    check(!d.modifierReleased(59,exclusive:true))
    guard let q=d.request(session:session,range:r,text:"a") else {Issue.record("missing request");return}
    check(!d.confirm(q,composition:c,sourceRevision:1,modifierPreference:0,now:1))
    d.cancelGesture()
    guard let q2=d.request(session:session,range:r,text:"a") else {Issue.record("missing request");return}
    check(!d.confirm(q2,composition:c,sourceRevision:1,modifierPreference:0,now:2))
    guard let q3=d.request(session:session,range:r,text:"a") else {Issue.record("missing request");return}
    check(!d.confirm(q3,composition:c,sourceRevision:1,modifierPreference:0,now:11))
    guard let q4=d.request(session:session,range:r,text:"a") else {Issue.record("missing request");return}
    check(!d.confirm(q4,composition:c,sourceRevision:2,modifierPreference:0,now:12))
    guard let q5=d.request(session:session,range:r,text:"a") else {Issue.record("missing request");return}
    d.reset()
    check(!d.consume(q5))
  }

  @Test func r74PreviewDeletionKeepsHistoryAndReplaysVisibleTail() throws {
    var d = SengenRecoveryD1Capture()
    let session = UUID()
    let composition = try #require(SengenRecoveryTransaction.Composition(text:"你",selection:NSRange(location:1,length:0)))
    for byte in "su3x".utf8 {
      check(d.record(B.Key(code:0,kind:.printable(byte,unmodified:byte))!,handled:false))
    }
    let firstResult = d.request(session:session,range:NSRange(location:7,length:4),text:"su3x")
    let first = try #require(firstResult)
    check(!d.confirm(first,composition:composition,sourceRevision:1,modifierPreference:0,now:1))
    check(d.hasPendingConfirmation)
    d.cancelGesture() // A keyUp may already have revoked the old confirmation.
    d.cancelPreviewForDeletion()
    check(!d.hasPendingConfirmation)
    check(d.record(B.Key(code:51,kind:.backspace)!,handled:false))
    check(d.expected == "su3"); check(d.eventCount == 5)
    let secondResult = d.request(session:session,range:NSRange(location:7,length:3),text:"su3")
    let second = try #require(secondResult)
    check(second.keys.count == 5)
    check(d.previewKeys(for:second) == Array(first.keys.prefix(3)))
    check(!d.consume(first))
    check(!d.confirm(second,composition:composition,sourceRevision:1,modifierPreference:0,now:2))
    let thirdResult = d.request(session:session,range:NSRange(location:7,length:3),text:"su3")
    let third = try #require(thirdResult)
    check(d.previewKeys(for:third) == Array(first.keys.prefix(3)))
    check(d.confirm(third,composition:composition,sourceRevision:1,modifierPreference:0,now:3))
    check(d.consume(third)); check(d.eventCount == 0)
  }

  @Test func r67LocalSpanReplacementEditFinishAndEscape() throws {
    typealias T=SengenRecoveryTransaction
    let session=UUID(), anchor="甲😀".utf16.count, suffix="右界", original="su3"
    var d=SengenRecoveryD1Capture()
    for b in original.utf8 {check(d.record(B.Key(code:0,kind:.printable(b,unmodified:b))!,handled:false))}
    let range=NSRange(location:anchor,length:original.utf16.count)
    let requestResult = d.request(session:session,range:range,text:original)
    let request = try #require(requestResult)
    let identity=try #require(SengenRecoveryFieldCandidate(pid:1,generation:1,epoch:1,
      identifier:"fixture",location:anchor+3,documentLength:anchor+3)).identity
    for escape in [false,true] {
      var doc="甲😀"+original+suffix
      var selected=NSRange(location:anchor+3,length:0), marked=NSRange(location:NSNotFound,length:0)
      var writes=0
      func read(_ r:NSRange)->T.Evidence? {
        guard r.location>=0,r.length>0,r.location+r.length<=doc.utf16.count else {return nil}
        return .init(scope:request.scope,identity:identity,range:r,text:(doc as NSString).substring(with:r),
          selection:selected,marked:marked,documentLength:marked.length==0 ? selected.location:marked.location+marked.length,
          localExtentOnly:true)
      }
      func set(_ r:NSRange,_ text:String,_ selection:Int,_ isMark:Bool) {
        writes+=1
        doc=(doc as NSString).replacingCharacters(in:r,with:text)
        selected=NSRange(location:r.location+selection,length:0)
        marked=isMark ? NSRange(location:r.location,length:text.utf16.count):NSRange(location:NSNotFound,length:0)
      }
      var tr=T()
      let before=try #require(read(range))
      let first=try #require(T.Composition(text:"你",selection:NSRange(location:1,length:0)))
      #expect(tr.start(request:request,before:before,composition:first,consume:{true},read:read,
        replace:{set($0,$1.text,$1.selection.location,true)}) == .verified)
      #expect(doc=="甲😀你右界")
      let second=try #require(T.Composition(text:"你好",selection:NSRange(location:1,length:0)))
      #expect(tr.edit(composition:second,read:read,replace:{set($0,$1.text,$1.selection.location,true)}) == .verified)
      #expect(doc=="甲😀你好右界")
      if escape {
        #expect(tr.restore(read:read,restore:{set($0,$1,$1.utf16.count,false)}) == .verified)
        #expect(doc=="甲😀su3右界")
      } else {
        #expect(tr.finish(text:"你好",read:read,insert:{set($0,$1,$1.utf16.count,false);return true}) == .verified)
        #expect(doc=="甲😀你好右界")
      }
      #expect(marked.length==0)
      #expect(writes==3)
      #expect(tr.finish(text:"重複",read:read,insert:{_,_ in writes+=1;return true}) == .refused)
      #expect(writes==3)
    }
  }

  @Test func r67UncertainFinishNeverRetries() throws {
    typealias T=SengenRecoveryTransaction
    var d=SengenRecoveryD1Capture()
    let session=UUID(),range=NSRange(location:0,length:1)
    check(d.record(B.Key(code:0,kind:.printable(97,unmodified:97))!,handled:false))
    let requestResult = d.request(session:session,range:range,text:"a")
    let request = try #require(requestResult)
    let identity=try #require(SengenRecoveryFieldCandidate(pid:1,generation:1,epoch:1,
      identifier:"fixture",location:1,documentLength:1)).identity
    let before=try #require(T.Evidence(scope:request.scope,identity:identity,range:range,text:"a",
      selection:NSRange(location:1,length:0),marked:NSRange(location:NSNotFound,length:0),
      documentLength:1,localExtentOnly:true))
    let mark=try #require(T.Evidence(scope:request.scope,identity:identity,range:range,text:"你",
      selection:NSRange(location:1,length:0),marked:range,documentLength:1,localExtentOnly:true))
    let c=try #require(T.Composition(text:"你",selection:NSRange(location:1,length:0)))
    var evidence:T.Evidence?=before, writes=0
    var tr=T()
    #expect(tr.start(request:request,before:before,composition:c,consume:{true},read:{_ in evidence},
      replace:{_,_ in evidence=mark}) == .verified)
    #expect(tr.finish(text:"你",read:{_ in nil},insert:{_,_ in writes+=1;return true}) == .refused)
    #expect(writes==0)
    #expect(tr.ownedEvidence==mark)
    #expect(tr.finish(text:"你",read:{_ in evidence},insert:{_,_ in writes+=1;evidence=nil;return true}) == .uncertain)
    #expect(tr.state == .uncertain)
    #expect(tr.finish(text:"你",read:{_ in mark},insert:{_,_ in writes+=1;return true}) == .refused)
    #expect(tr.restore(read:{_ in mark},restore:{_,_ in writes+=1}) == .refused)
    #expect(writes==1)
  }

  @Test func completeSequence() {
    for text in ["tk54u wu0", "ck61u/454main", "main", "5k4j03w"] {
      var f = Fixture()
      for byte in text.utf8 { check((f.add(byte))) }
      guard case let .replay(r) = f.request() else { Issue.record("missing request"); return }
      check((r.original == text)); check((r.keys.count == text.utf8.count))
      check((r.range == NSRange(location: 17, length: text.utf8.count))); check((r.mode == .normal))
    }
  }
  @Test func capAndStickyOverflow() {
    var f = Fixture()
    for i in 1...256 { check((f.add(97))); check((f.buffer.eventCount == i)) }
    guard case let .replay(r) = f.request() else { Issue.record("missing request"); return }
    check((r.keys.count == 256)); check((f.fail(r))); check((!f.add(98)))
    check((f.buffer.state == .overflow)); check((f.buffer.eventCount == 0))
    check((f.request() == .overflow)); check((f.request() == .overflow))
    let same = f.caret(); check((!f.buffer.begin(at: same)))
    check((f.buffer.request(at: nil, readback: { _ in Issue.record("unsafe read"); return nil }) == .unsafe))
    let new = B.Scope(session: f.scope.session, client: f.scope.client, work: UUID(), configuration: f.scope.configuration)
    let fresh = f.caret(scope: new); check((f.buffer.begin(at: fresh))); check((f.buffer.eventCount == 0))
  }
  @Test func deletedEventsRemainAndCount() {
    var f = Fixture()
    let delete = B.Key(code: 51, kind: .backspace)!
    check((f.add(97))); check((f.add(98))); check((f.event(delete))); check((f.add(99)))
    guard case let .replay(r) = f.request() else { Issue.record("missing request"); return }
    check((r.original == "ac")); check((r.keys.count == 4)); check((r.keys[2] == delete))
    var g = Fixture()
    for _ in 0..<128 { check((g.add(97))); check((g.event(delete))) }
    check((g.buffer.eventCount == 256)); check((g.request() == .unavailable))
    check((!g.add(97))); check((g.buffer.state == .overflow))
  }
  @Test func forcedOneShot() {
    var f = Fixture(); check((f.add(97)))
    guard case let .replay(r) = f.request() else { Issue.record("missing request"); return }
    check((f.fail(r))); check((!f.fail(r)))
    guard case let .replay(force) = f.request() else { Issue.record("missing forced request"); return }
    check((force.mode == .forced)); check((force.keys == r.keys)); check((force.original == r.original))
    check((!f.fail(force)))
    guard case let .replay(normal) = f.request() else { Issue.record("missing request"); return }
    check((normal.mode == .normal)); check((!f.consume(force))); check((f.consume(normal)))
    check((!f.consume(normal))); check((f.request() == .unavailable))
  }
  @Test func inputCancelsForce() {
    var f = Fixture(); check((f.add(97)))
    guard case let .replay(r) = f.request() else { Issue.record("missing request"); return }
    check((f.fail(r))); check((f.add(98))); check((!f.consume(r)))
    guard case let .replay(next) = f.request() else { Issue.record("missing request"); return }
    check((next.mode == .normal)); check((next.original == "ab"))
  }
  @Test func modifiedTextRejects() {
    var f = Fixture(); check((f.add(97)))
    guard case let .replay(r) = f.request() else { Issue.record("missing request"); return }
    let c = f.caret()
    check((!f.buffer.consume(r, at: c, readback: { _ in "b" })))
    check((f.buffer.state == .invalidated)); check((f.buffer.eventCount == 0))
  }
  @Test func changedScopeAndCaretReject() {
    for mode in 0...3 {
      var f = Fixture(); check((f.add(97)))
      let other = B.Scope(session: mode == 0 ? UUID() : f.scope.session,
                          client: mode == 1 ? UUID() : f.scope.client,
                          work: f.scope.work, configuration: mode == 2 ? UUID() : f.scope.configuration)
      let c = f.caret(mode == 3 ? 19 : nil, scope: other)
      check((f.buffer.request(at: c, readback: { _ in Issue.record("unsafe read"); return "a" }) == .unsafe))
      check((f.buffer.eventCount == 0))
    }
  }
  @Test func rejectsUnsafeCaret() {
    let f = Fixture(), empty = NSRange(location: 0, length: 0), noMark = NSRange(location: NSNotFound, length: 0)
    for i in 0...5 {
      let c = B.Caret(scope: f.scope,
                      selected: i == 0 ? NSRange(location: NSNotFound, length: 0) : i == 1 ? NSRange(location: 0, length: 1) : empty,
                      marked: i == 2 ? NSRange(location: 0, length: 1) : noMark,
                      secure: i == 3, english: i != 4, verifiedClient: i != 5)
      check((c == nil))
    }
  }
  @Test func invalidPostReadAndOutsideDeletion() {
    var f = Fixture(); check((!f.event(B.Key(code: 51, kind: .backspace)!))); check((f.buffer.state == .invalidated))
    var g = Fixture(); let before = g.caret(), after = g.caret(18)
    check((!g.buffer.record(B.Key(code: 0, kind: .printable(97, unmodified: 97))!, before: before, after: after, beforeRead: { _ in nil }, afterRead: { _ in "A" })))
    check((g.buffer.state == .invalidated)); check((g.buffer.eventCount == 0))
  }
  @Test func invalidKeysAndArithmeticBoundary() {
    check((B.Key(code: 0, kind: .printable(10, unmodified: 10)) == nil))
    check((B.Key(code: 0, kind: .printable(255, unmodified: 97)) == nil))
    check((B.Key(code: 51, kind: .backspace, shifted: true) == nil))
    let f = Fixture(), c = f.caret(NSNotFound - 1)
    var b = B(); check((b.begin(at: c)))
    check((!b.record(B.Key(code: 0, kind: .printable(97, unmodified: 97))!, before: c, after: c, beforeRead: { _ in nil }, afterRead: { _ in "a" })))
    check((b.state == .invalidated))
    check((MemoryLayout<B.Key>.stride * B.maximumEvents + B.maximumEvents < 65536))
  }
}

@MainActor @Suite struct SengenDeletedTailReplayTests {
  typealias B = SengenZhuyinRecoveryBuffer
  private let scope = B.Scope(session: UUID(), client: UUID(), work: UUID(), configuration: UUID())
  private func caret(_ offset: Int, scope other: B.Scope? = nil) -> B.Caret {
    B.Caret(scope:other ?? scope,selected:NSRange(location:offset,length:0),
      marked:NSRange(location:NSNotFound,length:0),secure:false,english:true,verifiedClient:true)!
  }
  private func keys(_ raw: String) -> [B.Key] {
    raw.utf8.map { B.Key(code:UInt16($0),kind:.printable($0,unmodified:$0))! }
  }
  private func start(_ text: String = "abc", offset: Int = 10) -> SengenDeletedTailReplay {
    var state = SengenDeletedTailReplay()
    let began = state.begin(keys:keys(text),caret:caret(offset+text.utf8.count),
      documentLength:25,readback:text)
    #expect(began)
    return state
  }
  private func eraseTwo(_ state: inout SengenDeletedTailReplay) {
    #expect(state.verifyDeletion(caret:caret(12),documentLength:24,readback:"ab",repeated:false) == .hidden)
    #expect(state.verifyDeletion(caret:caret(11),documentLength:23,readback:"a",repeated:false) == .show)
  }
  @Test func partialReplacementUsesIntactPreDeletionKeys() {
    var state = start()
    eraseTwo(&state)
    let plan = state.takePlan(caret:caret(11),documentLength:23,readback:"a")
    #expect(plan?.keys == keys("abc"))
    #expect(plan?.target.range == NSRange(location:10,length:1))
    #expect(plan?.target.text == "a")
    #expect(state.takePlan(caret:caret(11),documentLength:23,readback:"a") == nil)
  }
  @Test func emptyTailIsOnlyAnInsertionPlanAtTheVerifiedAnchor() {
    var state = start()
    eraseTwo(&state)
    #expect(state.verifyDeletion(caret:caret(10),documentLength:22,readback:"",repeated:false) == .keep)
    let plan = state.takePlan(caret:caret(10),documentLength:22,readback:"")
    #expect(plan?.target.range == NSRange(location:10,length:0))
    #expect(plan?.keys == keys("abc"))
  }
  @Test func furtherBackspacesAfterEmptyDoNotRestoreEarlierText() {
    var state = start()
    eraseTwo(&state)
    let zero = state.verifyDeletion(caret:caret(10),documentLength:22,readback:"",repeated:false)
    let cross = state.verifyDeletion(caret:caret(8),documentLength:20,readback:"",repeated:true)
    #expect(zero == .keep && cross == .keep)
    #expect(state.expectedAfterDeletion()?.rangeToRead == nil)
    let plan = state.takePlan(caret:caret(8),documentLength:20,readback:"")
    #expect(plan?.target.range == NSRange(location:8,length:0))
    #expect(plan?.keys == keys("abc"))
  }
  @Test func continuedDeleteAtStartOfDocumentKeepsTheOffer() {
    var state = start("a",offset:0)
    let first = state.verifyDeletion(caret:caret(0),documentLength:24,readback:"",repeated:false)
    let repeatKey = state.verifyDeletion(caret:caret(0),documentLength:24,readback:"",repeated:true)
    let second = state.verifyDeletion(caret:caret(0),documentLength:24,readback:"",repeated:false)
    let later = state.verifyDeletion(caret:caret(0),documentLength:24,readback:"",repeated:false)
    #expect(first == .hidden && repeatKey == .hidden && second == .show && later == .keep)
    let plan = state.takePlan(caret:caret(0),documentLength:24,readback:"")
    #expect(plan?.keys == keys("a"))
  }
  @Test func cursorMovementWithoutMatchingDeletionRevokesAnEmptyTail() {
    var state = start()
    eraseTwo(&state)
    _ = state.verifyDeletion(caret:caret(10),documentLength:22,readback:"",repeated:false)
    let moved = state.verifyDeletion(caret:caret(9),documentLength:22,readback:"",repeated:false)
    #expect(moved == .hidden && !state.isActive)
  }
  @Test func autorepeatDoesNotCountAsAnotherPress() {
    var state = start("abcd")
    #expect(state.verifyDeletion(caret:caret(13),documentLength:24,readback:"abc",repeated:false) == .hidden)
    #expect(state.verifyDeletion(caret:caret(12),documentLength:23,readback:"ab",repeated:true) == .hidden)
    #expect(state.verifyDeletion(caret:caret(11),documentLength:22,readback:"a",repeated:false) == .show)
  }
  @Test func mismatchedTailOrNonUnitDeletionCloses() {
    for (length, remainder) in [(23,"ab"),(24,"xy")] {
      var state = start()
      #expect(state.verifyDeletion(caret:caret(12),documentLength:length,readback:remainder,repeated:false) == .hidden)
      #expect(!state.isActive)
    }
  }
  @Test func actionsDismissWithoutReturningAPlan() {
    for _ in ["focus change","caret move","continued typing"] {
      var state = start()
      eraseTwo(&state)
      state.dismiss()
      #expect(!state.isActive && !state.isHintVisible)
      #expect(state.takePlan(caret:caret(11),documentLength:23,readback:"a") == nil)
    }
  }
  @Test func differentFieldCannotUseAnOldOffer() {
    var state = start()
    eraseTwo(&state)
    let other = B.Scope(session:scope.session,client:UUID(),work:scope.work,configuration:scope.configuration)
    #expect(state.takePlan(caret:caret(11,scope:other),documentLength:23,readback:"a") == nil)
    #expect(!state.isActive)
  }
  @Test func d1KeepsItsNormalPathAndDoesNotReinsertAnEarlierEdit() {
    var normal = SengenRecoveryD1Capture()
    for key in keys("abc") {
      let recorded = normal.record(key,handled:false)
      #expect(recorded)
    }
    let delete = B.Key(code:51,kind:.backspace)!
    let deleted = normal.record(delete,handled:false)
    #expect(deleted)
    #expect(normal.keysBeforeOrdinaryBackspace() == keys("ab"))
    #expect(normal.expected == "ab")
    #expect(normal.request(session:scope.session,range:NSRange(location:10,length:2),text:"ab")?.keys.count == 4)
  }
}

@MainActor @Suite struct SengenDeletedTailIngressTests {
  typealias B = SengenZhuyinRecoveryBuffer
  private let scope = B.Scope(session:UUID(),client:UUID(),work:UUID(),configuration:UUID())
  private func proof(_ position: Int, _ total: Int, allowed: Bool = true,
    scope other: B.Scope? = nil) -> SengenRecoveryFieldProof {
    let candidate = SengenRecoveryFieldCandidate(pid:1,generation:1,epoch:1,identifier:"fixture",
      location:position,documentLength:total)!
    let caret = B.Caret(scope:other ?? scope,selected:NSRange(location:position,length:0),
      marked:NSRange(location:NSNotFound,length:0),secure:false,english:true,verifiedClient:true)!
    let snapshot = SengenZhuyinRecoveryCapture.Snapshot(caret:caret,documentLength:total)!
    return .init(candidate:candidate,snapshot:snapshot,newWorkBoundary:false,
      modifierPreference:0,permitsReplacement:allowed)!
  }
  private var keys: [B.Key] {
    "abc".utf8.map { .init(code:UInt16($0),kind:.printable($0,unmodified:$0))! }
  }
  private func first(_ ingress: inout SengenDeletedTailIngress, handled: Bool = false) {
    _ = ingress.beforeBackspace(repeated:false,mayStart:true,keys:keys,
      proof:proof(8,15),readback:"abc")
    _ = ingress.afterBackspace(handled:handled)
  }
  private func second(_ ingress: inout SengenDeletedTailIngress) -> SengenDeletedTailIngress.HintEffect {
    _ = ingress.verifyAfterDispatch(proof:proof(7,14),readback:"ab")
    _ = ingress.beforeBackspace(repeated:false,mayStart:false,keys:nil,
      proof:proof(7,14),readback:"ab")
    _ = ingress.afterBackspace(handled:false)
    return ingress.verifyAfterDispatch(proof:proof(6,13),readback:"a")
  }
  @Test func pendingDeletionRetainsPriorAndExpectedCoordinatesWithoutAuthorizingWrite() {
    var ingress = SengenDeletedTailIngress()
    _ = ingress.beforeBackspace(repeated:false,mayStart:true,keys:keys,
      proof:proof(8,15),readback:"abc")
    #expect(ingress.expectedDuringOrAfterDispatch()?.rangeToRead == NSRange(location:5,length:2))
    #expect(ingress.priorTargetWhileAwaitingRead()?.range == NSRange(location:5,length:3))
    #expect(ingress.expectedAfterDispatch() == nil)
    _ = ingress.afterBackspace(handled:false)
    #expect(ingress.needsAfterRead && !ingress.hasVisibleOffer)
    #expect(ingress.priorTargetWhileAwaitingRead()?.text == "abc")
    #expect(ingress.verifyAfterDispatch(proof:proof(7,14),readback:"ab") == .unchanged)
    #expect(ingress.priorTargetWhileAwaitingRead() == nil)
  }

  @Test func fullDeletionOnlyAtExactCount() {
    var offer = SengenDeletedTailLocalOffer()
    for text in ["abc","xbc"] {
      _ = offer.begin(keys:keys,anchor:nil,readback:text,start:5)
      for n in 1...4 {
        _ = offer.recordBackspace(repeated:n > 1,handled:false)
        if n == 3 && text == "abc" {
          #expect(offer.fullDeletionPlan?.range == NSRange(location:5,length:0))
          #expect(offer.fullDeletionPlan?.keys.count == 3)
        } else { #expect(offer.fullDeletionPlan == nil) }
        #expect(offer.deletedPastStart == (n > 3))
      }
    }
  }

  @Test func partialReplayUsesOriginalStartAndFullKeys() {
    var offer = SengenDeletedTailLocalOffer()
    for original in ["abc", "xbc"] {
      _ = offer.begin(keys:keys,anchor:nil,readback:original,start:5)
      for (index, prefix) in ["ab","a",""].enumerated() {
        _ = offer.recordBackspace(repeated:false,handled:false)
        let plan = offer.partialPlan(start:5,readback:prefix)
        if original == "abc" && index < 2 {
          #expect(plan?.keys.count == 3)
          #expect(plan?.range == NSRange(location:5,length:2-index))
        } else { #expect(plan == nil) }
        #expect(offer.partialPlan(start:4,readback:prefix) == nil)
        #expect(offer.partialPlan(start:5,readback:"z") == nil)
      }
    }
    offer.dismiss()
    #expect(!offer.ownsPartialTrigger)
  }

  @Test func noAXHintDoesNotRequireWriteEvidence() {
    var offer = SengenDeletedTailLocalOffer()
    let started = offer.begin(keys:keys,anchor:nil,readback:nil)
    #expect(started)
    #expect(offer.recordBackspace(repeated:false,handled:false) == .unchanged)
    #expect(offer.recordBackspace(repeated:false,handled:false) == .show)
    #expect(offer.hasVisibleOffer)
    #expect(offer.takePlan(current:nil,readback:"a") == nil)
    #expect(!offer.isActive)
  }

  @Test func newEnglishCaptureDoesNotReplayDeletedEventsAfterReadOnlyPreview() {
    let erase = SengenZhuyinRecoveryBuffer.Key(code:51,kind:.backspace)!
    for removed in [2,3] {
      var capture = SengenRecoveryD1Capture()
      for key in keys {
        let recorded = capture.record(key,handled:false)
        #expect(recorded)
      }
      for _ in 0..<removed {
        let recorded = capture.record(erase,handled:false)
        #expect(recorded)
      }
      var offer = SengenDeletedTailLocalOffer()
      let started = offer.begin(keys:keys,anchor:nil,readback:"abc")
      #expect(started)
      for _ in 0..<removed { _ = offer.recordBackspace(repeated:false,handled:false) }
      capture.endReadOnlyDeletedTailPreview()
      #expect(capture.eventCount == 0)
      #expect(!capture.hasPendingConfirmation)
      #expect(offer.keysForReadOnlyPreview == keys)
      for key in keys {
        let recorded = capture.record(key,handled:false)
        #expect(recorded)
      }
      let request = capture.request(session:UUID(),range:NSRange(location:0,length:3),text:"abc")
      #expect(request?.keys == keys)
    }
  }

  @Test func verifiedOriginalWithoutFieldCanPreviewButNeverArm() {
    for (text, expected) in [("abc", true), ("xyz", false), (nil, false)] as [(String?, Bool)] {
      var offer = SengenDeletedTailLocalOffer()
      let started = offer.begin(keys:keys,anchor:nil,readback:text)
      #expect(started)
      #expect(offer.keysForReadOnlyPreview == nil)
      for _ in 0..<3 { _ = offer.recordBackspace(repeated:false,handled:false) }
      #expect(offer.keysForReadOnlyPreview == (expected ? keys : nil))
      let later = SengenDeletedTailLocalOffer.Anchor(pid:1,generation:1,epoch:1,
        identifier:"later",caret:0,documentLength:0)
      guard case .unverifiedStart = offer.attempt(current:later,readback:"") else {
        Issue.record("A preview must never establish a write anchor"); return
      }
      offer.dismiss()
      #expect(offer.keysForReadOnlyPreview == nil)
    }
  }

  @Test func localOfferRequiresExactNativeAnchorAndReadbackIncludingEmptyTail() {
    func anchor(_ caret:Int, _ identifier:String = "fixture") -> SengenDeletedTailLocalOffer.Anchor {
      .init(pid:1,generation:1,epoch:1,identifier:identifier,caret:caret,documentLength:caret+7)!
    }
    var offer = SengenDeletedTailLocalOffer()
    let started = offer.begin(keys:keys,anchor:anchor(8),readback:"abc")
    #expect(started)
    _ = offer.recordBackspace(repeated:false,handled:false)
    _ = offer.recordBackspace(repeated:true,handled:false)
    #expect(!offer.hasVisibleOffer)
    _ = offer.recordBackspace(repeated:false,handled:false)
    let empty = offer
    let plan = offer.takePlan(current:anchor(5),readback:"")
    #expect(plan?.range == NSRange(location:5,length:0))
    #expect(plan?.keys == keys)
    #expect(!offer.isActive)
    var wrong = empty
    #expect(wrong.takePlan(current:anchor(5,"different"),readback:"") == nil)
    wrong = empty
    #expect(wrong.takePlan(current:anchor(6),readback:"") == nil)
    wrong = empty
    #expect(wrong.takePlan(current:anchor(5),readback:"x") == nil)
  }

  @Test func noAXPreflightRetryKeepsOriginalButNeverInventsEmptyEvidence() {
    func anchor(_ caret:Int, _ length:Int?) -> SengenDeletedTailLocalOffer.Anchor {
      .init(pid:1,generation:2,epoch:3,identifier:"fixture",caret:caret,documentLength:length)!
    }
    var offer = SengenDeletedTailLocalOffer()
    let started = offer.begin(keys:keys,anchor:anchor(8,15),readback:"abc")
    #expect(started)
    for _ in 0..<3 { _ = offer.recordBackspace(repeated:false,handled:false) }
    guard case .retry = offer.attempt(current:nil,readback:nil) else {
      Issue.record("A missing callback must not consume the offer"); return
    }
    guard case .retry = offer.attempt(current:anchor(5,nil),readback:"") else {
      Issue.record("An empty tail must require document length"); return
    }
    guard case let .ready(plan) = offer.attempt(current:anchor(5,12),readback:"") else {
      Issue.record("A new callback may establish the original target"); return
    }
    #expect(plan.keys == keys && plan.range == NSRange(location:5,length:0))
    guard case .invalid = offer.attempt(current:anchor(5,13),readback:"") else {
      Issue.record("A competing edit invalidates the offer"); return
    }
    #expect(!offer.isActive)
  }

  @Test func dispatchDoesNotItselfConfirmDeletion() {
    var ingress = SengenDeletedTailIngress()
    first(&ingress)
    #expect(ingress.needsAfterRead && !ingress.hasVisibleOffer)
    #expect(ingress.expectedAfterDispatch()?.rangeToRead == NSRange(location:5,length:2))
    let effect = second(&ingress)
    #expect(effect == .show && ingress.hasVisibleOffer)
    let trigger = ingress.trigger(proof:proof(6,13),readback:"a")
    guard case let .replay(plan) = trigger else { Issue.record("Expected one plan"); return }
    #expect(plan.keys == keys && plan.target.range == NSRange(location:5,length:1))
    #expect(ingress.hasVisibleOffer)
    _ = ingress.dismiss() // after successful or possibly dispatched native write
    let next = ingress.trigger(proof:proof(6,13),readback:"a")
    #expect(next == .ordinary)
  }
  @Test func handledOrUnprovenBackspaceNeverOffers() {
    var ingress = SengenDeletedTailIngress()
    first(&ingress,handled:true)
    #expect(!ingress.needsAfterRead)
    first(&ingress)
    let refused = ingress.verifyAfterDispatch(proof:proof(7,14,allowed:false),readback:"ab")
    #expect(refused == .unchanged && !ingress.hasVisibleOffer && !ingress.needsAfterRead)
  }
  @Test func invalidOfferDoesNotFallThroughToOrdinaryReplay() {
    for kind in ["no proof","wrong field","wrong text"] {
      var ingress = SengenDeletedTailIngress()
      first(&ingress)
      let shown = second(&ingress)
      #expect(shown == .show)
      let other = B.Scope(session:scope.session,client:UUID(),work:scope.work,configuration:scope.configuration)
      let token = kind == "no proof" ? nil : proof(6,13,scope:kind == "wrong field" ? other : nil)
      let action = ingress.trigger(proof:token,readback:kind == "wrong text" ? "z" : "a")
      if kind == "no proof" {
        #expect(action == .retryOffer && ingress.hasVisibleOffer)
        let retried = ingress.trigger(proof:proof(6,13),readback:"a")
        guard case let .replay(plan) = retried else { Issue.record("Original keys unavailable on retry"); continue }
        #expect(plan.keys == keys)
      } else {
        #expect(action == .refuseOffer && !ingress.hasVisibleOffer)
      }
    }
  }
  @Test func passiveWaitDoesNotResetTheOffer() async {
    var ingress = SengenDeletedTailIngress()
    first(&ingress)
    let shown = second(&ingress)
    #expect(shown == .show)
    // No elapsed-time parameter or callback can discard a proved offer.
    await Task.yield()
    #expect(ingress.hasVisibleOffer && ingress.targetForTrigger()?.text == "a")
    let action = ingress.trigger(proof:proof(6,13),readback:"a")
    guard case let .replay(plan) = action else { Issue.record("Waiting must not revoke the offer"); return }
    #expect(plan.keys == keys)
  }
  @Test func verifiedFurtherBackspaceKeepsTheEmptyOfferWithoutReadingOtherText() {
    var ingress = SengenDeletedTailIngress()
    first(&ingress)
    _ = second(&ingress)
    for (before, length, text, after, newLength) in [(6,13,"a",5,12),(5,12,"",3,10)] {
      _ = ingress.beforeBackspace(repeated:false,mayStart:false,keys:nil,
        proof:proof(before,length),readback:text)
      _ = ingress.afterBackspace(handled:false)
      #expect(ingress.expectedAfterDispatch()?.rangeToRead == nil)
      let result = ingress.verifyAfterDispatch(proof:proof(after,newLength),readback:"")
      #expect(result == .unchanged && ingress.hasVisibleOffer)
    }
    let action = ingress.trigger(proof:proof(3,10),readback:"")
    guard case let .replay(plan) = action else { Issue.record("Expected an empty insertion plan"); return }
    #expect(plan.target.range == NSRange(location:3,length:0) && plan.keys == keys)
  }
  @Test func changedFieldBeforeNextBackspaceDismissesWithoutStartingAFreshOffer() {
    var ingress = SengenDeletedTailIngress()
    first(&ingress)
    let shown = second(&ingress)
    #expect(shown == .show)
    let other = B.Scope(session:scope.session,client:UUID(),work:scope.work,configuration:scope.configuration)
    let result = ingress.beforeBackspace(repeated:false,mayStart:true,keys:keys,
      proof:proof(6,13,scope:other),readback:"a")
    #expect(result == .hide)
    _ = ingress.afterBackspace(handled:false)
    #expect(!ingress.needsAfterRead && !ingress.hasVisibleOffer)
  }
  @Test func dismissIsSynchronousAndRevokesLateAfterRead() {
    var ingress = SengenDeletedTailIngress()
    first(&ingress)
    let shown = second(&ingress)
    #expect(shown == .show)
    _ = ingress.beforeBackspace(repeated:true,mayStart:false,keys:nil,
      proof:proof(6,13),readback:"a")
    _ = ingress.afterBackspace(handled:false)
    let closed = ingress.dismiss()
    #expect(closed == .hide && !ingress.needsAfterRead)
    let late = ingress.verifyAfterDispatch(proof:proof(5,12),readback:"")
    #expect(late == .unchanged && !ingress.hasVisibleOffer)
  }
}
