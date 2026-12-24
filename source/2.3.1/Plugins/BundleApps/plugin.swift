// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// MARK: - BundleApps Command Plugin

// Assembles the Sengen macOS App bundle. The GUI installer is built separately by the Sengen PKG script.
//
// Usage:
//   swift package --allow-writing-to-package-directory bundle-apps
//   swift package --allow-writing-to-package-directory bundle-apps -- --debug
//
// For universal (arm64 + x86_64) builds, build externally first:
//   (Do not use both archs on one command which causes lexicon build failures.)
//   swift build -c release --arch x86_64
//   swift build -c release --arch arm64
//   swift package --allow-writing-to-package-directory bundle-apps \
//     -- --build-dir .build/apple/Products/Release

import Foundation
import PackagePlugin

// MARK: - BundleAppsPlugin

@main
struct BundleAppsPlugin: CommandPlugin {
  func performCommand(context: PluginContext, arguments: [String]) async throws {
    let packageDir = context.package.directoryURL
    let isDebug = arguments.contains("--debug")
    // Reject retired archive mode before creating or replacing any artifact.
    if arguments.contains("--archive") {
      throw PluginError("Sengen archive mode is retired. Use the local PKG build script.")
    }
    let isDiagnostic = arguments.contains("--diagnostic")
    let isSTG = arguments.contains("--stg")
    let isCurrentSTG = arguments.contains("--stg-current")
    guard !isCurrentSTG || isSTG else { throw PluginError("Current STG requires STG identity.") }
    let configName = isSTG ? "Staging" : (isDiagnostic ? "Diagnostics" : (isDebug ? "Debug" : "Release"))
    let outputDir = packageDir.appending(path: "Build/Products/\(configName)")
    let fm = FileManager.default

    // --build-dir <path>: use pre-built executables (e.g. from an external
    //   `swift build --arch arm64 --arch x86_64` invocation).
    //   Accepts absolute paths or paths relative to the package root.
    //   When omitted, the plugin builds using the PackageManager API (native arch only).
    let externalBuildDir: String? = {
      guard let idx = arguments.firstIndex(of: "--build-dir"),
            idx + 1 < arguments.count else { return nil }
      return arguments[idx + 1]
    }()

    // The formal build generates its icon in scratch, never in tracked source.
    var dockIcon: URL?
    if let idx = arguments.firstIndex(of: "--dock-icon") {
      guard idx + 1 < arguments.count,
            arguments[idx + 1].hasPrefix("/"),
            URL(fileURLWithPath: arguments[idx + 1]).lastPathComponent == "SengenIcon.icon"
      else { throw PluginError("Expected an absolute SengenIcon.icon path.") }
      dockIcon = URL(fileURLWithPath: arguments[idx + 1], isDirectory: true)
    }

    // Read version info from the single source of truth.
    let (marketingVersion, buildVersion, defaultChannel, stageVersion) = try readVersionInfo(
      from: packageDir.appending(path: "Release-Version.plist")
    )
    let moduleVersions = try readModuleVersions(from: packageDir.appending(path: "ModuleVersions.json"))
    let lane = ProcessInfo.processInfo.environment["SENGEN_BUILD_CHANNEL"]
    if let lane, !["yukiba-s8-mixed-beta","yukiba-s8-exclusive-beta","yukiba-s9-stg"].contains(lane) {
      throw PluginError("Invalid explicit research build channel.")
    }
    if lane != nil && !isDiagnostic {throw PluginError("Research lane requires diagnostic bundle.")}
    guard isSTG == (lane == "yukiba-s9-stg") else { throw PluginError("STG lane/argument mismatch.") }
    if isSTG && (isDebug || externalBuildDir == nil) { throw PluginError("STG requires explicit prebuilt Release artifacts.") }
    let buildChannel = lane ?? (isDiagnostic ? "diagnostic" : defaultChannel)
    if isCurrentSTG {
      guard defaultChannel == nil, !marketingVersion.contains("-"),
            ProcessInfo.processInfo.environment["SENGEN_SPLIT_ASSETS"] == "1"
      else { throw PluginError("Current STG requires product version metadata and split assets.") }
    }
    if isDiagnostic && !isCurrentSTG && !marketingVersion.contains("-beta.") {
      throw PluginError("Diagnostic builds require an explicit beta.N version.")
    }
    let deploymentTarget = "12.0"

    // Xcode stamps a block of `DT*` build-environment metadata into Info.plist;
    // replicate it so SPM-assembled bundles are indistinguishable from Xcode-built
    // products (relevant to macOS Tahoe appearance / Liquid Glass eligibility).
    let buildMetadata = try buildEnvironmentMetadata()

    // ── Step 1: Build (or locate) executables ──────────────────────────
    let spmBuildDir: URL
    if let externalBuildDir {
      // Use pre-built artifacts supplied by the caller (e.g. universal binary).
      let dir = externalBuildDir.hasPrefix("/")
        ? URL(fileURLWithPath: externalBuildDir)
        : packageDir.appending(path: externalBuildDir)
      guard fm.fileExists(atPath: dir.path) else {
        throw PluginError("Build directory not found: \(dir.path)")
      }
      spmBuildDir = dir
      print("📦 Using pre-built executables from \(dir.path)")
    } else {
      // Build for native architecture via the plugin API.
      let configuration: PackageManager.BuildConfiguration = isDebug ? .debug : .release
      print("🔨 Building executables (\(configName))...")
      let buildResult = try packageManager.build(
        .all(includingTests: false),
        parameters: .init(configuration: configuration)
      )
      guard buildResult.succeeded else {
        print(buildResult.logText)
        throw PluginError("Build failed. See log above.")
      }
      print("  ✓ Build succeeded.")
      guard let firstExe = buildResult.builtArtifacts.first(where: {
        $0.kind == .executable
      }) else {
        throw PluginError("No executables found in build artifacts.")
      }
      spmBuildDir = firstExe.url.deletingLastPathComponent()
    }

    // Locate built executables.
    let vChewingExeURL = spmBuildDir.appending(path: "Sengen")
    guard fm.fileExists(atPath: vChewingExeURL.path) else {
      throw PluginError("Sengen executable not found at \(vChewingExeURL.path)")
    }

    // Discover SPM resource bundles and dynamic libraries next to the built executables.
    let spmArtifacts = (try? fm.contentsOfDirectory(
      at: spmBuildDir, includingPropertiesForKeys: [.isDirectoryKey]
    )) ?? []
    let spmBundles = spmArtifacts.filter { $0.pathExtension == "bundle" }
    // Dynamic products (`Product.library(type: .dynamic)`) land here as `lib<Name>.dylib`.
    let spmDylibs = spmArtifacts.filter { $0.pathExtension == "dylib" }
    // A reused build directory must not silently ship the retired aggregate image or bundles.
    guard !spmDylibs.contains(where: { $0.lastPathComponent == "libVanguard.dylib" }),
          !spmBundles.contains(where: {
            $0.lastPathComponent.hasPrefix("LibVanguard_") ||
              $0.lastPathComponent == "MainAssembly4Darwin_MainAssembly4Darwin.bundle"
          }) else {
      throw PluginError("Retired aggregate artifacts found; rebuild in a clean SwiftPM scratch directory.")
    }

    // Prepare output directory.
    //
    // Only the artifacts this plugin owns are removed.  The same
    // `Build/Products/<Config>/` directory is also written by Xcode when the build
    // location is `<workspace>/Build/Products` (Xcode's `IDECustomBuildProductsPath`),
    // so removing the whole directory would destroy artifacts this plugin does not own
    // (the per-target `.o`/`.swiftmodule` blobs, and Xcode's
    // own `.app.dSYM` bundles).
    try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let vChewingApp = outputDir.appending(path: isSTG ? "Sengen STG.app" : "Sengen.app")
    if isSTG {
      guard !fm.fileExists(atPath: vChewingApp.path), (try? fm.destinationOfSymbolicLink(atPath: vChewingApp.path)) == nil else {
        throw PluginError("Existing STG app retained.")
      }
    } else {
      try? fm.removeItem(at: vChewingApp)
    }

    // ── Step 2: Assemble vChewing.app ──────────────────────────────────
    print("📦 Assembling Sengen.app...")
    try assembleMainIMEApp(
      appDir: vChewingApp,
      packageDir: packageDir,
      executableURL: vChewingExeURL,
      spmBundles: spmBundles,
      spmDylibs: spmDylibs,
      marketingVersion: marketingVersion,
      buildVersion: buildVersion,
      buildChannel: buildChannel,
      stageVersion: stageVersion,
      moduleVersions: moduleVersions,
      deploymentTarget: deploymentTarget,
      buildMetadata: buildMetadata,
      dockIcon: dockIcon
    )
    print("  ✓ Sengen.app assembled.")

    print("✅ Done. Output: \(outputDir.path)")
  }
}

