import Foundation
import Testing
@testable import SengenMacOS

struct SengenMoeResourcesTests {
  @Test("Pinned MOE originals, license and derived index are bundled and consistent")
  func bundledResources() throws {
    let data = try SengenMoeController.validatedIndex()
    let text = try #require(String(data: data, encoding: .utf8))
    #if SENGEN_T1_R6_ASSETS
      // The validated R6 index holds only the admitted supplement, whose
      // pinned difference against Chihane is empty on this lane.
      #expect(data.isEmpty)
    #else
      #expect(text.split(separator: "\n").count == 1822)
    #endif
    #expect(!text.contains("[例]"))
  }
}
