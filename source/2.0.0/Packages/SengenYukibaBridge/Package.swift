// swift-tools-version: 6.4
// 雪牙 R1：獨立研究套件，不加入正式 macOS App 的依賴。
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
    .package(path: "../vChewing_OSNeutral_LibVanguard"),
  ],
  targets: [
    .executableTarget(
      name: "YukibaS5AReachability",
      dependencies: ["SengenYukibaBridge",
        .product(name: "SengenPlatformContract", package: "SengenPlatformContract"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard")]
    ),
    .target(
      name: "SengenYukibaBridge",
      dependencies: [
        .product(name: "SengenPlatformContract", package: "SengenPlatformContract"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard"),
      ]
    ),
    .executableTarget(
      name: "YukibaR5Benchmark",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "SengenPlatformContract", package: "SengenPlatformContract"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard"),
      ]
    ),
    .executableTarget(
      name: "YukibaR7FactoryReplay",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "SengenPlatformContract", package: "SengenPlatformContract"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard"),
      ]
    ),
    .executableTarget(
      name: "YukibaR8StratifiedReplay",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "SengenPlatformContract", package: "SengenPlatformContract"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard"),
      ]
    ),
    .testTarget(
      name: "SengenYukibaBridgeTests",
      dependencies: [
        "SengenYukibaBridge",
        .product(name: "SengenPlatformContract", package: "SengenPlatformContract"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard"),
      ]
    ),
  ]
)
