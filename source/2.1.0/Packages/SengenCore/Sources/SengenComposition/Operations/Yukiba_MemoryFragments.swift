// SPDX-License-Identifier: LGPL-3.0-or-later
extension SengenComposition {
  public struct YukibaMemoryFragment:Sendable,Equatable {
    public let start:Int
    public let end:Int
    public let surface:String
    public let learned:Bool
    public let weight:Double
    public let confirmationKey: String?
    public init(start:Int,end:Int,surface:String,learned:Bool,weight:Double=1,
                confirmationKey: String? = nil) {
      self.start=start;self.end=end;self.surface=surface;self.learned=learned;self.weight=weight
      self.confirmationKey = confirmationKey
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

  /// Learned fragments keep their existing glyph constraints. Temporary
  /// fragments contribute only bounded soft preferences: a different
  /// context must remain free to choose a competing homophone.
  /// Prove whole-grid reachability before using either form.
  internal func prepareYukibaMemoryFragments() {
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
    let ordered=proposals.filter {
      $0.start>=0 && $0.end<=n && $0.end-$0.start>=1 &&
      $0.surface.count==$0.end-$0.start && $0.weight.isFinite &&
      $0.weight>0 && $0.weight<=1 && (!$0.learned || ($0.weight==1 && $0.end-$0.start>=2))
    }.sorted {
      if $0.learned != $1.learned {return $0.learned}
      if $0.end-$0.start != $1.end-$1.start {return $0.end-$0.start > $1.end-$1.start}
      if $0.start != $1.start {return $0.start<$1.start}
      return $0.surface<$1.surface
    }
    // Bound all candidate inspections, across attempts. No new queries.
    var inspected=0
    func reachable()->Bool {
      var reached=Array(repeating:false,count:n+1)
      reached[0]=true
      for start in 0..<n where reached[start] {
        for len in config.segments[start].keys.sorted() {
          guard len>0,len<=n-start,!reached[start+len],
            let node=config.segments[start][len] else {continue}
          for gram in node.grams {
            guard inspected<8192 else {return false}
            inspected+=1
            guard gram.isUnigram,gram.keyArray==Array(readings[start..<start+len]),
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
        break
      }
      accepted.append(f)
      if !f.learned {
        activeYukibaFragments.removeLast()
        // A direct one-character manual choice has priority over the
        // surrounding glyphs of a remembered fragment. Reuse the same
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
        if f.confirmationKey != nil, f.weight == 1, contributes, compatible {
          pendingYukibaFragmentEvidence.append(f)
        }
        for (offset,glyph) in f.surface.enumerated() {
          let position=f.start+offset
          if activeYukibaShortChoices[position]==nil {
            activeYukibaShortChoices[position]=String(glyph)
            activeYukibaShortWeights[position]=f.weight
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
