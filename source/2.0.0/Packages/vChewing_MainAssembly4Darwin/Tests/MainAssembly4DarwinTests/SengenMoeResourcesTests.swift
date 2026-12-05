import Foundation
import Testing
@testable import MainAssembly4Darwin

struct SengenMoeResourcesTests {
  @Test("Pinned MOE originals, license and derived index are bundled and consistent")
  func bundledResources() throws {
    let data = try SengenMoeController.validatedIndex()
    let text = try #require(String(data: data, encoding: .utf8))
    #expect(text.split(separator: "\n").count == 1822)
    #expect(!text.contains("[例]"))
  }
}
