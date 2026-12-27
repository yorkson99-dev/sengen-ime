// 川源輸入法｜雪牙 S1：獨立、唯讀、帶正負號的詞級 n-gram 相對增益。
// SPDX-License-Identifier: MulanPSL-2.0
//
// In-memory counts are supplied explicitly by the caller. NO corpus reader,
// B0 data, network, model downloader, P1 write, Homa or InputMethodKit link.
// Counts are not automatically inferred from R1 lexical scores.

import Foundation

public struct YukibaS1WordPair: Hashable, Sendable {
  public let previous: String
  public let current: String

  public init(previous: String, current: String) {
    self.previous = previous
    self.current = current
  }
}

public struct YukibaS1POSTransition: Hashable, Sendable {
  public let previous: YukibaS0POS
  public let current: YukibaS0POS

  public init(previous: YukibaS0POS, current: YukibaS0POS) {
    self.previous = previous
    self.current = current
  }
}

/// A bounded, explicitly supplied bigram evidence model.
///
/// Backoff P(w) = unigram_count(w) / total_unigram_count.
/// Smoothed P(w|h) = (count(h,w) + priorMass * P(w))
///                 / (count(h,*) + priorMass).
/// Delta = clamp(shrink * log(P(w|h) / P(w)), +/- maxMagnitude).
///
/// Evidence for unseen words/contexts returns zero. A well-supported context
/// with an absent successor can produce a *negative* delta. No arbitrary
/// 'positive bigram only' filter from Homa is inherited.
public struct YukibaS1CountModel: Sendable {
  private let unigramCounts: [String: Int]
  private let bigramCounts: [YukibaS1WordPair: Int]
  private let contextTotals: [String: Int]
  private let totalUnigrams: Double
  private let priorMass: Double
  private let minimumContextSupport: Int
  private let maxMagnitude: Double

  public init?(
    unigramCounts: [String: Int],
    bigramCounts: [YukibaS1WordPair: Int],
    priorMass: Double = 12,
    minimumContextSupport: Int = 2,
    maxMagnitude: Double = 4
  ) {
    guard !unigramCounts.isEmpty,
      priorMass.isFinite && priorMass > 0 && priorMass <= 1_000_000,
      (1...10_000).contains(minimumContextSupport),
      maxMagnitude.isFinite && maxMagnitude > 0 && maxMagnitude <= 8
    else { return nil }

    var total = 0
    for (word, count) in unigramCounts {
      guard !word.isEmpty && count > 0 else { return nil }
      let (sum, overflow) = total.addingReportingOverflow(count)
      guard !overflow else { return nil }
      total = sum
    }
    var sums = [String: Int]()
    var incoming = [String: Int]()
    for (pair, count) in bigramCounts {
      guard !pair.previous.isEmpty && !pair.current.isEmpty && count > 0,
        unigramCounts[pair.previous] != nil,
        unigramCounts[pair.current] != nil
      else { return nil }
      let (sum, overflow) = (sums[pair.previous] ?? 0).addingReportingOverflow(count)
      guard !overflow, sum <= (unigramCounts[pair.previous] ?? 0) else {
        return nil
      }
      sums[pair.previous] = sum
      // Counts used to form P(w) and P(w|h) must describe a compatible
      // token stream. One successor occurrence cannot have two predecessors.
      // Reject inconsistent aggregate tables instead of manufacturing a
      // misleading strong signed gain from an impossible count ratio.
      let (totalIncoming, incomingOverflow) =
        (incoming[pair.current] ?? 0).addingReportingOverflow(count)
      guard !incomingOverflow,
        totalIncoming <= (unigramCounts[pair.current] ?? 0)
      else { return nil }
      incoming[pair.current] = totalIncoming
    }
    self.unigramCounts = unigramCounts
    self.bigramCounts = bigramCounts
    self.contextTotals = sums
    self.totalUnigrams = Double(total)
    self.priorMass = priorMass
    self.minimumContextSupport = minimumContextSupport
    self.maxMagnitude = maxMagnitude
  }

  /// Exact previous word from a real DP path, not a guessed next unigram.
  /// Returns zero for missing/low-support contexts or unseen current words.
  public func signedDelta(previous: String?, current: String) -> Double {
    guard let previous,
      let successorCount = unigramCounts[current],
      let observed = contextTotals[previous],
      observed >= minimumContextSupport
    else { return 0 }

    let backoff = Double(successorCount) / totalUnigrams
    let count = Double(bigramCounts[
      YukibaS1WordPair(previous: previous, current: current)
    ] ?? 0)
    let smoothed = (count + priorMass * backoff) / (Double(observed) + priorMass)
    guard backoff > 0, smoothed > 0 else { return 0 }
    let shrink = Double(observed) / (Double(observed) + priorMass)
    let delta = shrink * log(smoothed / backoff)
    guard delta.isFinite else { return 0 }
    return max(-maxMagnitude, min(maxMagnitude, delta))
  }

  /// Model diagnostics contain counts only; never dump word/reading strings.
  public var knownWordCount: Int { unigramCounts.count }
  public var knownPairCount: Int { bigramCounts.count }
}


/// T2 qualitative directionality, deliberately not a probability table.
/// Unknown/unlisted is neutral. Conditional requires composition or
/// semantics; it is never automatically scored as negative.
public enum YukibaT2POSRelation: String, CaseIterable, Sendable {
  case compatible, conditional, neutral, lowCompatibility
}

