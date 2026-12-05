// SPDX-License-Identifier: MulanPSL-2.0
// S6.2 offline research: agreement, not additive double counting.
public enum YukibaS62Reason: String, Sendable {
  case disabled, protectedSource, unavailable, unchanged, disagreement, lexicalLoss, weakEvidence, agreement
}
public struct YukibaS62Decision: Sendable {
  public let path: YukibaDecodedPath
  public let reason: YukibaS62Reason
  public let modelTransitions: Int
  public let maximumModelBoundaryStates: Int
}
public struct YukibaS62Decoder: YukibaDecoding, Sendable {
  private let word: YukibaS1CountModel?
  private let glyph: YukibaS1CountModel?
  private let enabled: Bool
  private let margin: Double
  private let maximumLoss: Double
  // Explicit experimental thresholds, not calibrated probabilities.
  public init?(word: YukibaS1CountModel? = nil, glyph: YukibaS1CountModel? = nil,
               enabled: Bool = false, margin: Double = 0.5, maximumLoss: Double = 0.5) {
    guard margin.isFinite, margin > 0, margin <= 8,
      maximumLoss.isFinite, (0...4).contains(maximumLoss) else { return nil }
    self.word = word; self.glyph = glyph; self.enabled = enabled
    self.margin = margin; self.maximumLoss = maximumLoss
  }
  public func decode(_ lattice: YukibaCandidateLattice) -> YukibaDecodedPath? {
    analyze(lattice)?.path
  }
  public func analyze(_ lattice: YukibaCandidateLattice) -> YukibaS62Decision? {
    // S6 projection enforces the original span/edge/scalar bounds.
    guard YukibaS6Projection.reachable("甲", on: lattice) != nil,
      let base = YukibaR2Decoder().decode(lattice) else { return nil }
    var transitions = 0
    var states = 0
    func keep(_ reason: YukibaS62Reason) -> YukibaS62Decision {
      .init(path: base, reason: reason, modelTransitions: transitions, maximumModelBoundaryStates: states)
    }
    guard enabled else { return keep(.disabled) }
    // Merged origins cannot distinguish user phrases; abstain conservatively.
    guard !lattice.edges.contains(where: { $0.origin == .userDictionary || $0.origin == .legacyMerged })
    else { return keep(.protectedSource) }
    guard let word, let glyph,
      let weights = YukibaS1Weights(lexical: 1, ngram: 1, pos: 0),
      let w = YukibaS1Decoder(languageModel: word, weights: weights),
      let g = YukibaS6Decoder(model: glyph, weight: 1),
      let wa = w.analyze(lattice), let ga = g.analyze(lattice)
    else { return keep(.unavailable) }
    transitions = wa.trace.transitionsEvaluated + ga.transitions
    states = max(wa.trace.maximumBoundaryStates, ga.maximumBoundaryStates)
    if wa.path.edgeIDs == base.edgeIDs && ga.path.edgeIDs == base.edgeIDs {
      return keep(.unchanged)
    }
    guard wa.path.edgeIDs == ga.path.edgeIDs,
      wa.path.text != base.text else { return keep(.disagreement) }
    let loss = base.score - ga.lexical
    guard loss.isFinite, loss >= -1e-10, loss <= maximumLoss else { return keep(.lexicalLoss) }
    let ids = Set(base.edgeIDs)
    guard let restricted = YukibaCandidateLattice(input: lattice.input,
      edges: lattice.edges.filter { ids.contains($0.id) }),
      let wb = w.analyze(restricted), let gb = g.analyze(restricted),
      wb.path.edgeIDs == base.edgeIDs, gb.path.edgeIDs == base.edgeIDs
    else { return keep(.unavailable) }
    transitions += wb.trace.transitionsEvaluated + gb.transitions
    states = max(states, wb.trace.maximumBoundaryStates, gb.maximumBoundaryStates)
    // Each model must independently beat the baseline under its own score.
    // Agreement is not independent statistical evidence; never add scores.
    guard wa.path.score - wb.path.score >= margin,
      ga.path.score - gb.path.score >= margin,
      wa.trace.signedNgram > wb.trace.signedNgram,
      ga.glyphGain > gb.glyphGain else { return keep(.weakEvidence) }
    return .init(path: ga.path, reason: .agreement, modelTransitions: transitions, maximumModelBoundaryStates: states)
  }
}
