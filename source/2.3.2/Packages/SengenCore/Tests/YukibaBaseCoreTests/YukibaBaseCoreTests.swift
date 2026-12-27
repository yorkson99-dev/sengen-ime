// SPDX-License-Identifier: LGPL-3.0-or-later
import Testing
import YukibaBaseCore

struct YukibaBaseCoreTests {
  typealias D = YukibaBaseDecoder
  @Test func completePathAndStableTie() {
    let edges: [D.Edge] = [
      .init(id: 0, start: 0, end: 1, score: -1),
      .init(id: 1, start: 0, end: 1, score: -1),
      .init(id: 2, start: 1, end: 2, score: -1),
      .init(id: 3, start: 0, end: 2, score: -3),
    ]
    #expect(D.decode(length: 2, edges: edges)?.edgeIDs == [0, 2])
    #expect(D.decode(length: 2, edges: edges)?.score == -2)
  }

  @Test func malformedOrUnreachableInputDeclines() {
    #expect(D.decode(length: -1, edges: []) == nil)
    #expect(D.decode(length: 2, edges: []) == nil)
    #expect(D.decode(length: 2, edges: [.init(id: 0, start: 0, end: 1, score: 0)]) == nil)
    #expect(D.decode(length: 1, edges: [.init(id: 0, start: 0, end: 1, score: .nan)]) == nil)
    #expect(D.decode(length: 1, edges: [.init(id: 0, start: 0, end: 2, score: 0)]) == nil)
    #expect(D.decode(length: 1, edges: [.init(id: 0, start: 0, end: 1, score: 0), .init(id: 0, start: 0, end: 1, score: 1)]) == nil)
    #expect(D.decode(length: 0, edges: [])?.edgeIDs == [])
  }

  @Test func prefixStatePreservesLowerScoringAlternativeAndBoundedFallback() {
    let edges:[D.Edge]=[
      .init(id:0,start:0,end:1,score:0),
      .init(id:1,start:0,end:1,score:-1),
      .init(id:2,start:1,end:2,score:0)
    ]
    let plan=D.decode(length:2,edges:edges,initialState:0) { state,edge in
      if edge.start==0 {return (edge.id==0 ? 1 : -1,0)}
      return (-1,state==1 ? -2 : 0)
    }
    #expect(plan?.edgeIDs==[1,2])
    #expect(plan?.score == -1)
    let huge=(0..<4097).map { D.Edge(id:$0,start:0,end:1,score:0) }
    #expect(D.decode(length:1,edges:huge,initialState:0){ _,_ in (-1,0) }==nil)
    let states=(0..<33).map { D.Edge(id:$0,start:0,end:1,score:0) }
    #expect(D.decode(length:1,edges:states,initialState:0){ _,edge in (edge.id,0) }==nil)
  }

