// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "Uninstaller",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "Uninstaller",
      targets: ["Uninstaller"]
    ),
  ],
  dependencies: [
    .package(path: "../SengenMacFramework"),
  ],
  targets: [
    .target(
      name: "Uninstaller",
      dependencies: [
        .product(name: "SengenMacFramework", package: "SengenMacFramework"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
