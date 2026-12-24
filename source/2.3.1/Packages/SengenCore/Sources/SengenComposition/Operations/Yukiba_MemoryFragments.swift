// SPDX-License-Identifier: LGPL-3.0-or-later
extension SengenComposition {
  /// A soft, exact-surface prefix penalty; never excludes a lexical candidate.
  /// All readers receive a composition-local snapshot, not the persisted key.
  public enum YukibaRejectionBias {
    public typealias Snapshot = [Int:(surface:String,weight:Double)]
    public static func adjustment(start:Int,end:Int,surface:String,rejections:Snapshot)->Double {
      guard start==0,(1...32).contains(end),let hit=rejections[end],surface.count==end,
        hit.surface.unicodeScalars.elementsEqual(surface.unicodeScalars),
        hit.weight.isFinite,hit.weight>0,hit.weight<=1 else {return 0}
      // Shared positive unit, opposite sign; no stacking per character.
      return -YukibaShortBias.unit * hit.weight
    }
    /// Finite prefix trie, built once per event. Dead paths merge immediately.
    /// Charge only the increase in the strongest matched penalty, so nested
    /// rejections cannot stack and different segmentations score equally.
    public struct PrefixMachine: Sendable {
      private struct Node: Sendable {
        var next=[UInt32:Int]()
        var strongest:Double=0
        var depth:Int=0
      }
      private let nodes:[Node]
      public init?(rejections:Snapshot) {
        guard !rejections.isEmpty,rejections.count<=31 else {return nil}
        var tree=[Node()]
        for end in rejections.keys.sorted() {
          guard let hit=rejections[end],(1...32).contains(end),hit.surface.count==end,
            hit.surface.unicodeScalars.count==end,hit.weight.isFinite,
            hit.weight>0,hit.weight<=1 else {continue}
          var index=0
          for scalar in hit.surface.unicodeScalars {
            let part=scalar.value
            if let child=tree[index].next[part] {index=child}
            else {
              let child=tree.count
              tree.append(Node(depth:tree[index].depth+1))
              tree[index].next[part]=child
              index=child
            }
          }
          tree[index].strongest=max(tree[index].strongest,hit.weight)
        }
        guard tree.count>1,tree.count<=993 else {return nil}
        // Parents are always created before children.
        for index in tree.indices {
          let inherited=tree[index].strongest
          for child in tree[index].next.values {
            tree[child].strongest=max(tree[child].strongest,inherited)
          }
        }
        nodes=tree
      }

      public func advance(state:Int,start:Int,end:Int,surface:String)->(state:Int,penalty:Double) {
        guard nodes.indices.contains(state),nodes[state].depth==start,
          end>start,end<=32,surface.count==end-start else {return (-1,0)}
        let old=nodes[state].strongest
        var index=state
        for glyph in surface {
          // A non-single-scalar glyph is a mismatch at that position, not
          // a reason to erase an already matched earlier prefix in this edge.
          guard glyph.unicodeScalars.count==1,let scalar=glyph.unicodeScalars.first,
            let child=nodes[index].next[scalar.value] else {
            return (-1,-YukibaShortBias.unit*(nodes[index].strongest-old))
          }
          index=child
        }
        let delta = -YukibaShortBias.unit*(nodes[index].strongest-old)
        return (nodes[index].next.isEmpty ? -1 : index,delta)
      }
    }

    /// A partial learned lock can make the rejected surface inevitable even
    /// if the lock alone does not cover the whole prefix. Defer that lock
    /// for this event when every overlapping glyph agrees with a rejection.
    /// No positive record is deleted; a conflicting glyph stays eligible.
    public static func overlapsRejected(start:Int,end:Int,surface:String,rejections:Snapshot)->Bool {
      guard !rejections.isEmpty,rejections.count<=31,start>=0,end>start,end<=32,
        surface.count==end-start else {return false}
      let chars=Array(surface)
      return rejections.contains { limit,hit in
        guard (1...32).contains(limit),start<limit,hit.surface.count==limit,
          hit.weight.isFinite,hit.weight>0,hit.weight<=1 else {return false}
        let rejected=Array(hit.surface)
        return (start..<min(end,limit)).allSatisfy {
          String(chars[$0-start]).unicodeScalars.elementsEqual(String(rejected[$0]).unicodeScalars)
        }
      }
    }

