// 川源輸入法｜雪牙 S0：有界候選保留的純函式「預覽」，不修改 R1/R2。
// SPDX-License-Identifier: MulanPSL-2.0
//
// This is a research-only preparation for S1. It does not replace the
// existing R1 edge selection, invoke Homa, or change a user's composition.

public struct YukibaS0RetentionPreview: Sendable, Equatable {
  /// Original lexical candidates, with their original validated readings,
  /// scores and origins; no new words or guessed pronunciations.
  public let candidates: [YukibaLexicalHit]
  public let userProtectedPromotions: Int
  public let posEvidencePromotions: Int
  public let memoryProtectedPromotions: Int
  public let suppressedByBudget: Int
  /// The merged supplier cannot attest whether a hit is a personal entry.
  public let hasUnresolvedMergedOrigins: Bool
}

/// A bounded research-only preview. The R1 selection API and the formal
/// DP decoder remain unchanged; S1 will decide whether to integrate this
/// strategy after real score calibration and gold-path diagnostics.
public enum YukibaS0Retention {
  public static let maximumReservedSlots = 2
  public static let maximumSuppliedCandidates = 256
  /// Native single-reading overflow only; the retained lattice ceilings do not change.
  public static let maximumNativeSingleReadingSupply = 768

  public static func supplyLimit(readingCount: Int, allowsNativeSingleReadingOverflow: Bool) -> Int {
    allowsNativeSingleReadingOverflow && readingCount == 1
      ? maximumNativeSingleReadingSupply : maximumSuppliedCandidates
  }

  public static func preview(
    reading: [String],
    candidates: [YukibaLexicalHit],
    containsManualSelection: Bool = false,
    maximumPerSpan: Int = YukibaR1LatticeBuilder.maximumPerSpan,
    reservedSlots: Int = maximumReservedSlots,
    protectedMemorySurface: String? = nil,
    allowsNativeSingleReadingOverflow: Bool = false
  ) -> YukibaS0RetentionPreview? {
    guard !containsManualSelection, candidates.count <= supplyLimit(readingCount:reading.count,
      allowsNativeSingleReadingOverflow:allowsNativeSingleReadingOverflow),
      !reading.isEmpty, reading.count <= YukibaR1LatticeBuilder.maximumSpan,
      YukibaReadingInput(generation: 0, syllables: reading) != nil,
      (1...YukibaR1LatticeBuilder.maximumPerSpan).contains(maximumPerSpan),
      (0...maximumReservedSlots).contains(reservedSlots),
      reservedSlots <= maximumPerSpan
    else { return nil }

    // Honor source score and supplier order on ties; duplicates with the same
    // surface/reading remain one candidate, exactly as R1 currently does.
    let valid = candidates.filter { $0.syllables == reading && $0.score.isFinite }
    let personalSurfaces = Set(valid.filter { $0.origin == .userDictionary }.map(\.text))
    let ordered = valid.enumerated()
      .sorted {
        if $0.element.score == $1.element.score { return $0.offset < $1.offset }
        return $0.element.score > $1.element.score
      }
    var unique = [YukibaLexicalHit]()
    var seen = Set<String>()
    for item in ordered where seen.insert(item.element.text).inserted {
      unique.append(item.element)
    }

    let baseline = Array(unique.prefix(maximumPerSpan))
    let overflow = Array(unique.dropFirst(maximumPerSpan))
    // Explicit personal-origin entries MUST NOT be silently lost if they
    // are outside baseline. If bounded preservation is impossible, fail closed.
    // 'legacyMerged' has unknown provenance and is never guessed to be user.
    let memorySurface = protectedMemorySurface.flatMap { surface in
      unique.first(where: { $0.text.unicodeScalars.elementsEqual(surface.unicodeScalars) })?.text
    }
    let protected = overflow.filter { personalSurfaces.contains($0.text) || $0.text == memorySurface }
    let memoryPromotions = protected.filter { !personalSurfaces.contains($0.text) && $0.text == memorySurface }.count
    guard protected.count <= reservedSlots else { return nil }
    // The winner, existing unknown/proper-name/rare fallbacks and all explicit
    // personal surfaces are mandatory. A lower-scoring POS label is NOT evidence
    // to remove any higher-scoring candidate; that needs future S1 calibration.
    var mandatory = personalSurfaces
    if let memorySurface { mandatory.insert(memorySurface) }
    if let first = baseline.first { mandatory.insert(first.text) }
    for item in baseline where YukibaS0Lexicon.partsOfSpeech(for: item.text).isEmpty {
      mandatory.insert(item.text)
    }
    guard mandatory.count <= maximumPerSpan else { return nil }
    var picked = Set(baseline.map(\.text))
    for item in protected {
      guard let victim = baseline.reversed().first(where: {
        picked.contains($0.text) && !mandatory.contains($0.text)
      }) else { return nil }
      picked.remove(victim.text)
      picked.insert(item.text)
    }
    // Optional POS diversity only exchanges equal-score redundant tagged
    // hypotheses. Untagged candidates and the original winner cannot be victims.
    var taggedCount = 0
    for item in overflow where taggedCount + protected.count < reservedSlots {
      let labels = Set(YukibaS0Lexicon.partsOfSpeech(for: item.text))
      guard !labels.isEmpty, !picked.contains(item.text) else { continue }
      let selected = unique.filter { picked.contains($0.text) }
      let present = Set(selected.flatMap { YukibaS0Lexicon.partsOfSpeech(for: $0.text) })
      guard !labels.isSubset(of: present) else { continue }
      guard let victim = baseline.reversed().first(where: { candidate in
        guard picked.contains(candidate.text), !mandatory.contains(candidate.text),
          candidate.score == item.score else { return false }
        let others = selected.filter { $0.text != candidate.text }
        let remaining = Set(others.flatMap { YukibaS0Lexicon.partsOfSpeech(for: $0.text) })
        return Set(YukibaS0Lexicon.partsOfSpeech(for: candidate.text)).isSubset(of: remaining)
      }) else { continue }
      picked.remove(victim.text)
      picked.insert(item.text)
      taggedCount += 1
    }

    let selected = unique.filter { picked.contains($0.text) }
    guard selected.count <= maximumPerSpan else { return nil }
    return YukibaS0RetentionPreview(
      candidates: selected,
      userProtectedPromotions: protected.count - memoryPromotions,
      posEvidencePromotions: taggedCount,
      memoryProtectedPromotions: memoryPromotions,
      suppressedByBudget: unique.count - selected.count,
      hasUnresolvedMergedOrigins: valid.contains { $0.origin == .legacyMerged }
    )
  }
}
