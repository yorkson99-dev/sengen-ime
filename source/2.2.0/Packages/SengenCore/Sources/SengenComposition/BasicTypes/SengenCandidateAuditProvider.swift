// SPDX-License-Identifier: LGPL-3.0-or-later
// Read-only candidate audit contract. Independent of trie, storage and platform.
public enum SengenYukibaAuditedOrigin: Sendable, Equatable {
  case factory, moe, supplemental, personal, unresolved
}

public enum SengenCandidateAuditBatch {
  case publicGrams([(gram: SengenComposition.Gram, origin: SengenYukibaAuditedOrigin)])
  case personal
  case unresolved
}


@MainActor
public protocol SengenCandidateAuditProvider: AnyObject {
  var sengenYukibaReadOnlyRevision: UInt64 { get }
  var sengenYukibaAllowsLiveShadow: Bool { get }
  func sengenYukibaSharedBatch(readings: [String]) -> SengenCandidateAuditBatch?
  func sengenYukibaNativeAuditedCandidates(readings: [String])
    -> [(gram: SengenComposition.Gram, origin: SengenYukibaAuditedOrigin, verifiedUserPhrase: Bool)]?
}
