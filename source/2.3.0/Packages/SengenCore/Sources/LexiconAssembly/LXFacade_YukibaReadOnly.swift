// 川源輸入法｜雪牙 R1 對現有詞庫的唯讀查詢出口。
// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Dispatch
@_exported import SengenComposition

extension LXAssembly.LXFacade {
  /// Offline-only candidate snapshot for a separate Yukiba research package.
  ///
  /// Shares the existing merged source/weight logic in LXFacade, including
  /// factory words, MOE supplement, Taiwan sources and personal user phrases.
  /// It does not alter P1 selection memory, call model scoring, or write files.
  /// NOT called from the macOS IME's key-to-client path.
  @MainActor
  public func sengenYukibaReadOnlyCandidates(readings: [String]) -> [SengenComposition.Gram] {
    guard !isCHS, (1...10).contains(readings.count),
      readings.allSatisfy({ !$0.isEmpty }) else { return [] }
    return unigramsFor(keyArray: readings, partiallyMatch: false)
  }
}

// S8: provenance is captured at supply time, not inferred from matching scores
// in a separate public dictionary. Only the explicitly requested audit uses it.

struct SengenYukibaSourceTrace {
  var factory = [SengenComposition.Gram]()
  var moe = [SengenComposition.Gram]()
  var publicSupplement = [SengenComposition.Gram]()
  var personal = Set<String>()
  private var otherPersonal = Set<String>()
  private var explicitUserPhrases = Set<SengenComposition.Gram>()
  var unknown = Set<String>()
  var transformed = Set<String>()

  mutating func protect(_ grams: [SengenComposition.Gram]) {
    personal.formUnion(grams.map(\.current))
    otherPersonal.formUnion(grams.map(\.current))
  }
  mutating func protectUserPhrases(_ grams: [SengenComposition.Gram]) {
    personal.formUnion(grams.map(\.current))
    explicitUserPhrases.formUnion(grams)
  }
  // A user-dictionary entry must have been supplied by that exact source.
  // A memory/profile/symbol collision, transformation or unknown source
  // never becomes an ordinary personal word simply by matching its surface.
  func isVerifiedUserPhrase(_ gram: SengenComposition.Gram) -> Bool {
    gram.isUnigram && explicitUserPhrases.contains(gram) &&
      !otherPersonal.contains(gram.current) && !unknown.contains(gram.current) &&
      !transformed.contains(gram.current) && explicitUserPhrases.contains {
        $0 == gram && $0.current.unicodeScalars.elementsEqual(gram.current.unicodeScalars)
      }
  }
  mutating func obscure(_ grams: [SengenComposition.Gram]) {
    unknown.formUnion(grams.map(\.current))
  }
  /// Exact same key/value/score matching as the original audit, but build
  /// the source index once per batch instead of scanning three arrays per hit.
  private struct SourceKey: Hashable {
    let readings: [String]
    let value: String
    let probability: Double
    init?(_ gram: SengenComposition.Gram) {
      guard gram.isUnigram, !gram.probability.isNaN else { return nil }
      readings = gram.keyArray; value = gram.current; probability = gram.probability
    }
  }
  var sourceRecordCount: Int { factory.count + moe.count + publicSupplement.count + explicitUserPhrases.count }
  /// Only exact-memory callers may request a subset of an oversized supply.
  /// This is not an authorization: the returned original grams still need
  /// source classification and the runtime's exact identity/lease checks.
  static func nativeExactAuditProjection(_ grams: [SengenComposition.Gram],
    targets: Set<SengenComposition.Gram>?) -> [SengenComposition.Gram]? {
    if grams.count <= 256 { return grams }
    guard grams.count <= 4096, let targets, !targets.isEmpty, targets.count <= 256 else { return nil }
    var selected = [SengenComposition.Gram]()
    for gram in grams {
      guard let index = targets.firstIndex(of: gram) else { continue }
      guard gram.current.unicodeScalars.elementsEqual(targets[index].current.unicodeScalars) else { return nil }
      selected.append(gram)
      guard selected.count <= 256 else { return nil }
    }
    guard Set(selected) == targets else { return nil }
    return selected
  }
  /// Ordinary native overflow must be audited as a full supply, never a subset.
  static func nativeAuditSupply(_ grams: [SengenComposition.Gram], readings: [String],
    exactTargets: Set<SengenComposition.Gram>?, allowsNativeSingleReadingOverflow: Bool)
    -> [SengenComposition.Gram]? {
    if exactTargets != nil { return nativeExactAuditProjection(grams, targets: exactTargets) }
    let limit = allowsNativeSingleReadingOverflow && readings.count == 1
      ? SengenComposition.PrimaryRouteInput.maximumNativeSingleReadingSupply : 256
    guard grams.count <= limit else { return nil }
    return grams
  }
  func audited(_ grams: [SengenComposition.Gram]) -> [(gram: SengenComposition.Gram, origin: SengenYukibaAuditedOrigin)] {
    var index = [SourceKey: SengenYukibaAuditedOrigin]()
    // Reverse insertion priority: factory wins, then MOE, then supplemental.
    for (source, origin) in [(publicSupplement, SengenYukibaAuditedOrigin.supplemental),
      (moe, .moe), (factory, .factory)] {
      for gram in source {
        if let key = SourceKey(gram) { index[key] = origin }
      }
    }
    return grams.map { gram in
      if personal.contains(gram.current) { return (gram, .personal) }
      guard !transformed.contains(gram.current), !unknown.contains(gram.current),
        let key = SourceKey(gram) else { return (gram, .unresolved) }
      return (gram, index[key] ?? .unresolved)
    }
  }
  // Retain the simple independent reference for regression comparisons.
  func origin(_ gram: SengenComposition.Gram) -> SengenYukibaAuditedOrigin {
    if personal.contains(gram.current) { return .personal }
    guard !transformed.contains(gram.current), !unknown.contains(gram.current), gram.isUnigram
    else { return .unresolved }
    func matches(_ list: [SengenComposition.Gram]) -> Bool {
      list.contains {
        $0.isUnigram && $0.keyArray == gram.keyArray && $0.current == gram.current
          && $0.probability == gram.probability
      }
    }
    if matches(factory) { return .factory }
    if matches(moe) { return .moe }
    if matches(publicSupplement) { return .supplemental }
    return .unresolved
  }
}

