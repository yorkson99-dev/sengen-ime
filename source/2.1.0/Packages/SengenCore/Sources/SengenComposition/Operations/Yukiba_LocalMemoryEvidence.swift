// SPDX-License-Identifier: LGPL-3.0-or-later
import YukibaBaseCore

extension SengenComposition {
  /// Finite soft bias, shared by all exclusive lanes. No permanent unigram
  /// mutation; never creates a candidate. Magnitude is a beta tuning value.
  public enum YukibaShortBias {
    public static func adjustment(start:Int,end:Int,surface:String,choices:[Int:String],weights:[Int:Double]=[:])->Double {
      guard !choices.isEmpty,start>=0,end>start,surface.count==end-start else {return 0}
      let chars=Array(surface)
      return (start..<end).reduce(0.0) { total,position in
        guard choices[position]==String(chars[position-start]) else {return total}
        let weight=weights[position] ?? 1
        guard weight.isFinite,weight>0,weight<=1 else {return total}
        return total+4*weight
      }
    }
  }
}
extension SengenComposition.Assembler {
  /// Discover exact word-boundary evidence on the committed glyph surface
  /// using existing lattice nodes, independent of forced manual splits.
  /// This is not an inferred linguistic gold segmentation.
  public func yukibaVerifiedWordSpans(surface:String,readings:[String])->[Range<Int>] {
    let chars=Array(surface),n=readings.count
    guard n==chars.count,n==segments.count,(1...32).contains(n) else {return []}
    var edges=[YukibaBaseDecoder.Edge](),inspected=0
    var spans=[Range<Int>]()
    for start in 0..<n {
      for len in segments[start].keys.sorted() where (1...4).contains(len) && len<=n-start {
        guard let node=segments[start][len] else {continue}
        let target=String(chars[start..<start+len]),keys=Array(readings[start..<start+len])
        var best:Double?
        for gram in node.grams {
          guard inspected<4096 else {return []}
          inspected+=1
          if gram.isUnigram,gram.keyArray==keys,gram.current==target,gram.probability.isFinite {
            best=max(best ?? -Double.infinity,gram.probability)
          }
        }
        if let best {
          edges.append(.init(id:spans.count,start:start,end:start+len,score:best))
          spans.append(start..<start+len)
        }
      }
    }
    guard let route=YukibaBaseDecoder.decode(length:n,edges:edges) else {return []}
    return route.edgeIDs.map{spans[$0]}
  }
}
