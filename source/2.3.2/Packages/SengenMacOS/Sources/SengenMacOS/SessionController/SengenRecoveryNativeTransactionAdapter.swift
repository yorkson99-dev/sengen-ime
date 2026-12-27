// SPDX-License-Identifier: MulanPSL-2.0
import SengenInputRuntime

extension InputSession {
  /// R70: D2 and the earlier selection transaction are no longer live
  /// write paths. Historical policy and evidence remain in the core.
  /// A2 enters exclusively through normal composition and controller range.
  func recoveryNativeTransactionIO(scope:SengenZhuyinRecoveryBuffer.Scope,
    identity:SengenRecoveryFieldCandidate.Identity,selectedLane:Bool=false,simpleLane:Bool=false) -> SengenRecoveryTransactionIO? {
    nil
  }
}
