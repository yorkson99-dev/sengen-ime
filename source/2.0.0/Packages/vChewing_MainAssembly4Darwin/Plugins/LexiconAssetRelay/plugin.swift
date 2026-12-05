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
    let source = assetsDirectory.appendingPathComponent(Self.factoryName)
    guard FileManager.default.fileExists(atPath: source.path) else {
      throw LexiconAssetsUnavailableError(directory: assetsDirectory.path)
    }
    let destination = context.pluginWorkDirectoryURL
    let outputs = ([Self.factoryName] + Self.emptyTemplateNames).map { destination.appendingPathComponent($0) }
    let script = ([
      "mkdir -p \(Self.quoted(destination.path))",
      "cp -f \(Self.quoted(source.path)) \(Self.quoted(outputs[0].path))",
    ] + outputs.dropFirst().map { ": > \(Self.quoted($0.path))" }).joined(separator: " && ")
    return [
      .buildCommand(
        displayName: "Relaying factory lexicon and generating empty personal association templates for \(target.name)",
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", script],
        inputFiles: [source],
        outputFiles: outputs
      ),
    ]
  }

  private static let factoryName = "VanguardFactoryDict4Typing.txtMap"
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
