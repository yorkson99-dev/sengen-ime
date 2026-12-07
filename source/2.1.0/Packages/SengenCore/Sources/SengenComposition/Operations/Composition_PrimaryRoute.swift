// SPDX-License-Identifier: LGPL-3.0-or-later
// S8.7-E-R2-A: neutral, synchronous primary path injection.
// No dependency on Yukiba, Bridge, Darwin, source lookup or memory.
extension SengenComposition {
  public enum PrimaryRouteRejection: String, Sendable {
    case none, inputLength, gridShape, recallOrPrototype, marker, explicitPrior, readingFormat,
      nodeSpan, nodeOverride, rawCap, conditionalManual, gramShape, overlappingLocks,
      missingLocks, emptyLattice, providerMutation, reentry, providerDecline, invalidPlan
  }
  public enum PrimaryRouteOutcome: String, Sendable {
    case notRequested, adopted, unsupported, resourceCap, declined, invalid, reentered
  }
  public struct PrimaryCandidate: Sendable {
    public let start: Int
    public let end: Int
    public let nodeID: FIUUID
    public let gramIndex: Int
    public let gram: Gram
  }
  public struct PrimaryRouteInput: Sendable {
    public let generation: UInt64
    public let requestID: FIUUID
    public let readings: [String]
    public let candidates: [PrimaryCandidate]
    public let precedingContext: String?
    public let manualCandidateIndices: [Int]
    public let resegmentableManualIndices: Set<Int>
    public let hasContextualGrams: Bool
    public let appendPrefix: String?
    public let shortChoices:[Int:String]
    public let shortWeights:[Int:Double]
    public init(generation: UInt64, requestID: FIUUID, readings: [String],
      candidates: [PrimaryCandidate], precedingContext: String? = nil,
      manualCandidateIndices: [Int] = [], hasContextualGrams: Bool = false, appendPrefix: String? = nil,
      shortChoices:[Int:String]=[:],shortWeights:[Int:Double]=[:],
      resegmentableManualIndices: Set<Int> = []) {
      self.generation=generation; self.requestID=requestID; self.readings=readings
      self.candidates=candidates; self.precedingContext=precedingContext
      self.manualCandidateIndices=manualCandidateIndices; self.hasContextualGrams=hasContextualGrams
      self.resegmentableManualIndices = resegmentableManualIndices
      self.appendPrefix=appendPrefix
      self.shortChoices=shortChoices;self.shortWeights=shortWeights
    }
  }
  public struct PrimaryRoutePlan: Sendable {
    public let generation: UInt64
    public let requestID: FIUUID
    public let candidateIndices: [Int]
    public let score: Double
    public let exactMemorySurface: String?
    public init(generation: UInt64, requestID: FIUUID, candidateIndices: [Int], score: Double,
      exactMemorySurface: String? = nil) {
      self.generation=generation
      self.requestID=requestID
      self.candidateIndices=candidateIndices
      self.score=score
      self.exactMemorySurface=exactMemorySurface
    }
  }
  /// Trusted synchronous callback: no mutation/recursion or model loading.
  /// Offline providers are pure; event adapters may read bounded audited
  /// source batches and validate their lease. Source authorization is the adapter's job.
  public typealias PrimaryRouteProvider = @Sendable (PrimaryRouteInput) -> PrimaryRoutePlan?
}

extension SengenComposition.Assembler {
  /// A single explicitly selected Han character can be covered by an
  /// existing word with the same glyph and reading. Other overrides keep
  /// their original spans (including multi-syllable and special input).
  static func yukibaCanResegment(_ gram: SengenComposition.Gram, length: Int) -> Bool {
    length == 1 && gram.isUnigram && !gram.isReadingMismatched &&
      gram.keyArray.count == 1 && gram.current.count == 1 &&
      gram.current.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
  }

  static func yukibaPreservesGlyph(_ gram: SengenComposition.Gram, offset: Int, span: Int, locked: SengenComposition.Gram) -> Bool {
    guard gram.isUnigram, !gram.isReadingMismatched, gram.keyArray.count == span,
      gram.current.count == span, (0..<span).contains(offset),
      gram.keyArray[offset] == locked.keyArray.first else { return false }
    let index = gram.current.index(gram.current.startIndex, offsetBy: offset)
    return String(gram.current[index]).unicodeScalars.elementsEqual(locked.current.unicodeScalars)
  }

  /// Verify original manual provenance even if the displayed word now
  /// covers that original anchor.
  public func yukibaHasExplicitSelection(_ candidate: SengenComposition.CandidatePair, at position: Int) -> Bool {
    guard segments.indices.contains(position),
      let node = segments[position][candidate.keyArray.count], node.isExplicitlyOverridden,
      let gram = node.currentGram, gram.keyArray == candidate.keyArray else { return false }
    return gram.current.unicodeScalars.elementsEqual(candidate.value.unicodeScalars)
  }

