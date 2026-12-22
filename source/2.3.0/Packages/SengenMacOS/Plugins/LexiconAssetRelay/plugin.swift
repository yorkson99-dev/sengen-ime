import Foundation
import PackagePlugin

// The factory dictionary is a pinned out-of-band asset. The two associated
// phrase templates are deliberately empty: do not relay upstream XP data.
@main
struct LexiconAssetRelayPlugin: BuildToolPlugin {
  func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
    let repository = context.package.directoryURL
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let assetsDirectory = repository.appendingPathComponent("LexiconZone").appendingPathComponent("Build")
    let split = ProcessInfo.processInfo.environment["SENGEN_SPLIT_ASSETS"] == "1"
    let r6 = ProcessInfo.processInfo.environment["SENGEN_T1_R6_ASSETS"] == "1"
    guard !r6 || split else { throw LexiconAssetsUnavailableError(directory: "R6 requires split assets") }
    let t2Set = ProcessInfo.processInfo.environment["SENGEN_T2_RELAY_SET"]
    if let t2Set {
      guard split && r6,
        t2Set.range(of: #"^t2-split(-[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})?$"#, options: .regularExpression) == (t2Set.startIndex..<t2Set.endIndex)
      else { throw LexiconAssetsUnavailableError(directory: "Invalid T2 asset selection") }
    }
    let sourceDirectory = split ? assetsDirectory.appendingPathComponent(t2Set ?? (r6 ? "t1-r6-split" : "t0m-split")) : assetsDirectory
    let sourceNames = split ? Self.splitNames : [Self.factoryName]
    let hasR91 = t2Set == "t2-split-r91" || t2Set == "t2-split-r91-recovered"
      || t2Set == "t2-split-r91-public"
    let hasIdioms = t2Set == "t2-split-r80" || hasR91
    let moeNames = r6 ? Self.moeNames + (hasIdioms ? Self.idiomsNames : [])
      + (hasR91 ? Self.r91Names : []) : []
    let sources = sourceNames.map { sourceDirectory.appendingPathComponent($0) }
      + moeNames.map { sourceDirectory.appendingPathComponent("MOE").appendingPathComponent($0) }
    guard sources.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
      throw LexiconAssetsUnavailableError(directory: sourceDirectory.path)
    }
    let destination = context.pluginWorkDirectoryURL
    let outputs = (sourceNames + moeNames + Self.emptyTemplateNames).map { destination.appendingPathComponent($0) }
    let copies = zip(sources, outputs).map {
      "cp -f \(Self.quoted($0.0.path)) \(Self.quoted($0.1.path))"
    }
    let script = (["mkdir -p \(Self.quoted(destination.path))"] + copies
      + outputs.dropFirst(sources.count).map { ": > \(Self.quoted($0.path))" }).joined(separator: " && ")
    return [
      .buildCommand(
        displayName: "Relaying factory lexicon and generating empty personal association templates for \(target.name)",
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", script],
        inputFiles: sources,
        outputFiles: outputs
      ),
    ]
  }

  private static let factoryName = "VanguardFactoryDict4Typing.txtMap"
  private static let splitNames = ["ChihaneLanguage.txtMap", "SengenFunctional.txtMap", "split-receipt.json"]
  private static let moeNames = [
    "SengenMOEIndex.tsv", "SengenMOEManifest.json", "dict_concised_2014_20260929.zip", "MOE-Use-Statement.pdf",
  ]
  private static let idiomsNames = ["SengenIdiomsManifest.json", "MOE-Idioms-Use-Statement.pdf"]
  private static let r91Names = ["SengenLexiconSources.json"]
  private static let emptyTemplateNames = [
    "template-associatedPhrases-cht.txt",
    "template-associatedPhrases-chs.txt",
  ]

  private static func quoted(_ path: String) -> String {
    "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}

struct LexiconAssetsUnavailableError: Error, CustomStringConvertible {
  let directory: String

  var description: String {
    "Factory lexicon missing from \(directory). Run `make lexiconModern` in the repository root first."
  }
}
