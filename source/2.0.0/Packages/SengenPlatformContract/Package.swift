// swift-tools-version: 6.2
// 川源輸入核心跨平台契約：零 Apple／Windows API 依賴。
import PackageDescription

let package = Package(
  name: "SengenPlatformContract",
  products: [
    .library(name: "SengenPlatformContract", targets: ["SengenPlatformContract"]),
    .executable(name: "YukibaR4Benchmark", targets: ["YukibaR4Benchmark"]),
    .executable(name: "YukibaS0Benchmark", targets: ["YukibaS0Benchmark"]),
    .executable(name: "YukibaS1Benchmark", targets: ["YukibaS1Benchmark"]),
    .executable(name: "YukibaS2Benchmark", targets: ["YukibaS2Benchmark"]),
    .executable(name: "YukibaS3Benchmark", targets: ["YukibaS3Benchmark"]),
    .executable(name: "YukibaS4Replay", targets: ["YukibaS4Replay"]),
  ],
  targets: [
    .target(name: "SengenPlatformContract"),
    .executableTarget(name: "YukibaR4Benchmark", dependencies: ["SengenPlatformContract"]),
    .executableTarget(name: "YukibaS0Benchmark", dependencies: ["SengenPlatformContract"]),
    .executableTarget(name: "YukibaS1Benchmark", dependencies: ["SengenPlatformContract"]),
    .executableTarget(name: "YukibaS2Benchmark", dependencies: ["SengenPlatformContract"]),
    .executableTarget(name: "YukibaS3Benchmark", dependencies: ["SengenPlatformContract"]),
    .executableTarget(name: "YukibaS4Replay", dependencies: ["SengenPlatformContract"]),
    .testTarget(name: "SengenPlatformContractTests", dependencies: ["SengenPlatformContract"]),
  ]
)
