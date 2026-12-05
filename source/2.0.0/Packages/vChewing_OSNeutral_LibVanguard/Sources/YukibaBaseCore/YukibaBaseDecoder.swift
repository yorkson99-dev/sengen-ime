// SPDX-License-Identifier: LGPL-3.0-or-later
// Independent deterministic base DAG decoder. No imports, host/lexicon/model
// dependency, Homa types, mutation, or legacy scoring.
public enum YukibaBaseDecoder {
  public struct Edge:Sendable,Equatable {
    public let id:Int
    public let start:Int
    public let end:Int
    public let score:Double
    public init(id:Int,start:Int,end:Int,score:Double) {
      self.id=id;self.start=start;self.end=end;self.score=score
    }
  }
  public struct Plan:Sendable,Equatable {
    public let edgeIDs:[Int]
    public let score:Double
  }
  /// Caller supplies only legal edges, with locked spans already enforced.
  /// O(length + edges) storage/time, one scalar state per position.
  /// Stable tie rule: first supplied candidate at the same start wins.
  public static func decode(length:Int,edges:[Edge])->Plan? {
    guard length>=0 else {return nil}
    var byStart=Array(repeating:[Edge](),count:length)
    var ids=Set<Int>()
    for edge in edges {
      guard edge.start>=0,edge.start<edge.end,edge.end<=length,
        edge.score.isFinite,ids.insert(edge.id).inserted else {return nil}
      byStart[edge.start].append(edge)
    }
    var scores=Array(repeating:-Double.infinity,count:length+1)
    var parents=Array<Edge?>(repeating:nil,count:length+1)
    scores[0]=0
    for start in 0..<length where scores[start].isFinite {
      for edge in byStart[start] {
        let score=scores[start]+edge.score
        guard score.isFinite,score>scores[edge.end] else {continue}
        scores[edge.end]=score;parents[edge.end]=edge
      }
    }
    guard scores[length].isFinite else {return nil}
    var end=length
    var result=[Int]()
    while end>0 {
      guard let edge=parents[end],edge.start<end else {return nil}
      result.append(edge.id);end=edge.start
    }
    return Plan(edgeIDs:Array(result.reversed()),score:scores[length])
  }
}