extension LXAssembly.LXFacade {
  /// No caller may treat nil/unknown provenance as nonpersonal.
  @MainActor
  public func sengenYukibaAuditedCandidates(readings: [String], liveShadow: Bool = false)
    -> [(gram: SengenComposition.Gram, origin: SengenYukibaAuditedOrigin)]? {
    func stable() -> Bool {
      #if SENGEN_YUKIBA_RUNTIME
      if liveShadow { return sengenYukibaAllowsLiveShadow }
      #else
      if liveShadow { return false }
      #endif
      return sengenYukibaAllowsIncrementalResearch
    }
    guard !isCHS, !config.isCassetteEnabled, !config.isSCPCEnabled,
      (1...10).contains(readings.count), readings.allSatisfy({ !$0.isEmpty }),
      stable() else { return nil }
    let revision = sengenYukibaReadOnlyRevision
    var trace: SengenYukibaSourceTrace?
    let grams = unigramsFor(keyArray: readings.map { SengenComposition.PossibleKey.singleKey($0) },
      partiallyMatch: false, sengenAudit: { trace = $0 }, sengenLiveAudit: liveShadow)
    guard let trace, stable(),
      sengenYukibaReadOnlyRevision == revision else { return nil }
    return trace.audited(grams)
  }
}

#if SENGEN_YUKIBA_RUNTIME
extension LXAssembly.LXFacade: SengenCandidateAuditProvider {}

extension LXAssembly.LXFacade {
  /// Private on-device event audit. Preserve ordinary personal origin while
  /// separately attesting the explicit user dictionary, never memory/profile.
  @MainActor
  public func sengenYukibaNativeAuditedCandidates(readings: [String])
    -> [(gram:SengenComposition.Gram, origin:SengenYukibaAuditedOrigin, verifiedUserPhrase:Bool)]? {
    sengenYukibaNativeAuditedCandidates(readings:readings, exactTargets:nil)
  }

