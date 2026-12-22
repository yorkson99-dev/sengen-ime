// 川源雪牙 T2：詞性根節點、語義繼承及有界組合知識。
// SPDX-License-Identifier: MulanPSL-2.0
// Opt-in knowledge only. No candidate generation, decoding, or score weights.

public enum YukibaT2Category: Int, CaseIterable, Hashable, Sendable {
  // Parents precede children. The lexical POS root lives in each hypothesis.
  case entity, physical, animate, object, substance, food, liquid, solid
  case liquidFood, solidFood, person, animal, container, vehicle, written, flatObject
  case abstract, authorityObject, protectedInterest, event, spatial, place, roadway, door, device
  case temporal, timePoint, duration
  case measure, countedMeasure, containmentMeasure, metricMeasure
  case durationMeasure, vesselMeasure, packageMeasure, bookMeasure, personMeasure, animalMeasure
  case vehicleMeasure, flatMeasure, eventMeasure, lengthMeasure, massMeasure, volumeMeasure, currencyMeasure, generalMeasure
  case action, ingestion, drinking, eating, durativeAction, resting, ongoing, reading
  case acquisition, motion, vehicleMotion, placing, authorityAction, protection, opening, activation
  case manner, degree

  private var parents: [Self] {
    switch self {
    case .entity, .measure, .action, .manner, .degree: return []
    case .physical, .abstract, .spatial, .temporal: return [.entity]
    case .animate, .object, .substance: return [.physical]
    case .food, .liquid, .solid: return [.substance]
    case .liquidFood: return [.food, .liquid]
    case .solidFood: return [.food, .solid]
    case .person, .animal: return [.animate]
    case .container, .vehicle, .written, .flatObject, .door, .device: return [.object]
    case .authorityObject, .protectedInterest, .event: return [.abstract]
    case .place: return [.spatial]
    case .roadway: return [.place]
    case .timePoint, .duration: return [.temporal]
    case .countedMeasure, .metricMeasure: return [.measure]
    case .containmentMeasure: return [.countedMeasure]
    case .durationMeasure, .lengthMeasure, .massMeasure, .volumeMeasure, .currencyMeasure: return [.metricMeasure]
    case .vesselMeasure, .packageMeasure: return [.containmentMeasure]
    case .bookMeasure, .personMeasure, .animalMeasure, .vehicleMeasure, .flatMeasure, .eventMeasure, .generalMeasure: return [.countedMeasure]
    case .ingestion, .durativeAction, .acquisition, .motion, .placing, .authorityAction, .protection, .opening, .activation: return [.action]
    case .drinking, .eating: return [.ingestion]
    case .resting, .ongoing, .reading: return [.durativeAction]
    case .vehicleMotion: return [.motion]
    }
  }
  private static let compiled: [(low: UInt64, high: UInt64, depth: Int)] = {
    precondition(allCases.count <= 128)
    var rows = [(low: UInt64, high: UInt64, depth: Int)]()
    for node in allCases {
      let bit = UInt64(1) << (node.rawValue % 64)
      var low: UInt64 = node.rawValue < 64 ? bit : 0
      var high: UInt64 = node.rawValue >= 64 ? bit : 0
      var depth = 0
      for parent in node.parents {
        precondition(parent.rawValue < node.rawValue)
        low |= rows[parent.rawValue].low
        high |= rows[parent.rawValue].high
        depth = max(depth, rows[parent.rawValue].depth + 1)
      }
      rows.append((low, high, depth))
    }
    return rows
  }()
  fileprivate var depth: Int { Self.compiled[rawValue].depth }
  public func isA(_ ancestor: Self) -> Bool {
    let row = Self.compiled[rawValue]
    let mask = ancestor.rawValue < 64 ? row.low : row.high
    return mask & (UInt64(1) << (ancestor.rawValue % 64)) != 0
  }
}

public struct YukibaT2LexicalHypothesis: Equatable, Sendable {
  public let surface: String
  public let pos: YukibaS0POS
  /// Keep the actual lexical tag while exposing its common POS parent.
  public var rootPOS: YukibaS0POS {
    pos == .auxiliary || pos == .changeVerb ? .verb : pos
  }
  // Alternative senses remain separate, never a union used for matching pairs.
  public let senses: [YukibaT2Category]
  public let functions: Set<YukibaT2Function>
  public let temporal: Bool
  public func hasCategory(_ category: YukibaT2Category) -> Bool {
    senses.contains { $0.isA(category) }
  }
}

