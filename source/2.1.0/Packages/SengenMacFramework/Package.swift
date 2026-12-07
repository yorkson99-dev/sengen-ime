// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "SengenMacFramework",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "SengenMacFramework",
      targets: ["SengenMacFramework"]
    ),
  ],
  dependencies: [
    .package(path: "../SengenCore/Deps/VanguardSwiftExtension"),
  ],
  targets: [
    .target(
      name: "OSFrameworkImplViaObjC",
      cSettings: [
        .unsafeFlags(["-fno-objc-arc"]),
      ]
    ),
    .target(
      name: "SengenMacFramework",
      dependencies: [
        "OSFrameworkImplViaObjC",
        .product(name: "VanguardSwiftExtension", package: "VanguardSwiftExtension"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "OSFrameworkImplTests",
      dependencies: ["SengenMacFramework"],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