// MARK: - vChewing.app Assembly

extension BundleAppsPlugin {
  private func assembleMainIMEApp(
    appDir: URL,
    packageDir: URL,
    executableURL: URL,
    spmBundles: [URL],
    spmDylibs: [URL],
    marketingVersion: String,
    buildVersion: String,
    buildChannel: String?,
    stageVersion: String?,
    moduleVersions: [String: Any],
    deploymentTarget: String,
    buildMetadata: [String: Any],
    dockIcon: URL?
  ) throws {
    let fm = FileManager.default
    let isSTG = buildChannel == "yukiba-s9-stg"
    let bundleID = isSTG ? "dev.yorkson99.inputmethod.SengenSTG" : "dev.yorkson99.inputmethod.Sengen"
    let contents = appDir.appending(path: "Contents")
    let macOS = contents.appending(path: "MacOS")
    let resources = contents.appending(path: "Resources")
    let srcRes = packageDir.appending(path: "Sources/SengenIME_macOS/Resources")

    try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)

    // ── Executable ──
    let mainExecutable = macOS.appending(path: isSTG ? "SengenSTG" : "Sengen")
    try fm.copyItem(at: executableURL, to: mainExecutable)

    // ── Frameworks (SwiftPM dynamic products) ──
    let embeddedDylibs = try embedLinkedDylibs(
      of: mainExecutable, into: appDir, availableDylibs: spmDylibs
    )

