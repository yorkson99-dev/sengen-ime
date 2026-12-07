// 川源輸入法｜雪牙 S1：保留與計分共用的獨立、唯讀候選格入口。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Crucial: inspect the RAW supplier hits before R1's 12-per-span clipping.
// Cannot resurrect candidates that the upstream LXFacade never supplied.
// No personal-data logging, disk access or B0 gold evaluation.

public struct YukibaS1Target: Sendable, Equatable {
  public let start: Int
  public let end: Int
  public let text: String

  public init?(start: Int, end: Int, text: String) {
    guard start >= 0, end > start, !text.isEmpty else { return nil }
    self.start = start
    self.end = end
    self.text = text
  }
}

public enum YukibaS1TargetStatus: String, Sendable, Equatable {
  case retained
  case prunedAfterSupply
  case wrongReading
  case notSupplied
  case invalidTarget
  case preparationRejected
}

public enum YukibaS1PreparationFailure: String, Sendable, Equatable {
  case none
  case manualSelection
  case unsupportedLength
  case spanLimit
  case globalLimit
  case invalidLattice
  case targetLimit
  case nativeRetentionBudget
}

public struct YukibaS1PreparationMetrics: Sendable, Equatable {
  public let spansQueried: Int
  public let candidatesSupplied: Int
  public let candidatesRetained: Int
  public let candidatesSuppressed: Int
  public let posPromotions: Int
  public let scoreEvidencePromotions: Int
  public let explicitPersonalPromotions: Int
  public let uncertainMergedSpans: Int
}

public struct YukibaS1Preparation: Sendable, Equatable {
  /// Audit identity stays in memory, never in scalar diagnostics.
  let auditedTargets: [YukibaS1Target]
  /// May hold private candidate text IN MEMORY, never write into diagnostics.
  public let lattice: YukibaCandidateLattice?
  public let failure: YukibaS1PreparationFailure
  public let metrics: YukibaS1PreparationMetrics
  /// Parallel to caller-supplied synthetic/audit targets; no target strings.
  public let targetStatuses: [YukibaS1TargetStatus]
  /// True only if the supplied target segments are an ordered, contiguous,
  /// complete path covering all input syllables. Alternative targets in one
  /// position are not themselves a complete path.
  public let targetSegmentsFormCompletePath: Bool
  public var targetPathReachable: Bool? {
    targetStatuses.isEmpty ? nil : (
      failure == .none && targetSegmentsFormCompletePath &&
      targetStatuses.allSatisfy { $0 == .retained }
    )
  }
}

public enum YukibaS1LatticeBuilder {
  /// S1 is an independent research alternative to the unchanged R1 build.
  /// All ceilings are inherited from the existing R1 research contract and
  /// S0 preview. They are NOT final product performance budgets.
  public static let maximumNativeInputSyllables = 32

