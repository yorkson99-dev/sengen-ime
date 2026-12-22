// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

/// Native candidate metadata is neither proof of field identity nor write authority.
/// Never log identifiers or retain the original native client.
public struct SengenRecoveryFieldCandidate: Equatable, Sendable {
  public struct Identity: Equatable, Sendable {
    public let pid: Int32
    public let generation: UInt64
    public let epoch: UInt64
    public let identifier: String
  }
  public let pid: Int32
  public let generation: UInt64
  public let epoch: UInt64
  public let identifier: String
  public let location: Int
  public let documentLength: Int
  public var identity: Identity {
    .init(pid:pid,generation:generation,epoch:epoch,identifier:identifier)
  }

  public init?(pid: Int32, generation: UInt64, epoch: UInt64, identifier: String,
               location: Int, documentLength: Int) {
    guard pid > 0, generation > 0, epoch > 0, !identifier.isEmpty,
          identifier.utf16.count <= 1024, location >= 0,
          documentLength >= location, documentLength < NSNotFound else { return nil }
    self.pid = pid
    self.generation = generation
    self.epoch = epoch
    self.identifier = identifier
    self.location = location
    self.documentLength = documentLength
  }
}

/// Provided only after a platform-specific, independent field/work check.
/// The caller must reject uncertainty, including unobserved changes of field.
public struct SengenRecoveryFieldProof: Sendable {
  public let candidate: SengenRecoveryFieldCandidate
  public let snapshot: SengenZhuyinRecoveryCapture.Snapshot
  public let newWorkBoundary: Bool
  public let modifierPreference: Int
  // Native callback evidence without independent focus observation is preview-only.
  public let permitsReplacement: Bool

  public init?(candidate: SengenRecoveryFieldCandidate,
               snapshot: SengenZhuyinRecoveryCapture.Snapshot,
               newWorkBoundary: Bool, modifierPreference: Int, permitsReplacement: Bool = true) {
    guard (0...2).contains(modifierPreference),
          candidate.location == snapshot.caret.location,
          candidate.documentLength == snapshot.documentLength else { return nil }
    self.candidate = candidate
    self.snapshot = snapshot
    self.newWorkBoundary = newWorkBoundary
    self.modifierPreference = modifierPreference
    self.permitsReplacement = permitsReplacement
  }

  public func matches(_ candidate: SengenRecoveryFieldCandidate,
                      session: UUID, preference: Int) -> Bool {
    self.candidate == candidate && snapshot.caret.scope.session == session &&
      snapshot.caret.location == candidate.location &&
      snapshot.documentLength == candidate.documentLength &&
      modifierPreference == preference
  }
}
