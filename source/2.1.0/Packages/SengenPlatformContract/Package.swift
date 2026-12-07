// swift-tools-version: 6.2
// 川源輸入核心跨平台契約：零 Apple／Windows API 依賴。
import PackageDescription

let package = Package(
  name: "SengenPlatformContract",
  products: [
    .library(name: "SengenInputContract", targets: ["SengenInputContract"]),
    .library(name: "YukibaEngine", targets: ["YukibaEngine"]),
    .executable(name: "YukibaR4Benchmark", targets: ["YukibaR4Benchmark"]),
    .executable(name: "YukibaS0Benchmark", targets: ["YukibaS0Benchmark"]),
    .executable(name: "YukibaS1Benchmark", targets: ["YukibaS1Benchmark"]),
    .executable(name: "YukibaS2Benchmark", targets: ["YukibaS2Benchmark"]),
    .executable(name: "YukibaS3Benchmark", targets: ["YukibaS3Benchmark"]),
    .executable(name: "YukibaS4Replay", targets: ["YukibaS4Replay"]),
  ],
  targets: [
    .target(name: "SengenInputContract"),
    .target(name: "YukibaEngine"),
    .executableTarget(name: "YukibaR4Benchmark", dependencies: ["YukibaEngine"]),
    .executableTarget(name: "YukibaS0Benchmark", dependencies: ["YukibaEngine"]),
    .executableTarget(name: "YukibaS1Benchmark", dependencies: ["YukibaEngine"]),
    .executableTarget(name: "YukibaS2Benchmark", dependencies: ["YukibaEngine"]),
    .executableTarget(name: "YukibaS3Benchmark", dependencies: ["YukibaEngine"]),
    .executableTarget(name: "YukibaS4Replay", dependencies: ["YukibaEngine"]),
    .testTarget(name: "SengenPlatformContractTests", dependencies: ["SengenInputContract", "YukibaEngine"]),
  ]
)
