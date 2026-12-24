// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

/// Independent focus evidence is supplied by the platform adapter. Native
/// candidate identity alone cannot open a work epoch. No document text.
public struct SengenRecoveryFieldLifetime {
  public struct Witness: Equatable, Sendable {
    public let field: UUID
    public let focusEpoch: UInt64
    public let modeEpoch: UInt64
    public init(field:UUID,focusEpoch:UInt64,modeEpoch:UInt64) {
      self.field=field;self.focusEpoch=focusEpoch;self.modeEpoch=modeEpoch
    }
  }
  private var witness: Witness?
  private var native: SengenRecoveryFieldCandidate.Identity?
  private var scope: SengenZhuyinRecoveryBuffer.Scope?
  private var configuration: UInt64?
  private var currentModifier: Int?
  private var blocked = false
  public init() {}

  /// A failure invalidates the current work, not the focus evidence. Same
  /// field/epoch cannot rearm after uncertainty or configuration changes.
  public mutating func invalidate() { blocked = true }

  public mutating func admit(session:UUID,candidate:SengenRecoveryFieldCandidate,
    witness next:Witness,configuration config:UInt64,modifier:Int
  ) -> SengenRecoveryFieldProof? {
    guard next.focusEpoch > 0, (0...2).contains(modifier) else { invalidate();return nil }
    if let previous=witness, next.focusEpoch<previous.focusEpoch {
      invalidate();return nil
    }
    let same = witness == next && native == candidate.identity && scope?.session == session
    if same {
      guard !blocked, configuration == config, currentModifier == modifier, let scope else { invalidate();return nil }
      return proof(scope:scope,candidate:candidate,modifier:modifier,boundary:false)
    }
    // A changed candidate identifier alone is not an independent boundary.
    if let previous = witness, previous == next { invalidate();return nil }
    let fresh = SengenZhuyinRecoveryBuffer.Scope(session:session,client:next.field,
                                                work:UUID(),configuration:UUID())
    witness=next;native=candidate.identity;scope=fresh;configuration=config;currentModifier=modifier;blocked=false
    return proof(scope:fresh,candidate:candidate,modifier:modifier,boundary:true)
  }

  public func verifies(session:UUID,candidate:SengenRecoveryFieldCandidate,
    witness next:Witness,configuration config:UInt64,
    expected:SengenZhuyinRecoveryBuffer.Scope) -> Bool {
    !blocked && scope == expected && expected.session == session &&
      witness == next && native == candidate.identity && configuration == config
  }
  private func proof(scope:SengenZhuyinRecoveryBuffer.Scope,
    candidate:SengenRecoveryFieldCandidate,modifier:Int,boundary:Bool
  ) -> SengenRecoveryFieldProof? {
    guard let caret = SengenZhuyinRecoveryBuffer.Caret(scope:scope,
          selected:NSRange(location:candidate.location,length:0),
          marked:NSRange(location:NSNotFound,length:0),secure:false,english:true,
          verifiedClient:true),
          let snapshot = SengenZhuyinRecoveryCapture.Snapshot(caret:caret,
                                             documentLength:candidate.documentLength) else { return nil }
    return SengenRecoveryFieldProof(candidate:candidate,snapshot:snapshot,
                                    newWorkBoundary:boundary,modifierPreference:modifier)
  }
}
