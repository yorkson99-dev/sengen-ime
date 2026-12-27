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
  // Set only to the exact split-receipt digest from the approved public
  // asset manifest. The developer and recovered-private lanes are separate.
  private static let publicR91ReceiptSHA256: String? = "4c5df20ffa9d1526b120e28122c755147e5038e915d21219333532820e424dee"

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
    let idiomsManifestSha: String?
    let idiomsLicenseSha: String?
    let lexiconSourcesSha: String?
    let publicSourceArchiveSha: String?
    let sourceRebuildReceiptSha: String?
  }

  static func r6Receipt() throws -> R6Receipt {
    guard let url = Bundle.module.url(forResource: "split-receipt", withExtension: "json") else {
      throw CocoaError(.fileNoSuchFile)
    }
    let receiptData = try Data(contentsOf: url)
    let receipt = try JSONDecoder().decode(R6Receipt.self, from: receiptData)
    let recovered = receipt.schema == "sengen.t2.r91-recovered-assets.v1"
    let publicR91 = receipt.schema == "sengen.t2.r91-public-assets.v1"
    if publicR91 {
      guard let expected = publicR91ReceiptSHA256, expected.count == 64,
            SHA256.hash(data: receiptData).map({ String(format: "%02x", $0) }).joined() == expected,
            receipt.publicSourceArchiveSha?.count == 64,
            receipt.sourceRebuildReceiptSha?.count == 64 else {
        throw CocoaError(.fileReadCorruptFile)
      }
    }
    if recovered {
      guard SHA256.hash(data: receiptData).map({ String(format: "%02x", $0) }).joined() == "8d51abfbf066694579c36d21627ffdf18fad7df7d339adf9077294bbc7f37f8f" else {
        throw CocoaError(.fileReadCorruptFile)
      }
    }
    guard receipt.baselineLanguageSha == "8756dc63ea598e63e8268b9492fd09dff6f95784d5e750c4f1270412d0eac59c",
          receipt.functionalSha == "ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf",
          receipt.exclusionSha == "384ab0c064a2d4b4e6de3201f4494da142423b3921bb3b6ad611c42279695497",
          receipt.ledgerSha == (recovered ? "de08dc71d1ecdc0f267c670b87c6f0ae608d6c4806c865e00197553d2bab0b13" : "db5104c186440b86a7faa6c33ee83b7a6db50311225d43cf5d790465abd00671"),
          receipt.functionalGroups == 959,
          receipt.removedPairs == 96, receipt.limitedPairs == 47 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    switch receipt.schema {
    case "sengen.t1.r6-assets.v2":
      guard receipt.languageSha == "4485648b54a633e58424b8ab5f939f9cbacca934425fa80ed462c7e8ab22f7de",
        receipt.languagePairs == 207221, receipt.idiomsManifestSha == nil, receipt.idiomsLicenseSha == nil,
        receipt.lexiconSourcesSha == nil else {
        throw CocoaError(.fileReadCorruptFile)
      }
    case "sengen.t2.r80-assets.v1", "sengen.t2.r91-assets.v1", "sengen.t2.r91-recovered-assets.v1",
         "sengen.t2.r91-public-assets.v1":
      let isR91 = receipt.schema != "sengen.t2.r80-assets.v1"
      guard receipt.languageSha == (isR91 ? "602928c1b3237d988fee3dbae208176fb48de0fe3a879024a7bbe504a975ae6e" : "0615f9cc15ab089af30f39f778b55c3e908223022d6c7882145cbf822a07f788"),
        receipt.languagePairs == (isR91 ? 241924 : 211160),
        receipt.moeManifestSha == (isR91 ? "f43e5816f8bf12a17e84cad1760d6f2f82e66097bcacead72975a62e3f16cead" : "3de0610ad8ac7a6c21d88401e98d50b2bdd9663c82c699bfe2451b4663b5bd18"),
        (publicR91
           ? receipt.idiomsManifestSha?.count == 64 &&
             receipt.idiomsManifestSha != "588dee85bcaac1bd5d1de0f6187a7ecef0a61857371590b860087f858221c7ae"
           : receipt.idiomsManifestSha == (isR91 ? "588dee85bcaac1bd5d1de0f6187a7ecef0a61857371590b860087f858221c7ae" : "917d354279657c236cf39129088379efa6130e6d603ded8b00445466c0aa8581")),
        receipt.idiomsLicenseSha == "ce154de2a9fb1eee4a591d2fa0d8cef2437f82e72d21fecdd5098d85d81ac8ad",
        let manifest = Bundle.module.url(forResource: "SengenIdiomsManifest", withExtension: "json"),
        let license = Bundle.module.url(forResource: "MOE-Idioms-Use-Statement", withExtension: "pdf"),
        manifest.deletingLastPathComponent() == url.deletingLastPathComponent(),
        license.deletingLastPathComponent() == url.deletingLastPathComponent() else {
        throw CocoaError(.fileReadCorruptFile)
      }
      func digest(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
      }
      guard try digest(manifest) == receipt.idiomsManifestSha,
        try digest(license) == receipt.idiomsLicenseSha else {
        throw CocoaError(.fileReadCorruptFile)
      }
      if isR91 {
        guard (publicR91
                 ? receipt.lexiconSourcesSha?.count == 64 &&
                   receipt.lexiconSourcesSha != "79d160fa8f20bb2c559e89661488e69fc24779f4732a46073fbb150c9bce8848"
                 : receipt.lexiconSourcesSha == "79d160fa8f20bb2c559e89661488e69fc24779f4732a46073fbb150c9bce8848"),
          let sources = Bundle.module.url(forResource: "SengenLexiconSources", withExtension: "json"),
          sources.deletingLastPathComponent() == url.deletingLastPathComponent(),
          try digest(sources) == receipt.lexiconSourcesSha else {
          throw CocoaError(.fileReadCorruptFile)
        }
      } else if receipt.lexiconSourcesSha != nil {
        throw CocoaError(.fileReadCorruptFile)
      }
    default:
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