    // ── PkgInfo ──
    try Data("APPLMACV".utf8).write(to: contents.appending(path: "PkgInfo"))

    // ── Info.plist (with Xcode variable substitution) ──
    try processInfoPlist(
      source: srcRes.appending(path: "Info.plist"),
      destination: contents.appending(path: "Info.plist"),
      substitutions: [
        "$(PRODUCT_BUNDLE_IDENTIFIER)": bundleID,
        "dev.yorkson99.inputmethod.Sengen.IMECHT": bundleID + ".IMECHT",
        "<string>dev.yorkson99.inputmethod.Sengen</string>": "<string>\(bundleID)</string>",
        "<string>川源</string>": isSTG ? "<string>川源 STG</string>" : "<string>川源</string>",
        "$(MARKETING_VERSION)": marketingVersion,
        "$(CURRENT_PROJECT_VERSION)": buildVersion,
        "${EXECUTABLE_NAME}": isSTG ? "SengenSTG" : "Sengen",
        "${PRODUCT_NAME}": isSTG ? "Sengen STG" : "Sengen",
        "${MACOSX_DEPLOYMENT_TARGET}": deploymentTarget,
      ],
      additionalKeys: [
        "CFBundleIconFile": "SengenIcon",
        "CFBundleIconName": "SengenIcon",
        "CFBundleSupportedPlatforms": ["MacOSX"],
        "SengenModuleVersions": moduleVersions,
      ].merging(buildMetadata) { _, new in new }
        .merging(stageVersion.map { ["SengenStageVersion": $0] } ?? [:]) { _, new in new }
        .merging(buildChannel.map { ["SengenBuildChannel": $0] } ?? [:]) { _, new in new }
    )

    // ── Compile xcassets → Assets.car + AppIcon.icns ──
    try compileXcassets(
      input: srcRes.appending(path: "Images.xcassets"),
      output: resources,
      deploymentTarget: deploymentTarget,
      appIcon: "SengenIcon",
      dockIcon: dockIcon
    )

    // ── Combine HiDPI menu icons → .tiff ──
    let menuIconsDir = srcRes.appending(path: "MenuIcons")
    for name in ["MenuIcon-TCVIM", "MenuIcon-SCVIM"] {
      try combineHiDPI(
        base: menuIconsDir.appending(path: "\(name).png"),
        retina: menuIconsDir.appending(path: "\(name)@2x.png"),
        output: resources.appending(path: "\(name).tiff")
      )
    }

    // ── Localization directories ──
    for lproj in ["Base.lproj", "en.lproj", "zh-Hant.lproj"] {
      let src = srcRes.appending(path: lproj)
      if fm.fileExists(atPath: src.path) {
        try fm.copyItem(at: src, to: resources.appending(path: lproj))
      }
    }

