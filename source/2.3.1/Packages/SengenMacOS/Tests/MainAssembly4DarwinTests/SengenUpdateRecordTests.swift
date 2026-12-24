// SPDX-License-Identifier: MulanPSL-2.0
import Foundation
import XCTest
import SengenUpdateBridge
@testable import SengenMacOS

nonisolated final class SengenUpdateRecordTests: XCTestCase {
  @MainActor
  func testNewerBetaComparedWithPublishedStable() async {
    var record = SengenUpdateRecord()
    record.receive(200, Data("v2.3.0".utf8), at: Date())
    XCTAssertEqual(record.latest, "2.3.0")
    XCTAssertEqual(record.summary(local: "2.3.1", preview: true), "目前沒有更新的正式版")
  }

  @MainActor
  func testHistorySurvivesFailureAndRecomparesAfterInstallation() async throws {
    var record = SengenUpdateRecord()
    let t = Date(timeIntervalSince1970: 1000)
    record.receive(200, Data("v2.10.0".utf8), at: t)
    XCTAssertEqual(record.summary(local: "2.9.9", preview: false), "有新版本可用")
    XCTAssertEqual(record.summary(local: "2.10.0", preview: true), "有新版本可用")
    XCTAssertEqual(record.summary(local: "2.10.0", preview: false), "目前沒有更新的正式版")
    record.receive(429, Data(), at: t.addingTimeInterval(60))
    let saved = try JSONEncoder().encode(record)
    let loaded = try JSONDecoder().decode(SengenUpdateRecord.self, from: saved)
    XCTAssertEqual(loaded.checked, t.addingTimeInterval(60))
    XCTAssertEqual(loaded.succeeded, t)
    XCTAssertEqual(loaded.latest, "2.10.0")
    XCTAssertNotNil(loaded.failure)
  }

  @MainActor
  func testMalformedRepliesAndNoRelease() async {
    var record = SengenUpdateRecord()
    let now = Date()
    for value in ["", "v2.3", "2.3.1-beta", "v02.3.1", "2.3.1/redirect"] {
      record.receive(200, Data(value.utf8), at: now)
      XCTAssertNil(record.succeeded)
      XCTAssertNotNil(record.failure)
    }
    for status in [-3000, -1001, -1009, 403, 500] {
      record.receive(status, Data(), at: now)
      XCTAssertNil(record.succeeded)
      XCTAssertNotNil(record.failure)
    }
    record.receive(404, Data(), at: now)
    XCTAssertNil(record.failure)
    XCTAssertNil(record.latest)
    XCTAssertEqual(record.summary(local: "2.3.1", preview: false), "查無公開正式版")
  }
}

private nonisolated final class LocalUpdateService: NSObject, NSXPCListenerDelegate, SengenReleaseQuery {
  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
    connection.exportedInterface = NSXPCInterface(with: SengenReleaseQuery.self)
    connection.exportedObject = self
    connection.resume()
    return true
  }

  func check(reply: @escaping (Int, Data) -> Void) {
    reply(200, Data("v2.3.0".utf8))
  }
}

extension SengenUpdateRecordTests {
  func testLocalXPCReplyWithoutNetwork() {
    let service = LocalUpdateService()
    let listener = NSXPCListener.anonymous()
    listener.delegate = service
    listener.resume()
    defer {
      listener.invalidate()
      withExtendedLifetime(service) {}
    }
    let received = expectation(description: "XPC reply")
    let client = SengenUpdates.beginQuery(client: NSXPCConnection(listenerEndpoint: listener.endpoint)) {
      status, bytes in
      XCTAssertEqual(status, 200)
      XCTAssertEqual(bytes, Data("v2.3.0".utf8))
      received.fulfill()
    }
    wait(for: [received], timeout: 5)
    client.invalidationHandler = nil
    client.interruptionHandler = nil
    client.invalidate()
  }
}