/// Optional externally supplied POS transition strengths; no fabricated
/// universal Chinese grammar table or default per-word bonuses.
public struct YukibaS1POSModel: Sendable {
  private let weights: [YukibaS1POSTransition: Double]

  public init?(weights: [YukibaS1POSTransition: Double]) {
    guard weights.values.allSatisfy({ $0.isFinite && abs($0) <= 4 }) else {
      return nil
    }
    self.weights = weights
  }


  // Research-only, project-authored sparse prior. High cells indicate
  // ordinary adjacency, not sufficient proof of grammar or semantics.
  // No unconditional negative cell is justified by this seed alone.
  private static let t2Relations: [YukibaS1POSTransition: YukibaT2POSRelation] = {
    let compatible: [(YukibaS0POS, [YukibaS0POS])] = [
      (.determiner, [.classifier, .numeral, .noun]),
      (.numeral, [.classifier]),
      (.classifier, [.noun]),
      (.pronoun, [.verb, .adjective]),
      (.noun, [.verb, .adjective]),
      (.auxiliary, [.verb, .changeVerb, .adjective]),
      (.adverb, [.verb, .changeVerb, .adjective, .auxiliary]),
      (.preposition, [.noun, .pronoun]),
      (.verb, [.noun, .pronoun]),
    ]
    let conditional: [(YukibaS0POS, [YukibaS0POS])] = [
      (.determiner, [.pronoun, .adjective]),
      (.numeral, [.numeral, .noun, .verb]),
      (.classifier, [.verb, .classifier, .particle, .adjective, .numeral, .adverb]),
      (.pronoun, [.noun, .particle, .adverb, .auxiliary, .preposition, .changeVerb]),
      (.noun, [.noun, .particle, .adverb, .auxiliary, .preposition, .changeVerb, .conjunction, .numeral]),
      (.auxiliary, [.auxiliary, .adverb, .particle, .noun, .pronoun]),
      (.adverb, [.adverb, .noun, .pronoun, .numeral, .particle, .preposition]),
      (.preposition, [.numeral, .determiner, .verb, .adjective, .changeVerb, .preposition]),
      (.verb, [.verb, .changeVerb, .particle, .classifier, .numeral, .adjective, .adverb, .auxiliary, .preposition]),
      (.adjective, [.noun, .adjective, .particle, .verb, .adverb, .numeral]),
      (.changeVerb, [.particle, .noun, .pronoun, .numeral, .verb, .changeVerb, .adjective, .preposition]),
      (.conjunction, [.noun, .pronoun, .verb, .changeVerb, .adjective, .adverb, .numeral, .determiner, .auxiliary, .preposition]),
      (.particle, [.noun, .pronoun, .verb, .changeVerb, .adjective, .numeral, .classifier, .particle, .adverb, .preposition, .conjunction]),
    ]
    var result = [YukibaS1POSTransition: YukibaT2POSRelation]()
    for (rows, relation) in [(compatible, YukibaT2POSRelation.compatible), (conditional, .conditional)] {
      for (previous, successors) in rows {
        for current in successors {
          let key = YukibaS1POSTransition(previous: previous, current: current)
          let previousValue = result.updateValue(relation, forKey: key)
          precondition(previousValue == nil)
        }
      }
    }
    return result
  }()
  public static var t2ExplicitRelationCount: Int { t2Relations.count }
  public static func t2Relation(previous: YukibaS0POS?, current: YukibaS0POS?) -> YukibaT2POSRelation {
    guard let previous, let current, previous != .temporal, current != .temporal else { return .neutral }
    return t2Relations[YukibaS1POSTransition(previous: previous, current: current)] ?? .neutral
  }
  /// Explicit, bounded offline experimental scale, never used by default.
  /// Conditional/unknown stay neutral until actual structure is evaluated.
  public static func t2DraftModel(compatibleWeight: Double) -> Self? {
    guard compatibleWeight.isFinite, (0...1).contains(compatibleWeight) else { return nil }
    if compatibleWeight == 0 { return Self(weights: [:]) }
    return Self(weights: t2Relations.compactMapValues {
      $0 == .compatible ? compatibleWeight : nil
    })
  }

  public var isEnabled: Bool { !weights.isEmpty }

  public func score(previous: YukibaS0POS?, current: YukibaS0POS?) -> Double {
    guard let previous, let current else { return 0 }
    return weights[YukibaS1POSTransition(previous: previous, current: current)] ?? 0
  }
}

/// A score policy is explicit and independently ablatable. No coefficients
/// are learned using B0 or silently injected into a live IME.
public struct YukibaS1Weights: Sendable {
  public let lexical: Double
  public let ngram: Double
  public let pos: Double
  /// S4 offline-only independently ablatable scales. Defaults preserve all
  /// previously accepted S1/S2/S3 research scores exactly.
  public let syntax: Double
  public let semantic: Double

  public init?(
    lexical: Double = 1, ngram: Double = 1, pos: Double = 0,
    syntax: Double = 1, semantic: Double = 1
  ) {
    guard lexical.isFinite && (0...4).contains(lexical),
      ngram.isFinite && (0...4).contains(ngram),
      pos.isFinite && (0...4).contains(pos),
      syntax.isFinite && (0...4).contains(syntax),
      semantic.isFinite && (0...4).contains(semantic)
    else { return nil }
    self.lexical = lexical
    self.ngram = ngram
    self.pos = pos
    self.syntax = syntax
    self.semantic = semantic
  }
}
