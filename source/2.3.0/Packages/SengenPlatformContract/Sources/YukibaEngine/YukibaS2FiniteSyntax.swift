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

/// DET [NUM] CLF N, and optionally NUM CLF N, share the same bounded state.
///
/// "這一碗湯" and "這碗湯" receive a bounded positive reward only after the
/// nominal head is observed on the chosen path. All other sequences remain
/// legal, including colloquial omissions, proper names, unknown POS and
/// alternative grammatical constructions. This is NOT a lexical collocation
/// score and does NOT impose mandatory tokens.
public struct YukibaS2FiniteSyntaxModel: Sendable {
  public let completedNominalPhraseBonus: Double
  public let aspectVerbBonus:Double
  public let standaloneNumeralEnabled:Bool
  static let aspectAdverbs:Set<String>=["已","已經","業已","曾","曾經","尚未","未曾"]

  public init?(completedNominalPhraseBonus: Double,aspectVerbBonus:Double=0,
               standaloneNumeralEnabled:Bool=false) {
    guard completedNominalPhraseBonus.isFinite,
      (0...3).contains(completedNominalPhraseBonus),aspectVerbBonus.isFinite,(0...3).contains(aspectVerbBonus) else { return nil }
    self.completedNominalPhraseBonus = completedNominalPhraseBonus
    self.aspectVerbBonus=aspectVerbBonus
    self.standaloneNumeralEnabled=standaloneNumeralEnabled
  }

  public var isEnabled: Bool { completedNominalPhraseBonus > 0 || aspectVerbBonus>0 }