public enum YukibaT2RelationKind: Hashable, CaseIterable, Sendable {
  case nominalQuantity, predicateQuantity, predicateObject
}

public enum YukibaT2LanguageKnowledge {
  private typealias C = YukibaT2Category
  private static let measureNodes: [YukibaT2Measure: C] = [
    .duration:.durationMeasure, .vessel:.vesselMeasure, .package:.packageMeasure,
    .boundVolume:.bookMeasure, .person:.personMeasure, .animal:.animalMeasure,
    .vehicle:.vehicleMeasure, .flat:.flatMeasure, .eventCount:.eventMeasure,
    .length:.lengthMeasure, .mass:.massMeasure, .liquidVolume:.volumeMeasure,
    .currency:.currencyMeasure, .general:.generalMeasure
  ]
  private static let headNodes: [YukibaT2Head: C] = [
    .liquidFood:.liquidFood, .solidFood:.solidFood, .written:.written,
    .person:.person, .animal:.animal, .vehicle:.vehicle, .flatObject:.flatObject,
    .place:.place, .timePoint:.timePoint, .duration:.duration, .event:.event, .concrete:.object
  ]
  private static let actionNodes: [YukibaT2Action: C] = [
    .drinking:.drinking, .eating:.eating, .resting:.resting, .ongoing:.ongoing,
    .acquiring:.acquisition, .reading:.reading, .motion:.motion, .placing:.placing
  ]
  private static let legacyNodes: [YukibaS3SemanticTag: C] = [
    .authorityAction:.authorityAction, .vehicleMotionAction:.vehicleMotion,
    .protectingAction:.protection, .consumingAction:.drinking, .openingAction:.opening,
    .activatingAction:.activation, .vesselMeasure:.vesselMeasure, .bookMeasure:.bookMeasure,
    .authorityObject:.authorityObject, .roadwayObject:.roadway,
    .protectedInterestObject:.protectedInterest, .drinkableObject:.liquidFood,
    .doorObject:.door, .deviceObject:.device, .writtenObject:.written
  ]
  private static func accepts(_ function: YukibaT2Function, pos: YukibaS0POS) -> Bool {
    switch function {
    case .attributive, .nominalizer, .adverbial, .complement, .perfective, .durative, .experiential, .sentenceFinal:
      return pos == .particle
    case .negation: return pos == .adverb || pos == .verb
    case .progressive, .iterative, .sequential, .incremental, .sequenceLead:
      return pos == .adverb
    case .interrogative: return pos == .adverb || pos == .pronoun || pos == .particle
    case .disposal, .passive: return pos == .preposition
    case .locative: return pos == .noun || pos == .preposition || pos == .verb
    }
  }
  private static let nounContainers: Set<String> = ["杯", "碗", "瓶", "盒", "盤子"]
  private static let index: [String: [YukibaT2LexicalHypothesis]] = {
    let legacy = YukibaS3SemanticModel.pilot
    let words = Set(YukibaS0Lexicon.t2Surfaces).union(legacy.t2KnownSurfaces)
    var result = [String: [YukibaT2LexicalHypothesis]]()
    for word in words {
      let old = legacy.hypotheses(for: word)
      let poses = Set(YukibaS0Lexicon.t2PartsOfSpeech(for: word)).union(old.map(\.expectedPOS))
      let functions = YukibaS0Lexicon.t2Functions(for: word)
      let temporal = YukibaS0Lexicon.t2HasTemporalMeaning(word)
      result[word] = poses.sorted { $0.rawValue < $1.rawValue }.map { pos in
        var senses = Set(YukibaT2Compatibility.measureHypotheses(word, pos: pos).compactMap { measureNodes[$0] })
        senses.formUnion(YukibaT2Compatibility.headHypotheses(word, pos: pos).compactMap { headNodes[$0] })
        senses.formUnion(YukibaT2Compatibility.actionHypotheses(word, pos: pos).compactMap { actionNodes[$0] })
        senses.formUnion(old.filter { $0.expectedPOS == pos }.compactMap { legacyNodes[$0] })
        if pos == .noun && nounContainers.contains(word) { senses.insert(.container) }
        if YukibaT2Compatibility.hasManner(word, pos: pos) { senses.insert(.manner) }
        if YukibaT2Compatibility.hasDegree(word, pos: pos) { senses.insert(.degree) }
        // The independently authored extension only fills unclassified senses.
        // Do not overwrite the existing B.4/S3 hypotheses.
        if senses.isEmpty { senses.formUnion(YukibaT2AIPOS.batch2Senses(for: word, pos: pos)) }
        // A lexical root is still useful when no finer semantic tag exists.
        return .init(surface: word, pos: pos, senses: senses.sorted { $0.rawValue < $1.rawValue },
          functions: Set(functions.filter { accepts($0, pos: pos) }), temporal: temporal)
      }
    }
    return result
  }()
  public static var surfaceCount: Int { index.count }
  public static var hypothesisCount: Int { index.values.reduce(0) { $0 + $1.count } }
  public static var senseAssignmentCount: Int { index.values.flatMap { $0 }.reduce(0) { $0 + $1.senses.count } }
  public static func hypotheses(for surface: String) -> [YukibaT2LexicalHypothesis] { index[surface] ?? [] }