    if isSTG {
      for (language, name) in [("en", "Sengen STG"), ("zh-Hant", "川源 STG")] {
        let path = resources.appending(path: "\(language).lproj/InfoPlist.strings")
        var text = try String(contentsOf: path, encoding: .utf8)
        let original = language == "en" ? "Sengen" : "川源輸入法"
        text = text.replacingOccurrences(of: "\"\(original)\";", with: "\"\(name)\";")
        text = text.replacingOccurrences(of: "dev.yorkson99.inputmethod.Sengen.IMECHT", with: bundleID + ".IMECHT")
        try text.write(to: path, atomically: true, encoding: .utf8)
      }
    }

    // ── Template files ──
    for file in [
      "template-exclusions.txt", "template-replacements.txt",
      "template-userphrases.txt", "template-usersymbolphrases.txt",
    ] {
      try fm.copyItem(at: srcRes.appending(path: file), to: resources.appending(path: file))
    }

    // ── Keyboard layout bundle ──
    try fm.copyItem(
      at: srcRes.appending(path: "vChewingKeyLayout.bundle"),
      to: resources.appending(path: "vChewingKeyLayout.bundle")
    )

    // ── Unified root license and attributed third-party notices ──
    try fm.copyItem(
      at: packageDir.appending(path: "LICENSE.txt"),
      to: resources.appending(path: "LICENSE.txt")
    )
    let notices = resources.appending(path: "ThirdPartyNotices")
    try fm.createDirectory(at: notices, withIntermediateDirectories: true)
    for (source, name) in [
      ("AUTHORS", "AUTHORS"),
      ("docs/third-party/upstream/COPYING", "COPYING"),
      ("docs/third-party/UPSTREAM_SNAPSHOT.md", "UPSTREAM_SNAPSHOT.md"),
      ("docs/third-party/SENGEN-RELEASE-NOTICES.txt", "SENGEN-RELEASE-NOTICES.txt"),
    ] {
      try fm.copyItem(at: packageDir.appending(path: source), to: notices.appending(path: name))
    }
    let vanguard = packageDir.appending(path: "Packages/SengenCore")
    try fm.copyItem(at: vanguard.appending(path: "LICENSE"), to: notices.appending(path: "LibVanguard-LICENSE"))
    try fm.copyItem(at: vanguard.appending(path: "LICENSES"), to: notices.appending(path: "LibVanguard"))
    try fm.copyItem(at: vanguard.appending(path: "Deps/VanguardSwiftExtension/LICENSE"),
                    to: notices.appending(path: "VanguardSwiftExtension-LICENSE"))
    try fm.copyItem(at: packageDir.appending(path: "docs/third-party/licenses"),
                    to: notices.appending(path: "licenses"))
    try fm.copyItem(
      at: packageDir.appending(path: "Packages/Hotenka/LICENSE"),
      to: notices.appending(path: "Hotenka-LICENSE")
    )

    try fm.copyItem(
      at: packageDir.appending(path: "docs/third-party/VanguardLexicon"),
      to: notices.appending(path: "VanguardLexicon")
    )

    try fm.copyItem(
      at: srcRes.appending(path: "MenuIcons/PROVENANCE.md"),
      to: notices.appending(path: "MenuIcons-PROVENANCE.md")
    )

    // ── SPM resource bundles from dependencies ──
    // Placed in Contents/Resources/ (standard macOS bundle location).
    // Lookups go through ResourceLocator, which probes Bundle.main.resourceURL
    // before Bundle.main.bundleURL — no custom resource_bundle_accessor is involved.
    //
    // Exclude build-tool-only bundles that are not needed at runtime.  The old
    // `LexiconAssembly_` prefix no longer exists: the test-material target lives in the
    // `SengenCore` package now, so its bundle is `SengenCore_LXAssemblyMaterials4Tests.bundle`.
    // A prefix match on `SengenCore_` would wrongly drop `SengenCore_BPMFVS.bundle`,
    // which the BPMFVS lookup table needs at runtime — hence the exact-name match.
    let excludedBundlePrefixes = ["VanguardLexicon_"]
    let excludedBundleNames: Set<String> = ["SengenCore_LXAssemblyMaterials4Tests.bundle"]
    for bundle in spmBundles {
      let name = bundle.lastPathComponent
      if excludedBundlePrefixes.contains(where: { name.hasPrefix($0) }) { continue }
      if excludedBundleNames.contains(name) { continue }
      try fm.copyItem(at: bundle, to: resources.appending(path: name))
    }

