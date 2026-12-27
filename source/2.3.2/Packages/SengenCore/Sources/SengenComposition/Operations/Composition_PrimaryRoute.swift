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
  /// Evidence for one actual explicit candidate, separate from its moving
  /// reading coordinate. Only an unchanged node AND gram may authorize it.
  public struct ManualSelectionEvidence: Sendable {
    public let nodeID:FIUUID
    public let gramID:FIUUID
    public let candidate:CandidatePair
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
    // Non-nil only when a large raw span was restricted to an exact memory lease.
    public let exactOverflowProjectionSurface: String?
    /// Single-reading overflow uses the existing native retention, not a raw top-N cut.
    public static let maximumNativeSingleReadingSupply = 768
    public let allowsNativeSingleReadingOverflow: Bool
    public let appendPrefix: String?
    public let shortChoices:[Int:String]
    public let shortWeights:[Int:Double]
    public let rejections:YukibaRejectionBias.Snapshot
    public init(generation: UInt64, requestID: FIUUID, readings: [String],
      candidates: [PrimaryCandidate], precedingContext: String? = nil,
      manualCandidateIndices: [Int] = [], hasContextualGrams: Bool = false, appendPrefix: String? = nil,
      shortChoices:[Int:String]=[:],shortWeights:[Int:Double]=[:],
      resegmentableManualIndices: Set<Int> = [],rejections:YukibaRejectionBias.Snapshot=[:],
      exactOverflowProjectionSurface: String? = nil,
      allowsNativeSingleReadingOverflow: Bool = false) {
      self.generation=generation; self.requestID=requestID; self.readings=readings
      self.candidates=candidates; self.precedingContext=precedingContext
      self.manualCandidateIndices=manualCandidateIndices; self.hasContextualGrams=hasContextualGrams
      self.resegmentableManualIndices = resegmentableManualIndices
      self.exactOverflowProjectionSurface = exactOverflowProjectionSurface
      self.allowsNativeSingleReadingOverflow = allowsNativeSingleReadingOverflow
      self.appendPrefix=appendPrefix
      self.shortChoices=shortChoices;self.shortWeights=shortWeights
      self.rejections = rejections.count<=31 ? rejections : [:]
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

  /// Native single-glyph request eligibility. A prior whole-word lock
  /// may require decomposition; its feasibility is checked transactionally.
  internal func yukibaManualGlyphIndex(_ candidate:SengenComposition.CandidatePair,at position:Int)->Int? {
    guard yukibaExclusiveEnabled,(1...32).contains(length),
      keys.indices.contains(position),segments.indices.contains(position),
      candidate.keyArray.count==1,let reading=candidate.keyArray.first,
      !reading.isEmpty,!reading.hasPrefix("_"),
      keys[position].count==1,keys[position].isValid,keys[position].first==reading,
      let node=segments[position][1] else {return nil}
    return node.grams.firstIndex {
      $0.keyArray==candidate.keyArray && $0.current.unicodeScalars.elementsEqual(candidate.value.unicodeScalars) &&
      $0.probability.isFinite && $0.backoff.isFinite && Self.yukibaCanResegment($0,length:1)
    }
  }

  public func yukibaCanApplyManualGlyph(_ candidate:SengenComposition.CandidatePair,at position:Int)->Bool {
    yukibaManualGlyphIndex(candidate,at:position) != nil
  }

  /// Prevent the candidate-window fallback from dismantling an explicit
  /// word when an otherwise requested single glyph is not in the lattice.
  public func yukibaHasManualWordCovering(at position:Int)->Bool {
    guard yukibaExclusiveEnabled,(1...32).contains(length),
      keys.indices.contains(position),segments.count==length else {return false}
    for start in 0...position {
      for span in segments[start].keys where span>1 && span<=length-start && position-start<span {
        if segments[start][span]?.isExplicitlyOverridden==true {return true}
      }
    }
    return false
  }

  /// Resolve a legal word at the candidate cursor using the same overlapping
  /// node order as the original candidate API. Never synthesize a gram.
  private func yukibaManualCandidateLocation(_ candidate:SengenComposition.CandidatePair,
    at position:Int)->(start:Int,index:Int)? {
    let span=candidate.keyArray.count
    guard yukibaExclusiveEnabled,(1...32).contains(length),keys.indices.contains(position),
      segments.count==length,(1...32).contains(span),candidate.value.count==span,
      candidate.value.unicodeScalars.allSatisfy({$0.properties.isIdeographic}) else {return nil}
    if span==1 {
      return yukibaManualGlyphIndex(candidate,at:position).map{(position,$0)}
    }
    for hit in fetchOverlappingNodes(at:position) where hit.segLength==span {
      let start=hit.location
      guard start>=0,span<=length-start,
        (0..<span).allSatisfy({ offset in
          let key=keys[start+offset],reading=candidate.keyArray[offset]
          return key.count==1 && key.isValid && key.first==reading && !reading.isEmpty && !reading.hasPrefix("_")
        }) else {continue}
      if let index=hit.node.grams.firstIndex(where:{
        $0.isUnigram && !$0.isReadingMismatched && $0.keyArray==candidate.keyArray &&
          $0.current.unicodeScalars.elementsEqual(candidate.value.unicodeScalars) &&
          $0.probability.isFinite && $0.backoff.isFinite
      }) {return (start,index)}
    }
    return nil
  }

  /// Eligibility is separate from availability: a failed legal Han request
  /// must not fall through to unconstrained neighbor consolidation.
  public func yukibaUsesManualSurfaceEdit(_ candidate:SengenComposition.CandidatePair)->Bool {
    yukibaExclusiveEnabled && (1...32).contains(length) &&
      (1...32).contains(candidate.keyArray.count) && candidate.value.count==candidate.keyArray.count &&
      keys.allSatisfy{$0.count==1 && $0.isValid} &&
      candidate.value.unicodeScalars.allSatisfy{$0.properties.isIdeographic}
  }

  private func yukibaManualReplacementSurface(_ candidate:SengenComposition.CandidatePair,
    range:Range<Int>)->[Character]? {
    guard range.lowerBound>=0,range.upperBound<=length,range.count==candidate.value.count,
      assembledSentence.totalKeyCount==length,
      assembledSentence.allSatisfy({$0.value.count==$0.keyArray.count}),
      assembledSentence.flatMap(\.keyArray)==keys.map(\.first) else {return nil}
    var result=Array(assembledSentence.values.joined())
    guard result.count==length else {return nil}
    result.replaceSubrange(range,with:candidate.value)
    return result
  }

  // Both routes use this before pruning/scoring. The ordinary typing path
  // has no edit surface and does not allocate a character array per edge.
  internal func yukibaManualSurfaceAllows(start:Int,end:Int,surface:String)->Bool {
    guard let desired=yukibaManualEditSurface else {return true}
    guard desired.count==length,start>=0,end>start,end<=desired.count,
      surface.count==end-start else {return false}
    return surface.unicodeScalars.elementsEqual(String(desired[start..<end]).unicodeScalars)
  }

  /// Preview the same legal transaction without committing its grid,
  /// provenance, surface or memory evidence. No selection observation.
  public func withYukibaManualPreview(_ candidate:SengenComposition.CandidatePair,at position:Int,
    body:()->Void)->Bool {
    let original=config,score=mostRecentPathScore,surface=yukibaManualEditSurface,append=nativeAppendPrefix
    let evidence=lastYukibaFragmentEvidence,outcome=lastExclusiveOutcome
    let route=lastPrimaryRoute,rejection=lastPrimaryRejection,filtered=lastPrimaryFilteredGrams,homa=lastAssemblyHomaRuns
    defer {
      config=original;mostRecentPathScore=score;yukibaManualEditSurface=surface;nativeAppendPrefix=append
      lastYukibaFragmentEvidence=evidence;lastExclusiveOutcome=outcome
      lastPrimaryRoute=route;lastPrimaryRejection=rejection;lastPrimaryFilteredGrams=filtered;lastAssemblyHomaRuns=homa
    }
    guard yukibaApplyManualCandidate(candidate,at:position) != nil else {return false}
    body();return true
  }

  /// Preserve every manually selected glyph outside the new selection.
  /// A partially overlapped whole-word lock becomes legal single-glyph
  /// anchors; a fully replaced lock is deliberately removed.
  public func yukibaApplyManualCandidate(_ candidate:SengenComposition.CandidatePair,at position:Int,
    expectedStart:Int?=nil)->Int? {
    guard !resolvingPrimaryRoute,
      let target=yukibaManualCandidateLocation(candidate,at:position),
      expectedStart.map({$0==target.start}) ?? true else {return nil}
    let original=config,score=mostRecentPathScore
    let selected=target.start..<target.start+candidate.keyArray.count
    var pins=[(start:Int,span:Int,index:Int)]()
    pins.append((target.start,selected.count,target.index))
    var replaced=Set<Int>(),occupied=Set<Int>()
    var affected=selected
    var retained=[(start:Int,span:Int)]()
    var staged=original
    for start in original.segments.indices {
      guard original.segments[start].keys.count<=32 else {return nil}
      for span in original.segments[start].keys.sorted() {
        guard span>0,span<=length-start else {return nil}
        guard let node=original.segments[start][span],node.isExplicitlyOverridden else {continue}
        let range=start..<start+span
        guard range.allSatisfy({occupied.insert($0).inserted}) else {return nil}
        if !range.overlaps(selected) {
          retained.append((start,span));continue
        }
        // Mark the exact original lock for removal, not its neighbours.
        replaced.insert(start*33+span)
        affected=min(affected.lowerBound,start)..<max(affected.upperBound,range.upperBound)
        if range.allSatisfy({selected.contains($0)}) {continue}
        guard let gram=node.currentGram,gram.isUnigram,!gram.isReadingMismatched,
          gram.keyArray.count==span,gram.current.count==span,
          gram.current.unicodeScalars.allSatisfy({$0.properties.isIdeographic}) else {return nil}
        let glyphs=Array(gram.current)
        for offset in 0..<span where !selected.contains(start+offset) {
          let pair=SengenComposition.CandidatePair(keyArray:[gram.keyArray[offset]],value:String(glyphs[offset]))
          guard let index=yukibaManualGlyphIndex(pair,at:start+offset) else {return nil}
          pins.append((start+offset,1,index))
        }
      }
    }
    for start in staged.segments.indices {
      for span in staged.segments[start].keys.sorted() where (start..<start+span).overlaps(affected) {
        guard var node=staged.segments[start][span] else {return nil}
        if replaced.contains(start*33+span) || (node.isOverridden && !node.isExplicitlyOverridden) {
          node.reset();staged.segments[start][span]=node
        }
      }
    }
    for pin in pins {
      guard var node=staged.segments[pin.start][pin.span],node.grams.indices.contains(pin.index) else {return nil}
      node.overrideStatus = .init(overridingScore:114_514,currentOverrideType:.withSpecified,
        isExplicitlyOverridden:true,currentUnigramIndex:pin.index)
      staged.segments[pin.start][pin.span]=node
    }
    let suppression=yukibaSuppressExactMemory,append=nativeAppendPrefix
    let priorSurface=yukibaManualEditSurface
    // Exact displayed glyphs, not exact words. Only an aligned, complete
    // original path is a trustworthy basis for a reading-coordinate edit.
    guard let desired=yukibaManualReplacementSurface(candidate,range:selected) else {return nil}
    let priorEvidence=lastYukibaFragmentEvidence,priorOutcome=lastExclusiveOutcome
    let priorRoute=lastPrimaryRoute,priorRejection=lastPrimaryRejection
    let priorFiltered=lastPrimaryFilteredGrams,priorHoma=lastAssemblyHomaRuns
    var success=false
    defer {
      yukibaSuppressExactMemory=suppression
      if !success {
        yukibaManualEditSurface=priorSurface
        config=original;mostRecentPathScore=score;nativeAppendPrefix=append
        lastYukibaFragmentEvidence=priorEvidence;lastExclusiveOutcome=priorOutcome
        lastPrimaryRoute=priorRoute;lastPrimaryRejection=priorRejection
        lastPrimaryFilteredGrams=priorFiltered;lastAssemblyHomaRuns=priorHoma
      }
    }
    config=staged;yukibaSuppressExactMemory=true;nativeAppendPrefix=nil
    yukibaManualEditSurface=desired
    let path=assemble()
    guard lastExclusiveOutcome != .noRoute,path.totalKeyCount==length,
      path.values.joined().unicodeScalars.elementsEqual(String(desired).unicodeScalars) else {return nil}
    for pin in pins {
      guard let gram=staged.segments[pin.start][pin.span]?.grams[pin.index],
        yukibaHasExplicitSelection(.init(keyArray:gram.keyArray,value:gram.current),at:pin.start),
        let hit=path.findGram(at:pin.start),hit.range.contains(pin.start) else {return nil}
      if pin.span==1,hit.range.count>1 {
        let offset=pin.start-hit.range.lowerBound
        guard !hit.gram.isReadingMismatched,hit.gram.value.count==hit.range.count,
          hit.gram.keyArray.count==hit.range.count,hit.gram.keyArray[offset]==gram.keyArray[0],
          String(Array(hit.gram.value)[offset]).unicodeScalars.elementsEqual(gram.current.unicodeScalars)
        else {return nil}
      } else {
        guard hit.range.lowerBound==pin.start,hit.range.count==pin.span,
          hit.gram.keyArray==gram.keyArray,
          hit.gram.value.unicodeScalars.elementsEqual(gram.current.unicodeScalars) else {return nil}
      }
    }
    for lock in retained {
      guard let node=original.segments[lock.start][lock.span],let gram=node.currentGram,
        config.segments[lock.start][lock.span]==node,
        let hit=path.findGram(at:lock.start),hit.range.contains(lock.start) else {return nil}
      if lock.span==1,hit.range.count>1 {
        let offset=lock.start-hit.range.lowerBound
        guard !hit.gram.isReadingMismatched,hit.gram.value.count==hit.range.count,
          hit.gram.keyArray.count==hit.range.count,hit.gram.keyArray[offset]==gram.keyArray.first,
          String(Array(hit.gram.value)[offset]).unicodeScalars.elementsEqual(gram.current.unicodeScalars)
        else {return nil}
      } else {
        guard hit.range.lowerBound==lock.start,hit.range.count==lock.span,
          hit.gram.keyArray==gram.keyArray,
          hit.gram.value.unicodeScalars.elementsEqual(gram.current.unicodeScalars) else {return nil}
      }
    }
    success=true
    return target.start
  }

  public func yukibaApplyManualGlyph(_ candidate:SengenComposition.CandidatePair,at position:Int)->Bool {
    candidate.keyArray.count==1 && yukibaApplyManualCandidate(candidate,at:position) != nil
  }

  public func yukibaManualSelectionEvidence(_ candidate:SengenComposition.CandidatePair,
    at position:Int)->SengenComposition.ManualSelectionEvidence? {
    guard (1...32).contains(length),(1...32).contains(candidate.keyArray.count),
      yukibaHasExplicitSelection(candidate,at:position),
      let node=segments[position][candidate.keyArray.count],let gram=node.currentGram
    else {return nil}
    return .init(nodeID:node.id,gramID:gram.id,candidate:candidate)
  }

  /// Bounded commit-time resolution of surviving manual choices. Repeated
  /// identical readings and surfaces cannot impersonate a deleted node.
  /// Deliberately do not transfer evidence to decomposed survivor locks.
  public func yukibaResolveManualEvidence(_ evidence:[SengenComposition.ManualSelectionEvidence])
    ->[Int:SengenComposition.ManualSelectionEvidence] {
    guard !evidence.isEmpty,evidence.count<=32,(1...32).contains(length),
      segments.count==length else {return [:]}
    var byID=[FIUUID:SengenComposition.ManualSelectionEvidence]()
    for entry in evidence {
      guard byID.updateValue(entry,forKey:entry.nodeID)==nil else {return [:]}
    }
    var result=[Int:SengenComposition.ManualSelectionEvidence](),seen=Set<FIUUID>()
    for start in segments.indices {
      guard segments[start].keys.count<=32 else {return [:]}
      for span in segments[start].keys {
        guard span>0,span<=length-start else {return [:]}
        guard let node=segments[start][span],let entry=byID[node.id] else {continue}
        guard seen.insert(node.id).inserted else {return [:]}
        guard node.isExplicitlyOverridden,let gram=node.currentGram,
          gram.id==entry.gramID,span==entry.candidate.keyArray.count,
          gram.keyArray==entry.candidate.keyArray,
          gram.current.unicodeScalars.elementsEqual(entry.candidate.value.unicodeScalars)
        else {continue}
        guard result.updateValue(entry,forKey:start)==nil else {return [:]}
      }
    }
    return result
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
    var usedExactOverflowProjection = false
    var usedNativeSingleReadingOverflow = false
    let exactSurface = eventMode && yukibaExclusiveEnabled ? activeYukibaExactSurface : nil
    let exactCharacters = exactSurface.flatMap { surface -> [Character]? in
      guard surface.count == count, surface.unicodeScalars.prefix(65).count <= 64 else { return nil }
      return Array(surface)
    }
    for start in 0..<count {
      for length in config.segments[start].keys.sorted() {
        guard (1...10).contains(length), length<=count-start,
          let node=config.segments[start][length], !node.grams.isEmpty
        else { return reject(.nodeSpan) }
        guard (!node.isOverridden || (eventMode && node.isExplicitlyOverridden)),
          (!node.isExplicitlyOverridden || eventMode) else {return reject(.nodeOverride)}
        let keys=Array(readings[start..<start+length])
        // Preserve the raw event budget. An exact lease may restrict by
        // surface; the native single-reading lane sends the entire bounded
        // supply to its existing retention stage, not a lexical prefix.
        guard node.grams.count <= 4096 - rawCount else {
          lastPrimaryRoute = .resourceCap; return reject(.rawCap)
        }
        let projectedSurface: String?
        if node.grams.count > 256 {
          if let exactCharacters, !node.isExplicitlyOverridden {
            projectedSurface = String(exactCharacters[start..<start+length])
            usedExactOverflowProjection = true
          } else if filterInvalid, exactSurface == nil, length == 1,
            node.grams.count <= SengenComposition.PrimaryRouteInput.maximumNativeSingleReadingSupply {
            projectedSurface = nil
            usedNativeSingleReadingOverflow = true
          } else {
            lastPrimaryRoute = .resourceCap; return reject(.rawCap)
          }
        } else { projectedSurface = nil }
        rawCount += node.grams.count
        var projectedCount = 0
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
          guard yukibaManualSurfaceAllows(start:start,end:start+length,surface:gram.current) else {
            if node.isExplicitlyOverridden,node.currentGramIndex==index {return reject(.missingLocks)}
            continue
          }
          if let projectedSurface {
            guard gram.current.unicodeScalars.elementsEqual(projectedSurface.unicodeScalars) else { continue }
            projectedCount += 1
            guard projectedCount <= 256 else {
              lastPrimaryRoute = .resourceCap; return reject(.rawCap)
            }
          }
          if node.isExplicitlyOverridden {
            if node.currentGramIndex==index { manual.append(candidate) }
          } else { candidates.append(candidate) }
        }
      }
    }
    // Manual choices are fixed native spans, not scores. Remove ALL
    // competing/crossing edges before the provider sees the lattice.
    guard !usedExactOverflowProjection || (manual.isEmpty && activeYukibaFragments.isEmpty) else {
      return reject(.missingLocks)
    }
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
      resegmentableManualIndices: resegmentable,
      rejections:eventMode ? activeYukibaRejections : [:],
      exactOverflowProjectionSurface:usedExactOverflowProjection ? exactSurface : nil,
      allowsNativeSingleReadingOverflow:usedNativeSingleReadingOverflow)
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
    if let desired=yukibaManualEditSurface,
      !path.values.joined().unicodeScalars.elementsEqual(String(desired).unicodeScalars) {return false}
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