  public static func prepare(
    input: YukibaReadingInput,
    decoder: YukibaS1Decoder? = nil,
    targets: [YukibaS1Target] = [],
    allowVerifiedPersonalMemory: Bool = false,
    precedingContext: String? = nil,
    protectedMemorySurface: ((Int, Int) -> String?)? = nil,
    lookupSpan: (Int, Int, [String]) -> [YukibaLexicalHit]
  ) -> YukibaS1Preparation {
    var queried = 0, supplied = 0, suppressed = 0, tagged = 0
    var evidencePromotions = 0, personal = 0, uncertain = 0
    let auditTargets = targets.count <= YukibaR1LatticeBuilder.maximumTotalEdges ? targets : []
    var sourceSeen = Array(repeating: false, count: auditTargets.count)
    var wrongReading = Array(repeating: false, count: auditTargets.count)
    var retainedSeen = Array(repeating: false, count: auditTargets.count)
    let n = input.syllables.count
    var nextTargetStart = 0
    var targetPathIsContiguous = !auditTargets.isEmpty
    for target in auditTargets {
      if target.start != nextTargetStart || target.end > n {
        targetPathIsContiguous = false
      }
      nextTargetStart = target.end
    }
    targetPathIsContiguous = targetPathIsContiguous && nextTargetStart == n

    func output(
      _ failure: YukibaS1PreparationFailure,
      lattice: YukibaCandidateLattice? = nil
    ) -> YukibaS1Preparation {
      let statuses: [YukibaS1TargetStatus]
      if failure != .none {
        statuses = Array(repeating: .preparationRejected, count: auditTargets.count)
      } else {
        statuses = auditTargets.enumerated().map { position, target in
          guard target.end <= n else { return .invalidTarget }
          if retainedSeen[position] { return .retained }
          if sourceSeen[position] { return .prunedAfterSupply }
          if wrongReading[position] { return .wrongReading }
          return .notSupplied
        }
      }
      return YukibaS1Preparation(
        auditedTargets: auditTargets,
        lattice: lattice, failure: failure,
        metrics: YukibaS1PreparationMetrics(
          spansQueried: queried,
          candidatesSupplied: supplied,
          candidatesRetained: lattice?.edges.count ?? 0,
          candidatesSuppressed: suppressed,
          posPromotions: tagged,
          scoreEvidencePromotions: evidencePromotions,
          explicitPersonalPromotions: personal,
          uncertainMergedSpans: uncertain
        ),
        targetStatuses: statuses,
        targetSegmentsFormCompletePath: targetPathIsContiguous
      )
    }

    guard !input.containsManualSelection else { return output(.manualSelection) }
    guard targets.count == auditTargets.count else { return output(.targetLimit) }
    let maximumLength = decoder?.nativeUnified == true ? maximumNativeInputSyllables : YukibaR1LatticeBuilder.maximumInputSyllables
    guard (1...maximumLength).contains(n)
    else { return output(.unsupportedLength) }

    // Native mode snapshots the source exactly once before retention. The
    // forward/backward Boolean reachability passes do not score or select a
    // path. They exclude neighbors which cannot belong to a complete route.
    struct NativeSpan: Hashable { let start: Int; let end: Int }
    var raw = [NativeSpan: [YukibaLexicalHit]]()
    var leftWords = Array(repeating: [String](), count: n + 1)
    var rightWords = Array(repeating: [String](), count: n + 1)
    var nativeEvaluations = 0, nativePromotions = 0
    if decoder?.nativeUnified == true {
      var rawCount = 0
      for start in 0..<n {
        for end in (start + 1)...min(n, start + YukibaR1LatticeBuilder.maximumSpan) {
          let reading = Array(input.syllables[start..<end])
          let hits = lookupSpan(start, end, reading)
          guard hits.count <= YukibaS0Retention.maximumSuppliedCandidates,
            rawCount <= 4096 - hits.count else { return output(.nativeRetentionBudget) }
          guard hits.allSatisfy({ $0.origin == .factory || $0.origin == .moeConcised ||
            $0.origin == .supplemental || (allowVerifiedPersonalMemory && $0.origin == .userDictionary) }) else { return output(.invalidLattice) }
          rawCount += hits.count
          raw[.init(start: start, end: end)] = hits
        }
      }
      func best(_ start: Int, _ end: Int) -> YukibaLexicalHit? {
        let reading = Array(input.syllables[start..<end])
        return raw[.init(start: start, end: end)]?.enumerated().filter {
          $0.element.syllables == reading
        }.sorted {
          $0.element.score == $1.element.score ? $0.offset < $1.offset :
            $0.element.score > $1.element.score
        }.first?.element
      }
      var forward = Array(repeating: false, count: n + 1)
      var backward = forward
      forward[0] = true; backward[n] = true
      for start in 0..<n where forward[start] {
        for end in (start + 1)...min(n, start + YukibaR1LatticeBuilder.maximumSpan)
          where best(start, end) != nil { forward[end] = true }
      }
      guard forward[n] else { return output(.invalidLattice) }
      for start in (0..<n).reversed() {
        for end in (start + 1)...min(n, start + YukibaR1LatticeBuilder.maximumSpan)
          where backward[end] && best(start, end) != nil { backward[start] = true }
      }
      // Retain two distinct lexical witnesses per boundary, drawn from
      // different possible spans. No full-path winner is needed.
      var left = Array(repeating: [YukibaLexicalHit](), count: n + 1)
      var right = left
      for start in 0..<n where forward[start] {
        for end in (start + 1)...min(n, start + YukibaR1LatticeBuilder.maximumSpan)
          where backward[end] {
          if let hit = best(start, end) {
            left[end].append(hit); right[start].append(hit)
          }
        }
      }
      func sample(_ hits: [YukibaLexicalHit]) -> [String] {
        var seen = Set<String>()
        return Array(hits.enumerated().sorted {
          $0.element.score == $1.element.score ? $0.offset < $1.offset :
            $0.element.score > $1.element.score
        }.map { $0.element.text }.filter { seen.insert($0).inserted }.prefix(2))
      }
      leftWords = left.map(sample); rightWords = right.map(sample)
      leftWords[0] = [String((precedingContext ?? "").unicodeScalars.suffix(2))]; rightWords[n] = [""]
    }

    var edges = [YukibaCandidateEdge]()
    edges.reserveCapacity(64)
    var reachable = Array(repeating: false, count: n + 1)
    reachable[0] = true
    for start in input.syllables.indices {
      let limit = Swift.min(n, start + YukibaR1LatticeBuilder.maximumSpan)
      for end in (start + 1)...limit {
        let reading = Array(input.syllables[start..<end])
        let hits = decoder?.nativeUnified == true
          ? (raw[.init(start: start, end: end)] ?? []) : lookupSpan(start, end, reading)
        queried += 1
        guard hits.count <= YukibaS0Retention.maximumSuppliedCandidates
        else { return output(.spanLimit) }
        supplied += hits.count
        for (i, target) in auditTargets.enumerated()
          where target.start == start && target.end == end {
          for hit in hits where hit.text == target.text {
            if hit.syllables == reading {
              sourceSeen[i] = true
            } else {
              wrongReading[i] = true
            }
          }
        }
        let memorySurface = decoder?.nativeUnified == true ? protectedMemorySurface?(start,end) : nil
        guard let preview = YukibaS0Retention.preview(
          reading: reading, candidates: hits, protectedMemorySurface: memorySurface
        ) else { return output(.spanLimit) }
        // Memory promotions share the existing global native promotion budget.
        guard nativePromotions + preview.memoryProtectedPromotions <= 16 else { return output(.spanLimit) }
        nativePromotions += preview.memoryProtectedPromotions
        suppressed += preview.suppressedByBudget
        tagged += preview.posEvidencePromotions
        personal += preview.userProtectedPromotions
        if preview.hasUnresolvedMergedOrigins { uncertain += 1 }

        // The S0 preview protects the original top candidate, untagged
        // fallbacks and explicitly supplied personal words. S1 may use only
        // its remaining bounded optional slots for candidates that could
        // genuinely overcome a baseline lexical margin under the SAME
        // signed language model later used by the decoder.
        var keptHits = preview.candidates
        let remainingSlots = max(0, YukibaS0Retention.maximumReservedSlots -
          preview.userProtectedPromotions - preview.posEvidencePromotions - preview.memoryProtectedPromotions)
        var spanEvidencePromotions = 0
        if let decoder, decoder.nativeUnified {
          let contexts = leftWords[start].flatMap { a in rightWords[end].map { (a, $0) } }
          if remainingSlots > 0, !contexts.isEmpty,
            keptHits.count == YukibaR1LatticeBuilder.maximumPerSpan,
            nativePromotions < 16 {
            let ranked = hits.enumerated().filter { $0.element.syllables == reading }.sorted {
              $0.element.score == $1.element.score ? $0.offset < $1.offset :
                $0.element.score > $1.element.score
            }
            var seen = Set<String>()
            let unique = ranked.filter { seen.insert($0.element.text).inserted }.map { $0.element }
            let baseline = Set(unique.prefix(YukibaR1LatticeBuilder.maximumPerSpan).map(\.text))
            let existing = Set(keptHits.map(\.text))
            // Unknown POS is not evidence of correctness. Preserve the
            // strongest unknown representative, all explicit personal
            // surfaces, lexical leader and S0 promotions. Other unknowns
            // may compete on the SAME bounded context evidence.
            var protected = existing.subtracting(baseline)
            if let memorySurface { protected.insert(memorySurface) }
            protected.formUnion(unique.filter{$0.origin == .userDictionary}.map(\.text))
            if let top = unique.first { protected.insert(top.text) }
            if let unknown=keptHits.first(where:{YukibaS0Lexicon.partsOfSpeech(for:$0.text).isEmpty}) {
              protected.insert(unknown.text)
            }
            let eligible = unique.filter { !existing.contains($0.text) }
            if !eligible.isEmpty && keptHits.contains(where: { !protected.contains($0.text) }) {
              var scores = [String: Double]()
              func potential(_ hit: YukibaLexicalHit) -> Double? {
                if let score = scores[hit.text] { return score }
                var best: Double?
                for (left, right) in contexts {
                  guard nativeEvaluations < 2048 else { return nil }
                  nativeEvaluations += 1
                  guard let evidence = decoder.nativeRetentionEvidence(
                    left: left, word: hit.text, right: right,leftIsExternal:start==0) else { return nil }
                  let score = decoder.lexicalContribution(for: hit.score) + evidence
                  guard score.isFinite else { return nil }
                  best = max(best ?? score, score)
                }
                scores[hit.text] = best
                return best
              }
              // Score eligible victims first, so exhausting the exploration
              // budget cannot strand completed proposals without a comparator.
              for hit in keptHits where !protected.contains(hit.text) {
                if potential(hit)==nil {break}
              }
              var proposals = [(Int, YukibaLexicalHit, Double)]()
              // Optional retention evidence must not discard an otherwise
              // complete lattice when its exploration budget is exhausted.
              for (rank, hit) in eligible.enumerated() {
                guard let score = potential(hit) else { break }
                proposals.append((rank, hit, score))
              }
              proposals.sort { $0.2 == $1.2 ? $0.0 < $1.0 : $0.2 > $1.2 }
              for (_, candidate, score) in proposals
                where spanEvidencePromotions < remainingSlots && nativePromotions < 16 {
                var victim: Int?
                var worst = score - 0.1
                for i in keptHits.indices where !protected.contains(keptHits[i].text) {
                  let item = keptHits[i]
                  let labels = Set(keptHits.enumerated().filter { $0.offset != i }
                    .flatMap { YukibaS0Lexicon.partsOfSpeech(for: $0.element.text) })
                    .union(YukibaS0Lexicon.partsOfSpeech(for: candidate.text))
                  guard Set(YukibaS0Lexicon.partsOfSpeech(for: item.text)).isSubset(of: labels)
                  else { continue }
                  guard let value = potential(item) else { continue }
                  if value < worst { worst = value; victim = i }
                }
                if let i = victim {
                  keptHits[i] = candidate
                  protected.insert(candidate.text)
                  spanEvidencePromotions += 1; evidencePromotions += 1; nativePromotions += 1
                }
              }
            }
          }
        } else if let decoder, remainingSlots > 0, start > 0, reachable[start] {
          let predecessors = Array(Set(edges.filter {
            $0.end == start && reachable[$0.start]
          }.map(\.text))).sorted()
          if !predecessors.isEmpty {
            let ranked = hits.enumerated().filter {
              $0.element.syllables == reading && $0.element.score.isFinite
            }.sorted {
              if $0.element.score == $1.element.score {
                return $0.offset < $1.offset
              }
              return $0.element.score > $1.element.score
            }
            var seen = Set<String>()
            var unique = [YukibaLexicalHit]()
            for item in ranked where seen.insert(item.element.text).inserted {
              unique.append(item.element)
            }
            let originallyKept = Set(keptHits.map(\.text))
            let protectedSurfaces = Set(hits.filter {
              $0.syllables == reading && $0.origin == .userDictionary
            }.map(\.text))
            var mandatory = protectedSurfaces
            if let top = keptHits.first { mandatory.insert(top.text) }
            for hit in keptHits where YukibaS0Lexicon.partsOfSpeech(for: hit.text).isEmpty {
              mandatory.insert(hit.text)
            }
            // Positive-support candidates are evaluated from reachable
            // predecessor EDGES, not guessed unigram lookahead. They are
            // sorted by optimistic potential, with stable source tie order.
            let proposals = unique.enumerated().compactMap {
              (rank, hit) -> (Int, YukibaLexicalHit, Double)? in
              guard !originallyKept.contains(hit.text) else { return nil }
              let bound = decoder.positiveRetentionEvidence(
                for: hit.text, reachablePreviousWords: predecessors
              )
              let potential = decoder.lexicalContribution(for: hit.score) + bound
              guard bound > 0 && potential.isFinite else { return nil }
              return (rank, hit, potential)
            }.sorted {
              if $0.2 == $1.2 { return $0.0 < $1.0 }
              return $0.2 > $1.2
            }
            for proposal in proposals where spanEvidencePromotions < remainingSlots {
              let entry = proposal.1
              let boundScore = proposal.2
              // Prevent eviction of the original top, a known user surface,
              // or any untagged/rare fallback. Also preserve POS coverage
              // already supplied by the S0 selection.
              let victimIndex = keptHits.indices.reversed().first { idx in
                let victim = keptHits[idx]
                guard !mandatory.contains(victim.text),
                  decoder.lexicalContribution(for: victim.score) < boundScore else { return false }
                let otherLabels = Set(keptHits.enumerated()
                  .filter { $0.offset != idx }
                  .flatMap { YukibaS0Lexicon.partsOfSpeech(for: $0.element.text) })
                  .union(YukibaS0Lexicon.partsOfSpeech(for: entry.text))
                return Set(YukibaS0Lexicon.partsOfSpeech(for: victim.text))
                  .isSubset(of: otherLabels)
              }
              guard let victimIndex else { continue }
              keptHits.remove(at: victimIndex)
              keptHits.append(entry)
              // A later, weaker upper bound must not evict an earlier promotion.
              mandatory.insert(entry.text)
              evidencePromotions += 1
              spanEvidencePromotions += 1
            }
          }
        }

        // R1's ordering and ID creation are applied after bounded S0/S1
        // retention, so lexical scores and original source identities remain
        // unchanged. This DOES NOT touch the original R1 builder or R2 DP.
        guard let selected = YukibaR1LatticeBuilder.selectedEdges(
          start: start, end: end, reading: reading,
          hits: keptHits
        ) else { return output(.invalidLattice) }
        for (i, target) in auditTargets.enumerated()
          where target.start == start && target.end == end {
          if selected.contains(where: { $0.text == target.text }) {
            retainedSeen[i] = true
          }
        }
        edges.append(contentsOf: selected)
        if reachable[start] && !selected.isEmpty { reachable[end] = true }
        guard edges.count <= YukibaR1LatticeBuilder.maximumTotalEdges
        else { return output(.globalLimit) }
      }
    }
    guard let lattice = YukibaCandidateLattice(input: input, edges: edges)
    else { return output(.invalidLattice) }
    return output(.none, lattice: lattice)
  }
}

