// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "SengenIMKAdapter",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "SengenIMKAdapter",
      targets: ["SengenIMKAdapter"]
    ),
    .library(
      name: "IMKSwift",
      targets: ["IMKSwift"]
    ),
  ],
  dependencies: [
    .package(path: "../SengenCore/Deps/VanguardSwiftExtension"),
  ],
  targets: [
    .target(
      name: "IMKSwift",
      dependencies: [
        "IMKSwiftModernHeaders",
      ],
      resources: [],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .target(
      name: "IMKSwiftModernHeaders",
      cSettings: [
        .unsafeFlags(["-fno-objc-arc"]),
      ],
      linkerSettings: [.linkedFramework("ApplicationServices")]
    ),
    .target(
      name: "SengenIMKAdapter",
      dependencies: [
        "IMKSwift",
        .product(name: "VanguardSwiftExtension", package: "VanguardSwiftExtension"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
