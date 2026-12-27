// SPDX-License-Identifier: MulanPSL-2.0
// In-memory diagnostics only; output is categorical, never target text.
public struct YukibaS8TargetDiagnostic: Sendable, Equatable {
  public enum Status: String, Sendable {
    case sourceMissing, pruned, retained, selected, unavailable
  }
  public let rawReachable: Bool?
  public let baselineReachable: Bool?
  public let retainedReachable: Bool?
  public let rulesChosen: Bool?
  public let glyphChosen: Bool?
  /// Proposal only, never a claim of visible IME adoption.
  public let proposalChosen: Bool?
  public let status: Status

  static func inspect(text:String,input:YukibaReadingInput,
    raw:[YukibaS8Rescue.Span:[YukibaLexicalHit]],
    baseline:YukibaCandidateLattice,retained:YukibaCandidateLattice,
    rules:YukibaDecodedPath?,glyph:YukibaDecodedPath?,proposal:YukibaDecodedPath?=nil) -> Self {
    let target=Array(text.unicodeScalars)
    let n=input.syllables.count
    let a=YukibaS6Projection.reachable(text,on:baseline)
    let b=YukibaS6Projection.reachable(text,on:retained)
    let rule=rules.map{Array($0.text.unicodeScalars)==target}
    let chosen=glyph.map{Array($0.text.unicodeScalars)==target}
    let proposed=proposal.map{Array($0.text.unicodeScalars)==target}
    func output(_ rawResult:Bool?,_ status:Status)->Self {
      .init(rawReachable:rawResult,baselineReachable:a,retainedReachable:b,
        rulesChosen:rule,glyphChosen:chosen,proposalChosen:proposed,status:status)
    }
    guard !target.isEmpty,target.count<=1024,let a,let b else {return output(nil,.unavailable)}
    // Positive retained reachability proves a raw path without searching.
    if b { return output(true,(rule==true || chosen==true) ? .selected:.retained) }
    if a { return output(true,.pruned) }
    var offsets=Array(repeating:Set<Int>(),count:n+1)
    offsets[0].insert(0)
    var evaluations=0
    for start in 0..<n {
      for offset in offsets[start].sorted() {
        for end in (start+1)...min(n,start+10) {
          for hit in raw[.init(start:start,end:end)] ?? [] {
            guard evaluations<32768 else {return output(nil,.unavailable)}
            evaluations+=1
            // Avoid an unbounded allocation on unexpected supplier text.
            let chars=Array(hit.text.unicodeScalars.prefix(1025))
            let stop=offset+chars.count
            if stop<=target.count && target[offset..<stop].elementsEqual(chars) {
              offsets[end].insert(stop)
            }
          }
        }
      }
    }
    let supplied=offsets[n].contains(target.count)
    return output(supplied,supplied ? .pruned:.sourceMissing)
  }
}
