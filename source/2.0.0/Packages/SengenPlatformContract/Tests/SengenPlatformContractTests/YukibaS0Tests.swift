// 雪牙 S0：原創詞類假設表、讀音來源保護與有界候選預覽測試。
// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private let s0Reading = ["ㄨㄢˇ"]

private func s0Hit(
  _ text: String, score: Double, origin: YukibaLexiconOrigin = .factory,
  reading: [String] = s0Reading
) -> YukibaLexicalHit {
  YukibaLexicalHit(text: text, syllables: reading, score: score, origin: origin)!
}

@Test("S0: bounded original seed table with multi-POS hypotheses")
func s0SeedInventoryHasSafeSizeAndAmbiguity() {
  #expect((300...900).contains(YukibaS0Lexicon.wordCount))
  #expect(YukibaS0Lexicon.assignmentCount > YukibaS0Lexicon.wordCount)
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "碗").contains(.classifier))
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "碗").contains(.noun))
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "晚").contains(.temporal))
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "晚").contains(.adjective))
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "晚").contains(.classifier))
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "本").contains(.determiner))
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "本").contains(.classifier))
}

@Test("S0: untagged and rare words have no exclusion flag")
func s0UnknownIsNotForbidden() {
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "𠀀").isEmpty)
  #expect(YukibaS0Lexicon.partsOfSpeech(for: "新造專名").isEmpty)
}

@Test("S0: annotations preserve original readings and candidate score")
func s0AnnotatorOnlyReadsExistingLattice() {
  let input = YukibaReadingInput(generation: 9, syllables: s0Reading)!
  let edges = [
    YukibaCandidateEdge(
      id: "e0", start: 0, end: 1, syllables: s0Reading,
      text: "晚", lexicalScore: -2, origin: .factory
    )!,
    YukibaCandidateEdge(
      id: "e1", start: 0, end: 1, syllables: s0Reading,
      text: "碗", lexicalScore: -3, origin: .userDictionary
    )!,
  ]
  let lattice = YukibaCandidateLattice(input: input, edges: edges)!
  let annotations = YukibaS0Lexicon.annotate(lattice)
  #expect(annotations.map(\.edge) == edges)
  #expect(annotations[0].posHypotheses.contains(.temporal))
  #expect(annotations[1].posHypotheses.contains(.classifier))
  #expect(YukibaR2Decoder().decode(lattice)?.text == "晚")
  // S0 annotations do not modify an R2 lexical-only decision.
  #expect(YukibaR2Decoder().decode(lattice)?.text == "晚")
}

@Test("S0: context is derived from actual lexical surfaces, not a POS DP dimension")
func s0ContextTagsRemainOptional() {
  let context = YukibaS0LexicalContext(previous: "這", anterior: "我")
  #expect(context.previousPOS.contains(.determiner))
  #expect(context.anteriorPOS.contains(.pronoun))
  #expect(YukibaS0LexicalContext().previousPOS.isEmpty)
  #expect(YukibaS0LexicalContext(previous: "未知詞").previousPOS.isEmpty)
}

@Test("S0: high-score baseline remains unchanged when no overflow needs preserving")
func s0NoExtraCandidatesUsesBaselineOrder() {
  let hits = (0..<16).map { index in
    s0Hit("未分類候選\(index)", score: Double(100 - index))
  }
  let preview = YukibaS0Retention.preview(reading: s0Reading, candidates: hits)!
  #expect(preview.candidates.count == 12)
  #expect(preview.candidates.map(\.text) == hits.prefix(12).map(\.text))
  #expect(preview.userProtectedPromotions == 0)
  #expect(preview.posEvidencePromotions == 0)
}

@Test("S0: personal protection and equal-score redundant POS diversity are bounded")
func s0ProtectsPersonalCandidateAndClassEvidence() {
  let hits = [
    s0Hit("甲", score: 10), s0Hit("希望", score: 9),
    s0Hit("工作", score: 7), s0Hit("比較", score: 7),
    s0Hit("碗", score: 7),
    s0Hit("我的專用字", score: 5, origin: .userDictionary),
  ]
  let result = YukibaS0Retention.preview(
    reading: s0Reading, candidates: hits, maximumPerSpan: 4
  )!
  #expect(result.candidates.map(\.text) == ["甲", "希望", "碗", "我的專用字"])
  #expect(result.userProtectedPromotions == 1)
  #expect(result.posEvidencePromotions == 1)
  #expect(result.suppressedByBudget == 2)
}

