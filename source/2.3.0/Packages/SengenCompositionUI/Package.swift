// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "SengenCompositionUI",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "SengenCompositionUI",
      targets: ["SengenCompositionUI"]
    ),
  ],
  dependencies: [
    .package(path: "../SengenMacServices"),
  ],
  targets: [
    .target(
      name: "SengenCompositionUI",
      dependencies: [
        .product(name: "SengenMacServices", package: "SengenMacServices"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