  private struct Rule: Sendable {
    let kind: YukibaT2RelationKind
    let left: C
    let right: C
    let relation: YukibaT2POSRelation
    var specificity: Int { left.depth + right.depth }
  }
  private struct Key: Hashable, Sendable {
    let kind: YukibaT2RelationKind
    let left: C
    let right: C
  }
  private static let relations: [Key: YukibaT2POSRelation] = {
    var rules = [Rule]()
    func add(_ kind: YukibaT2RelationKind, _ left: C, _ right: C, _ relation: YukibaT2POSRelation) {
      guard relation != .neutral else { return }
      rules.append(.init(kind: kind, left: left, right: right, relation: relation))
    }
    // Reuse B.4 exact cells, not a second independent reward.
    for (measure, m) in measureNodes {
      for (head, h) in headNodes {
        add(.nominalQuantity, m, h, YukibaT2Compatibility.nominalRelation(measure: measure, head: head))
      }
      for (action, a) in actionNodes {
        add(.predicateQuantity, a, m, YukibaT2Compatibility.actionRelation(action: action, measure: measure))
      }
    }
    // Broad fallbacks are deliberately weaker than specific evidence.
    add(.nominalQuantity, .containmentMeasure, .food, .conditional)
    add(.nominalQuantity, .durationMeasure, .food, .lowCompatibility)
    add(.predicateQuantity, .durativeAction, .durationMeasure, .conditional)
    add(.predicateQuantity, .ingestion, .containmentMeasure, .conditional)
    // Re-express existing S3 predicate-object preferences under the same
    // qualitative interface; do not stack the old pilot score in C.
    for (a, h, relation) in [
      (C.authorityAction, C.authorityObject, YukibaT2POSRelation.compatible),
      (.vehicleMotion, .roadway, .compatible), (.protection, .protectedInterest, .compatible),
      (.drinking, .liquidFood, .compatible), (.eating, .solidFood, .compatible),
      (.reading, .written, .compatible), (.opening, .door, .compatible), (.activation, .device, .compatible),
      (.authorityAction, .roadway, .lowCompatibility), (.vehicleMotion, .authorityObject, .lowCompatibility),
      (.drinking, .written, .lowCompatibility), (.ingestion, .food, .conditional)
    ] { add(.predicateObject, a, h, relation) }
    var result = [Key: YukibaT2POSRelation]()
    for kind in YukibaT2RelationKind.allCases {
      let group = rules.filter { $0.kind == kind }
      for left in C.allCases {
        for right in C.allCases {
          let matches = group.filter { left.isA($0.left) && right.isA($0.right) }
          guard let best = matches.map(\.specificity).max() else { continue }
          let winners = Set(matches.filter { $0.specificity == best }.map { $0.relation.rawValue })
          // Equally specific conflicting evidence is neutral, not additive.
          if winners.count == 1, let raw = winners.first, let relation = YukibaT2POSRelation(rawValue: raw) {
            result[.init(kind: kind, left: left, right: right)] = relation
          }
        }
      }
    }
    return result
  }()
  public static var relationCount: Int { relations.count }
  public static func relation(_ kind: YukibaT2RelationKind, left: YukibaT2Category?, right: YukibaT2Category?) -> YukibaT2POSRelation {
    guard let left, let right else { return .neutral }
    return relations[.init(kind: kind, left: left, right: right)] ?? .neutral
  }
}