@Test("S0: a low-ranked protected candidate in baseline is never evicted")
func s0RetainsBaselinePersonalCandidate() {
  let hits = [
    s0Hit("甲", score: 10), s0Hit("乙", score: 9),
    s0Hit("丙", score: 8),
    s0Hit("我的用語", score: 7, origin: .userDictionary),
    s0Hit("碗", score: 6),
  ]
  let preview = YukibaS0Retention.preview(
    reading: s0Reading, candidates: hits, maximumPerSpan: 4, reservedSlots: 1
  )!
  #expect(preview.candidates.map(\.text) == ["甲", "乙", "丙", "我的用語"])
  #expect(preview.posEvidencePromotions == 0)
}

@Test("S0: low-score POS cannot evict high-score baseline including unknowns")
func s0NoUnconditionalPOSPromotion() {
  let hits = [s0Hit("工作", score: 20), s0Hit("希望", score: 19),
              s0Hit("新專名", score: 18), s0Hit("𠀀", score: 17), s0Hit("碗", score: -10)]
  let result = YukibaS0Retention.preview(reading: s0Reading, candidates: hits, maximumPerSpan: 4)!
  #expect(result.candidates == Array(hits.prefix(4)))
  #expect(result.posEvidencePromotions == 0)
}

@Test("S0: insufficient room for personal and unknown fallbacks refuses the preview")
func s0NecessaryCandidateConflictFailsClosed() {
  let hits = [s0Hit("專名甲", score: 2), s0Hit("𠀀", score: 1),
              s0Hit("私人詞", score: 0, origin: .userDictionary)]
  #expect(YukibaS0Retention.preview(reading: s0Reading, candidates: hits, maximumPerSpan: 2) == nil)
  #expect(YukibaS0Retention.preview(reading: s0Reading, candidates: hits,
                                  maximumPerSpan: 2, reservedSlots: 0) == nil)
}

@Test("S0: raw input budget rejects before unbounded sorting or deduplication")
func s0RawBudgetIsEnforced() {
  let hit = s0Hit("工作", score: 1)
  #expect(YukibaS0Retention.preview(reading: s0Reading,
    candidates: Array(repeating: hit, count: 256)) != nil)
  #expect(YukibaS0Retention.preview(reading: s0Reading,
    candidates: Array(repeating: hit, count: 257)) == nil)
}

@Test("S0: merged provenance remains explicitly uncertain")
func s0MergedOriginsDoNotClaimPersonalGuarantees() {
  let merged = s0Hit("工作", score: 1, origin: .legacyMerged)
  #expect(YukibaS0Retention.preview(reading: s0Reading, candidates: [merged])!
    .hasUnresolvedMergedOrigins)
  #expect(!YukibaS0Retention.preview(reading: s0Reading,
    candidates: [s0Hit("工作", score: 1)])!.hasUnresolvedMergedOrigins)
}

@Test("S0: deduplication cannot hide the personal protection of an existing surface")
func s0DuplicatePersonalSurfaceIsStillProtected() {
  let hits = [s0Hit("希望", score: 3), s0Hit("工作", score: 2),
              s0Hit("工作", score: 1, origin: .userDictionary),
              s0Hit("碗", score: 2)]
  let result = YukibaS0Retention.preview(reading: s0Reading, candidates: hits, maximumPerSpan: 2)!
  #expect(result.candidates.map(\.text) == ["希望", "工作"])
}

