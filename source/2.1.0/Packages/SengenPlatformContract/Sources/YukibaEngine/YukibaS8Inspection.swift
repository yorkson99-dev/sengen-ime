// SPDX-License-Identifier: MulanPSL-2.0
// S8.1: one bounded, source-audited snapshot for offline comparison.
// No input-client writes, model loading, asynchronous work or P1 changes.

public struct YukibaS8Inspection: Sendable {
  public let baseline: YukibaDecodedPath
  public let baselineLattice: YukibaCandidateLattice
  public let retainedBaseline: YukibaDecodedPath
  public let lattice: YukibaCandidateLattice
  public let retention: YukibaS1PreparationMetrics
  public let rescue: YukibaS8RescueMetrics
  public let target: YukibaS8TargetDiagnostic?
  public let syntaxSemantic: YukibaS1Analysis?
  public let glyph: YukibaS7DualAnalysis?
  public let agreement: YukibaS8Agreement
  public let protectedOrUnresolved: Bool
}

public enum YukibaS8Inspector {
  /// All raw hits are captured once per span and shared by R1 and S0/S1.
  /// A nil supply is a failed audit, never an empty successful lookup.
  /// This is a comparison, not permission to apply a path to the IME.
  public static func inspect(
    input: YukibaReadingInput, mode: YukibaR0Mode = .homaOnly,
    syntaxSemantic: YukibaS1Decoder? = nil,
    glyph: YukibaS7DualDecoder? = nil,
    diagnosticTarget: String? = nil,
    classifierRuleLed: Bool = false,
    shouldContinue: () -> Bool = { true },
    lookup: ([String]) -> [YukibaLexicalHit]?
  ) -> YukibaS8Inspection? {
    guard shouldContinue(), mode == .experimentalShadow, !input.containsManualSelection,
      (1...YukibaR1LatticeBuilder.maximumInputSyllables).contains(input.syllables.count)
    else { return nil }
    typealias Span = YukibaS8Rescue.Span
    var raw = [Span: [YukibaLexicalHit]]()
    var protectedOrUnresolved = false
    for start in input.syllables.indices {
      let limit = min(input.syllables.count, start + YukibaR1LatticeBuilder.maximumSpan)
      for end in (start+1)...limit {
        let reading = Array(input.syllables[start..<end])
        guard shouldContinue(), let hits = lookup(reading),
          hits.count <= YukibaS0Retention.maximumSuppliedCandidates,
          hits.allSatisfy({ $0.syllables == reading }) else { return nil }
        raw[Span(start:start,end:end)] = hits
        protectedOrUnresolved = protectedOrUnresolved || hits.contains {
          $0.origin == .userDictionary || $0.origin == .legacyMerged
        }
      }
    }
    guard shouldContinue(), let baseLattice = YukibaR1LatticeBuilder.build(input:input,lookupSpan:{ start,end,_ in
      raw[Span(start:start,end:end)] ?? []
    }), let base = YukibaR2Decoder().decode(baseLattice) else { return nil }
    guard shouldContinue() else { return nil }
    let prepared = YukibaS1LatticeBuilder.prepare(input:input,decoder:protectedOrUnresolved ? nil : syntaxSemantic) { start,end,_ in
      raw[Span(start:start,end:end)] ?? []
    }
    guard shouldContinue(), prepared.failure == .none, let lattice=prepared.lattice,
      let retainedBase=YukibaR2Decoder().decode(lattice) else { return nil }
    // Preserve the original full baseline path even if retention changed
    // edge IDs: compare actual reading spans, text, and lexical scores.
    let baseByID=Dictionary(uniqueKeysWithValues:baseLattice.edges.map{($0.id,$0)})
    guard base.edgeIDs.allSatisfy({ id in
      guard let edge=baseByID[id] else { return false }
      return lattice.edges.contains {
        $0.start==edge.start && $0.end==edge.end && $0.syllables==edge.syllables &&
          $0.text==edge.text && $0.lexicalScore==edge.lexicalScore
      }
    }) else { return nil }
    // Raw protected/unknown candidates can be outside the clipped lattice.
    // Do not infer safety just because such an edge was pruned.
    guard shouldContinue() else { return nil }
    let rescued: (YukibaCandidateLattice,YukibaS8RescueMetrics)
    let classifierRules = classifierRuleLed ? syntaxSemantic : nil
    if !protectedOrUnresolved, glyph != nil || (classifierRules?.classifierRetentionBonus ?? 0) > 0 {
      rescued=YukibaS8Rescue.apply(baseLattice:baseLattice,base:base,retained:lattice,
        retainedBase:retainedBase,raw:raw,decoder:glyph,
        classifierRules:classifierRules,shouldContinue:shouldContinue)
    } else { rescued=(lattice,.zero) }
    let final=rescued.0
    // Retention can reorder edge IDs; reconstruct the lexical path on the final grid.
    guard shouldContinue(), let finalBaseline=YukibaR2Decoder().decode(final), shouldContinue() else { return nil }
    let rules=protectedOrUnresolved ? nil : syntaxSemantic?.analyze(final)
    guard shouldContinue() else { return nil }
    let glyphAnalysis=protectedOrUnresolved ? nil : glyph?.analyze(final)
    guard shouldContinue() else { return nil }
    let strict=YukibaS8Coordinator.compare(lattice:final,baseline:finalBaseline,
      protectedRaw:protectedOrUnresolved,ruleDecoder:syntaxSemantic,glyphDecoder:glyph,
      rules:rules,glyph:glyphAnalysis)
    guard shouldContinue() else { return nil }
    let agreement = classifierRuleLed && strict.proposal == nil && !rescued.1.budgetFallback
      ? YukibaS87RuleSelection.compare(lattice:final,baseline:finalBaseline,
          protectedRaw:protectedOrUnresolved,ruleDecoder:syntaxSemantic,
          glyphDecoder:glyph,rules:rules,glyph:glyphAnalysis,otherwise:strict)
      : strict
    guard shouldContinue() else { return nil }
    let target=diagnosticTarget.map { text in
      YukibaS8TargetDiagnostic.inspect(text:text,input:input,raw:raw,
        baseline:baseLattice,retained:final,rules:rules?.path,glyph:glyphAnalysis?.path,
        proposal:agreement.proposal)
    }
    guard shouldContinue() else { return nil }
    return .init(baseline:base,baselineLattice:baseLattice,retainedBaseline:finalBaseline,lattice:final,
      retention:prepared.metrics,rescue:rescued.1,target:target,
      syntaxSemantic:rules,glyph:glyphAnalysis,agreement:agreement,protectedOrUnresolved:protectedOrUnresolved)
  }
}

/// A future platform adapter must capture and compare the same identity
/// immediately before applying a proposal; generation alone is insufficient.
/// This is a pure guard, not an application API.
public struct YukibaS8Epoch: Sendable, Equatable {
  public let session: UInt64
  public let generation: UInt64
  public let revision: UInt64
  public let cursor: Int
  public let readingCount: Int
  public let manual: Bool
  public let candidateWindow: Bool
  public init(session:UInt64,generation:UInt64,revision:UInt64,cursor:Int,
              readingCount:Int,manual:Bool,candidateWindow:Bool) {
    self.session=session; self.generation=generation; self.revision=revision
    self.cursor=cursor; self.readingCount=readingCount
    self.manual=manual; self.candidateWindow=candidateWindow
  }
  public func accepts(latest: Self, elapsedMilliseconds: Double,
                      deadlineMilliseconds: Double = 12) -> Bool {
    self == latest && readingCount>0 && cursor==readingCount &&
      !manual && !candidateWindow && elapsedMilliseconds.isFinite &&
      elapsedMilliseconds>=0 && deadlineMilliseconds.isFinite &&
      deadlineMilliseconds>0 && deadlineMilliseconds<=12 &&
      elapsedMilliseconds<=deadlineMilliseconds
  }
}