    // D07: the system alert replaces the inherited recordings.
    // Reject a stale copied resource bundle containing either recording.
    guard let soundScan = fm.enumerator(at: resources, includingPropertiesForKeys: nil) else {
      throw PluginError("Cannot inspect assembled sound resources.")
    }
    for case let entry as URL in soundScan {
      guard !["beep.m4a", "fart.m4a"].contains(entry.lastPathComponent.lowercased()) else {
        throw PluginError("Unexpected retired sound recording in assembled resources.")
      }
    }

    // D02: reject stale or nonempty association templates in the assembled App,
    // including SwiftPM bundles copied from a reused build directory.
    let expectedAssociationTemplates: Set<String> = [
      "template-associatedPhrases-cht.txt", "template-associatedPhrases-chs.txt",
    ]
    let templateKeys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    guard let resourceEntries = fm.enumerator(at: resources, includingPropertiesForKeys: templateKeys) else {
      throw PluginError("Cannot inspect assembled association templates.")
    }
    var foundAssociationTemplates = Set<String>()
    for case let entry as URL in resourceEntries where expectedAssociationTemplates.contains(entry.lastPathComponent) {
      let values = try entry.resourceValues(forKeys: Set(templateKeys))
      guard values.isRegularFile == true, values.isSymbolicLink == false, values.fileSize == 0,
            foundAssociationTemplates.insert(entry.lastPathComponent).inserted else {
        throw PluginError("Unexpected nonempty, linked, or duplicate association template.")
      }
    }
    guard foundAssociationTemplates == expectedAssociationTemplates else {
      throw PluginError("Missing empty association template in assembled resources.")
    }

    // ── Code sign with entitlements ──
    // Inject entitlements that Xcode derives from build settings:
    //   ENABLE_APP_SANDBOX = YES
    //   ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES
    //   ENABLE_USER_SELECTED_FILES = readwrite
    var additionalEntitlements: [String: Any] = [
      "com.apple.security.app-sandbox": true,
      "com.apple.security.files.user-selected.read-write": true,
    ]
    // Ad-hoc signing (`--sign -`) leaves the process with no Team ID, and library validation
    // rejects any framework whose Team ID differs from the process's — including one this very
    // bundle ships.  The relaxation is therefore only injected when frameworks are embedded,
    // and only on this path: the distribution path re-signs every nested binary with a real
    // Team ID (see `BuildPKG.sh`), where validation passes on its own terms.
    if !embeddedDylibs.isEmpty {
      additionalEntitlements["com.apple.security.cs.disable-library-validation"] = true
    }
    let processedEntitlements: URL
    if isSTG {
      // Strict sandbox: no PROD path exceptions, shared preferences, bookmarks,
      // user-selected grants, networking, or debugger entitlement.
      var strict: [String: Any] = [
        "com.apple.security.app-sandbox": true,
        "com.apple.security.temporary-exception.mach-register.global-name": bundleID + "_Connection",
      ]
      if !embeddedDylibs.isEmpty { strict["com.apple.security.cs.disable-library-validation"] = true }
      processedEntitlements = fm.temporaryDirectory.appending(path: "stg-entitlements-\(UUID().uuidString).plist")
      try PropertyListSerialization.data(fromPropertyList: strict, format: .xml, options: 0).write(to: processedEntitlements)
    } else {
      processedEntitlements = try processEntitlements(
        source: srcRes.appending(path: "vChewing.entitlements"),
        bundleIdentifier: bundleID,
        additionalEntitlements: additionalEntitlements
      )
    }
    defer { try? fm.removeItem(at: processedEntitlements) }
    if !isSTG {
      let service = contents.appending(path: "XPCServices/SengenUpdateChecker.xpc")
      let bin = service.appending(path: "Contents/MacOS")
      try fm.createDirectory(at: bin, withIntermediateDirectories: true)
      let metadata: [String: Any] = [
        "CFBundleIdentifier": bundleID + ".UpdateChecker",
        "CFBundleExecutable": "SengenUpdateChecker", "CFBundlePackageType": "XPC!",
        "CFBundleVersion": buildVersion, "CFBundleShortVersionString": marketingVersion,
        "XPCService": ["ServiceType": "Application"]
      ]
      try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
        .write(to: service.appending(path: "Contents/Info.plist"))
      let architectures = try capture("/usr/bin/lipo", arguments: ["-archs", mainExecutable.path])
        .split(whereSeparator: { $0.isWhitespace }).flatMap { ["-arch", String($0)] }
      guard !architectures.isEmpty else { throw PluginError("Missing host architecture") }
      try run("/usr/bin/xcrun", arguments: ["clang", "-fobjc-arc", "-fblocks", "-mmacosx-version-min=12.0",
        "-framework", "Foundation"] + architectures + [
        packageDir.appending(path: "Sources/SengenUpdateChecker/main.m").path,
        "-o", bin.appending(path: "SengenUpdateChecker").path])
      let grants = fm.temporaryDirectory.appending(path: "update-\(UUID().uuidString).plist")
      defer { try? fm.removeItem(at: grants) }
      try PropertyListSerialization.data(fromPropertyList: [
        "com.apple.security.app-sandbox": true, "com.apple.security.network.client": true
      ], format: .xml, options: 0).write(to: grants)
      try codesign(at: service, entitlements: grants)
    }
    try codesign(at: appDir, entitlements: processedEntitlements, nestedCode: embeddedDylibs)
  }
}

