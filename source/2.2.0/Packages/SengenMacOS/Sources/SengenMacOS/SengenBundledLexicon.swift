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

  #if SENGEN_T1_R6_ASSETS
  struct R6Receipt: Decodable {
    let schema: String
    let baselineLanguageSha: String
    let languageSha: String
    let functionalSha: String
    let exclusionSha: String
    let ledgerSha: String
    let moeManifestSha: String
    let languagePairs: Int
    let functionalGroups: Int
    let removedPairs: Int
    let limitedPairs: Int
  }

  static func r6Receipt() throws -> R6Receipt {
    guard let url = Bundle.module.url(forResource: "split-receipt", withExtension: "json") else {
      throw CocoaError(.fileNoSuchFile)
    }
    let receipt = try JSONDecoder().decode(R6Receipt.self, from: Data(contentsOf: url))
    guard receipt.schema == "sengen.t1.r6-assets.v2",
          receipt.baselineLanguageSha == "8756dc63ea598e63e8268b9492fd09dff6f95784d5e750c4f1270412d0eac59c",
          receipt.languageSha == "4485648b54a633e58424b8ab5f939f9cbacca934425fa80ed462c7e8ab22f7de",
          receipt.functionalSha == "ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf",
          receipt.exclusionSha == "384ab0c064a2d4b4e6de3201f4494da142423b3921bb3b6ad611c42279695497",
          receipt.ledgerSha == "db5104c186440b86a7faa6c33ee83b7a6db50311225d43cf5d790465abd00671",
          receipt.languagePairs == 207221, receipt.functionalGroups == 959,
          receipt.removedPairs == 96, receipt.limitedPairs == 47 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return receipt
  }
  #endif

  static func validatedPair() throws -> (language: Data, functional: Data) {
    guard let languageURL = Bundle.module.url(forResource: "ChihaneLanguage", withExtension: "txtMap"),
          let functionalURL = Bundle.module.url(forResource: "SengenFunctional", withExtension: "txtMap"),
          let receiptURL = Bundle.module.url(forResource: "split-receipt", withExtension: "json"),
          languageURL.deletingLastPathComponent() == functionalURL.deletingLastPathComponent(),
          languageURL.deletingLastPathComponent() == receiptURL.deletingLastPathComponent() else {
      throw CocoaError(.fileNoSuchFile)
    }
    let language = try Data(contentsOf: languageURL, options: [.mappedIfSafe])
    let functional = try Data(contentsOf: functionalURL, options: [.mappedIfSafe])
    func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    #if SENGEN_T1_R6_ASSETS
    let receipt = try r6Receipt()
    guard receipt.languageSha == hash(language), receipt.functionalSha == hash(functional) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    #else
    let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: receiptURL))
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
    #endif
    return (language, functional)
  }


}
