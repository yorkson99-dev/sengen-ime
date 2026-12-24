// SPDX-License-Identifier: MulanPSL-2.0
import XCTest
@testable import SengenMacOS

nonisolated final class SengenModuleSnapshotTests: XCTestCase {
  @MainActor
  private func snapshot(_ keys: [String], memory: Bool = true, yukiba: Bool = true, splitReady: Bool? = nil) -> SengenModuleSnapshot {
    let records = Dictionary(uniqueKeysWithValues: keys.map { ($0, ["version":"1.2.3", "contract":"1"]) })
    let manifest: [String: Any] = ["schema":"sengen.modules.v1", "modules":records]
    return SengenModuleSnapshot(manifest: manifest, memory: memory, yukiba: yukiba, splitReady: splitReady)
  }

  @MainActor
  func testSplitReadinessDoesNotEnableExtensions() async {
    for ready in [false, true] {
      let items = snapshot(["chihane", "functional", "ext-n-gram"], splitReady: ready).items
      let expected: SengenModuleSnapshot.Status = ready ? .enabled : .pending
      XCTAssertEqual(items.first { $0.id == "chihane" }?.status, expected)
      XCTAssertEqual(items.first { $0.id == "functional" }?.status, expected)
      XCTAssertEqual(items.first { $0.id == "ext-n-gram" }?.status, .bundled)
    }
  }

  @MainActor
  func testMembershipAndIndependentStates() async {
    let keys = ["interface", "personalization", "chihane", "yukiba", "functional", "setup"]
    let items = snapshot(keys).items
    XCTAssertEqual(items.prefix(2).map { $0.id }, ["yukiba", "chihane"])
    XCTAssertEqual(items.first { $0.id == "chihane" }?.status, .bundled)
    XCTAssertEqual(items.first { $0.id == "personalization" }?.status, .enabled)
    XCTAssertEqual(items.first { $0.id == "yukiba" }?.status, .enabled)
    let changed = snapshot(keys.filter { $0 != "functional" } + ["ext-dev-import"], memory: false, yukiba: false).items
    XCTAssertFalse(changed.contains { $0.id == "functional" })
    XCTAssertEqual(changed.first { $0.id == "ext-dev-import" }?.version, "v1.2.3")
    XCTAssertEqual(changed.first { $0.id == "ext-dev-import" }?.status, .bundled)
    XCTAssertEqual(changed.first { $0.id == "personalization" }?.status, .disabled)
    XCTAssertEqual(changed.first { $0.id == "yukiba" }?.status, .disabled)
    XCTAssertEqual(changed.first { $0.id == "interface" }?.status, .enabled)
  }

  @MainActor
  func testInvalidMetadataCannotReportEnabled() async {
    let records: [String: Any] = [
      "yukiba":["version":"01.2.3", "contract":"1"],
      "interface":["version":"1.2.3", "contract":"0"],
      "personalization":42
    ]
    let manifest: [String: Any] = ["schema":"sengen.modules.v1", "modules":records]
    let items = SengenModuleSnapshot(manifest: manifest, memory: true, yukiba: true).items
    XCTAssertEqual(items.count, 3)
    XCTAssertTrue(items.allSatisfy { $0.status == .invalid })
    XCTAssertEqual(items.first?.version, "未標記")
    let missing = SengenModuleSnapshot(manifest: nil, memory: true, yukiba: true)
    XCTAssertTrue(missing.items.isEmpty)
  }
}
