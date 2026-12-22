// SPDX-License-Identifier: MulanPSL-2.0
// E-R2-A: offline proof of control transfer; not a live facade lease.
import SengenComposition
import YukibaEngine

public enum YukibaNativePrimaryPrototype {
  public struct AuthorizedGram: Sendable {
    public let gram: SengenComposition.Gram
    public let origin: YukibaLexiconOrigin
    public init(gram:SengenComposition.Gram,origin:YukibaLexiconOrigin) {
      self.gram=gram;self.origin=origin
    }
  }
  /// A caller must resolve the existing P1 v2/v3 key against the current
  /// complete reading and context before supplying this event-local decision.
  /// Never persisted here; legacy v1, unavailable store, stale lease or
  /// ambiguous context must decline. Learned and short recall share the
  /// same exact-surface constraint, not a second lexical bonus.
  public enum ExactMemory: Sendable, Equatable {
    case none
    case required(surface: String)
    case unavailable
  }

  /// Caller supplies immutable, independently audited source batches for
  /// this offline fixture. Every candidate must match an authorized gram
  /// in full (including score/backoff). Unknown/personal anywhere abstains.
  /// Never install this fixed-snapshot adapter into a live input session.
  public static func provider(readings:[String],batches:[[String]:[AuthorizedGram]],
    contextDecoder: YukibaS1Decoder? = nil, exactMemory: ExactMemory = .none) -> SengenComposition.PrimaryRouteProvider {
    { input in
      guard input.readings==readings else {return nil}
      return decode(input,batches:batches,contextDecoder:contextDecoder,exactMemory:exactMemory)
    }
  }

