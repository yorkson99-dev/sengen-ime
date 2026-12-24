// SPDX-License-Identifier: LGPL-3.0-or-later
// 千羽：內建語言供詞與詞音准入權威。保留來源資料及原始權重。
import SengenComposition

@MainActor
package enum ChihaneBuiltInSupply {
  package enum Source: CaseIterable {
    case verifiedRare, taiwanWord, taiwanPlace, moeConcised, taiwanGeography
  }

  package struct LateBatch {
    package let places: [SengenComposition.Gram]
    package let moe: [SengenComposition.Gram]

    package var ordered: [SengenComposition.Gram] { places + moe }
  }

  // Keep the mutable MOE generation in the facade's existing cache revision.
  package static var generation: Int { SengenMoeLexicon.generation }

  package static func excludes(_ gram: SengenComposition.Gram) -> Bool {
    SengenReadingExclusions.excludes(readings: gram.keyArray, surface: gram.current)
  }

  /// Shared policy for factory core, CNS/GBEX and ETen. Functional and
  /// user-owned candidates are not passed through this language-only gate.
  package static func admits(readings: [String], surface: String, isCHS: Bool) -> Bool {
    isCHS || !SengenReadingExclusions.excludes(readings: readings, surface: surface)
  }

  package static func admittedFactory(_ grams: [SengenComposition.Gram], isCHS: Bool)
    -> [SengenComposition.Gram] {
    isCHS ? grams : grams.filter { !excludes($0) }
  }

  package enum RareFactorySource: Equatable { case cns, gbex }

  package static func rareFactorySources(expanded: Bool, standard: Bool,
    isCHS: Bool, readingCount: Int) -> [RareFactorySource] {
    if expanded { return isCHS ? [.gbex, .cns] : [.cns, .gbex] }
    return standard && !isCHS && readingCount == 1 ? [.cns] : []
  }

  /// Apply admission before collapsing alternative readings by surface.
  /// Keep first admitted order for stable downstream sorting. A higher-score
  /// duplicate replaces its slot; equal-score readings keep the first reading.
  package static func bestFactoryAlternatives(_ grams: [SengenComposition.Gram],
    enforceAdmission: Bool, isCHS: Bool) -> [SengenComposition.Gram] {
    var indexByIdentity = [String: Int]()
    var best = [SengenComposition.Gram]()
    indexByIdentity.reserveCapacity(grams.count)
    best.reserveCapacity(grams.count)
    for gram in grams {
      guard !gram.current.isEmpty,
        !enforceAdmission || admits(readings: gram.keyArray, surface: gram.current, isCHS: isCHS)
      else { continue }
      let identity = "\(gram.current)\u{1}\(gram.previous ?? "")\u{1}\(gram.anterior ?? "")"
      if let index = indexByIdentity[identity] {
        if gram.probability > best[index].probability { best[index] = gram }
      } else {
        indexByIdentity[identity] = best.count
        best.append(gram)
      }
    }
    return best
  }

  /// ETen order and scores remain intact. Use the actual matched reading
  /// for policy, even when a caller queries an incomplete prefix.
  package static func admittedPlainValues(_ values: [String], reading: String, isCHS: Bool) -> [String] {
    values.filter { admits(readings: [reading], surface: $0, isCHS: isCHS) }
  }

  package static func nativeETenFallback(readings: [String], values: [String],
    existing: [SengenComposition.Gram]) -> [SengenComposition.Gram] {
    #if SENGEN_T1_R6_ASSETS
    guard readings.count == 1, let reading = readings.first,
      !reading.isEmpty, !reading.hasPrefix("_") else { return [] }
    var seen = Set(existing.filter { $0.keyArray == readings && $0.isUnigram }.map(\.current))
    let lowest = existing.lazy.filter { $0.probability.isFinite && $0.keyArray == readings }.map(\.probability).min() ?? -9.5
    let score = min(-9.5, lowest - 0.01)
    return admittedPlainValues(values, reading: reading, isCHS: false).compactMap { value in
      guard value.count == 1, value.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }),
        seen.insert(value).inserted else { return nil }
      return .init(keyArray: readings, current: value, probability: score)
    }
    #else
    return []
    #endif
  }

  package static func candidates(source: Source, readings: [String]) -> [SengenComposition.Gram] {
    guard !readings.isEmpty, readings.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("_") }) else { return [] }
    let grams: [SengenComposition.Gram]
    switch source {
    case .verifiedRare: grams = SengenVerifiedRareHanzi.unigrams(for: readings)
    case .taiwanWord: grams = SengenTaiwanLexicon.unigrams(for: readings)
    case .taiwanPlace: grams = SengenTaiwanPlaceLexicon.unigrams(for: readings)
    case .moeConcised: grams = SengenMoeLexicon.unigrams(readings: readings)
    case .taiwanGeography: grams = SengenTaiwanGeographyLexicon.unigrams(for: readings)
    }
    return grams.filter { !excludes($0) }
  }

  // Availability may consult the existing cheap indices before materializing
  // only a hit. It must not claim a supplement excluded by the reading policy.
  package static func hasEntry(readings: [String]) -> Bool {
    for source in Source.allCases {
      let found: Bool
      switch source {
      case .verifiedRare: found = SengenVerifiedRareHanzi.hasEntry(readings: readings)
      case .taiwanWord: found = SengenTaiwanLexicon.hasEntry(readings: readings)
      case .taiwanPlace: found = SengenTaiwanPlaceLexicon.hasEntry(readings: readings)
      case .moeConcised: found = SengenMoeLexicon.hasEntry(readings: readings)
      case .taiwanGeography: found = SengenTaiwanGeographyLexicon.hasEntry(readings: readings)
      }
      if found && !candidates(source: source, readings: readings).isEmpty { return true }
    }
    return false
  }

  /// Preserve the old merge phases: rare fallbacks precede Taiwan words;
  /// the caller's existing core candidates and original weights stay intact.
  /// In tone alternatives, preserve distinct legal readings of a rare glyph.
  package static func appendEarly(readingSets: [[String]], to existing: inout [SengenComposition.Gram]) {
    for readings in readingSets where readings.count == 1 {
      for gram in candidates(source: .verifiedRare, readings: readings) {
        if !existing.contains(where: { $0.keyArray == gram.keyArray && $0.current == gram.current }) {
          existing.append(gram)
        }
      }
    }
    for readings in readingSets {
      existing += candidates(source: .taiwanWord, readings: readings)
    }
  }

  /// Geography is availability-only: even a lower-scored pre-existing unigram
  /// wins its own surface. Do not promote a duplicate or duplicate a tone alternative.
  package static func missingGeography(readingSets: [[String]],
    existing: [SengenComposition.Gram]) -> [SengenComposition.Gram] {
    let grams = readingSets.flatMap { candidates(source: .taiwanGeography, readings: $0) }
    guard !grams.isEmpty else { return [] }
    var seen = Set(existing.lazy.filter(\.isUnigram).map(\.current))
    return grams.filter { seen.insert($0.current).inserted }
  }

  package static func lateBatch(readings: [String]) -> LateBatch {
    .init(places: candidates(source: .taiwanPlace, readings: readings),
          moe: candidates(source: .moeConcised, readings: readings))
  }
}
