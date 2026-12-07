// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import SengenMacServices
import Testing
@testable import TDK4AppKit

@Suite(.serialized)
struct SengenCandidateExpansionTests {
  private var candidates: [CandidateInState] {
    (0..<92).map { (["ㄧㄤˊ"], "楊" + String($0)) }
  }

  @Test("Sengen: expanded vertical candidates collapse only from the leftmost column")
  func collapseOnlyAtLeftEdge() {
    let pool = TDK4AppKit.CandidatePool4AppKit(candidates: candidates, lines: 1,
      isExpanded: false, selectionKeys: "123456789", layout: .vertical)
    pool.highlight(at: 4)
    #expect(pool.expandToFit(CGSize(width: 1800, height: 1000)))
    #expect(pool.consecutivelyFlipLines(isBackward: false, count: 1))
    #expect(pool.highlightedIndex == 13)
    #expect(!pool.collapseAtLeftEdge())
    #expect(pool.consecutivelyFlipLines(isBackward: true, count: 1))
    #expect(pool.highlightedIndex == 4)
    #expect(pool.isExpanded)
    #expect(pool.collapseAtLeftEdge())
    #expect(!pool.isExpanded)
    #expect(pool.highlightedIndex == 4)
  }

  @Test("Sengen: explicit expansion shows all fitting columns without moving selection")
  func expandAll() {
    let pool = TDK4AppKit.CandidatePool4AppKit(candidates: candidates, lines: 1,
      isExpanded: false, selectionKeys: "123456789", layout: .vertical)
    pool.highlight(at: 4)
    #expect(pool.expandToFit(CGSize(width: 1800, height: 1000)))
    #expect(pool.isExpanded)
    #expect(pool.highlightedIndex == 4)
    #expect(pool.maxLinesPerPage == pool.candidateLines.count)
    #expect(pool.candidateDataAll.count == 92)
    #expect(!pool.expandToFit(CGSize(width: 1800, height: 1000)))
  }

  @Test("Sengen: expanded candidates fit a small screen and retain remaining pages")
  func boundedExpansion() {
    let pool = TDK4AppKit.CandidatePool4AppKit(candidates: candidates, lines: 1,
      isExpanded: false, selectionKeys: "123456789", layout: .vertical)
    #expect(pool.expandToFit(CGSize(width: 360, height: 700)))
    #expect(pool.metrics.fittingSize.width <= 360)
    #expect(pool.maxLinesPerPage < pool.candidateLines.count)
    #expect(pool.flipPage(isBackward: false))
    #expect(pool.candidateDataAll.count == 92)
  }
}