// MARK: - Helper Methods

extension BundleAppsPlugin {
  /// Module version registration is separate from the App marketing/build version.
  /// Read once before assembling; no runtime access to a development checkout.
  private func readModuleVersions(from url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    let ids: Set<String> = ["yukiba", "chihane", "personalization", "functional", "interface", "setup"]
    guard data.count <= 16_384,
          let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          Set(root.keys) == ["schema", "modules"],
          root["schema"] as? String == "sengen.modules.v1",
          let modules = root["modules"] as? [String: [String: String]],
          ids.isSubset(of: Set(modules.keys)) else {
      throw PluginError("Invalid ModuleVersions.json schema or module set.")
    }
    for (id, entry) in modules {
      guard ids.contains(id) || id.range(of: #"\Aext-[a-z][a-z0-9]*(?:-[a-z0-9]+)*\z"#, options: .regularExpression) != nil,
            Set(entry.keys) == ["version", "contract"],
            let version = entry["version"],
            version.range(of: #"\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z"#, options: .regularExpression) != nil,
            let contract = entry["contract"],
            contract.range(of: #"\A[1-9][0-9]*\z"#, options: .regularExpression) != nil else {
        throw PluginError("Invalid module version/contract: \(id).")
      }
    }
    return root
  }

  /// Reads marketing version, build number and optional channel from Release-Version.plist.
  private func readVersionInfo(from url: URL) throws -> (marketing: String, build: String, channel: String?, stage: String?) {
    let data = try Data(contentsOf: url)
    guard let plist = try PropertyListSerialization.propertyList(
      from: data, format: nil
    ) as? [String: Any] else {
      throw PluginError("Cannot parse Release-Version.plist.")
    }
    let marketing = plist["CFBundleShortVersionString"] as? String ?? "0.0.0"
    let build = plist["CFBundleVersion"] as? String ?? "0"
    return (marketing, build, plist["SengenBuildChannel"] as? String, plist["SengenStageVersion"] as? String)
  }

  /// Reads the template Info.plist, substitutes Xcode build variables
  /// (e.g. `$(PRODUCT_BUNDLE_IDENTIFIER)`), injects additional keys
  /// (e.g. `CFBundleIconFile`), and writes the result to `destination`.
  private func processInfoPlist(
    source: URL,
    destination: URL,
    substitutions: [String: String],
    additionalKeys: [String: Any] = [:]
  ) throws {
    var xml = try String(contentsOf: source, encoding: .utf8)
    for (token, value) in substitutions {
      xml = xml.replacingOccurrences(of: token, with: value)
    }
    guard let data = xml.data(using: .utf8),
          var dict = try PropertyListSerialization.propertyList(
            from: data, format: nil
          ) as? [String: Any]
    else {
      throw PluginError("Cannot parse Info.plist at \(source.path).")
    }
    for (key, value) in additionalKeys {
      dict[key] = value
    }
    let output = try PropertyListSerialization.data(
      fromPropertyList: dict, format: .xml, options: 0
    )
    try output.write(to: destination)
  }

  /// Processes entitlements plist by substituting `$(PRODUCT_BUNDLE_IDENTIFIER)`
  /// and injecting entitlements that Xcode normally derives from build settings
  /// (e.g. `ENABLE_APP_SANDBOX`, `ENABLE_HARDENED_RUNTIME`, etc.).
  /// Returns a temporary file URL suitable for passing to `codesign`.
  private func processEntitlements(
    source: URL,
    bundleIdentifier: String,
    additionalEntitlements: [String: Any] = [:]
  ) throws
    -> URL {
    var xml = try String(contentsOf: source, encoding: .utf8)
    xml = xml.replacingOccurrences(of: "$(PRODUCT_BUNDLE_IDENTIFIER)", with: bundleIdentifier)
    guard let data = xml.data(using: .utf8),
          var dict = try PropertyListSerialization.propertyList(
            from: data, format: nil
          ) as? [String: Any]
    else {
      throw PluginError("Cannot parse entitlements at \(source.path).")
    }
    for (key, value) in additionalEntitlements {
      dict[key] = value
    }
    let output = try PropertyListSerialization.data(
      fromPropertyList: dict, format: .xml, options: 0
    )
    let tmp = FileManager.default.temporaryDirectory
      .appending(path: "entitlements-\(UUID().uuidString).plist")
    try output.write(to: tmp)
    return tmp
  }

  /// Compiles an `.xcassets` catalog using `actool` from the Xcode toolchain.
  /// Produces `Assets.car` and `AppIcon.icns` in the output directory.
  private func compileXcassets(
    input: URL,
    output: URL,
    deploymentTarget: String,
    appIcon: String,
    dockIcon: URL?
  ) throws {
    let partialPlist = FileManager.default.temporaryDirectory
      .appending(path: "actool-partial-\(UUID().uuidString).plist")
    var inputs = [input.path]
    if appIcon == "SengenIcon" {
      let source = dockIcon ?? input.deletingLastPathComponent().appending(path: "SengenIcon.icon")
      inputs.append(source.path)
    }
    try run("/usr/bin/xcrun", arguments: [
      "actool",
      "--compile", output.path,
      "--platform", "macosx",
      "--minimum-deployment-target", deploymentTarget,
      "--app-icon", appIcon,
      "--output-partial-info-plist", partialPlist.path,
    ] + inputs)
  }

  /// Combines a 1x and 2x image into a multi-resolution TIFF using `tiffutil`.
  private func combineHiDPI(base: URL, retina: URL, output: URL) throws {
    try run("/usr/bin/tiffutil", arguments: [
      "-cathidpicheck", base.path, retina.path,
      "-out", output.path,
    ])
  }

  /// Copies the dynamic products the executable actually links into `Contents/Frameworks/`
  /// and adds the rpath entry that resolves them.
  ///
  /// Only dylibs named in the executable's `@rpath/` dependency list are copied, so a stale
  /// artifact left behind in the build directory cannot smuggle itself into the bundle.
  /// They are linked as `@rpath/lib<Name>.dylib` while SwiftPM's own rpath entry is
  /// `@loader_path` (which resolves to `Contents/MacOS/` for the executable), hence the extra
  /// rpath entry.  `install_name_tool` invalidates any existing signature, so it must run
  /// before signing.
  @discardableResult
  private func embedLinkedDylibs(
    of executable: URL,
    into appDir: URL,
    availableDylibs: [URL]
  ) throws
    -> [URL] {
    let fm = FileManager.default
    let linkedNames = try linkedDylibNames(of: executable)
    guard !linkedNames.isEmpty else { return [] }
    let frameworks = appDir.appending(path: "Contents/Frameworks")
    let available = Dictionary(
      availableDylibs.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first }
    )
    var embedded = [URL]()
    var unmatched = [String]()
    for name in linkedNames {
      guard let source = available[name] else {
        unmatched.append(name)
        continue
      }
      if embedded.isEmpty {
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
      }
      let destination = frameworks.appending(path: name)
      try fm.copyItem(at: source, to: destination)
      embedded.append(destination)
    }
    guard unmatched.isEmpty else {
      throw PluginError(
        "Executable links dylib(s) that are not next to the built binaries: "
          + unmatched.joined(separator: ", ")
      )
    }
    try run("/usr/bin/install_name_tool", arguments: [
      "-add_rpath", "@executable_path/../Frameworks", executable.path,
    ])
    return embedded
  }

  /// Names of the `@rpath/…` dylibs the given executable links against, de-duplicated.
  ///
  /// `otool -L` prints the dependency list once per architecture slice, so a universal
  /// executable would otherwise yield the same name twice.
  private func linkedDylibNames(of executable: URL) throws -> [String] {
    let output = try capture("/usr/bin/otool", arguments: ["-L", executable.path])
    var seen = Set<String>()
    var names = [String]()
    for line in output.split(separator: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix("@rpath/") else { continue }
      let name = String(trimmed.dropFirst("@rpath/".count).prefix { $0 != " " })
      guard name.hasSuffix(".dylib"), seen.insert(name).inserted else { continue }
      names.append(name)
    }
    return names
  }

  /// Signs a code object ad-hoc with the hardened runtime.  Entitlements belong to the
  /// app itself; nested code (e.g. embedded dylibs) gets none.
  ///
  /// Nested code is signed first and the app afterwards, so no `--deep` is used: Apple
  /// deprecates `--deep` for signing, and it does not reliably propagate
  /// hardened-runtime options to nested binaries.
  private func codesign(at target: URL, entitlements: URL? = nil, nestedCode: [URL] = []) throws {
    for nested in nestedCode {
      try codesign(at: nested)
    }
    var arguments = ["--sign", "-", "--options", "runtime", "--force"]
    if let entitlements {
      arguments += ["--entitlements", entitlements.path]
    }
    arguments.append(target.path)
    try run("/usr/bin/codesign", arguments: arguments)
  }

  /// Captures the stdout of an external process, trimmed of trailing whitespace.
  private func capture(_ executable: String, arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw PluginError(
        "\(URL(fileURLWithPath: executable).lastPathComponent) exited with code "
          + "\(process.terminationStatus)."
      )
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  /// Computes the `DT*` build-environment metadata that Xcode normally stamps into
  /// Info.plist (`DTSDKName`, `DTPlatformVersion`, `DTXcode`, …), sourced live from the
  /// active toolchain so SPM-assembled bundles align with Xcode-built products.
  private func buildEnvironmentMetadata() throws -> [String: Any] {
    let sdkVersion = try capture("/usr/bin/xcrun", arguments: ["--sdk", "macosx", "--show-sdk-version"])
    let sdkBuild = try capture("/usr/bin/xcrun", arguments: ["--sdk", "macosx", "--show-sdk-build-version"])
    let osBuild = try capture("/usr/bin/sw_vers", arguments: ["-buildVersion"])
    // `xcodebuild -version` prints two lines: "Xcode <ver>" and "Build version <build>".
    let xcodeRaw = try capture("/usr/bin/xcodebuild", arguments: ["-version"])
    var xcodeVersion = ""
    var xcodeBuild = ""
    for line in xcodeRaw.split(separator: "\n") {
      let s = String(line)
      if s.hasPrefix("Xcode ") {
        xcodeVersion = String(s.dropFirst("Xcode ".count))
      } else if s.hasPrefix("Build version ") {
        xcodeBuild = String(s.dropFirst("Build version ".count))
      }
    }
    // DTXcode encodes the version as major*100 + minor*10 (e.g. 27.0 -> 2700, 15.3 -> 1530).
    let dtXcode: String = {
      let parts = xcodeVersion.split(separator: ".")
      let major = Int(parts.first ?? "") ?? 0
      let minor = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
      return String(major * 100 + minor * 10)
    }()
    return [
      "BuildMachineOSBuild": osBuild,
      "DTCompiler": "com.apple.compilers.llvm.clang.1_0",
      "DTPlatformBuild": sdkBuild,
      "DTPlatformName": "macosx",
      "DTPlatformVersion": sdkVersion,
      "DTSDKBuild": sdkBuild,
      "DTSDKName": "macosx\(sdkVersion)",
      "DTXcode": dtXcode,
      "DTXcodeBuild": xcodeBuild,
    ]
  }

  /// Runs an external process synchronously. Throws on non-zero exit.
  @discardableResult
  private func run(_ executable: String, arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let cmd = ([executable] + arguments).joined(separator: " ")
      throw PluginError(
        "\(URL(fileURLWithPath: executable).lastPathComponent) exited with code "
          + "\(process.terminationStatus).\nCommand: \(cmd)"
      )
    }
    return process.terminationStatus
  }
}

// MARK: - PluginError

struct PluginError: LocalizedError {
  // MARK: Lifecycle

  init(_ message: String) { self.errorDescription = message }

  // MARK: Internal

  let errorDescription: String?
}