/// A bounded structural unit assembled from a real lexical hypothesis. This
/// interface does not enumerate parses or mutate a lattice. C owns search.
public struct YukibaT2Unit: Sendable, Equatable {
  public enum Kind: String, Sendable, Equatable {
    case numeral, classifier, determiner, determinedNumeral, quantity, nominal, predicate
    case modifier, manner, degree, aspect, sequencePrefix, sequenceClause, countedPredicate, scalarDegree, marker
  }
  public let kind: Kind
  public let sense: YukibaT2Category?
  public let syllables: Int
  public let marker: String?
  public let pos: YukibaS0POS?

  public static func atom(_ hypothesis: YukibaT2LexicalHypothesis, sense: YukibaT2Category?, kind: Kind, syllables: Int) -> Self? {
    guard (1...32).contains(syllables), sense.map({ hypothesis.senses.contains($0) }) ?? hypothesis.senses.isEmpty else { return nil }
    let pos = hypothesis.pos, functions = hypothesis.functions
    let valid: Bool
    switch kind {
    case .numeral: valid = pos == .numeral
    case .classifier: valid = pos == .classifier
    case .determiner: valid = pos == .determiner
    case .nominal: valid = pos == .noun || pos == .pronoun
    case .predicate: valid = pos == .verb || pos == .changeVerb || pos == .adjective
    case .modifier: valid = pos == .adjective || pos == .noun || pos == .pronoun
    case .manner: valid = sense == .manner
    case .degree: valid = sense == .degree
    case .aspect: valid = !functions.isDisjoint(with: [.perfective, .durative, .experiential])
    case .sequencePrefix: valid = functions.contains(.sequenceLead)
    case .marker: valid = !functions.isDisjoint(with: [.attributive,.nominalizer,.adverbial,.complement,.locative,.progressive,.iterative,.sequential,.incremental])
    default: valid = false
    }
    guard valid else { return nil }
    return .init(kind: kind, sense: sense, syllables: syllables, marker: kind == .marker ? hypothesis.surface : nil, pos: pos)
  }
  public struct Composition: Sendable, Equatable {
    public let unit: YukibaT2Unit
    public let relationKind: YukibaT2RelationKind?
    public let relation: YukibaT2POSRelation
  }
  public static func compose(_ left: Self, _ right: Self) -> Composition? {
    let width = left.syllables + right.syllables
    guard width <= 32 else { return nil }
    func result(_ kind: Kind, _ sense: YukibaT2Category?, _ relationKind: YukibaT2RelationKind? = nil) -> Composition {
      .init(unit: .init(kind: kind, sense: sense, syllables: width, marker: nil, pos: nil),
        relationKind: relationKind, relation: relationKind.map { YukibaT2LanguageKnowledge.relation($0, left: left.sense, right: right.sense) } ?? .neutral)
    }
    switch (left.kind, right.kind) {
    case (.determiner, .numeral): return result(.determinedNumeral, nil)
    case (.numeral, .classifier), (.determinedNumeral, .classifier), (.determiner, .classifier): return result(.quantity, right.sense)
    case (.determiner, .quantity): return result(.quantity, right.sense)
    case (.quantity, .nominal): return result(.nominal, right.sense, .nominalQuantity)
    case (.modifier, .nominal), (.manner, .nominal): return result(.nominal, right.sense)
    case (.predicate, .aspect): return result(.predicate, left.sense)
    case (.predicate, .quantity): return result(right.sense?.isA(.eventMeasure) == true ? .countedPredicate : .predicate, left.sense, .predicateQuantity)
    case (.predicate, .nominal): return result(.predicate, left.sense, .predicateObject)
    case (.sequencePrefix, .predicate), (.sequencePrefix, .countedPredicate): return result(.sequenceClause, right.sense)
    // Degree is allowed only with a real adjective hypothesis, not any verb.
    case (.degree, .predicate) where right.pos == .adjective: return result(.scalarDegree, right.sense)
    default: return nil
    }
  }
  public var localRole: YukibaT2LocalRole? {
    switch kind {
    case .nominal:
      if sense?.isA(.place) == true { return .place }
      if sense?.isA(.timePoint) == true { return .timePoint }
      return .nominalHead
    case .modifier: return .nominalModifier
    case .manner: return .mannerModifier
    case .predicate: return .predicate
    case .countedPredicate: return .countedAction
    case .sequenceClause: return .sequenceLead
    case .scalarDegree: return .scalarDegree
    default: return nil
    }
  }
  /// Right complement is an explicit role of a proposed parse, never
  /// inferred solely from POS. Other roles come from actual formed units.
  public static func markerRelation(left: Self?, marker: Self, right: Self?, rightIsComplement: Bool = false) -> YukibaT2POSRelation {
    guard marker.kind == .marker, let surface = marker.marker else { return .neutral }
    let role: YukibaT2LocalRole?
    if rightIsComplement && (right?.localRole == .predicate || right?.localRole == .scalarDegree) {
      role = .complement
    } else if ["的", "地", "得"].contains(surface), right?.kind == .nominal {
      // A place/time noun is still a nominal head in this construction.
      role = .nominalHead
    } else {
      role = right?.localRole
    }
    return YukibaT2Compatibility.markerRelation(surface: surface, pos: marker.pos, left: left?.localRole, right: role)
  }
}

