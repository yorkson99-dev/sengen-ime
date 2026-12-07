// 川源 T0-M 雙資產唯讀驗證。SPDX-License-Identifier: MulanPSL-2.0
import CryptoKit
import Foundation

@MainActor
enum SengenBundledLexicon {
  struct Receipt: Decodable {
    let schema: String
    let sourceSha: String
    let functionalSourceSha: String
    let languageSha: String
    let functionalSha: String
    let stats: Stats
    struct Stats: Decodable {
      let functionalGroups: Int
      let allOriginalRowsPreserved: Bool
      let languageWeightsPreserved: Bool
      let functionalWeightsPreserved: Bool
    }
  }

  static func validatedPair() throws -> (language: Data, functional: Data) {
    guard let languageURL = Bundle.module.url(forResource: "ChihaneLanguage", withExtension: "txtMap"),
          let functionalURL = Bundle.module.url(forResource: "SengenFunctional", withExtension: "txtMap"),
          let receiptURL = Bundle.module.url(forResource: "split-receipt", withExtension: "json"),
          languageURL.deletingLastPathComponent() == functionalURL.deletingLastPathComponent(),
          languageURL.deletingLastPathComponent() == receiptURL.deletingLastPathComponent() else {
      throw CocoaError(.fileNoSuchFile)
    }
    let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: receiptURL))
    let language = try Data(contentsOf: languageURL, options: [.mappedIfSafe])
    let functional = try Data(contentsOf: functionalURL, options: [.mappedIfSafe])
    func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    guard receipt.schema == "sengen.t0m.split-assets.v1",
          receipt.sourceSha == "6b3fa4e1303464032d370bad021d364e0625766dd89162fcdd776fd814da1ab3",
          receipt.functionalSourceSha == "85260949a6ba8912c33ca79dff5caf0bfdf7351fa396c72fb5b1daab41555b49",
          receipt.stats.functionalGroups == 959,
          receipt.stats.allOriginalRowsPreserved,
          receipt.stats.languageWeightsPreserved,
          receipt.stats.functionalWeightsPreserved,
          receipt.languageSha == hash(language),
          receipt.functionalSha == hash(functional) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return (language, functional)
  }


}
