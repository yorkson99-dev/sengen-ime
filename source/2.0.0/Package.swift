// swift-tools-version: 6.4
// Sengen IME — minimalist macOS Zhuyin build.
// Core engine modules retain their original licenses and source provenance.
import PackageDescription

#if os(macOS)
  let package = Package(
    name: "SengenIME",
    platforms: [
      .macOS(.v12),
    ],
    products: [
      .executable(name: "Sengen", targets: ["Sengen"]),
    ],
    dependencies: [
      .package(path: "./Packages/vChewing_MainAssembly4Darwin"),
    ],
    targets: [
      .executableTarget(
        name: "Sengen",
        dependencies: [
          .product(name: "MainAssembly4Darwin", package: "vChewing_MainAssembly4Darwin"),
        ],
        path: "./Sources/vChewingIME_macOS",
        exclude: ["Resources"],
        sources: ["Modules"],
        swiftSettings: [
          .defaultIsolation(MainActor.self),
        ]
      ),
      .plugin(
        name: "BundleApps",
        capability: .command(
          intent: .custom(
            verb: "bundle-apps",
            description: "Build and assemble Sengen.app locally"
          ),
          permissions: [
            .writeToPackageDirectory(
              reason: "Creates the Sengen.app bundle in Build/Products/"
            ),
          ]
        )
      ),
    ]
  )
#else
  let package = Package(
    name: "SengenIME",
    targets: []
  )
#endif
