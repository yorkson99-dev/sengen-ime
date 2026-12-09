// SPDX-License-Identifier: MulanPSL-2.0
// S8.3: conservative decision-level coordination; never add rule/glyph scores.
// Research-only; a proposal is not permission to replace a Homa composition.
public enum YukibaS8AgreementReason: String, Sendable {
  case protected, unavailable, incompatibleRule, invalidPath, glyphFallback, bothBaseline
  case disagreement, insufficientEvidence, lexicalLoss, agreed, segmentationOnly, classifierRuleLed, semanticRuleLed
}

public struct YukibaS8Agreement: Sendable, Equatable {
  public let reason: YukibaS8AgreementReason
  public let proposal: YukibaDecodedPath?
  public let lexicalLoss: Double?
  public let ruleDelta: Double?
  public let glyphDelta: Double?
  public let posDelta: Double?
  public let syntaxDelta: Double?
  public let semanticDelta: Double?
  public let textChanged: Bool
  public let boundariesChanged: Bool
}

public enum YukibaS8Coordinator {
  /// Default strict: independent lanes must choose the exact same edge IDs.
  /// Optional same-text segmentation experiment: rule evidence may select a
  /// new partition only if glyph score is neutral and glyph stayed at baseline.
  /// No cross-scale score addition, no third full lattice DP.
  public static func compare(lattice:YukibaCandidateLattice,baseline:YukibaDecodedPath,
    protectedRaw:Bool,ruleDecoder:YukibaS1Decoder?,glyphDecoder:YukibaS7DualDecoder?,
    rules:YukibaS1Analysis?,glyph:YukibaS7DualAnalysis?,
    allowSegmentationOnly:Bool=false) -> YukibaS8Agreement {
    func reject(_ reason:YukibaS8AgreementReason)->YukibaS8Agreement {
      .init(reason:reason,proposal:nil,lexicalLoss:nil,ruleDelta:nil,glyphDelta:nil,
        posDelta:nil,syntaxDelta:nil,semanticDelta:nil,textChanged:false,boundariesChanged:false)
    }
    guard !protectedRaw,!lattice.input.containsManualSelection,
      !lattice.edges.contains(where:{$0.origin == .userDictionary || $0.origin == .legacyMerged})
    else {return reject(.protected)}
    guard let rd=ruleDecoder,let gd=glyphDecoder,let rules,let glyph else {return reject(.unavailable)}
    guard rd.isS8RuleLane else {return reject(.incompatibleRule)}
    guard baseline.isComplete(on:lattice),rules.path.isComplete(on:lattice),
      glyph.path.isComplete(on:lattice),
      YukibaR2Decoder().decode(lattice)==baseline else {return reject(.invalidPath)}
    guard glyph.reason=="adopted" || glyph.reason=="weakOrLoss" else {return reject(.glyphFallback)}
    if rules.path.edgeIDs==baseline.edgeIDs && glyph.path.edgeIDs==baseline.edgeIDs {
      return reject(.bothBaseline)
    }
    let sameText=rules.path.text.unicodeScalars.elementsEqual(baseline.text.unicodeScalars)
    let segmentation=allowSegmentationOnly && sameText &&
      rules.path.edgeIDs != baseline.edgeIDs && glyph.path.edgeIDs==baseline.edgeIDs &&
      glyph.reason=="weakOrLoss"
    guard (rules.path.edgeIDs==glyph.path.edgeIDs && glyph.reason=="adopted") || segmentation
    else {return reject(.disagreement)}
    guard let rb=rd.scoreExistingPath(baseline,on:lattice),
      let rc=rd.scoreExistingPath(rules.path,on:lattice),
      let gb=gd.scoreExistingPath(baseline,on:lattice),
      let gc=gd.scoreExistingPath(rules.path,on:lattice) else {return reject(.unavailable)}
    let loss=gb.lexical-gc.lexical
    let ruleDelta=rc.trace.total-rb.trace.total
    let glyphDelta=(gc.lexical+gc.gain)-(gb.lexical+gb.gain)
    let posDelta=rc.trace.posTransition-rb.trace.posTransition
    let syntaxDelta=rc.trace.syntaxCompletion-rb.trace.syntaxCompletion
    let semanticDelta=rc.trace.semanticSelection-rb.trace.semanticSelection
    // Validate that the independent decoder outputs and fixed-path replays
    // refer to the same score, not a stale or caller-invented total.
    guard abs(rc.trace.total-rules.path.score)<=1e-9,
      abs(gb.lexical-baseline.score)<=1e-9,
      segmentation || abs(gc.lexical+gc.gain-glyph.path.score)<=1e-9,
      [loss,ruleDelta,glyphDelta,posDelta,syntaxDelta,semanticDelta].allSatisfy(\.isFinite)
    else {return reject(.invalidPath)}
    guard loss>=(-1e-9),loss<=0.5 else {return reject(.lexicalLoss)}
    guard ruleDelta>0.1 && (segmentation ? abs(gc.gain-gb.gain)<=1e-9 && glyphDelta>=(-1e-9) : glyphDelta>0.1)
    else {return reject(.insufficientEvidence)}
    let edges=Dictionary(uniqueKeysWithValues:lattice.edges.map{($0.id,$0.end)})
    let changed=baseline.edgeIDs.map{edges[$0]} != rules.path.edgeIDs.map{edges[$0]}
    if segmentation && !changed {return reject(.insufficientEvidence)}
    // Proposal score is the lexical score only, deliberately not a blend.
    guard let proposal=YukibaDecodedPath(generation:lattice.input.generation,
      edgeIDs:rules.path.edgeIDs,text:rules.path.text,score:gc.lexical) else {return reject(.invalidPath)}
    return .init(reason:segmentation ? .segmentationOnly:.agreed,proposal:proposal,
      lexicalLoss:loss,ruleDelta:ruleDelta,glyphDelta:glyphDelta,
      posDelta:posDelta,syntaxDelta:syntaxDelta,semanticDelta:semanticDelta,
      textChanged:!sameText,boundariesChanged:changed)
  }
}
