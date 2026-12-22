// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "SengenTooltipUI",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "SengenTooltipUI",
      targets: ["SengenTooltipUI"]
    ),
  ],
  dependencies: [
    .package(path: "../SengenMacServices"),
  ],
  targets: [
    .target(
      name: "SengenTooltipUI",
      dependencies: [
        .product(name: "SengenMacServices", package: "SengenMacServices"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