// T2-0C first bounded composition lane. The same decoder consumes these
// incremental scores; this is not a second path search or a supplier.
// Only supported local roles are represented, never arbitrary history.
struct YukibaT2PathState: Hashable, Sendable {
  typealias C = YukibaT2Category
  struct Atom: Hashable, Sendable {
    var numeral = false, determiner = false, classifier = false
    var nominal = false, predicate = false, adjective = false
    var manner = false, degree = false, aspect = false, lead = false
    var measures: [C] = [], heads: [C] = [], actions: [C] = []
    var marker: String? = nil
    var repeatConnector = false
    var localizer = false
    var isEmpty: Bool {
      !numeral && !determiner && !classifier && !nominal && !predicate &&
      !adjective && !manner && !degree && !aspect && !lead && !localizer && marker == nil
    }
    init() {}
    init(_ word: String, _ hypotheses: [YukibaT2LexicalHypothesis]) {
      for h in hypotheses {
        switch h.pos {
        case .numeral: numeral = true
        case .determiner: determiner = true
        case .classifier: classifier = true; measures += h.senses.filter { $0.isA(.measure) }
        case .noun, .pronoun: nominal = true; heads += h.senses.filter { $0.isA(.entity) }
        case .verb, .changeVerb: predicate = true; actions += h.senses.filter { $0.isA(.action) }
        case .adjective: adjective = true; predicate = true
        default: break
        }
        manner = manner || h.hasCategory(.manner)
        degree = degree || h.hasCategory(.degree)
        aspect = aspect || !h.functions.isDisjoint(with: [.perfective,.durative,.experiential])
        lead = lead || h.functions.contains(.sequenceLead)
        repeatConnector = repeatConnector || (word == "又" && h.functions.contains(.iterative))
        localizer = localizer || (word != "在" && h.pos == .noun && h.functions.contains(.locative))
        if ["的","地","得","在","再"].contains(word),
          !h.functions.isDisjoint(with: [.attributive,.adverbial,.complement,.locative,.progressive,.iterative,.sequential,.incremental]) {
          marker = word
        }
      }
      measures = Array(Set(measures)).sorted { $0.rawValue < $1.rawValue }
      heads = Array(Set(heads)).sorted { $0.rawValue < $1.rawValue }
      actions = Array(Set(actions)).sorted { $0.rawValue < $1.rawValue }
    }
  }
  private enum Quantity: Hashable, Sendable { case none, prefix, formed }
  // Store only features that can influence a later transition, not the
  // entire preceding lexical atom (its heads/measures/marker are consumed).
  private struct Roles: Hashable, Sendable {
    var nominal = false, predicate = false, adjective = false, manner = false
    init() {}
    init(_ atom: Atom) {
      nominal = atom.nominal; predicate = atom.predicate
      adjective = atom.adjective; manner = atom.manner
    }
  }
  private struct Previous: Hashable, Sendable {
    var roles = Roles()
    var actions: [C] = []
    init() {}
    init(_ atom: Atom) { roles = Roles(atom); actions = atom.actions }
  }
  private var previous = Previous()
  private var quantity = Quantity.none
  private var predicateForQuantity: [C] = []
  private var measures: [C] = []
  private var marker: String? = nil
  private var markerLeft = Roles()
  private var markerDegree = false
  private var markerWait: UInt8 = 0
  private var markerNominal = false
  private var leadPending = false
  private var leadClause = false
  private var markerAfterLead = false
  private var repeatCandidate = false
  private enum RepeatTail: Hashable, Sendable { case none, awarded, connector, numeral }
  private var repeatTail = RepeatTail.none

