// SPDX-License-Identifier: LGPL-3.0-or-later
// Yukiba independent base decoder and native storage adapter.
// No SengenComposition.PathFinder, node.evaluate, n-gram scoring or external model calls.
import YukibaBaseCore

extension SengenComposition {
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
    func solve(_ exact:[Character]?) -> (path:[Step],score:Double)? {
      var steps=[Step]()
      var edges=[YukibaBaseDecoder.Edge]()
      for start in 0..<n {
        for len in config.segments[start].keys.sorted() {
          guard len>0,len<=n-start,let node=config.segments[start][len] else {continue}
          if let locked=lockAt[start], pinnedGlyphs[start] == nil {
            guard len==locked else {continue}
          } else if (start..<start+len).contains(where:{covered[$0]}) {continue}
          let glyphPositions = (start..<start+len).filter { pinnedGlyphs[$0] != nil }
          var winner:(Step,Double)?
          for (index,gram) in node.grams.enumerated() {
            if node.isOverridden || node.isExplicitlyOverridden {
              guard index==node.currentGramIndex else {continue}
            } else if !gram.isUnigram {continue}
            guard legal(gram,start,len),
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
                choices:activeYukibaShortChoices,weights:activeYukibaShortWeights) : 0)
            guard score.isFinite else {continue}
            if winner==nil || score>winner!.1 {
              winner=(Step(start:start,length:len,index:index,gram:gram,explicit:node.isExplicitlyOverridden || !glyphPositions.isEmpty),score)
            }
          }
          if let winner {
            edges.append(.init(id:steps.count,start:start,end:start+len,score:winner.1))
            steps.append(winner.0)
          }
        }
      }
      guard let plan=YukibaBaseDecoder.decode(length:n,edges:edges),
        plan.edgeIDs.allSatisfy({steps.indices.contains($0)}) else {return nil}
      return (plan.edgeIDs.map{steps[$0]},plan.score)
    }
    var selected:(path:[Step],score:Double)?
    var exactAdopted=false
    if let required {
      if required.count==n {selected=solve(Array(required));exactAdopted=selected != nil}
      if !exactAdopted {totalExclusiveMemoryMisses &+= 1}
    }
    if selected==nil {selected=solve(nil)}
    if selected==nil,!activeYukibaFragments.isEmpty {
      // A valid existing composition must survive an unavailable fragment.
      // Count a miss; do not report memory success or fabricate a candidate.
      totalYukibaFragmentMisses &+= 1;totalExclusiveMemoryMisses &+= 1
      activeYukibaFragments=[];selected=solve(nil)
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
    staged.assembledSentence=path
    config=staged;mostRecentPathScore=selected.score
    if !activeYukibaFragments.isEmpty,!exactAdopted {totalYukibaFragmentAdoptions &+= 1}
    lastExclusiveOutcome = exactAdopted ? .exactMemory : .base
    return true
  }
}