    public static func conflicts(surface:String,rejections:Snapshot)->Bool {
      guard !rejections.isEmpty,rejections.count<=31,surface.count<=32 else {return false}
      return rejections.contains { end,hit in
        (1...32).contains(end) && end<=surface.count &&
          hit.surface.count==end && hit.weight.isFinite && hit.weight>0 && hit.weight<=1 &&
          hit.surface.unicodeScalars.elementsEqual(String(surface.prefix(end)).unicodeScalars)
      }
    }
  }

  public struct YukibaMemoryFragment:Sendable,Equatable {
    public let start:Int
    public let end:Int
    public let surface:String
    public let learned:Bool
    public let weight:Double
    public let confirmationKey: String?
    public let contextual: Bool
    public let verifiedManual: Bool
    /// First verified commit (pending), or actual promotion (learned); never last use.
    public let confirmedAt: Double?
    public init(start:Int,end:Int,surface:String,learned:Bool,weight:Double=1,
                confirmationKey: String? = nil,contextual: Bool = false,verifiedManual: Bool = false,confirmedAt:Double?=nil) {
      self.start=start;self.end=end;self.surface=surface;self.learned=learned;self.weight=weight
      self.confirmationKey = confirmationKey
      self.contextual = contextual
      self.verifiedManual = verifiedManual
      self.confirmedAt = confirmedAt
    }

    /// Context-free subspans are evidence, not a cross-context text lock.
    /// Keep learned phrase evidence at the existing per-position unit.
    public func isHardConstraint(compositionLength:Int)->Bool {
      learned && (contextual || (start==0 && end==compositionLength))
    }

    public func scoringWeight(compositionLength:Int)->Double {
      // A verified phrase contributes its established per-position unit;
      // do not dilute it until a single short choice can defeat the phrase.
      // Non-overlapping selection bounds total contributions per position.
      return weight
    }

    private var validConfirmationTime:Double? {
      guard let confirmedAt,confirmedAt.isFinite else {return nil}
      return confirmedAt
    }

    private var verifiedCompetitor:Bool {
      !contextual && verifiedManual && weight==1 && end-start>=2 &&
        (learned ? validConfirmationTime != nil : confirmationKey != nil)
    }

    /// Only a verified conflicting generic correction may defer an old lock.
    /// Actual confirmation time, never ordinary use time, decides recency.
    public func canDisplaceLearned(_ old:Self)->Bool {
      guard verifiedCompetitor,old.learned,!old.contextual,
        start>=0,old.start>=0,end<=32,old.end<=32,
        end>start,old.end>old.start,start<old.end,old.start<end,
        surface.count==end-start,old.surface.count==old.end-old.start else {return false}
      // A proper subspan belongs to a different remembered scope, even
      // during its pending confirmation window. An explicit edit of the
      // current composition still wins via the existing manual lock.
      if old.start<=start, end<=old.end,
        (old.start != start || old.end != end) {return false}
      if let before=old.validConfirmationTime {
        if let after=validConfirmationTime {
          guard after>before else {return false}
        } else if learned {return false}
      } else if learned {return false}
      let left=Array(surface),right=Array(old.surface)
      return (max(start,old.start)..<min(end,old.end)).contains {
        !left[$0-start].unicodeScalars.elementsEqual(right[$0-old.start].unicodeScalars)
      }
    }

