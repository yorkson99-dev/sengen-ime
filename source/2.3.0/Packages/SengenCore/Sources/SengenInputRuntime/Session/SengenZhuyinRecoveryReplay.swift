// SPDX-License-Identifier: LGPL-3.0-or-later
// T2-K.3: synchronous, bounded replay orchestration. The caller owns a fresh
// detached native target; never use this with an attached client or live handler.
import Foundation

@MainActor
public enum SengenZhuyinRecoveryReplay {
  public enum Step: Equatable, Sendable {
    case accepted, languageFailure, unsafe
  }
  public enum Outcome: Equatable, Sendable {
    case ready, languageFailure, unsafe
  }
  public struct Result: Equatable, Sendable {
    public let outcome: Outcome
    public let attempted: Int
  }

  /// The same dispatcher is used for both modes. A forced request cannot
  /// skip a failing key, discard a commit, or reinterpret the visible ASCII.
  /// No client mutation is authorized by a ready result.
  public static func run(
    keys: [SengenZhuyinRecoveryBuffer.Key],
    step: (SengenZhuyinRecoveryBuffer.Key) -> Step,
    finish: () -> Step
  ) -> Result {
    guard !keys.isEmpty, keys.count <= SengenZhuyinRecoveryBuffer.maximumEvents else {
      return .init(outcome: .unsafe, attempted: 0)
    }
    for (index, key) in keys.enumerated() {
      switch step(key) {
      case .accepted: continue
      case .languageFailure: return .init(outcome: .languageFailure, attempted: index + 1)
      case .unsafe: return .init(outcome: .unsafe, attempted: index + 1)
      }
    }
    switch finish() {
    case .accepted: return .init(outcome: .ready, attempted: keys.count)
    case .languageFailure: return .init(outcome: .languageFailure, attempted: keys.count)
    case .unsafe: return .init(outcome: .unsafe, attempted: keys.count)
    }
  }

  // R52: a detached preparation seam only. No live client or mutation closure.
  // A ready result is still a one-shot buffer request, not authority to write.
  public enum Preparation: Equatable, Sendable {
    case unavailable, unsafe, overflow
    case languageFailure(forceAvailable: Bool)
    case ready(SengenZhuyinRecoveryBuffer.Request)
  }

  public static func prepare(
    buffer: inout SengenZhuyinRecoveryBuffer,
    currentCaret: () -> SengenZhuyinRecoveryBuffer.Caret?,
    readback: (NSRange) -> String?,
    detachedPreview: (SengenZhuyinRecoveryBuffer.Request) -> Result
  ) -> Preparation {
    let request: SengenZhuyinRecoveryBuffer.Request
    switch buffer.request(at:currentCaret(), readback:readback) {
    case .unavailable: return .unavailable
    case .overflow: return .overflow
    case .unsafe: buffer.invalidate(); return .unsafe
    case let .replay(value): request = value
    }
    let result = detachedPreview(request)
    guard result.attempted > 0, result.attempted <= request.keys.count else {
      buffer.invalidate(); return .unsafe
    }
    switch result.outcome {
    case .unsafe:
      buffer.invalidate(); return .unsafe
    case .ready:
      guard result.attempted == request.keys.count,
            buffer.revalidate(request, at:currentCaret(), readback:readback) else {
        buffer.invalidate(); return .unsafe
      }
      // Adapter must still consume with another verified read immediately
      // before mutation and verify the resulting mark independently.
      return .ready(request)
    case .languageFailure:
      let forced = buffer.languageFailed(request, at:currentCaret(), readback:readback)
      guard buffer.state == .collecting, forced || request.mode == .forced else {
        buffer.invalidate(); return .unsafe
      }
      return .languageFailure(forceAvailable:forced)
    }
  }
}
