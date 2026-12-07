// swift-tools-version: 6.4
import PackageDescription
import Foundation

// Explicit runtime lane for the native Yukiba product. Fixture-only builds may omit it.
let yukibaRuntime = ProcessInfo.processInfo.environment["SENGEN_YUKIBA_RUNTIME_BUILD"] == "1"

let package = Package(
  name: "SengenMacOS",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "SengenMacOS",
      targets: ["SengenMacOS"]
    ),
  ],
  dependencies: [
    .package(path: "../FolderMonitor"),
    .package(path: "../HangarRash_SwiftyCapsLockToggler"),
    .package(path: "../Jad_BookmarkManager"),
    .package(path: "../ModifierKeyHitChecker"),
    .package(path: "../SengenCandidateUI"),
    .package(path: "../Hotenka"),
    .package(path: "../SengenIMKAdapter"),
    .package(path: "../OtherIMEDataReader"),
    .package(path: "../SengenNotificationUI"),
    .package(path: "../SengenCompositionUI"),
    .package(path: "../SengenMacServices"),
    .package(path: "../SengenCore"),
    .package(path: "../SengenTooltipUI"),
    .package(path: "../Uninstaller"),
  ] + (yukibaRuntime ? [.package(path: "../SengenPlatformContract"), .package(path: "../SengenYukibaBridge")] : []),
  targets: [
    // 語料庫資產的注入已改由本地 plugin 純複製完成（來源是 `LexiconZone/LexiconBuildTrigger` 之
    // 帶外產物）：遠端 lexicon 的兩支 buildTool plugin 每遇一個 destination 就重跑一次辭典編譯，
    // 令 `make release` 的兩個 slice 各建一次。詳見 `Plugins/LexiconAssetRelay/plugin.swift`。
    .plugin(
      name: "LexiconAssetRelayPlugin",
      capability: .buildTool(),
      path: "Plugins/LexiconAssetRelay"
    ),
    .target(
      name: "SengenMacOS",
      dependencies: [
        .product(name: "BookmarkManager", package: "Jad_BookmarkManager"),
        .product(name: "SengenCandidateUI", package: "SengenCandidateUI"),
        .product(name: "FolderMonitor", package: "FolderMonitor"),
        .product(name: "Hotenka", package: "Hotenka"),
        .product(name: "SengenIMKAdapter", package: "SengenIMKAdapter"),
        .product(name: "OtherIMEDataReader", package: "OtherIMEDataReader"),
        .product(name: "SengenNotificationUI", package: "SengenNotificationUI"),
        .product(name: "SengenCompositionUI", package: "SengenCompositionUI"),
        .product(name: "SengenMacServices", package: "SengenMacServices"),
        .product(name: "ModifierKeyHitChecker", package: "ModifierKeyHitChecker"),
        .product(name: "SwiftyCapsLockToggler", package: "HangarRash_SwiftyCapsLockToggler"),
        .product(name: "SengenCore", package: "SengenCore"),
        .product(name: "SengenTooltipUI", package: "SengenTooltipUI"),
        .product(name: "Uninstaller", package: "Uninstaller"),
      ] + (yukibaRuntime ? [.product(name: "YukibaEngine", package: "SengenPlatformContract"),
        .product(name: "SengenYukibaBridge", package: "SengenYukibaBridge")] : []),
      resources: [
        .process("Resources"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ],
      plugins: [
        .plugin(name: "LexiconAssetRelayPlugin"),
      ]
    ),
    .testTarget(
      name: "MainAssembly4DarwinTests",
      dependencies: [
        "SengenMacOS",
      ] + (yukibaRuntime ? [.product(name: "YukibaEngine", package: "SengenPlatformContract")] : []),
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