    /// Stable bounded scope ordering: complete/long confirmed scopes precede
    /// shorter or temporary alternatives. No pairwise scans.
    internal static func competitionOrder(_ fragments:[Self],length:Int,
      shortChoices:[Int:String])->[Self] {
      guard (1...32).contains(length),fragments.count<=320 else {return []}
      let valid=fragments.filter {
        $0.start>=0 && $0.end<=length && $0.end>$0.start && $0.surface.count==$0.end-$0.start
      }
      // Scope precedes recency. An unrelated recent subspan is not evidence
      // that a longer independently verified phrase should be replaced.
      return valid.sorted { x,y in
        if x.contextual != y.contextual {return x.contextual}
        if x.learned != y.learned {return x.learned}
        let xl=x.end-x.start,yl=y.end-y.start
        if xl != yl {return xl>yl}
        if x.verifiedManual != y.verifiedManual {return x.verifiedManual}
        if x.validConfirmationTime != y.validConfirmationTime {
          return (x.validConfirmationTime ?? -.infinity)>(y.validConfirmationTime ?? -.infinity)
        }
        if x.weight != y.weight {return x.weight>y.weight}
        if x.start != y.start {return x.start<y.start}
        return x.surface<y.surface
      }
    }
  }
}

extension SengenComposition.Assembler {
  /// Character constraints, not artificial words or persistent overrides.
  /// A crossing edge is legal if every overlapping glyph agrees with memory.
  internal func yukibaFragmentAllows(start:Int,end:Int,surface:String)->Bool {
    for f in activeYukibaFragments where start<f.end && f.start<end {
      let chars=Array(surface),remembered=Array(f.surface)
      guard chars.count==end-start else {return false}
      for p in max(start,f.start)..<min(end,f.end) {
        guard String(chars[p-start]).unicodeScalars.elementsEqual(
          String(remembered[p-f.start]).unicodeScalars) else {return false}
      }
    }
    return true
  }