  /// Called before PathFinder, never after a Homa answer. Stage value-copy
  /// nodes, validate the whole route, then publish in one transaction.
  func adoptPrimaryRoute(using provider: SengenComposition.PrimaryRouteProvider, memoryOnly: Bool = false,
    eventMode: Bool = false) -> Bool {
    lastPrimaryRoute = .unsupported
    lastPrimaryRejection = .none
    lastPrimaryFilteredGrams=0
    func reject(_ reason:SengenComposition.PrimaryRouteRejection)->Bool {
      lastPrimaryRejection=reason;return false
    }
    let count = config.keys.count
    guard (1...32).contains(count) else {return reject(.inputLength)}
    guard config.segments.count==count else {return reject(.gridShape)}
    guard (memoryOnly || eventMode) ? supportsPrimaryExactMemory : supportsPrimaryPrototype else {return reject(.recallOrPrototype)}
    guard config.cursor==config.marker else {return reject(.marker)}
    guard eventMode || !config.assembledSentence.contains(where: \.isExplicit) else {return reject(.explicitPrior)}
    guard config.keys.allSatisfy({$0.count==1 && $0.isValid}) else {return reject(.readingFormat)}
    // In exclusive mode malformed NONselected candidates are not an excuse
    // to reject every valid edge. Never relax locks or selected overrides.
    let filterInvalid = eventMode && yukibaExclusiveEnabled
    // cursor advances AFTER assignNodes/assemble on insertion. Do not require
    // cursor==count or use actualKeys (the previous assembled result).
    let readings = config.keys.map(\.first)
    let original = config
    let originalScore = mostRecentPathScore
    var candidates = [SengenComposition.PrimaryCandidate]()
    var rawCount = 0
    var manual = [SengenComposition.PrimaryCandidate]()
    var hasContextual = false
    for start in 0..<count {
      for length in config.segments[start].keys.sorted() {
        guard (1...10).contains(length), length<=count-start,
          let node=config.segments[start][length], !node.grams.isEmpty
        else { return reject(.nodeSpan) }
        guard (!node.isOverridden || (eventMode && node.isExplicitlyOverridden)),
          (!node.isExplicitlyOverridden || eventMode) else {return reject(.nodeOverride)}
        let keys=Array(readings[start..<start+length])
        guard node.grams.count<=256, rawCount<=4096-node.grams.count
        else { lastPrimaryRoute = .resourceCap; return reject(.rawCap) }
        rawCount += node.grams.count
        for (index,gram) in node.grams.enumerated() {
          // Exact remembered glyphs supersede contextual ranking, but never
          // fabricate a unigram or change a manual override.
          if filterInvalid && node.isExplicitlyOverridden && node.currentGramIndex != index {continue}
          if !gram.isUnigram && (memoryOnly || eventMode) {
            hasContextual=true
            if node.isExplicitlyOverridden && node.currentGramIndex==index { return reject(.conditionalManual) }
            continue
          }
          // Includes synthetic baseline unigrams seeded from contextual
          // grams: the contextual gram itself makes this prototype abstain.
          guard gram.isUnigram,gram.keyArray==keys,!gram.current.isEmpty,
            !gram.isReadingMismatched,gram.probability.isFinite,gram.backoff.isFinite
          else {
            if filterInvalid && !node.isExplicitlyOverridden {
              lastPrimaryFilteredGrams+=1;continue
            }
            return reject(.gramShape)
          }
          let candidate=SengenComposition.PrimaryCandidate(start:start,end:start+length,nodeID:node.id,
            gramIndex:index,gram:gram)
          if node.isExplicitlyOverridden {
            if node.currentGramIndex==index { manual.append(candidate) }
          } else { candidates.append(candidate) }
        }
      }
    }
    // Manual choices are fixed native spans, not scores. Remove ALL
    // competing/crossing edges before the provider sees the lattice.
    manual.sort { $0.start < $1.start }
    var lockedEnd=0
    for lock in manual {
      guard lock.start>=lockedEnd else {return reject(.overlappingLocks)}
      lockedEnd=lock.end
    }
    if eventMode && config.assembledSentence.contains(where: \.isExplicit) && manual.isEmpty {
      return reject(.missingLocks)
    }
    let flexible = Set(manual.indices.filter {
      yukibaExclusiveEnabled && Self.yukibaCanResegment(manual[$0].gram, length: manual[$0].end - manual[$0].start)
    })
    candidates.removeAll { candidate in
      manual.enumerated().contains { index, lock in
        guard candidate.start < lock.end, lock.start < candidate.end else { return false }
        return !flexible.contains(index) || !Self.yukibaPreservesGlyph(candidate.gram,
          offset: lock.start - candidate.start, span: candidate.end - candidate.start, locked: lock.gram)
      }
    }
    let manualIndices = Array(candidates.count..<(candidates.count + manual.count))
    let resegmentable = Set(flexible.map { manualIndices[$0] })
    candidates.append(contentsOf: manual)
    // Fragment constraints are applied before retention/DP, not after a winner.
    // No explicit locks are present when a fragment lease exists.
    if eventMode,!activeYukibaFragments.isEmpty {
      guard manual.isEmpty else {return reject(.overlappingLocks)}
      candidates.removeAll{!yukibaFragmentAllows(start:$0.start,end:$0.end,surface:$0.gram.current)}
    }
    guard !candidates.isEmpty else { return reject(.emptyLattice) }
    primaryRouteGeneration &+= 1
    let input=SengenComposition.PrimaryRouteInput(generation:primaryRouteGeneration,
      requestID:FIUUID(),readings:readings,candidates:candidates,precedingContext:sengenPrecedingContext,
      manualCandidateIndices:manualIndices,hasContextualGrams:hasContextual,
      appendPrefix:eventMode ? nativeAppendPrefix : nil,
      shortChoices:eventMode ? activeYukibaShortChoices : [:],
      shortWeights:eventMode ? activeYukibaShortWeights : [:],
      resegmentableManualIndices: resegmentable)
    resolvingPrimaryRoute=true
    primaryRouteReentered=false
    let plan=provider(input)
    resolvingPrimaryRoute=false
    // A provider is trusted to have no external side effects. Detect
    // unintended mutation of the configuration and restore the saved value.
    guard config==original,mostRecentPathScore==originalScore else {
      config=original;mostRecentPathScore=originalScore
      lastPrimaryRoute = .invalid
      return reject(.providerMutation)
    }
    guard !primaryRouteReentered else { lastPrimaryRoute = .reentered; return reject(.reentry) }
    guard let plan else { lastPrimaryRoute = .declined; return reject(.providerDecline) }
    lastPrimaryRoute = .invalid
    lastPrimaryRejection = .invalidPlan
    guard plan.generation==input.generation,plan.requestID==input.requestID,plan.score.isFinite,
      (1...count).contains(plan.candidateIndices.count),
      Set(manualIndices).subtracting(resegmentable).isSubset(of:Set(plan.candidateIndices)) else { return false }
    var next=0
    var staged=original
    var path=[SengenComposition.GramInPath]()
    for index in plan.candidateIndices {
      guard candidates.indices.contains(index) else { return false }
      let c=candidates[index],length=c.end-c.start
      guard c.start==next,c.end<=count,
        let actual=config.segments[c.start][length],actual.id==c.nodeID,
        var node=staged.segments[c.start][length],node.id==c.nodeID
      else { return false }
      let isManual=manualIndices.contains(index)
      if isManual {
        guard actual.isExplicitlyOverridden,node.isExplicitlyOverridden,
          actual.currentGramIndex==c.gramIndex,node.currentGramIndex==c.gramIndex,
          let gram=node.currentGram,gram.id==c.gram.id,gram==c.gram else {return false}
      } else {
        guard node.adoptPrimaryGram(at:c.gramIndex,matching:c.gram) else {return false}
      }
      staged.segments[c.start][length]=node
      let coversManual = isManual || flexible.contains { (c.start..<c.end).contains(manual[$0].start) }
      path.append(.init(gram:c.gram,isExplicit:coversManual))
      next=c.end
    }
    guard next==count,path.flatMap(\.keyArray)==readings else { return false }
    if memoryOnly && plan.exactMemorySurface == nil {return false}
    // A provider may decline, but cannot publish a competing ordinary route
    // while an exact memory lease is active. The base lane then proves the
    // same snapshot against the raw lattice, or records a miss and decodes.
    if eventMode && yukibaExclusiveEnabled,let expected=activeYukibaExactSurface {
      guard let declared=plan.exactMemorySurface,
        declared.unicodeScalars.elementsEqual(expected.unicodeScalars) else {return false}
    }
    if let required=plan.exactMemorySurface {
      guard manualIndices.isEmpty,required.count==count,
        path.map(\.value).joined().unicodeScalars.elementsEqual(required.unicodeScalars)
      else { return false }
    }
    staged.assembledSentence=path
    config=staged
    mostRecentPathScore=plan.score
    lastPrimaryRoute = .adopted
    lastPrimaryRejection = .none
    if eventMode && yukibaExclusiveEnabled && plan.exactMemorySurface == nil {
      publishYukibaFragmentEvidence()
    }
    return true
  }
}
