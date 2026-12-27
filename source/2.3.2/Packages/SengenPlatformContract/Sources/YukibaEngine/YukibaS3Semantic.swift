// 川源輸入法｜雪牙 S3：可關閉的微型語義類別／選擇偏好研究。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Original, manually hypothesized semantic categories. No CKIP, B0,
// external corpus, automatic user-text collection or executable ML model.
// A tag never creates a lexical candidate or changes its verified reading.

public enum YukibaS3SemanticTag: String, Sendable, Hashable, CaseIterable {
  case authorityAction
  case vehicleMotionAction
  case protectingAction
  case consumingAction
  case openingAction
  case activatingAction
  case vesselMeasure
  case bookMeasure
  case authorityObject
  case roadwayObject
  case protectedInterestObject
  case drinkableObject
  case doorObject
  case deviceObject
  case writtenObject

  /// Distinguish lexical semantic senses that depend on an actual POS
  /// hypothesis (e.g. 本 as CLF versus 本 as DET). Unknown POS words may
  /// still carry an explicit semantic hypothesis from this small lexicon.
  public var expectedPOS: YukibaS0POS {
    switch self {
    case .authorityAction, .vehicleMotionAction, .protectingAction,
      .consumingAction, .openingAction, .activatingAction:
      return .verb
    case .vesselMeasure, .bookMeasure:
      return .classifier
    case .authorityObject, .roadwayObject, .protectedInterestObject,
      .drinkableObject, .doorObject, .deviceObject, .writtenObject:
      return .noun
    }
  }
}

public struct YukibaS3SemanticPair: Sendable, Hashable {
  public let previous: YukibaS3SemanticTag
  public let current: YukibaS3SemanticTag

  public init(previous: YukibaS3SemanticTag, current: YukibaS3SemanticTag) {
    self.previous = previous
    self.current = current
  }
}

/// The optional model scores RELATIONS between abstract categories; it does
/// not store fixed correct sentences, pronounce unknown words or hard-ban
/// mismatches. Unknown or missing semantic evidence is neutral.
///
/// Bounding supplied word/tag/rule counts keeps source-independent runtime
/// and memory predictable. This is NOT a production semantic lexicon.
public struct YukibaS3SemanticModel: Sendable {
  public static let maximumWords = 96
  public static let maximumTagsPerWord = 3
  public static let maximumRelations = 32

  private let lexicon: [String: [YukibaS3SemanticTag]]
  private let favorable: Set<YukibaS3SemanticPair>
  private let unfavorable: Set<YukibaS3SemanticPair>
  /// Canonical keys for equal future score rows; all-zero rows need no key.
  private let futureStates: [YukibaS3SemanticTag: YukibaS3SemanticTag]
  public let favorableBonus: Double
  public let unfavorablePenalty: Double

  public init?(
    lexicon: [String: [YukibaS3SemanticTag]],
    favorable: Set<YukibaS3SemanticPair>,
    unfavorable: Set<YukibaS3SemanticPair> = [],
    favorableBonus: Double = 1.5,
    unfavorablePenalty: Double = -0.5
  ) {
    guard !lexicon.isEmpty && lexicon.count <= Self.maximumWords,
      favorable.count + unfavorable.count <= Self.maximumRelations,
      favorable.isDisjoint(with: unfavorable),
      favorableBonus.isFinite && (0...3).contains(favorableBonus),
      unfavorablePenalty.isFinite && (-2...0).contains(unfavorablePenalty)
    else { return nil }
    var cleaned = [String: [YukibaS3SemanticTag]]()
    for (word, tags) in lexicon {
      guard !word.isEmpty && word.count <= 16,
        !tags.isEmpty && tags.count <= Self.maximumTagsPerWord,
        Set(tags).count == tags.count else { return nil }
      cleaned[word] = tags.sorted { $0.rawValue < $1.rawValue }
    }
    let knownTags = Set(cleaned.values.flatMap { $0 })
    guard favorable.union(unfavorable).allSatisfy({
      knownTags.contains($0.previous) && knownTags.contains($0.current)
    }) else { return nil }

    // Compile score-row equivalence once, never rebuild it per input key.
    // Trace keeps the actual sense; only the DP future key is canonicalized.
    var representatives = [[Double]: YukibaS3SemanticTag]()
    var states = [YukibaS3SemanticTag: YukibaS3SemanticTag]()
    for tag in knownTags.sorted(by: { $0.rawValue < $1.rawValue }) {
      let row = YukibaS3SemanticTag.allCases.map { next -> Double in
        let pair = YukibaS3SemanticPair(previous: tag, current: next)
        return favorable.contains(pair) ? favorableBonus :
          (unfavorable.contains(pair) ? unfavorablePenalty : 0)
      }
      guard row.contains(where: { $0 != 0 }) else { continue }
      let representative = representatives[row] ?? tag
      representatives[row] = representative
      states[tag] = representative
    }
    self.futureStates = states
    self.lexicon = cleaned
    self.favorable = favorable
    self.unfavorable = unfavorable
    self.favorableBonus = favorableBonus
    self.unfavorablePenalty = unfavorablePenalty
  }

