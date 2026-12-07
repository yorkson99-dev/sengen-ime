import Dispatch
// 川源輸入法｜雪牙 R3：僅記憶體內的尾端增量候選快取與純數值診斷。
// SPDX-License-Identifier: MulanPSL-2.0
//
// This stays in the detached platform-contract research package. There is no
// InputMethodKit connection, persistence, logging, model, timer or P1 write.

/// All diagnostic values are numeric or fixed category labels.
/// No Zhuyin, candidate text, user vocabulary or source document is retained.
public enum YukibaR3Fallback: String, Sendable, Equatable {
  case none
  case homaOnly
  case manualSelection
  case cursorNotAtEnd
  case staleGeneration
  case emptyOrTooLong
  case latticeUnavailable
  case noCompletePath
}

public enum YukibaR3Build: String, Sendable, Equatable {
  case none
  case full
  case incremental
}

/// R6: new direct-edge reuse is opt-in for detached comparative research.
/// Keep the proven R3 implementation as default until real Mac benchmarks
/// and same-lattice regression tests justify changing it.
public enum YukibaR3IncrementalStrategy: Sendable, Equatable {
  case legacyRebuild
  case directEdgeReuse
}

public enum YukibaR3Invalidation: String, Sendable, Equatable {
  case none
  case firstBuild
  case lexiconChanged
  case unsupportedEdit
  case skippedGeneration
}

public struct YukibaR3Metrics: Sendable, Equatable {
  public let build: YukibaR3Build
  public let invalidation: YukibaR3Invalidation
  public let fallback: YukibaR3Fallback
  public let candidateCount: Int
  public let queriedSpanCount: Int
  public let reusedSpanCount: Int
  /// Furthest boundary reachable from 0 when the final boundary cannot be
  /// reached. This is a numeric location, NOT a quoted fragment.
  public let firstUncoveredBoundary: Int?
  public let elapsedMicroseconds: UInt64
}

/// R7 numerical-only research audit: equal includes every validated candidate
/// edge, its ID, source, score and order, not merely the winning decoded path.
/// Never print or export the underlying lattice or personal text.
public enum YukibaR7SnapshotComparison: String, Sendable, Equatable {
  case equal
  case different
  case bothUnavailable
}

public struct YukibaR3Result: Sendable, Equatable {
  public let route: YukibaR0Route
  /// An in-memory research proposal only. Never write to an input client.
  public let proposal: YukibaDecodedPath?
  public let metrics: YukibaR3Metrics
}

/// One session per independent composition. Do not share or persist caches.
///
/// The host MUST advance lexiconRevision whenever any dictionary content,
/// personal entry, override weight, settings or MOE generation changes.
/// If a trustworthy combined revision is unavailable, create a new session
/// per request (full rebuild) instead of passing a guessed stable revision.
public struct YukibaR3Session {
  private struct Cache {
    let input: YukibaReadingInput
    let cursor: Int
    let lexiconRevision: UInt64
    let lattice: YukibaCandidateLattice
  }

  private var cached: Cache?

  public init() {}

  /// Compare internal in-memory candidate lattices without disclosing any
  /// word, reading, candidate ID or source text. For detached research only.
  public func compareCachedLattice(to other: Self) -> YukibaR7SnapshotComparison {
    switch (cached?.lattice, other.cached?.lattice) {
    case (nil, nil): return .bothUnavailable
    case (let lhs?, let rhs?): return lhs == rhs ? .equal : .different
    default: return .different
    }
  }

  /// Explicit invalidation on composition commit/cancel, source change, or
  /// window focus loss. Drops previously retained private in-memory text.
  public mutating func reset() {
    cached = nil
  }

  /// libdispatch uptime is monotonic and works before macOS 13;
  /// avoids silently raising the platform-contract package deployment target.
  private static func elapsedMicroseconds(start: UInt64) -> UInt64 {
    let now = DispatchTime.now().uptimeNanoseconds
    guard now >= start else { return 0 }
    return (now - start) / 1_000
  }

  /// Return a first unreachable *boundary* only if no complete path exists.
  private static func uncoveredBoundary(
    in lattice: YukibaCandidateLattice
  ) -> Int? {
    let count = lattice.input.syllables.count
    guard count > 0 else { return 0 }
    var reachable = Array(repeating: false, count: count + 1)
    reachable[0] = true
    // The graph is acyclic because edge.end > edge.start.
    for position in 0..<count where reachable[position] {
      for edge in lattice.edges where edge.start == position {
        reachable[edge.end] = true
      }
    }
    guard !reachable[count] else { return nil }
    return (0..<count).last(where: { reachable[$0] }) ?? 0
  }

  /// Only an exact one-syllable append/delete at the *end* may reuse spans.
  /// Reused spans are context-independent existing LXFacade lexical lookups,
  /// never cached P1 learning or decoded sentence scores.
  private static func canReuse(
    previous: Cache, next: YukibaReadingInput, cursor: Int, revision: UInt64
  ) -> Bool {
    let old = previous.input.syllables
    let fresh = next.syllables
    guard previous.lexiconRevision == revision,
      previous.cursor == old.count, cursor == fresh.count,
      !previous.input.containsManualSelection, !next.containsManualSelection,
      previous.input.generation < UInt64.max,
      next.generation == previous.input.generation + 1
    else { return false }
    if fresh.count == old.count + 1 {
      return Array(fresh.dropLast()) == old
    }
    if old.count == fresh.count + 1 {
      return Array(old.dropLast()) == fresh
    }
    return false
  }

