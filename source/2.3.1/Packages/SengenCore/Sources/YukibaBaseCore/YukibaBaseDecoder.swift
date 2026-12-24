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
  /// Bounded stateful variant used only for active prefix evidence.
  /// Distinct states are never merged until their future scores agree.
  public static func decode(length:Int,edges:[Edge],initialState:Int,
    advance:(Int,Edge)->(state:Int,penalty:Double))->Plan? {
    guard (1...32).contains(length),edges.count<=4096 else {return nil}
    var byStart=Array(repeating:[Edge](),count:length)
    var ids=Set<Int>()
    for edge in edges {
      guard edge.start>=0,edge.start<edge.end,edge.end<=length,
        edge.score.isFinite,ids.insert(edge.id).inserted else {return nil}
      byStart[edge.start].append(edge)
    }
    struct Entry {
      let score:Double
      let previous:Int
      let edge:Edge?
    }
    var tables=Array(repeating:[Int:Entry](),count:length+1)
    tables[0][initialState]=Entry(score:0,previous:initialState,edge:nil)
    var transitions=0
    for start in 0..<length {
      for state in tables[start].keys.sorted() {
        guard let prefix=tables[start][state] else {continue}
        for edge in byStart[start] {
          transitions+=1
          guard transitions<=8192 else {return nil}
          let step=advance(state,edge)
          let score=prefix.score+edge.score+step.penalty
          guard score.isFinite else {return nil}
          if let old=tables[edge.end][step.state] {
            guard score>old.score else {continue}
          } else if tables[edge.end].count>=32 {return nil}
          tables[edge.end][step.state]=Entry(score:score,previous:state,edge:edge)
        }
      }
    }
    guard let winner=tables[length].keys.sorted().max(by:{
      tables[length][$0]!.score<tables[length][$1]!.score
    }),let final=tables[length][winner] else {return nil}
    var end=length,state=winner,result=[Int]()
    while end>0 {
      guard let entry=tables[end][state],let edge=entry.edge,edge.start<end else {return nil}
      result.append(edge.id);end=edge.start;state=entry.previous
    }
    return Plan(edgeIDs:Array(result.reversed()),score:final.score)
  }
}

extension YukibaBaseDecoder {
  /// R92 detached research only. The caller must attest a fixed-source exact
  /// example and supply the COMPLETE full-span bucket. Never call from live
  /// composition, memory, manual selection, or an unknown-source snapshot.
  /// The adjustment is event-local; no lexical score or candidate is mutated.
  public static func researchCompoundFloor(length:Int,edges:[Edge],surfaces:[Int:String],
    verifiedWholeEdgeID:Int?,allowPrefix:Bool,allowSuffix:Bool)->Plan? {
    guard (1...10).contains(length),edges.count<=256 else {return nil}
    guard let baseline=decode(length:length,edges:edges) else {return nil}
    guard (3...6).contains(length),let verifiedWholeEdgeID,
      baseline.edgeIDs.count==2,allowPrefix || allowSuffix else {return baseline}
    let full=edges.filter{$0.start==0 && $0.end==length}
    guard full.count==1,let whole=full.first,whole.id==verifiedWholeEdgeID,
      let text=surfaces[whole.id],text.count==length,
      text.unicodeScalars.allSatisfy({$0.properties.isIdeographic}) else {return baseline}
    let byID=Dictionary(uniqueKeysWithValues:edges.map{($0.id,$0)})
    guard let a=byID[baseline.edgeIDs[0]],let b=byID[baseline.edgeIDs[1]],
      let x=surfaces[a.id],let y=surfaces[b.id],x.count==a.end-a.start,y.count==b.end-b.start,
      (x+y).unicodeScalars.allSatisfy({$0.properties.isIdeographic}) else {return baseline}
    let suffix=allowSuffix && a.end==length-1 && b.end-b.start==1 &&
      x==String(text.dropLast()) && y != String(text.suffix(1))
    let prefix=allowPrefix && a.end==1 && b.end-b.start==length-1 &&
      y==String(text.dropFirst()) && x != String(text.prefix(1))
    guard suffix || prefix else {return baseline}
    // Fixed exploratory bound, not fitted to the TBCL examples. Do not
    // reverse stronger lexical evidence or invent a new affix combination.
    let corrected=max(baseline.score+0.01,baseline.score.nextUp)
    let gain=corrected-whole.score
    guard corrected.isFinite,gain>0,gain<=2 else {return baseline}
    let adjusted=edges.map { $0.id==whole.id ? Edge(id:$0.id,start:$0.start,end:$0.end,score:corrected) : $0 }
    return decode(length:length,edges:adjusted)
  }
}
