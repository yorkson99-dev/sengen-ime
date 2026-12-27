// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Testing
@testable import SengenInputRuntime

@MainActor
struct SengenZhuyinRecoveryReplayTests {
  typealias K = SengenZhuyinRecoveryBuffer.Key
  typealias R = SengenZhuyinRecoveryReplay

  private func key(_ byte: UInt8 = 97, repeated: Bool = false) -> K {
    K(code: 0, kind: .printable(byte, unmodified: byte), repeated: repeated)!
  }

  @Test func exactOrderIncludingBackspaceAndSpace() {
    let keys = [key(116), key(107), key(53), key(52), key(117), key(32),
      K(code: 51, kind: .backspace)!, key(32), key(119), key(117), key(48, repeated: true)]
    var observed: [K] = []
    var finishCalls = 0
    let result = R.run(keys: keys, step: { observed.append($0); return .accepted },
      finish: { finishCalls += 1; return .accepted })
    #expect(result.outcome == .ready)
    #expect(result.attempted == keys.count)
    #expect(observed == keys)
    #expect(finishCalls == 1)
  }

  @Test func capacityAndEmptyNeverDispatch() {
    for n in [0, 1, 255, 256, 257, 1024] {
      var calls = 0
      var finishCalls = 0
      let result = R.run(keys: Array(repeating: key(), count: n),
        step: { _ in calls += 1; return .accepted },
        finish: { finishCalls += 1; return .accepted })
      let admitted = (1...256).contains(n)
      #expect(calls == (admitted ? n : 0))
      #expect(finishCalls == (admitted ? 1 : 0))
      #expect(result.outcome == (admitted ? .ready : .unsafe))
    }
  }

  @Test func failureAtEveryPositionStopsWithoutFinish() {
    for n in [1, 16, 256] {
      for failAt in 1...n {
        for failure: R.Step in [.languageFailure, .unsafe] {
          var calls = 0
          var finishCalls = 0
          let result = R.run(keys: Array(repeating: key(), count: n), step: { _ in
            calls += 1
            return calls == failAt ? failure : .accepted
          }, finish: { finishCalls += 1; return .accepted })
          #expect(calls == failAt)
          #expect(result.attempted == failAt)
          #expect(finishCalls == 0)
          #expect(result.outcome == (failure == .unsafe ? .unsafe : .languageFailure))
        }
      }
    }
  }

  @Test func finalCheckCannotBeBypassed() {
    for finish: R.Step in [.accepted, .languageFailure, .unsafe] {
      let result = R.run(keys: [key()], step: { _ in .accepted }, finish: { finish })
      #expect(result.outcome == (finish == .accepted ? .ready : finish == .unsafe ? .unsafe : .languageFailure))
      #expect(result.attempted == 1)
    }
  }

  // R52 tests exercise the actual buffer and replay seam, without a live client.
  private typealias B = SengenZhuyinRecoveryBuffer

  private func captured() -> (B, B.Caret) {
    let scope = B.Scope(session:UUID(), client:UUID(), work:UUID(), configuration:UUID())
    func caret(_ location: Int) -> B.Caret {
      B.Caret(scope:scope, selected:NSRange(location:location,length:0),
        marked:NSRange(location:NSNotFound,length:0), secure:false, english:true, verifiedClient:true)!
    }
    var buffer = B()
    let began = buffer.begin(at:caret(3))
    #expect(began)
    let first = buffer.record(key(), before:caret(3), after:caret(4),
      beforeRead:{ _ in nil }, afterRead:{ _ in "a" })
    #expect(first)
    let second = buffer.record(key(98), before:caret(4), after:caret(5),
      beforeRead:{ _ in "a" }, afterRead:{ _ in "ab" })
    #expect(second)
    return (buffer,caret(5))
  }

  @Test func preparationReadyStillNeedsFreshOneShotConsume() {
    var (buffer,caret) = captured()
    let read: (NSRange) -> String? = { $0 == NSRange(location:3,length:2) ? "ab" : nil }
    let outcome = R.prepare(buffer:&buffer,currentCaret:{ caret },readback:read,detachedPreview:{ request in
      #expect(request.original == "ab")
      #expect(request.mode == .normal)
      return R.run(keys:request.keys,step:{ _ in .accepted },finish:{ .accepted })
    })
    guard case let .ready(request) = outcome else { Issue.record("missing ready request"); return }
    #expect(buffer.state == .collecting)
    let consumed = buffer.consume(request,at:caret,readback:read)
    #expect(consumed)
    let again = buffer.consume(request,at:caret,readback:read)
    #expect(!again)
  }

  @Test func preparationLanguageFailureOnlyAllowsOneForcedAttempt() {
    var (buffer,caret) = captured()
    for mode: B.Mode in [.normal,.forced,.normal] {
      let outcome = R.prepare(buffer:&buffer,currentCaret:{ caret },readback:{ _ in "ab" },detachedPreview:{ request in
        #expect(request.mode == mode)
        return R.run(keys:request.keys,step:{ _ in .languageFailure },finish:{ .accepted })
      })
      #expect(outcome == .languageFailure(forceAvailable:mode == .normal))
    }
  }

  @Test func preparationChangedEvidenceRefusesReadyAndLanguageFailure() {
    for previewOutcome: R.Outcome in [.ready,.languageFailure] {
      var (buffer,caret) = captured()
      var text = "ab"
      let outcome = R.prepare(buffer:&buffer,currentCaret:{ caret },readback:{ _ in text },detachedPreview:{ _ in
        text = "ax"
        return R.Result(outcome:previewOutcome,attempted:2)
      })
      #expect(outcome == .unsafe)
      #expect(buffer.state == .invalidated)
    }
  }

  @Test func preparationRejectsMalformedAndUnsafePreviewCounts() {
    let cases: [(R.Outcome,Int)] = [(.ready,0),(.ready,1),(.ready,3),
      (.languageFailure,0),(.languageFailure,3),(.unsafe,0),(.unsafe,2)]
    for (kind,count) in cases {
      var (buffer,caret) = captured()
      let outcome = R.prepare(buffer:&buffer,currentCaret:{ caret },readback:{ _ in "ab" },
        detachedPreview:{ _ in R.Result(outcome:kind,attempted:count) })
      #expect(outcome == .unsafe)
      #expect(buffer.state == .invalidated)
    }
  }

  @Test func preparationUnavailableAndUnsafeNeverInvokePreview() {
    var empty = B()
    let unavailable = R.prepare(buffer:&empty,currentCaret:{ nil },readback:{ _ in nil },
      detachedPreview:{ _ in Issue.record("unavailable dispatched"); return R.Result(outcome:.unsafe,attempted:0) })
    #expect(unavailable == .unavailable)
    var (buffer,_) = captured()
    let unsafe = R.prepare(buffer:&buffer,currentCaret:{ nil },readback:{ _ in nil },
      detachedPreview:{ _ in Issue.record("unsafe dispatched"); return R.Result(outcome:.unsafe,attempted:0) })
    #expect(unsafe == .unsafe)
    #expect(buffer.state == .invalidated)
  }
}