  /// In-memory offline shadow evaluation. In default Homa mode this function
  /// performs ZERO lookups and clears any old cached candidate strings.
  ///
  /// cursorSyllableOffset is an index in the phonetic composition, NOT UTF-16.
  /// It must equal input.syllables.count to permit terminal incremental reuse.
  /// A lookup may read a personal lexicon; never log or serialize its results.
  public mutating func inspect(
    input: YukibaReadingInput,
    cursorSyllableOffset: Int,
    lexiconRevision: UInt64,
    mode: YukibaR0Mode = .homaOnly,
    strategy: YukibaR3IncrementalStrategy = .legacyRebuild,
    lookup: ([String]) -> [YukibaLexicalHit]
  ) -> YukibaR3Result {
    let start = DispatchTime.now().uptimeNanoseconds
    func result(
      _ fallback: YukibaR3Fallback,
      build: YukibaR3Build = .none,
      invalidation: YukibaR3Invalidation = .none,
      lattice: YukibaCandidateLattice? = nil,
      queried: Int = 0,
      reused: Int = 0,
      proposal: YukibaDecodedPath? = nil
    ) -> YukibaR3Result {
      YukibaR3Result(
        route: fallback == .none ? .shadowEligible : .homa,
        proposal: fallback == .none ? proposal : nil,
        metrics: YukibaR3Metrics(
          build: build,
          invalidation: invalidation,
          fallback: fallback,
          candidateCount: lattice?.edges.count ?? 0,
          queriedSpanCount: queried,
          reusedSpanCount: reused,
          firstUncoveredBoundary: lattice.flatMap {
            Self.uncoveredBoundary(in: $0)
          },
          elapsedMicroseconds: Self.elapsedMicroseconds(start: start)
        )
      )
    }

    guard mode == .experimentalShadow else {
      reset()
      return result(.homaOnly)
    }
    guard !input.containsManualSelection else {
      reset()
      return result(.manualSelection)
    }
    guard cursorSyllableOffset == input.syllables.count else {
      reset()
      return result(.cursorNotAtEnd)
    }
    guard (1...YukibaR1LatticeBuilder.maximumInputSyllables)
      .contains(input.syllables.count) else {
      reset()
      return result(.emptyOrTooLong)
    }
    // A stale worker result must not change the newer valid cache.
    if let previous = cached, input.generation <= previous.input.generation {
      return result(.staleGeneration)
    }

    let old = cached
    let incremental = old.map {
      Self.canReuse(
        previous: $0, next: input,
        cursor: cursorSyllableOffset, revision: lexiconRevision
      )
    } ?? false

    let invalidation: YukibaR3Invalidation
    if old == nil {
      invalidation = .firstBuild
    } else if old!.lexiconRevision != lexiconRevision {
      invalidation = .lexiconChanged
    } else if old!.input.generation < UInt64.max &&
      input.generation != old!.input.generation + 1 {
      invalidation = .skippedGeneration
    } else {
      invalidation = incremental ? .none : .unsupportedEdit
    }

    var queried = 0
    var reused = 0
    let lattice: YukibaCandidateLattice?
    if incremental, strategy == .directEdgeReuse, let old {
      // Reuse R1's already validated and sorted edges directly, including
      // negative spans. No reconstructed hit dictionary or repeated sort.
      // This path is research-only and explicitly opt-in for R6 A/B.
      let delta = YukibaR6DirectReuse.build(
        input: input, previous: old.lattice, lookupNew: lookup
      )
      if let delta {
        queried = delta.queriedSpanCount
        reused = delta.reusedSpanCount
        lattice = delta.lattice
      } else {
        lattice = nil  // Any invariant mismatch fails closed to Homa.
      }
    } else {
      // Preserve R3 as the reference: reconstruct validated hits and let R1
      // rerun its full ordering/limit checks. Not yet removed.
      struct Span: Hashable {
        let start: Int
        let end: Int
      }
      var retained = [Span: [YukibaLexicalHit]]()
      if incremental, let old {
        for edge in old.lattice.edges {
          let key = Span(start: edge.start, end: edge.end)
          guard let hit = YukibaLexicalHit(
            text: edge.text, syllables: edge.syllables,
            score: edge.lexicalScore, origin: edge.origin
          ) else { continue }
          retained[key, default: []].append(hit)
        }
      }

      lattice = YukibaR1LatticeBuilder.build(input: input) {
        (left: Int, right: Int, keys: [String]) -> [YukibaLexicalHit] in
        if incremental, let old, right <= old.input.syllables.count {
          reused += 1
          return retained[Span(start: left, end: right)] ?? []
        }
        queried += 1
        return lookup(keys)
      }
    }
    guard let lattice else {
      reset()
      return result(
        .latticeUnavailable, build: incremental ? .incremental : .full,
        invalidation: invalidation, queried: queried, reused: reused
      )
    }

    cached = Cache(
      input: input, cursor: cursorSyllableOffset,
      lexiconRevision: lexiconRevision, lattice: lattice
    )
    let inspected = YukibaR2Shadow.inspect(
      lattice: lattice, mode: .experimentalShadow
    )
    guard inspected.route == .shadowEligible,
      let proposal = inspected.proposal else {
      return result(
        .noCompletePath, build: incremental ? .incremental : .full,
        invalidation: invalidation, lattice: lattice,
        queried: queried, reused: reused
      )
    }
    return result(
      .none, build: incremental ? .incremental : .full,
      invalidation: invalidation, lattice: lattice,
      queried: queried, reused: reused, proposal: proposal
    )
  }
}