@Test("S0: seed groups have no duplicates, whitespace or non-Han surfaces")
func s0FullInventoryStructureAndReviewedCorrections() {
  var pairs = Set<String>()
  var surfaces = Set<String>()
  for (tag, words) in YukibaS0Lexicon.seedGroups {
    for part in words.split(separator: " ") {
      let word = String(part)
      #expect(word.unicodeScalars.allSatisfy { $0.properties.isIdeographic })
      #expect(pairs.insert(word + ":" + tag.rawValue).inserted)
      surfaces.insert(word)
    }
  }
  #expect(surfaces.count == YukibaS0Lexicon.wordCount)
  #expect(pairs.count == YukibaS0Lexicon.assignmentCount)
  #expect(YukibaS0Lexicon.surfaces == surfaces.sorted())
  #expect(!YukibaS0Lexicon.partsOfSpeech(for: "盤子").contains(.classifier))
  for word in ["塊錢", "有人", "沒人", "擇"] {
    #expect(YukibaS0Lexicon.partsOfSpeech(for: word).isEmpty)
  }
  for word in ["碗", "杯", "家"] {
    #expect(Set(YukibaS0Lexicon.partsOfSpeech(for: word)).isSuperset(of: [.noun, .classifier]))
  }
  for word in ["工作", "希望"] {
    #expect(Set(YukibaS0Lexicon.partsOfSpeech(for: word)).isSuperset(of: [.noun, .verb]))
  }
  #expect(Set(YukibaS0Lexicon.partsOfSpeech(for: "比較")).isSuperset(of: [.verb, .adverb]))
  for surface in surfaces {
    let tags = Set(YukibaS0Lexicon.partsOfSpeech(for: surface))
    if tags.contains(.temporal) { #expect(!tags.subtracting([.temporal]).isEmpty) }
    #expect(YukibaS0Lexicon.partsOfSpeech(for: surface).map(\.rawValue) == tags.map(\.rawValue).sorted())
  }
}

@Test("S0: missing personal candidate protection budget fails closed")
func s0RejectsOverflowOfProtectedOrigin() {
  let hits = [
    s0Hit("甲", score: 10), s0Hit("乙", score: 9),
    s0Hit("個人一", score: 8, origin: .userDictionary),
    s0Hit("個人二", score: 7, origin: .userDictionary),
    s0Hit("個人三", score: 6, origin: .userDictionary),
  ]
  #expect(YukibaS0Retention.preview(
    reading: s0Reading, candidates: hits, maximumPerSpan: 2
  ) == nil)
}

@Test("S0: explicit manual choice is not exposed to research candidate promotion")
func s0ManualChoiceBypassesPreview() {
  #expect(YukibaS0Retention.preview(
    reading: s0Reading, candidates: [s0Hit("晚", score: 0)],
    containsManualSelection: true
  ) == nil)
}

@Test("S0: an invalid or mismatched reading cannot enter a preview")
func s0ReadingMismatchIsRejected() {
  let bad = s0Hit("碗", score: 10, reading: ["ㄨㄢˋ"])
  let good = s0Hit("晚", score: 2)
  let preview = YukibaS0Retention.preview(
    reading: s0Reading, candidates: [bad, good]
  )!
  #expect(preview.candidates.map(\.text) == ["晚"])
  #expect(YukibaS0Retention.preview(
    reading: ["not-a-zhuyin"], candidates: [good]
  ) == nil)
}

@Test("S0: exact score ties are stable across replays and duplicates")
func s0TieBreakingAndDeDuplicationAreDeterministic() {
  let hits = [
    s0Hit("甲", score: 1), s0Hit("乙", score: 1),
    s0Hit("甲", score: 0), s0Hit("丙", score: 0),
  ]
  for _ in 0..<30 {
    let preview = YukibaS0Retention.preview(
      reading: s0Reading, candidates: hits, maximumPerSpan: 2, reservedSlots: 0
    )!
    #expect(preview.candidates.map(\.text) == ["甲", "乙"])
  }
}

@Test("S0: no class label is a whitelist for unknown or private candidates")
func s0UnknownWordMayRemainCandidate() {
  let hits = [s0Hit("新造專名", score: 10), s0Hit("晚", score: 9)]
  let preview = YukibaS0Retention.preview(
    reading: s0Reading, candidates: hits, maximumPerSpan: 2
  )!
  #expect(preview.candidates.map(\.text) == ["新造專名", "晚"])
}


@Test("S0: audited memory reservation does not manufacture a candidate or grow budget")
func s0MemoryReservationIsBounded() throws {
  let reading=["ㄨㄢˇ"]
  let hits = [
    try #require(YukibaLexicalHit(text: "晚", syllables: reading, score: 0, origin: .factory)),
    try #require(YukibaLexicalHit(text: "碗", syllables: reading, score: -20, origin: .factory)),
  ]
  let kept=try #require(YukibaS0Retention.preview(reading:reading,candidates:hits,
    maximumPerSpan:2,protectedMemorySurface:"碗"))
  #expect(kept.candidates.count==2)
  #expect(kept.candidates.contains{$0.text=="碗"})
  let absent=try #require(YukibaS0Retention.preview(reading:reading,candidates:hits,
    maximumPerSpan:2,protectedMemorySurface:"婉"))
  #expect(absent.candidates==kept.candidates)
  #expect(YukibaS0Retention.preview(reading:reading,candidates:hits,
    maximumPerSpan:1,reservedSlots:1,protectedMemorySurface:"碗")==nil)
}