  /// Pure transition: O(1), at most five distinct states. Every POS choice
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
    // NUM alone has the same future CLF N dependency as DET NUM.
    // Restart at a new numeral without adding a DP state or partial reward.
    if standaloneNumeralEnabled,currentPOS == .numeral {
      return .init(next:.followingDeterminerNumeral,score:0)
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

// R57 product-only quantity lane. Bounded soft evidence on the actual
// reading-validated edge path, not the HSCM research decoder.
enum YukibaS2QuantityEvidence {
  typealias A = YukibaT2Action
  typealias M = YukibaT2Measure
  typealias H = YukibaT2Head
  enum State: Hashable, Sendable {
    case idle, predicate(Set<A>), aspect(Set<A>), number(Set<A>)
    case counter(Set<A>), measured(Set<M>, Bool), negatedDuration
    // The measured flag is unbound-to-predicate for duration; for other
    // measures it is the still-unused single adjective continuation.
  }
  private enum Role: Equatable {
    case action(Set<A>), number, counter, measure(Set<M>), head(Set<H>)
    case determiner, modifier, aspect, negative, unknown
  }
  struct Step {
    let state: State
    let action: Double
    let nominal: Double
  }
  private static func role(_ surface:String, _ tag:YukibaS0POS?) -> Role {
    if surface == "了" || surface == "過" || surface == "著" {
      if tag == nil || tag == .particle {return .aspect}
    }
    if surface == "沒" || surface == "沒有" || surface == "不" {
      if tag == nil || tag == .adverb || tag == .verb {return .negative}
    }
    if tag == .numeral {return .number}
    if tag == .classifier && surface == "個" {return .counter}
    let actions=YukibaT2Compatibility.actionHypotheses(surface,pos:tag)
    if !actions.isEmpty {return .action(actions)}
    let measures=YukibaT2Compatibility.measureHypotheses(surface,pos:tag)
    if !measures.isEmpty {return .measure(measures)}
    let heads=YukibaT2Compatibility.headHypotheses(surface,pos:tag)
    if !heads.isEmpty {return .head(heads)}
    if tag == .adjective, (1...3).contains(surface.count) {return .modifier}
    return .unknown
  }
  // Use an exact entry in the existing quantity head table when the
  // product POS index has no tag. Do not initialize the research POS index.
  private static func knownCompoundHead(_ word:String)->Role {
    guard (2...3).contains(word.count) else {return .unknown}
    let heads=YukibaT2Compatibility.headHypotheses(word,pos:.noun)
    return heads.isEmpty ? .unknown : .head(heads)
  }
  // Small, fully recognized compounds only. Unknown parts reset evidence.
  // A constituent may cross one edge or continue on the next; never infer a pronunciation or edge.
  private static func roles(_ surface:String,tag:YukibaS0POS?,width:Int,
    continuing previous:State)->[Role] {
    let direct=role(surface,tag)
    if direct == .modifier, surface.count != width {return [.unknown]}
    if direct != .unknown {return [direct]}
    if tag == .determiner, surface.count == width, (1...6).contains(width) {
      return [.determiner]
    }
    guard (2...6).contains(width),surface.count==width else {return [.unknown]}
    if tag == nil, case .measured = previous, YukibaS0Lexicon.partsOfSpeech(for:surface).isEmpty {
      let head=knownCompoundHead(surface)
      if head != .unknown {return [head]}
    }
    let chars=Array(surface)
    var i=0
    var result=[Role]()
    while i<chars.count {
      var matched=false
      for length in stride(from:min(3,chars.count-i),through:1,by:-1) {
        let word=String(chars[i..<i+length])
        var part=role(word,nil)
        if part == .unknown {
          let tags=YukibaS0Lexicon.partsOfSpeech(for:word)
          for pos in [YukibaS0POS.numeral,.classifier,.verb,.noun,.adjective] where tags.contains(pos) {
            part=role(word,pos)
            if part != .unknown {break}
          }
          // A source-recognized leading determiner can be inside the same
          // edge as its quantity, e.g. 這一碗 or 這碗.
          if part == .unknown, i == 0, tags.contains(.determiner) {
            part = .determiner
          }
          if part == .unknown, tags.isEmpty, i+length == chars.count, case .measure? = result.last {
            part=knownCompoundHead(word)
          }
        }
        if part != .unknown {
          result.append(part);i+=length;matched=true;break
        }
      }
      guard matched else {return [.unknown]}
    }
    if let modifier=result.firstIndex(of:.modifier) {
      // Exactly one adjective, optionally followed by a recognized head.
      // No punctuation, verbal/complement role or other intervening atoms.
      if modifier+1 < result.count {
        guard modifier+2 == result.count, case .head = result[modifier+1]
        else {return [.unknown]}
      }
      if modifier == 0 {
        if case .measured = previous {return result}
        return [.unknown]
      }
      guard case .measure = result[modifier-1] else {return [.unknown]}
      switch modifier {
      case 2 where result[0] == .determiner || result[0] == .number: return result
      case 3 where result[0] == .determiner && result[1] == .number: return result
      case 1:
        switch previous {
        case .number, .counter: return result
        default: return [.unknown]
        }
      default: return [.unknown]
      }
    }
    if result.first == .determiner {
      guard result.count >= 2 else { return [.unknown] }
      // DET CLF matches the existing split-path rule with an implicit count.
      if case .measure = result[1] { return result }
      guard result[1] == .number else { return [.unknown] }
      // A prefix may end at the numeral; the next actual edge must supply its measure.
      if result.count == 2 { return result }
      guard result.dropFirst(2).contains(where: { if case .measure = $0 { return true }; return false })
      else { return [.unknown] }
    }
    // CLF N alone is not automatically a quantity. Only an active number
    // (explicit or implicit) can license that continuation inside one edge.
    if result.count == 2, case .measure = result[0], case .head = result[1] {
      switch previous {
      case .number, .counter: return result
      default: return [.unknown]
      }
    }
    // A lexical compound is not automatically a new grammatical phrase.
    guard result.count>1,
      result.contains(.number) || result.contains(.aspect) || result.contains(.negative)
    else {return [.unknown]}
    return result
  }
  private static func compatible(_ actions:Set<A>,_ measures:Set<M>)->Bool {
    measures.contains { measure in
      var hasSpecificRelation = false
      for action in actions where action != .ongoing {
        let relation = YukibaT2Compatibility.actionRelation(action:action,measure:measure)
        if relation == .compatible {return true}
        if relation != .neutral {hasSpecificRelation = true}
      }
      // The generic ongoing label is a fallback, not evidence that can
      // upgrade a specific conditional or low-compatibility interpretation.
      return !hasSpecificRelation && actions.contains(.ongoing)
        && YukibaT2Compatibility.actionRelation(action:.ongoing,measure:measure) == .compatible
    }
  }
  // Reuse the actual bounded quantity transition in retention; a candidate
  // cannot earn this signal from a fabricated neighboring word.
  static func retention(left: (text: String, width: Int),
    word: (text: String, width: Int), right: (text: String, width: Int)) -> Double {
    guard !word.text.isEmpty,
      left.text.isEmpty == (left.width == 0),
      right.text.isEmpty == (right.width == 0)
    else { return 0 }
    let surfaces = [left, word, right].filter { !$0.text.isEmpty }
    guard (2...3).contains(surfaces.count), surfaces.allSatisfy({
      (1...6).contains($0.text.count) &&
        (1...YukibaR1LatticeBuilder.maximumSpan).contains($0.width)
    }) else { return 0 }
    var states:[State:Double]=[.idle:0]
    for surface in surfaces {
      let tags=YukibaS0Lexicon.partsOfSpeech(for:surface.text)
      let options:[YukibaS0POS?]=tags.isEmpty ? [nil] : tags.map{Optional($0)}
      var next=[State:Double]()
      for (state,score) in states {
        for tag in options {
          let step=advance(state,surface:surface.text,tag:tag,width:surface.width)
          next[step.state]=max(next[step.state] ?? 0,score+step.action+step.nominal)
        }
      }
      states=next
    }
    return min(3,states.values.max() ?? 0)
  }

  static func advance(_ initial:State,surface:String,tag:YukibaS0POS?,width:Int)->Step {
    var state=initial, action=0.0, nominal=0.0
    for atom in roles(surface,tag:tag,width:width,continuing:initial) {
      let previous=state
      state = .idle
      switch atom {
      case .action(let actions):
        if case .negatedDuration=previous {
          if compatible(actions,[.duration]) {action=1.0}
        } else if case .measured(let measures,true)=previous,measures.contains(.duration),
                  compatible(actions,[.duration]) {action=1.0}
        state = .predicate(actions)
      case .aspect:
        if case .predicate(let actions)=previous {state = .aspect(actions)}
      case .number:
        switch previous {
        case .predicate(let a), .aspect(let a), .number(let a): state = .number(a)
        default: state = .number([])
        }
      case .counter:
        if case .number(let a)=previous {state = .counter(a)}
      case .measure(let measures):
        switch previous {
        case .number(let a), .counter(let a):
          if compatible(a,measures) {action=1.0}
          state = .measured(measures,!measures.contains(.duration) || a.isEmpty)
        default: break
        }
      case .head(let heads):
        if case .measured(let measures,_)=previous,
          measures.contains(where:{ m in heads.contains{
            YukibaT2Compatibility.nominalRelation(measure:m,head:$0) == .compatible
          }}) {nominal=1.5}
      case .modifier:
        if case .measured(let measures,true)=previous, !measures.contains(.duration) {
          state = .measured(measures,false)
        }
      case .negative:
        if case .measured(let measures,true)=previous,measures.contains(.duration) {
          state = .negatedDuration
        }
      case .determiner:
        // Both an observed split DET and a validated compound DET allow an
        // implicit count, without carrying a preceding action across the boundary.
        state = .number([])
      case .unknown: break
      }
    }
    return .init(state:state,action:action,nominal:nominal)
  }
}