  /// The full source trace and revision are still required. Do not cache this
  /// exact-memory subset as a complete public supply batch.
  @MainActor
  public func sengenYukibaNativeAuditedCandidates(readings: [String],
    exactTargets: Set<SengenComposition.Gram>?, allowsNativeSingleReadingOverflow: Bool = false)
    -> [(gram:SengenComposition.Gram, origin:SengenYukibaAuditedOrigin, verifiedUserPhrase:Bool)]? {
    guard sengenYukibaAllowsLiveShadow, (1...10).contains(readings.count),
      readings.allSatisfy({ !$0.isEmpty }) else {return nil}
    let revision=sengenYukibaReadOnlyRevision
    var trace:SengenYukibaSourceTrace?
    let grams=unigramsFor(keyArray:readings.map{SengenComposition.PossibleKey.singleKey($0)},
      partiallyMatch:false,sengenAudit:{trace=$0},sengenLiveAudit:true)
    guard let trace,sengenYukibaAllowsLiveShadow,sengenYukibaReadOnlyRevision==revision,
      trace.sourceRecordCount<=768,
      let projected=SengenYukibaSourceTrace.nativeAuditSupply(grams,readings:readings,
        exactTargets:exactTargets,allowsNativeSingleReadingOverflow:allowsNativeSingleReadingOverflow)
    else {return nil}
    return trace.audited(projected).map { item in
      (item.gram,item.origin,item.origin == .personal && trace.isVerifiedUserPhrase(item.gram))
    }
  }
}
/// Event-local result from the actual Homa supplier, before Homa pruning.
/// Never stores personal or unresolved candidate text. No cache mutation,
/// separate source lookup, or worker access to LXFacade is required.
public struct SengenYukibaHomaCapture {
  public typealias Batch = SengenCandidateAuditBatch

  public let revision: UInt64
  public let minute: Int
  private var batches: [[String]: Batch] = [:]
  private var total = 0
  private var indexedNanoseconds: UInt64 = 0
  private var stopped = false
  // A soft budget for added batch classification only; one synchronous
  // classification can overrun. It does not time ordinary Homa supply.
  static let classificationBudgetNanoseconds: UInt64 = 500_000
  static let maximumSourceRecords = 768

  init(revision: UInt64, minute: Int) {
    self.revision = revision
    self.minute = minute
  }

  public func batch(for readings: [String], revision: UInt64, minute: Int) -> Batch? {
    guard self.revision == revision, self.minute == minute else { return nil }
    return batches[readings]
  }

  var canCaptureMore: Bool {
    !stopped && indexedNanoseconds < Self.classificationBudgetNanoseconds &&
      batches.count < 21 && total < 4096
  }

  mutating func record(readings: [String], grams: [SengenComposition.Gram], trace: SengenYukibaSourceTrace) {
    guard canCaptureMore, batches[readings] == nil, (1...6).contains(readings.count) else { return }
    // Do not spend unbounded time classifying a large supply on Homa's
    // synchronous path. An omitted span falls back to the independent audit.
    let start = DispatchTime.now().uptimeNanoseconds
    defer {
      let elapsed = DispatchTime.now().uptimeNanoseconds - start
      indexedNanoseconds += min(elapsed, Self.classificationBudgetNanoseconds)
    }
    guard grams.count <= 256, trace.sourceRecordCount <= Self.maximumSourceRecords else {
      stopped = true; return
    }
    let exact = grams.filter { $0.keyArray == readings }
    guard exact.count <= 4096 - total,
      exact.allSatisfy({ $0.current.unicodeScalars.prefix(65).count <= 64 }) else { return }
    // Personal takes precedence over unknown throughout the entire batch.
    // Reject without constructing an index or retaining protected text.
    if exact.contains(where: { trace.personal.contains($0.current) }) {
      batches[readings] = .personal
      return
    }
    let audited = trace.audited(exact)
    if audited.contains(where: { $0.origin == .personal }) {
      batches[readings] = .personal
    } else if audited.contains(where: { $0.origin == .unresolved }) {
      batches[readings] = .unresolved
    } else {
      batches[readings] = .publicGrams(audited)
      total += audited.count
    }
  }
}
#endif