  @Test func exhaustiveSmallDAGMatchesEnumeration() throws {
    // Deterministic, bounded exhaustive cases; no language corpus is used.
    let length = 4
    let spans = (0..<length).flatMap { a in ((a + 1)...length).map { (a, $0) } }
    for mask in 0..<(1 << spans.count) {
      let edges = spans.enumerated().compactMap { i, span -> D.Edge? in
        guard mask & (1 << i) != 0 else { return nil }
        return .init(id: i, start: span.0, end: span.1, score: Double(i % 5 - 3))
      }
      func enumerate(_ start: Int, _ score: Double) -> [Double] {
        if start == length { return [score] }
        return edges.filter { $0.start == start }.flatMap { enumerate($0.end, score + $0.score) }
      }
      let expected = enumerate(0, 0).max()
      let actual = D.decode(length: length, edges: edges)
      #expect(actual?.score == expected)
      if let actual {
        let byID = Dictionary(uniqueKeysWithValues: edges.map { ($0.id, $0) })
        var position = 0
        for id in actual.edgeIDs {
          let edge = try #require(byID[id])
          #expect(edge.start == position)
          position = edge.end
        }
        #expect(position == length)
      }
    }
  }
  @Test func detachedCompoundFloorRequiresExactSourceAndUnambiguousWhole() {
    let es:[D.Edge]=[.init(id:0,start:0,end:2,score:-3),.init(id:1,start:2,end:3,score:-3),.init(id:2,start:0,end:3,score:-7)]
    let ss=[0:"信賴",1:"敢",2:"信賴感"]
    func run(_ e:[D.Edge]=es,_ s:[Int:String]=ss,_ id:Int?=2,_ pre:Bool=false,_ suf:Bool=true)->D.Plan? {
      D.researchCompoundFloor(length:3,edges:e,surfaces:s,verifiedWholeEdgeID:id,allowPrefix:pre,allowSuffix:suf)
    }
    #expect(run()?.edgeIDs == [2])
    #expect(run(es,ss,nil)?.edgeIDs == [0,1])
    #expect(run(es,ss,2,false,false)?.edgeIDs == [0,1])
    #expect(run(es,[0:"信賴",1:"感",2:"信賴感"])?.edgeIDs == [0,1])
    #expect(run(es,[0:"信賴",1:"敢",2:"新賴感"])?.edgeIDs == [0,1])
    #expect(run(es+[.init(id:3,start:0,end:3,score:-9)],ss.merging([3:"新賴敢"]){a,_ in a})?.edgeIDs == [0,1])
    #expect(run([es[0],es[1],.init(id:2,start:0,end:3,score:-9)])?.edgeIDs == [0,1])
    #expect(run(es,[0:"信賴",1:"敢"])?.edgeIDs == [0,1])
    #expect(run([es[0],es[1],es[1]]) == nil)
    #expect(D.researchCompoundFloor(length:11,edges:[],surfaces:[:],verifiedWholeEdgeID:nil,allowPrefix:false,allowSuffix:false)==nil)
    let pe:[D.Edge]=[.init(id:0,start:0,end:1,score:-3),.init(id:1,start:1,end:3,score:-3),.init(id:2,start:0,end:3,score:-7)]
    #expect(run(pe,[0:"的",1:"三名",2:"第三名"],2,true,false)?.edgeIDs == [2])
    #expect(run(pe,[0:"的",1:"三名",2:"第三名"],2,false,true)?.edgeIDs == [0,1])
    #expect(run(es,ss,0)?.edgeIDs == [0,1])
  }

  @Test func r94CaseGuardRestoresOnlyAttestedSplitAndRejectsCrossScopeChanges() throws {
    for (whole,stem,suffix) in [("研究室","研究","是"),("信賴感","信賴","敢"),("家族史","家族","使")] {
      let es:[D.Edge] = [.init(id:0,start:0,end:1,score:0),.init(id:1,start:1,end:3,score:-3),.init(id:2,start:3,end:4,score:-3),.init(id:3,start:1,end:4,score:-7),.init(id:4,start:4,end:5,score:0)]
      var ps = es; ps[3] = .init(id:3,start:1,end:4,score:-5.99)
      let ss = [1:stem,2:suffix,3:whole]
      let proof = D.R94SplitEvidence(wholeID:3,stemID:1,suffixID:2)
      // Injected synthetic evidence, not independent linguistic evidence.
      func run(_ evidence:[D.R94SplitEvidence],_ surfaces:[Int:String],_ proposed:[D.Edge])->[D.Edge]? {
        D.researchR94CaseGuard(length:5,baseline:es,proposed:proposed,surfaces:surfaces,splitEvidence:evidence)
      }
      #expect(D.decode(length:5,edges:es)?.edgeIDs == [0,1,2,4])
      #expect(D.decode(length:5,edges:ps)?.edgeIDs == [0,3,4])
      let restored = try #require(run([proof],ss,ps))
      #expect(restored == es)
      #expect(D.decode(length:5,edges:restored)?.edgeIDs == [0,1,2,4])
      #expect(run([],ss,ps) == ps)
      #expect(run([.init(wholeID:3,stemID:1,suffixID:4)],ss,ps) == ps)
      #expect(run([proof],[1:stem,2:"異",3:whole],ps) == ps)
      #expect(run([proof],[1:"危機",2:"敢",3:"危機感"],ps) == ps)
      #expect(run([proof,proof],ss,ps) == es)
      #expect(run([proof],ss,Array(ps.reversed())) == nil)
      var other = ps; other[4] = .init(id:4,start:4,end:5,score:0.5)
      var expected = es; expected[4] = other[4]
      #expect(run([proof],ss,other) == expected)
      let crossing = es + [.init(id:5,start:0,end:5,score:-6.5)]
      var trial = crossing
      trial[3] = .init(id:3,start:1,end:4,score:-5.8)
      trial[5] = .init(id:5,start:0,end:5,score:-5.95)
      #expect(D.researchR94CaseGuard(length:5,baseline:crossing,proposed:trial,surfaces:ss,splitEvidence:[proof]) == nil)
    }
  }

}
