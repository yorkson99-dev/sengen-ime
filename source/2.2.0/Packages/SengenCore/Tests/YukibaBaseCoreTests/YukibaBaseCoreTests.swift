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
}