  /// Contextual or full-scope learned memories may constrain glyphs.
  /// Context-free learned subspans and temporary memories are soft evidence:
  /// a different context must remain free to choose a competing homophone.
  /// Prove whole-grid reachability before using either form.
  internal func prepareYukibaMemoryFragments(excludingFailedExact:String?=nil) {
    let n=config.keys.count
    guard !yukibaSuppressExactMemory,(1...32).contains(n),
      config.segments.count==n,config.keys.allSatisfy({$0.count==1 && $0.isValid}),
      !config.segments.contains(where:{$0.values.contains(where:{$0.isOverridden || $0.isExplicitlyOverridden})}),
      let lookup=yukibaMemoryFragments else {return}
    let readings=config.keys.map(\.first)
    // Keep existing exact full-composition semantics and precedence.
    if activeYukibaExactSurface != nil {return}
    let proposals=lookup(readings,sengenPrecedingContext)
    guard !proposals.isEmpty,proposals.count<=320 else {return}
    let eligible=proposals.filter { fragment in
      fragment.start>=0 && fragment.end<=n && fragment.end-fragment.start>=1 &&
      fragment.surface.count==fragment.end-fragment.start && fragment.weight.isFinite &&
      !(excludingFailedExact.map{failed in
        fragment.start==0 && fragment.end==n && fragment.surface.unicodeScalars.elementsEqual(failed.unicodeScalars)
      } ?? false) &&
      fragment.weight>0 && fragment.weight<=1 && (!fragment.learned || (fragment.weight==1 && fragment.end-fragment.start>=2)) &&
      (!fragment.contextual || (fragment.start==0 && fragment.end>=2 && sengenPrecedingContext != nil)) &&
      (fragment.start != 0 || !SengenComposition.YukibaRejectionBias.conflicts(surface:fragment.surface,rejections:activeYukibaRejections)) &&
      (!fragment.learned || !SengenComposition.YukibaRejectionBias.overlapsRejected(start:fragment.start,end:fragment.end,
        surface:fragment.surface,rejections:activeYukibaRejections))
    }
    let ordered=SengenComposition.YukibaMemoryFragment.competitionOrder(
      eligible,length:n,shortChoices:activeYukibaShortChoices)
    // Bound all candidate inspections, across attempts. No new queries.
    var inspected=0
    func reachable()->Bool {
      var reached=Array(repeating:false,count:n+1)
      reached[0]=true
      for start in 0..<n where reached[start] {
        for len in config.segments[start].keys.sorted() {
          guard len>0,len<=n-start,!reached[start+len],
            let node=config.segments[start][len] else {continue}
          let spanReadings=Array(readings[start..<start+len])
          for gram in node.grams {
            guard inspected<8192 else {return false}
            inspected+=1
            guard gram.isUnigram,gram.keyArray==spanReadings,
              !gram.current.isEmpty,gram.probability.isFinite,
              yukibaFragmentAllows(start:start,end:start+len,surface:gram.current) else {continue}
            reached[start+len]=true;break
          }
        }
      }
      return reached[n]
    }
    var accepted=[SengenComposition.YukibaMemoryFragment]()
    for f in ordered {
      if accepted.count>=4 || inspected>=8192 {break}
      if accepted.contains(where:{$0.start<f.end && f.start<$0.end}) {continue}
      // Provisional constraint is used only to prove that the remembered
      // surface has a complete legal route. Never publish a temporary lock.
      activeYukibaFragments.append(f)
      if !reachable() {
        activeYukibaFragments.removeLast()
        totalYukibaFragmentMisses &+= 1
        totalExclusiveMemoryMisses &+= 1
        // T1：不可達的記憶只淘汰自身，仍可採納後續合法片段。
        // 下一輪迴圈沿用累積檢查預算；耗盡即停止。
        continue
      }
      accepted.append(f)
      if f.contextual {
        // A context-free single-glyph preference cannot override a matching
        // contextual word. Remove only conflicting bias, not manual locks.
        let glyphs = Array(f.surface).map(String.init)
        for position in f.start..<f.end {
          if let choice = activeYukibaShortChoices[position],
             !choice.unicodeScalars.elementsEqual(glyphs[position-f.start].unicodeScalars) {
            activeYukibaShortChoices.removeValue(forKey:position)
            activeYukibaShortWeights.removeValue(forKey:position)
          }
        }
      }
      if !f.isHardConstraint(compositionLength:n) {
        activeYukibaFragments.removeLast()
        // Outside contextual fragments, preserve direct one-character
        // preferences over surrounding general memories. Reuse the same
        // finite bias map in every decoder; overlapping evidence cannot
        // stack extra bonuses or force artificial word boundaries.
        // A single manual selection can create both a one-glyph bias and
        // a multi-glyph ticket. Agreeing overlap must not suppress the
        // ticket when the fragment still contributes a new scored glyph.
        // Conflicts and fully shadowed fragments remain ineligible.
        let glyphs = Array(f.surface).map(String.init)
        let contributes = (f.start..<f.end).contains { activeYukibaShortChoices[$0] == nil }
        let compatible = (f.start..<f.end).allSatisfy { position in
          guard let choice = activeYukibaShortChoices[position] else { return true }
          return choice.unicodeScalars.elementsEqual(glyphs[position-f.start].unicodeScalars)
        }
        if !f.learned, f.confirmationKey != nil, f.weight == 1, contributes, compatible {
          pendingYukibaFragmentEvidence.append(f)
        }
        for (offset,glyph) in f.surface.enumerated() {
          let position=f.start+offset
          if f.learned || activeYukibaShortChoices[position]==nil {
            activeYukibaShortChoices[position]=String(glyph)
            activeYukibaShortWeights[position]=f.scoringWeight(compositionLength:n)
          }
        }
      }
    }
  }

  // Publish only evidence actually scored by a completed native route.
  // A fragment displaced by stronger memory or losing the selected path
  // never qualifies. The insertion transaction revalidates the ticket.
  internal func publishYukibaFragmentEvidence() {
    guard !pendingYukibaFragmentEvidence.isEmpty,
      !assembledSentence.contains(where: \.isExplicit) else { return }
    let chars = Array(assembledSentence.map(\.value).joined())
    guard chars.count == config.keys.count else { return }
    lastYukibaFragmentEvidence = pendingYukibaFragmentEvidence.filter {
      String(chars[$0.start..<$0.end]).unicodeScalars.elementsEqual($0.surface.unicodeScalars)
    }
  }
}