  // Process an actual selected edge, not a hypothetical alternative reading.
  // A known whole edge is authoritative. Unknown whole edges use bounded
  // decomposition; unknown characters are barriers, not invented POS.
  static func atoms(_ surface: String, width: Int) -> [Atom] {
    guard (1...10).contains(width), surface.count == width else { return [.init()] }
    let whole = YukibaT2LanguageKnowledge.hypotheses(for: surface)
    if !whole.isEmpty { return [Atom(surface, whole)] }
    let chars = Array(surface)
    // A greedy longest prefix can strand an otherwise fully known suffix.
    // Bounded suffix viability (<= 10 positions x 4 spans), still prefers
    // the longest viable first piece and never changes the supplied edge.
    var suffix = Array<[Atom]?>(repeating: nil, count: chars.count + 1)
    suffix[chars.count] = []
    for start in stride(from: chars.count - 1, through: 0, by: -1) {
      for end in stride(from: min(chars.count, start + 4), through: start + 1, by: -1) {
        guard let rest = suffix[end] else { continue }
        let word = String(chars[start..<end])
        let hs = YukibaT2LanguageKnowledge.hypotheses(for: word)
        if !hs.isEmpty {
          suffix[start] = [Atom(word, hs)] + rest
          break
        }
      }
    }
    if let complete = suffix[0] { return complete }
    // Preserve contiguous known runs even if another character is unknown.
    // Minimize uncovered characters; ties prefer fewer units and longer
    // first pieces. Do not bridge an unknown character in the state machine.
    struct Partial {
      let unknown: Int
      let atoms: [Atom]
    }
    var partial = Array<Partial?>(repeating: nil, count: chars.count + 1)
    partial[chars.count] = Partial(unknown: 0, atoms: [])
    for start in stride(from: chars.count - 1, through: 0, by: -1) {
      let tail = partial[start + 1]!
      var best = Partial(unknown: tail.unknown + 1, atoms: [Atom()] + tail.atoms)
      for end in stride(from: min(chars.count, start + 4), through: start + 1, by: -1) {
        let word = String(chars[start..<end])
        let hs = YukibaT2LanguageKnowledge.hypotheses(for: word)
        guard !hs.isEmpty, let rest = partial[end] else { continue }
        let proposal = Partial(unknown: rest.unknown, atoms: [Atom(word, hs)] + rest.atoms)
        if proposal.unknown < best.unknown || (proposal.unknown == best.unknown && proposal.atoms.count < best.atoms.count) {
          best = proposal
        }
      }
      partial[start] = best
    }
    return partial[0]?.atoms ?? [.init()]
  }