  public var isEnabled: Bool {
    (favorableBonus > 0 && !favorable.isEmpty) ||
    (unfavorablePenalty < 0 && !unfavorable.isEmpty)
  }

  func futureState(for tag: YukibaS3SemanticTag?) -> YukibaS3SemanticTag? {
    tag.flatMap { futureStates[$0] }
  }

  public var knownWordCount: Int { lexicon.count }
  var t2KnownSurfaces: [String] { lexicon.keys.sorted() }
  public var relationCount: Int { favorable.count + unfavorable.count }

  public func hypotheses(for word: String) -> [YukibaS3SemanticTag] {
    lexicon[word] ?? []
  }

  public func score(
    previous: YukibaS3SemanticTag?,
    current: YukibaS3SemanticTag?
  ) -> Double {
    guard let previous, let current else { return 0 }
    let pair = YukibaS3SemanticPair(previous: previous, current: current)
    if favorable.contains(pair) { return favorableBonus }
    if unfavorable.contains(pair) { return unfavorablePenalty }
    return 0
  }

  /// Bounded, project-authored trial seed. Labels describe *hypotheses* only;
  /// they are neither an externally audited lexicon nor trained frequencies.
  /// Substituting an independently licensed source requires its own audit.
  public static let pilot: YukibaS3SemanticModel = {
    func pair(
      _ from: YukibaS3SemanticTag, _ to: YukibaS3SemanticTag
    ) -> YukibaS3SemanticPair {
      YukibaS3SemanticPair(previous: from, current: to)
    }
    return YukibaS3SemanticModel(
      lexicon: [
        "行使": [.authorityAction],
        "行駛": [.vehicleMotionAction],
        "保障": [.protectingAction], "保護": [.protectingAction],
        "飲用": [.consumingAction], "喝": [.consumingAction],
        "開": [.openingAction, .activatingAction],
        "杯": [.vesselMeasure], "碗": [.vesselMeasure],
        "本": [.bookMeasure],
        "權力": [.authorityObject], "職權": [.authorityObject],
        "道路": [.roadwayObject], "公路": [.roadwayObject],
        "權益": [.protectedInterestObject],
        "權利": [.protectedInterestObject],
        "水": [.drinkableObject], "茶": [.drinkableObject],
        "湯": [.drinkableObject],
        "房門": [.doorObject], "門": [.doorObject],
        "電燈": [.deviceObject], "燈": [.deviceObject],
        "書": [.writtenObject], "小說": [.writtenObject],
        "文章": [.writtenObject],
      ],
      favorable: [
        pair(.authorityAction, .authorityObject),
        pair(.vehicleMotionAction, .roadwayObject),
        pair(.protectingAction, .protectedInterestObject),
        pair(.consumingAction, .drinkableObject),
        pair(.openingAction, .doorObject),
        pair(.activatingAction, .deviceObject),
        pair(.vesselMeasure, .drinkableObject),
        pair(.bookMeasure, .writtenObject),
      ],
      unfavorable: [
        pair(.authorityAction, .roadwayObject),
        pair(.vehicleMotionAction, .authorityObject),
        pair(.consumingAction, .writtenObject),
        pair(.bookMeasure, .drinkableObject),
        pair(.vesselMeasure, .writtenObject),
      ],
      favorableBonus: 1.5, unfavorablePenalty: -0.5
    )!
  }()
}
