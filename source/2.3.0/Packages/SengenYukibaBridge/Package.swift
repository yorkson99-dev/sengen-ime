// swift-tools-version: 6.4
// 雪牙執行期橋接及歷史離線工具；正式 App 使用同一橋接 library。
import PackageDescription

let package = Package(
  name: "SengenYukibaBridge",
  platforms: [.macOS(.v12)],
  products: [
    .executable(name: "YukibaS5AReachability", targets: ["YukibaS5AReachability"]),
    .library(name: "SengenYukibaBridge", targets: ["SengenYukibaBridge"]),
    .executable(name: "YukibaR5Benchmark", targets: ["YukibaR5Benchmark"]),
    .executable(name: "YukibaR7FactoryReplay", targets: ["YukibaR7FactoryReplay"]),
    .executable(name: "YukibaR8StratifiedReplay", targets: ["YukibaR8StratifiedReplay"])
  ],
  dependencies: [
    .package(path: "../SengenPlatformContract"),
    .package(path: "../SengenCore"),
  ],
  targets: [
    .executableTarget(
      name: "YukibaS5AReachability",
      dependencies: ["SengenYukibaBridge",
        .product(name: "YukibaEngine", package: "SengenPlatformContract"),
        .product(name: "SengenCore", package: "SengenCore")]
    ),
    .target(
      name: "SengenYukibaBridge",
      dependencies: [
        .product(name: "YukibaEngine", package: "SengenPlatformContract"),
        .product(name: "SengenCore", package: "SengenCore"),
      ]
    ),
    .executableTarget(
      name: "YukibaR5Benchmark",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "YukibaEngine", package: "SengenPlatformContract"),
        .product(name: "SengenCore", package: "SengenCore"),
      ]
    ),
    .executableTarget(
      name: "YukibaR7FactoryReplay",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "YukibaEngine", package: "SengenPlatformContract"),
        .product(name: "SengenCore", package: "SengenCore"),
      ]
    ),
    .executableTarget(
      name: "YukibaR8StratifiedReplay",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "YukibaEngine", package: "SengenPlatformContract"),
        .product(name: "SengenCore", package: "SengenCore"),
      ]
    ),
    .testTarget(
      name: "SengenYukibaBridgeTests",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "YukibaEngine", package: "SengenPlatformContract"),
        .product(name: "SengenCore", package: "SengenCore"),
      ]
    ),
  ]
)
