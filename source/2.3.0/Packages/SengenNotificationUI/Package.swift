// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "SengenNotificationUI",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "SengenNotificationUI",
      targets: ["SengenNotificationUI"]
    ),
  ],
  dependencies: [
    .package(path: "../SengenMacServices"),
  ],
  targets: [
    .target(
      name: "SengenNotificationUI",
      dependencies: [
        .product(name: "SengenMacServices", package: "SengenMacServices"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "NotifierUITests",
      dependencies: [
        .target(name: "SengenNotificationUI"),
        .product(name: "SengenMacServices", package: "SengenMacServices"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