  public static func decode(_ input:SengenComposition.PrimaryRouteInput,
    batches:[[String]:[AuthorizedGram]], contextDecoder: YukibaS1Decoder? = nil,
    exactMemory: ExactMemory = .none,
    allowVerifiedUserDictionary: Bool = false,
    incrementalSession:YukibaS1Decoder.NativeIncrementalSession? = nil,
    researchRetention: YukibaNativeRetentionStrategy = .baseline,
    researchObservation: (@Sendable (YukibaS1Preparation, YukibaS1Analysis?) -> Void)? = nil) -> SengenComposition.PrimaryRoutePlan? {
    // Explicit detached diagnostic only. Do not combine experiments with a
    // live incremental session or authorize personal input through a report.
    if researchRetention != .baseline || researchObservation != nil {
      guard incrementalSession == nil, exactMemory == .none,
        !allowVerifiedUserDictionary, input.manualCandidateIndices.isEmpty,
        input.shortChoices.isEmpty, input.shortWeights.isEmpty, input.rejections.isEmpty,
        !input.hasContextualGrams else { return nil }
    }
    let contextDecoder=incrementalSession?.decoder ?? contextDecoder
    guard let reading=YukibaReadingInput(generation:input.generation,syllables:input.readings),
      (1...(contextDecoder == nil ? 16 : YukibaS1LatticeBuilder.maximumNativeInputSyllables)).contains(reading.syllables.count),
      input.candidates.count<=4096, batches.count<=275,
      contextDecoder == nil || contextDecoder?.nativeUnified == true else { return nil }
    let required: [Character]?
    switch exactMemory {
    case .unavailable: return nil
    case .none: required = nil
    case .required(let surface):
      guard contextDecoder?.nativeUnified == true, reading.syllables.count >= 2,
        surface.count == reading.syllables.count,
        surface.unicodeScalars.count <= 64 else { return nil }
      required = Array(surface)
    }
    if let projected=input.exactOverflowProjectionSurface {
      guard let required, projected.unicodeScalars.elementsEqual(String(required).unicodeScalars) else {return nil}
    }
    guard !input.allowsNativeSingleReadingOverflow || contextDecoder?.nativeUnified == true else { return nil }
    let manual=Set(input.manualCandidateIndices)
    guard manual.count==input.manualCandidateIndices.count,
      input.resegmentableManualIndices.isSubset(of: manual),
      manual.allSatisfy({input.candidates.indices.contains($0)}),
      required == nil || manual.isEmpty,
      required != nil || !input.hasContextualGrams else {return nil}
    let rejectionMachine = reading.syllables.count>1 && required==nil && manual.isEmpty
      ? SengenComposition.YukibaRejectionBias.PrefixMachine(rejections:input.rejections) : nil
    // Lexical-only fixture has no prefix state; let the real base route handle it.
    if rejectionMachine != nil && contextDecoder == nil {return nil}
    let allowsPersonal = required != nil || !manual.isEmpty || allowVerifiedUserDictionary
    var authorized=[[String]:[SengenComposition.Gram:AuthorizedGram]]()
    var total=0
    for (keys,batch) in batches {
      let supplyLimit = input.allowsNativeSingleReadingOverflow && keys.count == 1
        ? YukibaS0Retention.maximumNativeSingleReadingSupply : 256
      guard (1...10).contains(keys.count),batch.count<=supplyLimit,total<=4096-batch.count
      else {return nil}
      total+=batch.count
      var map=[SengenComposition.Gram:AuthorizedGram]()
      for item in batch {
        guard item.origin == .factory || item.origin == .moeConcised || item.origin == .supplemental ||
          (allowsPersonal && item.origin == .userDictionary),
          item.gram.isUnigram,item.gram.keyArray==keys,item.gram.probability.isFinite,
          item.gram.backoff.isFinite else {return nil}
        if let old=map[item.gram],old.origin != item.origin ||
          !old.gram.current.unicodeScalars.elementsEqual(item.gram.current.unicodeScalars) {return nil}
        map[item.gram]=item
      }
      authorized[keys]=map
    }
    // E-R2-B: retain audited raw spans before clipping; use one unified DP.
    // Default nil preserves the E-R2-A lexical fixture.
    var bySpan=[Int:[Int:[Int]]]()
    var origins=[Int:YukibaLexiconOrigin]()
    for (i,c) in input.candidates.enumerated() {
      guard c.start>=0,c.end>c.start,c.end<=reading.syllables.count,
        c.gram.keyArray==Array(reading.syllables[c.start..<c.end]) else {return nil}
      // In exact recall only matching edges can participate. Do not mark
      // other personal or unknown edges as public to get a route.
      if let required, !c.gram.current.unicodeScalars.elementsEqual(
        String(required[c.start..<c.end]).unicodeScalars) { continue }
      guard let match=authorized[c.gram.keyArray]?[c.gram],
        match.gram.current.unicodeScalars.elementsEqual(c.gram.current.unicodeScalars)
      else {return nil}
      guard match.origin != .userDictionary || required != nil || manual.contains(i) || allowVerifiedUserDictionary else {return nil}
      origins[i]=match.origin
      bySpan[c.start,default:[:]][c.end,default:[]].append(i)
    }
    let isolatedChoice = required==nil && manual.isEmpty
      ? SengenComposition.YukibaShortBias.isolatedSingleChoice(readingCount:reading.syllables.count,
        precedingContext:input.precedingContext,choices:input.shortChoices,weights:input.shortWeights) : nil
    var competing = -Double.infinity
    if let isolatedChoice {
      for i in bySpan[0]?[1] ?? [] where !input.candidates[i].gram.current.unicodeScalars.elementsEqual(isolatedChoice.unicodeScalars) {
        let candidate=input.candidates[i]
        let penalty=SengenComposition.YukibaRejectionBias.adjustment(start:candidate.start,end:candidate.end,
          surface:candidate.gram.current,rejections:input.rejections)
        competing=max(competing,candidate.gram.probability+penalty)
      }
    }
    var wholeOffsets=[Range<Int>:Double]()
    if contextDecoder?.nativeUnified==true,(2...32).contains(reading.syllables.count),required==nil,manual.isEmpty,
      input.shortChoices.isEmpty,input.shortWeights.isEmpty,input.rejections.isEmpty,
      input.precedingContext?.isEmpty != false,!input.hasContextualGrams,
      input.candidates.allSatisfy({
        SengenComposition.YukibaWholeWordBias.eligible($0.gram,span:$0.end-$0.start)
      }),!origins.values.contains(.userDictionary) {
      var best=[Range<Int>:Double]()
      for (start,ends) in bySpan {
        for (end,indices) in ends {
          if let score=indices.lazy.map({input.candidates[$0].gram.probability}).max() {
            best[start..<end]=score
          }
        }
      }
      wholeOffsets=SengenComposition.YukibaWholeWordBias.localOffsets(length:reading.syllables.count,best:best)
    }
    func effectiveScore(_ i:Int)->Double {
      let c=input.candidates[i]
      let adjusted = c.gram.probability + (required==nil && !manual.contains(i) ?
        SengenComposition.YukibaShortBias.adjustment(start:c.start,end:c.end,surface:c.gram.current,choices:input.shortChoices,weights:input.shortWeights)
        + (rejectionMachine == nil ? SengenComposition.YukibaRejectionBias.adjustment(start:c.start,end:c.end,
          surface:c.gram.current,rejections:input.rejections) : 0) : 0)
      if let isolatedChoice,c.start==0,c.end==1,
        c.gram.current.unicodeScalars.elementsEqual(isolatedChoice.unicodeScalars) {
        return SengenComposition.YukibaShortBias.isolatedSingleScore(adjusted:adjusted,competing:competing)
      }
      guard let delta=wholeOffsets[c.start..<c.end] else {return adjusted}
      return SengenComposition.YukibaWholeWordBias.adjusted(adjusted,offset:delta)
    }
    // With one exact reading and no context/personal evidence, use the
    // same audited lexical ordering as the ordinary candidate window.
    // Do not let a character-only language model override the reading prior.
    if contextDecoder?.nativeUnified==true,reading.syllables.count==1,
      required==nil,manual.isEmpty,input.precedingContext?.isEmpty != false,
      input.shortChoices.isEmpty,input.shortWeights.isEmpty,input.rejections.isEmpty,
      !input.hasContextualGrams,researchObservation==nil,
      let best=(bySpan[0]?[1] ?? []).max(by:{ lhs,rhs in
        let x=effectiveScore(lhs),y=effectiveScore(rhs)
        return x==y ? lhs>rhs : x<y
      }) {
      return .init(generation:input.generation,requestID:input.requestID,
        candidateIndices:[best],score:effectiveScore(best),exactMemorySurface:nil)
    }
    let lookup: (Int,Int,[String]) -> [YukibaLexicalHit] = { start,end,_ in
      (bySpan[start]?[end] ?? []).compactMap { i in
        let c=input.candidates[i]
        guard let origin=origins[i] else { return nil }
        return YukibaLexicalHit(text:c.gram.current,syllables:c.gram.keyArray,
          score:effectiveScore(i),origin:origin)
      }
    }
    let lattice: YukibaCandidateLattice?
    var researchPreparation: YukibaS1Preparation?
    if let contextDecoder {
      let prepared=YukibaS1LatticeBuilder.prepare(input:reading,decoder:contextDecoder,
        allowVerifiedPersonalMemory:allowsPersonal,precedingContext:input.precedingContext,
        protectedMemorySurface:{ start,end in
          // Reserve only an existing audited edge that agrees with every
          // full-strength remembered position covered by this span.
          // Decaying evidence below unit weight remains a score, not a reservation.
          guard required==nil,manual.isEmpty else {return nil}
          let positions=(start..<end).filter {
            input.shortChoices[$0] != nil && (input.shortWeights[$0] ?? 1)==1
          }
          guard !positions.isEmpty else {return nil}
          let matching=(bySpan[start]?[end] ?? []).filter { i in
            let chars=Array(input.candidates[i].gram.current)
            guard chars.count==end-start else {return false}
            return positions.allSatisfy { input.shortChoices[$0]==String(chars[$0-start]) }
          }
          return matching.max { lhs,rhs in
            let a=effectiveScore(lhs),b=effectiveScore(rhs)
            return a==b ? lhs>rhs : a<b
          }.map { input.candidates[$0].gram.current }
        },allowsNativeSingleReadingOverflow:input.allowsNativeSingleReadingOverflow,
        nativeRetentionStrategy:researchRetention,lookupSpan:lookup)
      lattice=prepared.lattice
      if researchObservation != nil { researchPreparation=prepared }
    } else {
      lattice=YukibaR1LatticeBuilder.build(input:reading,lookupSpan:lookup)
    }
    guard let lattice else {
      if let researchPreparation { researchObservation?(researchPreparation,nil) }
      return nil
    }
    let selected: YukibaDecodedPath?
    if let contextDecoder {
      if let incrementalSession,required==nil,manual.isEmpty,rejectionMachine==nil,
        !lattice.edges.contains(where:{$0.origin == .userDictionary || $0.origin == .legacyMerged}) {
        selected=incrementalSession.analyze(lattice,precedingContext:input.precedingContext,
          appendPrefix:input.appendPrefix)?.path
      } else {
        incrementalSession?.clear()
        let transition:YukibaS1Decoder.PrefixMemoryTransition?
        if let machine=rejectionMachine {
          transition = { state,start,end,surface in
            machine.advance(state:state,start:start,end:end,surface:surface)
          }
        } else {transition=nil}
        let analysis=contextDecoder.analyze(lattice,allowVerifiedPersonalMemory:allowsPersonal,
          precedingContext:input.precedingContext,appendPrefix:required == nil ? input.appendPrefix : nil,
          prefixMemoryTransition:transition)
        if let researchPreparation { researchObservation?(researchPreparation,analysis) }
        selected=analysis?.path
      }
    }
    else { selected=YukibaR2Decoder().decode(lattice) }
    guard let route=selected,route.isComplete(on:lattice),
      required == nil || route.text.unicodeScalars.elementsEqual(String(required!).unicodeScalars)
    else {return nil}
    let edges=Dictionary(uniqueKeysWithValues:lattice.edges.map{($0.id,$0)})
    var indices=[Int]()
    for id in route.edgeIDs {
      guard let e=edges[id],let index=bySpan[e.start]?[e.end]?.first(where:{ i in
        let c=input.candidates[i]
        return c.gram.current.unicodeScalars.elementsEqual(e.text.unicodeScalars) && c.gram.keyArray==e.syllables &&
          effectiveScore(i)==e.lexicalScore && origins[i]==e.origin
      }) else {return nil}
      indices.append(index)
    }
    guard manual.subtracting(input.resegmentableManualIndices).isSubset(of:Set(indices)) else {return nil}
    return .init(generation:input.generation,requestID:input.requestID,candidateIndices:indices,score:route.score,
      exactMemorySurface:required.map { String($0) })
  }
}
