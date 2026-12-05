// 川源輸入法｜雪牙 S2：最小且可關閉的有限句法狀態研究。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Project-authored synthetic grammar experiment, not a trained Chinese parser.
// No dictionaries, external corpora, user text logs, Homa or IMK integration.
// The finite-state rule is soft positive evidence, NEVER a hard grammar gate.

/// The state preserves one dependency that a previous-word/POS-only bigram
/// cannot retain across an intervening numeral and classifier.
public enum YukibaS2SyntaxState: String, Sendable, Hashable, CaseIterable {
  case neutral
  case followingDeterminer
  case followingDeterminerNumeral
  case awaitingNominalHead
  case awaitingAspectVerb
}

/// One bounded transition evaluated on the REAL POS hypothesis of the path.
public struct YukibaS2SyntaxStep: Sendable, Equatable {
  public let next: YukibaS2SyntaxState
  public let score: Double
}

/// A deliberately narrow DET [NUM] CLF N hypothesis.
///
/// "這一碗湯" and "這碗湯" receive a bounded positive reward only after the
/// nominal head is observed on the chosen path. All other sequences remain
/// legal, including colloquial omissions, proper names, unknown POS and
/// alternative grammatical constructions. This is NOT a lexical collocation
/// score and does NOT impose mandatory tokens.
public struct YukibaS2FiniteSyntaxModel: Sendable {
  public let completedNominalPhraseBonus: Double
  public let aspectVerbBonus:Double
  static let aspectAdverbs:Set<String>=["已","已經","業已","曾","曾經","尚未","未曾"]

  public init?(completedNominalPhraseBonus: Double,aspectVerbBonus:Double=0) {
    guard completedNominalPhraseBonus.isFinite,
      (0...3).contains(completedNominalPhraseBonus),aspectVerbBonus.isFinite,(0...3).contains(aspectVerbBonus) else { return nil }
    self.completedNominalPhraseBonus = completedNominalPhraseBonus
    self.aspectVerbBonus=aspectVerbBonus
  }

  public var isEnabled: Bool { completedNominalPhraseBonus > 0 || aspectVerbBonus>0 }

  /// Pure transition: O(1), at most four distinct states. Every POS choice
  /// remains possible. Returning a neutral state is not a rejected candidate.
  public func advance(
    from state: YukibaS2SyntaxState,
    currentPOS: YukibaS0POS?,surface:String?=nil
  ) -> YukibaS2SyntaxStep {
    if aspectVerbBonus>0,currentPOS == .adverb,let surface,Self.aspectAdverbs.contains(surface) {
      return .init(next:.awaitingAspectVerb,score:0)
    }
    if currentPOS == .determiner {
      return YukibaS2SyntaxStep(next: .followingDeterminer, score: 0)
    }
    switch state {
    case .neutral:
      return YukibaS2SyntaxStep(next: .neutral, score: 0)
    case .followingDeterminer:
      if currentPOS == .numeral {
        return YukibaS2SyntaxStep(next: .followingDeterminerNumeral, score: 0)
      }
      if currentPOS == .classifier {
        return YukibaS2SyntaxStep(next: .awaitingNominalHead, score: 0)
      }
    case .followingDeterminerNumeral:
      if currentPOS == .classifier {
        return YukibaS2SyntaxStep(next: .awaitingNominalHead, score: 0)
      }
    case .awaitingAspectVerb:
      if currentPOS == .verb {return .init(next:.neutral,score:aspectVerbBonus)}
    case .awaitingNominalHead:
      if currentPOS == .noun {
        return YukibaS2SyntaxStep(
          next: .neutral, score: completedNominalPhraseBonus
        )
      }
    }
    // The model never penalizes unexpected, incomplete or unknown phrases.
    return YukibaS2SyntaxStep(next: .neutral, score: 0)
  }
}
