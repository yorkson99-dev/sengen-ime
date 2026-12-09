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
    let manifestData = try Data(contentsOf: manifestURL)
    let manifest = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
    func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    guard manifest?["version"] as? String == "2014_20260929",
      manifest?["index_sha256"] as? String == hash(data),
      manifest?["source_sha256"] as? String == hash(try Data(contentsOf: originalURL)),
      manifest?["license_sha256"] as? String == hash(try Data(contentsOf: licenseURL)) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    #if SENGEN_T1_R6_ASSETS
    let receipt = try SengenBundledLexicon.r6Receipt()
    let admission = manifest?["admission"] as? [String: Any]
    guard data.isEmpty,
          hash(manifestData) == receipt.moeManifestSha,
          manifest?["factory_sha256"] as? String == receipt.languageSha,
          manifest?["source_sha256"] as? String == "5bab99dac44ad7a6ccdcf481e770e8aca05ede7445c4cc25b8199e0e5df64cf2",
          manifest?["license_sha256"] as? String == "0bb35da2444915b3b747e57b0b5833698b54dc439edb0e3b2873bef74bb259b6",
          manifest?["eligible_pairs"] as? Int == 45892,
          manifest?["added_pairs"] as? Int == 0,
          admission?["policy_sha256"] as? String == receipt.exclusionSha,
          admission?["factory_sha256"] as? String == receipt.languageSha,
          admission?["blocked_single_pairs"] as? Int == 96,
          admission?["blocked_source_pairs"] as? Int == 6,
          admission?["admitted_source_pairs"] as? Int == 45886 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    #endif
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
