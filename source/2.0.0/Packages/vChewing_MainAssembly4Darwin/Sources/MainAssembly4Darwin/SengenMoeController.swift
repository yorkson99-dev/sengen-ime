// 川源輸入法｜教育部簡編本唯讀資源。SPDX-License-Identifier: MulanPSL-2.0
import CryptoKit
import Foundation

@MainActor
enum SengenMoeController {
  private static var initialized = false

  static func validatedIndex() throws -> Data {
    guard let indexURL = Bundle.module.url(forResource: "SengenMOEIndex", withExtension: "tsv"),
      let manifestURL = Bundle.module.url(forResource: "SengenMOEManifest", withExtension: "json"),
      let originalURL = Bundle.module.url(forResource: "dict_concised_2014_20260929", withExtension: "zip"),
      let licenseURL = Bundle.module.url(forResource: "MOE-Use-Statement", withExtension: "pdf") else {
      throw CocoaError(.fileNoSuchFile)
    }
    let data = try Data(contentsOf: indexURL)
    let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
    func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    guard manifest?["version"] as? String == "2014_20260929",
      manifest?["index_sha256"] as? String == hash(data),
      manifest?["source_sha256"] as? String == hash(try Data(contentsOf: originalURL)),
      manifest?["license_sha256"] as? String == hash(try Data(contentsOf: licenseURL)) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return data
  }

  static func initialize() {
    guard !initialized else { return }
    do {
      try SengenMoeLexicon.load(data: validatedIndex())
      initialized = true
    } catch {
      vCLog("MOE lexicon unavailable: \(error.localizedDescription)")
    }
  }
}