  // Multiple possible senses are alternatives. Conflicting positive/negative
  // evidence or mixed negative/unknown is not a proven incompatibility.
  private static func relation(_ kind: YukibaT2RelationKind, _ a: [C], _ b: [C]) -> Double {
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    var allLow = true, anyLow = false, anyHigh = false
    for left in a {
      for right in b {
        let value = YukibaT2LanguageKnowledge.relation(kind,left:left,right:right)
        allLow = allLow && value == .lowCompatibility
        anyLow = anyLow || value == .lowCompatibility
        anyHigh = anyHigh || value == .compatible
      }
    }
    if allLow { return -1 }
    if anyHigh && !anyLow { return 1 }
    return 0
  }
  private static func score(_ value: YukibaT2POSRelation) -> Double {
    switch value { case .compatible: return 1; case .lowCompatibility: return -1; default: return 0 }
  }
  private mutating func advance(_ atom: Atom) -> Double {
    // V + quantity + 又 + quantity is a repeated-event construction, not
    // proof that the earlier 在/再 slot means iteration rather than progress.
    // Retract only the previously emitted bonus, never punish either reading.
    if repeatTail == .awarded && atom.repeatConnector {
      self = .init(); repeatTail = .connector; return 0
    }
    var value = 0.0
    if repeatTail == .connector && atom.numeral {
      repeatTail = .numeral
    } else {
      if repeatTail == .numeral && atom.classifier && !atom.measures.isEmpty && atom.measures.allSatisfy({ $0.isA(.eventMeasure) }) {
        value -= Self.score(YukibaT2Compatibility.markerRelation(surface:"再",pos:.adverb,left:nil,right:.countedAction))
      }
      repeatTail = .none
    }
    if atom.isEmpty { self = .init(); return value }
    var nextRepeat = false
    // Resolve a previously witnessed marker only against an actual role.
    // Degree+adjective can complete a complement; a bare degree word cannot.
    if let word = marker {
      let locative = word == "在" || word == "再"
      // A determiner/numeral/classifier can start a real nominal phrase.
      // Keep the marker pending for a bounded number of actual units. No
      // reward is emitted until an appropriate head or localizer is seen.
      if markerWait < 3 && !markerNominal && atom.marker == nil &&
        (atom.determiner || atom.numeral || (markerWait > 0 && atom.classifier)) {
        markerWait += 1
      } else if locative && markerNominal && atom.localizer {
        if word == "在" { value += Self.score(YukibaT2Compatibility.markerRelation(surface:word,pos:.preposition,left:nil,right:.place)) }
        marker = nil; markerLeft = .init(); markerDegree = false; markerWait = 0; markerNominal = false; markerAfterLead = false
      } else if locative && !markerNominal && markerWait < 3 && atom.nominal && !atom.predicate && !atom.localizer &&
        !atom.heads.contains(where: { $0.isA(.place) || $0.isA(.timePoint) }) {
        markerNominal = true; markerWait += 1
      } else if markerNominal {
        marker = nil; markerLeft = .init(); markerDegree = false; markerWait = 0; markerNominal = false; markerAfterLead = false
      } else {
        if atom.degree && !markerDegree && ["的","地","得"].contains(word) && markerLeft.predicate {
          markerDegree = true; return 0
        }
        var left: YukibaT2LocalRole? = nil, right: YukibaT2LocalRole? = nil
        if ["的","地","得"].contains(word) {
          if atom.predicate && atom.nominal && !markerDegree {
            // A witnessed marker can select one of two legitimate roles. Do not
            // discard the verbal role merely because the word is also a noun.
            // In a genuinely ambiguous slot keep competing roles eligible;
            // strong manner evidence favors 地, coarse adjective evidence is weak.
            if markerLeft.manner {
              if word == "地" { value += 1 }
            } else if markerLeft.adjective {
              if word == "地" || word == "得" { value += 0.5 }
            } else if markerLeft.predicate || markerLeft.nominal {
              if word == "的" { value += 1 }
            }
          } else if markerLeft.manner && atom.predicate && !atom.nominal && !markerDegree {
            left = .mannerModifier; right = .predicate
          } else if markerLeft.predicate && atom.adjective && (!atom.nominal || markerDegree) {
            left = .predicate; right = .complement
          } else if markerLeft.adjective && atom.predicate && !atom.nominal && !markerDegree {
            // Coarse adjective + verbal predicate permits a manner reading,
            // but also a result complement (e.g. emotion + reaction). Prefer
            // 地 over 的 without pretending that 得 is impossible.
            if word == "地" || word == "得" { value += 0.5 }
          } else if atom.nominal && !atom.predicate && !markerDegree {
            if markerLeft.predicate && !markerLeft.manner { left = .predicate }
            else if markerLeft.nominal || markerLeft.adjective { left = .nominalModifier }
            right = .nominalHead
          }
          if left != nil && right != nil {
            value += Self.score(YukibaT2Compatibility.markerRelation(surface:word,pos:.particle,left:left,right:right))
          }
        } else if word == "在" || word == "再" {
          if atom.nominal && !atom.predicate && !atom.heads.isEmpty {
            if atom.heads.allSatisfy({ $0.isA(.place) }) { right = .place }
            if atom.heads.allSatisfy({ $0.isA(.timePoint) }) { right = .timePoint }
          } else if atom.adjective && !atom.nominal { right = .predicate }
          else if atom.predicate && !atom.nominal { right = .predicate }
          if markerAfterLead {
            left = .sequenceLead
            // A witnessed sequence allows a verbal reading of a noun/verb
            // homograph; do not discard it solely for having another POS.
            if atom.predicate { right = .predicate }
          }
          // Only a later actual event-count phrase supplies repeat evidence.
          nextRepeat = word == "再" && !markerAfterLead && atom.predicate
          let pos: YukibaS0POS = word == "在" && (right == .place || right == .timePoint) ? .preposition : .adverb
          value += Self.score(YukibaT2Compatibility.markerRelation(surface:word,pos:pos,left:left,right:right))
        }
        marker = nil; markerLeft = .init(); markerDegree = false; markerWait = 0; markerNominal = false; markerAfterLead = false
      }
    }
    if let word = atom.marker {
      marker = word; markerLeft = previous.roles; markerAfterLead = leadClause; markerWait = 0; markerNominal = false; markerDegree = false
      previous = .init(); quantity = .none; measures = []; predicateForQuantity = []
      leadPending = false; leadClause = false; repeatCandidate = false
      return value
    }
    if quantity == .prefix && atom.classifier {
      quantity = .formed; measures = atom.measures
      value += 0.5 + Self.relation(.predicateQuantity,predicateForQuantity,measures)
      if repeatCandidate && !measures.isEmpty && measures.allSatisfy({ $0.isA(.eventMeasure) }) {
        value += Self.score(YukibaT2Compatibility.markerRelation(surface:"再",pos:.adverb,left:nil,right:.countedAction))
        repeatTail = .awarded
      }
      repeatCandidate = false
      previous = .init(); predicateForQuantity = []
      return value
    }
    if atom.numeral || atom.determiner {
      if quantity != .prefix { predicateForQuantity = previous.actions }
      quantity = .prefix; measures = []; previous = .init()
      return value
    }
    if quantity == .formed && atom.nominal && !atom.predicate {
      value += 0.5 + Self.relation(.nominalQuantity,measures,atom.heads)
      quantity = .none; measures = []; predicateForQuantity = []
      previous = Previous(atom); repeatCandidate = false; return value
    }
    quantity = .none; measures = []; predicateForQuantity = []
    if atom.aspect && previous.roles.predicate { return value }
    if previous.roles.predicate && atom.nominal && !atom.predicate {
      value += Self.relation(.predicateObject,previous.actions,atom.heads)
    }
    if atom.lead { leadPending = true; leadClause = false }
    else if leadPending && atom.predicate { leadPending = false; leadClause = true }
    else { leadPending = false; leadClause = false }
    previous = Previous(atom)
    repeatCandidate = nextRepeat
    return value
  }
  func advancing(surface: String, width: Int) -> (state: Self, score: Double) {
    advancing(Self.atoms(surface,width:width))
  }
  func advancing(_ atoms: [Atom]) -> (state: Self, score: Double) {
    var next = self, score = 0.0
    for atom in atoms { score += next.advance(atom) }
    return (next,score)
  }
}


extension YukibaT2PathState {
  /// Signed local retention evidence using the same transitions as DP.
  /// Count the candidate's internal and cross-boundary evidence, but not
  /// the independent evidence of either witnessed flank. No guessed word.
  static func retentionEvidence(left: [Atom], candidate: [Atom], right: [Atom]) -> Double {
    guard !candidate.isEmpty, candidate.contains(where: { !$0.isEmpty }) else { return 0 }
    let initial = Self()
    let prefix = initial.advancing(left)
    let middle = prefix.state.advancing(candidate)
    let suffix = middle.state.advancing(right)
    return middle.score + suffix.score - initial.advancing(right).score
  }
}
