// SPDX-License-Identifier: LGPL-3.0-or-later
// Yukiba independent base decoder and native storage adapter.
// No SengenComposition.PathFinder, node.evaluate, n-gram scoring or external model calls.
import YukibaBaseCore

extension SengenComposition {
  /// A lexical floor for an isolated word span, not a longest-word
  /// constraint. All whole candidates share the same offset so their
  /// relative scores remain comparable; the contextual decoder still scores
  /// other evidence. No raw gram mutation or extra candidates.
  public enum YukibaWholeWordBias {
    public static func eligible(_ gram:Gram,span:Int)->Bool {
      gram.isUnigram && !gram.isReadingMismatched && gram.keyArray.count==span &&
        gram.current.count==span && gram.probability.isFinite && gram.backoff.isFinite &&
        gram.current.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
    }
    public static func offset(first:Double,second:Double,whole:Double)->Double {
      guard first.isFinite,second.isFinite,whole.isFinite else {return 0}
      let split=first+second
      guard split.isFinite,whole<=split else {return 0}
      let target=max(split+0.01,split.nextUp)
      let delta=target-whole
      guard delta.isFinite,delta>0,(whole+delta).isFinite,whole+delta>split else {return 0}
      return delta
    }
    /// Only isolated multi-reading spans (no other multi-span covering
    /// any of their positions) compete against the all-single path.
    /// Deduplicated spans supplied by the adapters; no candidate is removed.
    /// Longer/crossing spans are evidence of an alternative boundary, even
    /// when their lexical score is low. They are never promoted by this rule.
    public static func localOffsets(length:Int,best:[Range<Int>:Double])->[Range<Int>:Double] {
      guard (2...32).contains(length),best.count<=528 else {return [:]}
      var coverage=Array(repeating:0,count:length)
      for (span,score) in best {
        guard span.lowerBound>=0,span.upperBound<=length,!span.isEmpty,score.isFinite else {return [:]}
        if span.count>1 {for p in span {coverage[p]+=1}}
      }
      var result=[Range<Int>:Double]()
      for (span,whole) in best where (2...4).contains(span.count) {
        guard span.allSatisfy({coverage[$0]==1}) else {continue}
        var split=0.0
        var complete=true
        for p in span {
          guard let single=best[p..<p+1] else {complete=false;break}
          split+=single
        }
        guard complete,split.isFinite else {continue}
        let delta=offset(first:split,second:0,whole:whole)
        if delta>0 {result[span]=delta}
      }
      return result
    }
    public static func adjusted(_ score:Double,offset:Double)->Double {
      let value=score+offset
      return value.isFinite ? value : score
    }
  }
  public enum YukibaExclusiveOutcome:String,Sendable {
    case notRequested, contextual, lightContext, base, exactMemory, empty, noRoute
  }
}
extension SengenComposition.Assembler {
  /// One best path per boundary. This is a distinct lexical DP, not the
  /// legacy PathFinder with a different name. It uses only supplied grams.
  /// All explicit nodes are hard constraints, including multi-reading/symbols.
  @discardableResult
  internal func adoptYukibaBaseRoute() -> Bool {
    let n=config.keys.count
    guard config.segments.count==n else {return false}
    if n==0 {
      assembledSentence=[];mostRecentPathScore=0;lastExclusiveOutcome = .empty
      return true
    }
    // Hard locks must be nonoverlapping. Never silently discard a lock.
    var lockAt=[Int:Int]()
    var covered=Array(repeating:false,count:n)
    var pinnedGlyphs: [Int: SengenComposition.Gram] = [:]
    for start in 0..<n {
      for len in config.segments[start].keys.sorted() {
        guard let node=config.segments[start][len],node.isExplicitlyOverridden else {continue}
        guard len>0,len<=n-start,lockAt[start]==nil,
          !(start..<start+len).contains(where:{covered[$0]}) else {return false}
        lockAt[start]=len
        for p in start..<start+len {covered[p]=true}
      }
    }
    for (position, length) in lockAt where length == 1 {
      if let gram = config.segments[position][length]?.currentGram,
        Self.yukibaCanResegment(gram, length: length) {
        pinnedGlyphs[position] = gram
        covered[position] = false
      }
    }
    func legal(_ gram:SengenComposition.Gram,_ start:Int,_ len:Int)->Bool {
      guard gram.segLength==len,!gram.current.isEmpty,gram.probability.isFinite else {return false}
      return gram.keyArray.enumerated().allSatisfy { offset,key in
        config.keys[start+offset].allValues.contains(key)
      }
    }
    struct Step {
      let start:Int
      let length:Int
      let index:Int
      let gram:SengenComposition.Gram
      let explicit:Bool
    }
    // Exact memory is read once, not learned here. Internal edit/consolidation
    // transactions suppress it so it cannot compete with the user's edit.
    let required:String? = !yukibaSuppressExactMemory && lockAt.isEmpty
      ? activeYukibaExactSurface : nil
    let oldPrefix=appendStabilityEnabled ? Array(nativeAppendPrefix ?? "") : []
    func softPenalty(_ gram:SengenComposition.Gram,_ start:Int,_ len:Int)->Double {
      let limit=max(0,oldPrefix.count-2)
      guard start<limit,oldPrefix.count<n,gram.current.count==len else {return 0}
      let chars=Array(gram.current)
      let changes=(start..<min(start+len,limit)).filter{chars[$0-start] != oldPrefix[$0]}.count
      return -0.08 * Double(changes)
    }
    // Reduce each span to its best legal lexical edge BEFORE allocating the
    // position-only DP. Exact matching is a separate hard constraint.
    let rejectionMachine=n>1 && lockAt.isEmpty
      ? SengenComposition.YukibaRejectionBias.PrefixMachine(rejections:activeYukibaRejections) : nil
    func solve(_ exact:[Character]?,stateful:Bool=true,originalOnly:Bool=false) -> (path:[Step],score:Double)? {
      let machine = stateful && exact==nil ? rejectionMachine : nil
      let isolatedChoice = exact==nil && lockAt.isEmpty && activeYukibaFragments.isEmpty &&
        yukibaManualEditSurface==nil
        ? SengenComposition.YukibaShortBias.isolatedSingleChoice(readingCount:n,
          precedingContext:sengenPrecedingContext,choices:activeYukibaShortChoices,weights:activeYukibaShortWeights) : nil
      var steps=[Step]()
      var edges=[YukibaBaseDecoder.Edge]()
      let wholeBiasEligible=(2...32).contains(n) && exact==nil && lockAt.isEmpty && activeYukibaFragments.isEmpty &&
        activeYukibaShortChoices.isEmpty && activeYukibaShortWeights.isEmpty && activeYukibaRejections.isEmpty &&
        yukibaManualEditSurface==nil && sengenPrecedingContext?.isEmpty != false &&
        config.keys.allSatisfy({$0.count==1 && $0.isValid && !$0.first.hasPrefix("_")}) &&
        !config.segments.contains(where:{$0.values.contains(where:{$0.isOverridden || $0.isExplicitlyOverridden})})
      var lexicalBest=[Range<Int>:Double]()
      var allLexicalEligible=true
      for start in 0..<n {
        for len in config.segments[start].keys.sorted() {
          guard len>0,len<=n-start,let node=config.segments[start][len] else {continue}
          if let locked=lockAt[start], pinnedGlyphs[start] == nil {
            guard len==locked else {continue}
          } else if (start..<start+len).contains(where:{covered[$0]}) {continue}
          let glyphPositions = (start..<start+len).filter { pinnedGlyphs[$0] != nil }
          var winner:(Step,Double)?
          var remembered:(Step,Double)?
          var competing = -Double.infinity
          for (index,gram) in node.grams.enumerated() {
            if node.isOverridden || node.isExplicitlyOverridden {
              guard index==node.currentGramIndex else {continue}
            } else if !gram.isUnigram {continue}
            if originalOnly && !node.isOverridden && !node.isExplicitlyOverridden && gram.isReadingMismatched {continue}
            guard legal(gram,start,len),
              yukibaManualSurfaceAllows(start:start,end:start+len,surface:gram.current),
              glyphPositions.allSatisfy({ position in
                guard let locked = pinnedGlyphs[position] else { return false }
                return Self.yukibaPreservesGlyph(gram, offset: position-start, span: len, locked: locked)
              }),
              exact != nil || yukibaFragmentAllows(start:start,end:start+len,surface:gram.current) else {continue}
            if let exact {
              guard gram.isUnigram,!gram.isReadingMismatched,gram.backoff.isFinite,
                gram.current.unicodeScalars.elementsEqual(String(exact[start..<start+len]).unicodeScalars)
              else {continue}
            }
            let flexibleAnchor = len == 1 && pinnedGlyphs[start] != nil
            let local = node.currentOverrideType == .withSpecified && exact==nil && !flexibleAnchor
              ? node.overridingScore : gram.probability
            let score=local+(exact==nil && !node.isOverridden ? softPenalty(gram,start,len)
              + SengenComposition.YukibaShortBias.adjustment(start:start,end:start+len,surface:gram.current,
                choices:activeYukibaShortChoices,weights:activeYukibaShortWeights)
              + (machine == nil ? SengenComposition.YukibaRejectionBias.adjustment(start:start,end:start+len,
                surface:gram.current,rejections:activeYukibaRejections) : 0) : 0)
            guard score.isFinite else {continue}
            if wholeBiasEligible {
              let span=start..<start+len
              allLexicalEligible = allLexicalEligible && SengenComposition.YukibaWholeWordBias.eligible(gram,span:len)
              lexicalBest[span]=max(lexicalBest[span] ?? -Double.infinity,gram.probability)
            }
            let step=Step(start:start,length:len,index:index,gram:gram,explicit:node.isExplicitlyOverridden || !glyphPositions.isEmpty)
            if let isolatedChoice, !node.isOverridden, !node.isExplicitlyOverridden {
              if gram.current.unicodeScalars.elementsEqual(isolatedChoice.unicodeScalars) {
                if remembered==nil || score>remembered!.1 {remembered=(step,score)}
              } else {competing=max(competing,score)}
            }
            if machine != nil {
              // Retain distinct surfaces until the prefix-state DP scores them.
              guard steps.count<4096 else {return nil}
              edges.append(.init(id:steps.count,start:start,end:start+len,score:score))
              steps.append(step)
            } else if winner==nil || score>winner!.1 {
              winner=(step,score)
            }
          }
          if let remembered {
            let boosted=SengenComposition.YukibaShortBias.isolatedSingleScore(adjusted:remembered.1,competing:competing)
            if winner==nil || boosted>winner!.1 {winner=(remembered.0,boosted)}
          }
          if let winner {
            edges.append(.init(id:steps.count,start:start,end:start+len,score:winner.1))
            steps.append(winner.0)
          }
        }
      }
      // Only unambiguous word boundaries receive a lexical floor. Preserve
      // the prior host-context and memory guards, and keep stability scoring
      // separate from the raw lexical floor.
      if wholeBiasEligible,allLexicalEligible {
        let offsets=SengenComposition.YukibaWholeWordBias.localOffsets(length:n,best:lexicalBest)
        for i in edges.indices {
          let edge=edges[i]
          guard let delta=offsets[edge.start..<edge.end] else {continue}
          edges[i] = .init(id:edge.id,start:edge.start,end:edge.end,
            score:SengenComposition.YukibaWholeWordBias.adjusted(edge.score,offset:delta))
        }
      }
      let decoded:YukibaBaseDecoder.Plan?
      if let machine {
        decoded=YukibaBaseDecoder.decode(length:n,edges:edges,initialState:0) { state,edge in
          machine.advance(state:state,start:edge.start,end:edge.end,surface:steps[edge.id].gram.current)
        }
      } else {decoded=YukibaBaseDecoder.decode(length:n,edges:edges)}
      guard let plan=decoded,plan.edgeIDs.allSatisfy({steps.indices.contains($0)}) else {return nil}
      return (plan.edgeIDs.map{steps[$0]},plan.score)
    }
    // In the normal singleton-reading path, prefer a complete route whose
    // supplied grams preserve the actual reading. If none exists, retain the
    // original fallback rather than dropping input or changing manual locks.
    let preferOriginal=lockAt.isEmpty && yukibaManualEditSurface==nil &&
      config.keys.allSatisfy({$0.count==1 && $0.isValid && !$0.first.hasPrefix("_")})
    func automatic(stateful:Bool=true)->(path:[Step],score:Double)? {
      if preferOriginal,let result=solve(nil,stateful:stateful,originalOnly:true) {return result}
      return solve(nil,stateful:stateful)
    }
    var selected:(path:[Step],score:Double)?
    var exactAdopted=false
    if let required {
      if required.count==n {selected=solve(Array(required));exactAdopted=selected != nil}
      if !exactAdopted {
        totalExclusiveMemoryMisses &+= 1
        // The preferred exact lease was actually tried against the raw
        // lattice. Only on failure, admit the existing bounded fragments.
        // Never re-run the contextual provider or pretend exact adoption.
        activeYukibaExactSurface=nil
        prepareYukibaMemoryFragments(excludingFailedExact:required)
      }
    }
    if selected==nil {
      selected=automatic()
      if selected==nil,rejectionMachine != nil {
        // Bounded fallback preserves legal input; don't claim exact prefix scoring.
        totalYukibaRejectionStateFallbacks &+= 1
        selected=automatic(stateful:false)
      }
    }
    if selected==nil,!activeYukibaFragments.isEmpty {
      // A valid existing composition must survive an unavailable fragment.
      // Count a miss; do not report memory success or fabricate a candidate.
      totalYukibaFragmentMisses &+= 1;totalExclusiveMemoryMisses &+= 1
      activeYukibaFragments=[];selected=automatic()
      if selected==nil,rejectionMachine != nil {
        totalYukibaRejectionStateFallbacks &+= 1
        selected=automatic(stateful:false)
      }
    }
    guard let selected else {return false}
    var staged=config
    var path=[SengenComposition.GramInPath]()
    for step in selected.path {
      guard var node=staged.segments[step.start][step.length],
        node.grams.indices.contains(step.index),node.grams[step.index].id==step.gram.id,
        node.grams[step.index]==step.gram else {return false}
      if node.isOverridden || node.isExplicitlyOverridden {
        guard node.currentGramIndex==step.index else {return false}
      } else if !node.adoptPrimaryGram(at:step.index,matching:step.gram) {return false}
      staged.segments[step.start][step.length]=node
      path.append(.init(gram:step.gram,isExplicit:step.explicit))
    }
    guard path.totalKeyCount==n else {return false}
    if let desired=yukibaManualEditSurface,
      !path.values.joined().unicodeScalars.elementsEqual(String(desired).unicodeScalars) {return false}
    staged.assembledSentence=path
    config=staged;mostRecentPathScore=selected.score
    if !activeYukibaFragments.isEmpty,!exactAdopted {totalYukibaFragmentAdoptions &+= 1}
    lastExclusiveOutcome = exactAdopted ? .exactMemory : .base
    return true
  }
}
