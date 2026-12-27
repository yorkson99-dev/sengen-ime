// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "SengenMacServices",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "SengenMacServices",
      targets: ["SengenMacServices"]
    ),
  ],
  dependencies: [
    .package(path: "../SengenMacFramework"),
    .package(path: "../SengenCore"),
    .package(path: "../SengenIMKAdapter"),
  ],
  targets: [
    .target(
      name: "SengenMacServices",
      dependencies: [
        .product(name: "SengenMacFramework", package: "SengenMacFramework"),
        .product(name: "SengenCore", package: "SengenCore"),
        .product(name: "SengenIMKAdapter", package: "SengenIMKAdapter"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "Shared_DarwinImplTests",
      dependencies: [
        "SengenMacServices",
        .product(name: "SengenMacFramework", package: "SengenMacFramework"),
        .product(name: "SengenCore", package: "SengenCore"),
        .product(name: "SengenIMKAdapter", package: "SengenIMKAdapter"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