/// A target is classified without publishing its word or readings. A
/// supplied-and-retained target that loses the decoder is distinct from
/// a never-supplied or pruned target. This is NOT a B0 evaluation harness.
public enum YukibaS1TargetOutcome: String, Sendable, Equatable {
  case chosen
  case retainedButLost
  case sourceMissing
  case readingMismatch
  case pruned
  case invalid
  case decoderAbstained
}

public enum YukibaS1Reachability {
  public static func classify(
    preparation: YukibaS1Preparation,
    targetIndex: Int,
    expectedPath: [YukibaS1Target],
    analysis: YukibaS1Analysis?
  ) -> YukibaS1TargetOutcome {
    guard preparation.failure == .none,
      expectedPath == preparation.auditedTargets,
      targetIndex >= 0 && targetIndex < preparation.targetStatuses.count,
      targetIndex < expectedPath.count, let lattice = preparation.lattice
    else { return .decoderAbstained }

    switch preparation.targetStatuses[targetIndex] {
    case .notSupplied: return .sourceMissing
    case .wrongReading: return .readingMismatch
    case .prunedAfterSupply: return .pruned
    case .invalidTarget: return .invalid
    case .preparationRejected: return .decoderAbstained
    case .retained: break
    }
    guard let analysis, analysis.path.isComplete(on: lattice) else { return .decoderAbstained }
    // Reconstruct chosen spans using actual ordered decoded edge IDs.
    let byID = Dictionary(uniqueKeysWithValues: lattice.edges.map { ($0.id, $0) })
    let matches = analysis.path.edgeIDs.compactMap { byID[$0] }.contains { edge in
      let target = expectedPath[targetIndex]
      return edge.start == target.start && edge.end == target.end &&
        edge.text == target.text
    }
    return matches ? .chosen : .retainedButLost
  }
}
