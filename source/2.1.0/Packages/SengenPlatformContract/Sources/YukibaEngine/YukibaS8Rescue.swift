// SPDX-License-Identifier: MulanPSL-2.0
// S8.2: bounded contextual candidate rescue. No new reading or word is generated.
public struct YukibaS8RescueMetrics: Sendable, Equatable {
  public let evaluated: Int
  public let promoted: Int
  public let budgetFallback: Bool
  public static let zero = Self(evaluated:0,promoted:0,budgetFallback:false)
}

enum YukibaS8Rescue {
  struct Span: Hashable { let start:Int; let end:Int }
  static let maxEvaluations=2048
  static let maxPromotions=16

  private static func preserves(_ path:YukibaDecodedPath,on old:YukibaCandidateLattice,
    in new:YukibaCandidateLattice)->Bool {
    let index=Dictionary(uniqueKeysWithValues:old.edges.map{($0.id,$0)})
    return path.edgeIDs.allSatisfy { id in
      guard let e=index[id] else { return false }
      return new.edges.contains { $0.start==e.start && $0.end==e.end && $0.syllables==e.syllables &&
        $0.text==e.text && $0.lexicalScore==e.lexicalScore && $0.origin==e.origin }
    }
  }

  /// Rescue only on boundaries witnessed by the actual R1 winner. No guessed
  /// predecessor or right context. Compare the same span under identical
  /// preceding and following text, using the S7 decoder's own gain function.
  /// S8.7 optionally adds witnessed classifier evidence as an alternative bound.
  /// The next two scalars capture all possible outgoing trigram effects.
  static func apply(baseLattice:YukibaCandidateLattice, base:YukibaDecodedPath,
    retained:YukibaCandidateLattice, retainedBase:YukibaDecodedPath,
    raw:[Span:[YukibaLexicalHit]], decoder:YukibaS7DualDecoder?,
    classifierRules: YukibaS1Decoder? = nil,
    shouldContinue: () -> Bool = { true }
  ) -> (YukibaCandidateLattice,YukibaS8RescueMetrics) {
    var evaluated=0, promoted=0
    func unchanged(_ cap:Bool=false)->(YukibaCandidateLattice,YukibaS8RescueMetrics) {
      (retained,.init(evaluated:evaluated,promoted:0,budgetFallback:cap))
    }
    let ruleBonus = classifierRules?.classifierRetentionBonus ?? 0
    guard shouldContinue(), (decoder?.hasRetentionEvidence == true || ruleBonus > 0), base.isComplete(on:baseLattice),retainedBase.isComplete(on:retained),
      !raw.values.joined().contains(where:{$0.origin == .userDictionary || $0.origin == .legacyMerged})
    else { return unchanged() }
    let byID=Dictionary(uniqueKeysWithValues:baseLattice.edges.map{($0.id,$0)})
    var prefixes=[0:""], full=""
    for id in base.edgeIDs {
      guard let e=byID[id] else { return unchanged() }
      full+=e.text; prefixes[e.end]=full
    }
    let baseEdges = base.edgeIDs.compactMap { byID[$0] }
    guard baseEdges.count == base.edgeIDs.count else { return unchanged() }
    let frames = ruleBonus > 0 ? YukibaS87RuleSelection.incompatibleFrames(baseEdges) : [:]
    let semanticEnabled = classifierRules?.supportsSemanticCorrection == true
    var neighbors = [Span:(old:String,left:String?,right:String?)]()
    if semanticEnabled {
      for i in baseEdges.indices {
        let e=baseEdges[i]
        neighbors[.init(start:e.start,end:e.end)]=(e.text,
          i>0 ? baseEdges[i-1].text : nil,
          i+1<baseEdges.count ? baseEdges[i+1].text : nil)
      }
    }
    let original=Dictionary(grouping:baseLattice.edges,by:{Span(start:$0.start,end:$0.end)})
    let groups=Dictionary(grouping:retained.edges,by:{Span(start:$0.start,end:$0.end)})
    let basePath=Set(base.edgeIDs), retainedPath=Set(retainedBase.edgeIDs)
    var result=[YukibaCandidateEdge]()
    for key in groups.keys.sorted(by: { $0.start==$1.start ? $0.end<$1.end : $0.start<$1.start }) {
      guard shouldContinue() else { return unchanged() }
      let old=groups[key]!
      guard (decoder?.hasRetentionEvidence == true || frames[key] != nil || neighbors[key] != nil),
        let source=raw[key],let prefix=prefixes[key.start],let endPrefix=prefixes[key.end],
        let originalEdges=original[key], old.count==YukibaR1LatticeBuilder.maximumPerSpan,
        promoted<Self.maxPromotions else { result+=old; continue }
      let following=String(full.unicodeScalars.dropFirst(endPrefix.unicodeScalars.count).prefix(2))
      let originalText=Set(originalEdges.map(\.text))
      let existing=Set(old.map(\.text))
      // S0/S1 and S8 share the two optional slots. Never evict a prior promotion.
      let previousPromotions=existing.subtracting(originalText).count
      let slots=min(max(0,YukibaS0Retention.maximumReservedSlots-previousPromotions),
        Self.maxPromotions-promoted)
      guard slots>0 else { result+=old; continue }
      let protected=Set(originalEdges.filter{basePath.contains($0.id)}.map(\.text))
        .union(old.filter{retainedPath.contains($0.id)}.map(\.text))
        .union(existing.subtracting(originalText))
        .union(originalEdges.prefix(1).map(\.text))
        .union(old.prefix(1).map(\.text))
        .union(old.filter{YukibaS0Lexicon.partsOfSpeech(for:$0.text).isEmpty}.map(\.text))
      guard old.contains(where:{ !protected.contains($0.text) }) else { result+=old; continue }
      var chosen=old.compactMap{YukibaLexicalHit(text:$0.text,syllables:$0.syllables,
        score:$0.lexicalScore,origin:$0.origin)}
      guard chosen.count==old.count else { return unchanged() }
      var scores=[String:Double]()
      func gain(_ text:String)->Double? {
        if let known=scores[text] { return known }
        guard evaluated<Self.maxEvaluations else { return nil }
        evaluated+=1
        let glyphGain = decoder?.retentionGain(prefix:prefix,candidate:text,following:following)
        let syntaxGain = frames[key].map { head in
          YukibaS87RuleSelection.relation(text,head:head) == .compatible ? ruleBonus : 0
        } ?? 0
        // Compare alternative evidence, not uncalibrated summed gains.
        // With the new lane off, preserve the original signed glyph score.
        guard glyphGain != nil || ruleBonus > 0 else { return nil }
        var semanticGain=0.0
        if let context=neighbors[key],let rules=classifierRules {
          if let left=context.left {
            semanticGain=max(semanticGain,rules.semanticCorrectionEvidence(
              oldLeft:left,oldRight:context.old,newLeft:left,newRight:text))
          }
          if let right=context.right {
            semanticGain=max(semanticGain,rules.semanticCorrectionEvidence(
              oldLeft:context.old,oldRight:right,newLeft:text,newRight:right))
          }
        }
        let ruleGain=max(syntaxGain,semanticGain)
        let g = ruleGain > 0 ? max(glyphGain ?? 0,ruleGain) : (glyphGain ?? 0)
        scores[text]=g; return g
      }
      let sorted=source.enumerated().sorted{
        $0.element.score==$1.element.score ? $0.offset<$1.offset : $0.element.score>$1.element.score
      }
      var seen=Set<String>()
      var proposals=[(hit:YukibaLexicalHit,gain:Double,rank:Int)]()
      for entry in sorted where seen.insert(entry.element.text).inserted {
        guard shouldContinue() else { return unchanged() }
        let hit=entry.element
        guard !existing.contains(hit.text), hit.syllables==old[0].syllables else { continue }
        if evaluated>=Self.maxEvaluations { return unchanged(true) }
        guard let g=gain(hit.text),g>0,(hit.score+g).isFinite else { continue }
        proposals.append((hit,g,entry.offset))
      }
      proposals.sort{
        let a=$0.hit.score+$0.gain,b=$1.hit.score+$1.gain
        return a==b ? $0.rank<$1.rank : a>b
      }
      var used=0, inserted=Set<String>()
      for proposal in proposals where used<slots {
        guard shouldContinue() else { return unchanged() }
        let candidate=proposal.hit
        var victim:Int?
        for i in chosen.indices.reversed() {
          guard shouldContinue() else { return unchanged() }
          let v=chosen[i]
          guard !protected.contains(v.text), !inserted.contains(v.text) else { continue }
          let remaining=Set(chosen.enumerated().filter{$0.offset != i}.flatMap {
            YukibaS0Lexicon.partsOfSpeech(for:$0.element.text)
          }).union(YukibaS0Lexicon.partsOfSpeech(for:candidate.text))
          guard Set(YukibaS0Lexicon.partsOfSpeech(for:v.text)).isSubset(of:remaining) else { continue }
          if evaluated>=Self.maxEvaluations && scores[v.text]==nil { return unchanged(true) }
          guard let vg=gain(v.text), proposal.gain>vg,
            candidate.score+proposal.gain>v.score+vg+0.1 else { continue }
          victim=i; break
        }
        if let i=victim {
          chosen[i]=candidate; inserted.insert(candidate.text); used+=1; promoted+=1
        }
      }
      guard used>0 else { result+=old; continue }
      guard let selected=YukibaR1LatticeBuilder.selectedEdges(start:key.start,end:key.end,
        reading:old[0].syllables,hits:chosen),selected.count==old.count else { return unchanged() }
      result+=selected
    }
    guard shouldContinue(), promoted>0, result.count==retained.edges.count,
      let lattice=YukibaCandidateLattice(input:retained.input,edges:result),
      preserves(base,on:baseLattice,in:lattice),
      preserves(retainedBase,on:retained,in:lattice)
    else { return unchanged() }
    return (lattice,.init(evaluated:evaluated,promoted:promoted,budgetFallback:false))
  }
}
