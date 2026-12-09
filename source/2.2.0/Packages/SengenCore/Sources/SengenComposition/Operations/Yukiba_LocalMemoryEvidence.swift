// SPDX-License-Identifier: LGPL-3.0-or-later
import YukibaBaseCore

extension SengenComposition {
  /// Finite soft bias, shared by all exclusive lanes. No permanent unigram
  /// mutation; never creates a candidate. Magnitude is a beta tuning value.
  public enum YukibaShortBias {
    // Shared signed temporary-evidence unit. A rejection is charged once
    // per verified surface; positive glyph evidence can cover several glyphs.
    public static let unit:Double=4
    /// 單一音節、無可信前文、直接全效單字記憶才可做局部相對升權。
    /// 明示 weight 來自片段路徑（含 600 秒衰退起點），不取得全效資格。
    public static func isolatedSingleChoice(readingCount:Int,precedingContext:String?,
      choices:[Int:String],weights:[Int:Double])->String? {
      guard readingCount==1,precedingContext?.isEmpty != false,choices.count==1,
        weights.isEmpty,let choice=choices[0],choice.count==1 else {return nil}
      return choice
    }
    /// 原 +4 已可勝出時不動；否則以合法競爭者為基準給同一單位的升權。
    /// 只改本次事件分數，非永久詞權、人工硬鎖或新增候選。
    public static func isolatedSingleScore(adjusted:Double,competing:Double)->Double {
      guard adjusted.isFinite,competing.isFinite,adjusted<=competing else {return adjusted}
      let score=competing+unit
      return score.isFinite && score>competing ? score : adjusted
    }
    public static func adjustment(start:Int,end:Int,surface:String,choices:[Int:String],weights:[Int:Double]=[:])->Double {
      guard !choices.isEmpty,start>=0,end>start,surface.count==end-start else {return 0}
      let chars=Array(surface)
      return (start..<end).reduce(0.0) { total,position in
        guard choices[position]==String(chars[position-start]) else {return total}
        let weight=weights[position] ?? 1
        guard weight.isFinite,weight>0,weight<=1 else {return total}
        return total+unit*weight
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
