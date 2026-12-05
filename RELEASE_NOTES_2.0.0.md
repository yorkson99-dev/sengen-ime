# 川源輸入法 2.0.0｜首輪封閉測試（核准交付稿）

**維護者已核准首輪私人封測發布（2026-12-05）；對應來源及固定安裝附件尚待實際交付。GitHub Release 建立並完成核對後，才視為已發布。**

川源文部院開發的 macOS 臺灣繁體中文注音輸入法，以雪牙引擎與千羽辭庫為核心。本輪封測著重日常輸入體驗、操作流程、個人化記憶及安裝管理。

| 項目 | 預定內容 |
| --- | --- |
| 產品版本 | 2.0.0 |
| 組建 | 15 |
| 架構 | arm64／x86_64 候選已建置 |
| 支援範圍 | 首輪以個人安裝為限；Apple silicon 已有本機建置與基本操作證據，Intel 實機及其他 macOS 版本未全面驗證 |
| 唯一產品附件 | SengenSetup-2.0.0.zip |
| 固定候選 SHA-256 | `8742aa1eaf8027c08ab90dbd52f115239a4eca271ffe7ece19337668a58d7f94`（尚未發布） |
| App／Setup 簽章 | Ad Hoc（非 Developer ID） |
| 內附系統 PKG | 未簽署；不列入本輪支援範圍 |
| Apple 公證 | 不採用 |
| 隔離帳號實機 | 維護者回報安裝程式及輸入法基本功能通過；個別分項與實際 GitHub 下載未另驗 |
| Gatekeeper 預設評估 | 拒絕未公證 Setup 與未簽 PKG；不等同個別允許後安裝失敗 |
| 來源重建／重新連結 | 雙架構重建及重新連結 PASS；arm64 修改庫載入 PASS；Intel 實際載入未驗 |
| 來源及授權 | 維護者採認來源級條件准入；依實際授權交付完整對應來源及必要聲明，詳見 SOURCE_AND_LICENSES.md |

使用方式、回報與資料自主見 [README](README.md)、[使用說明](docs/USER_GUIDE.md) 與 [隱私](PRIVACY.md)。一般選字品質及完整量化效能尚在精進，不宣稱已達正式品質門檻。

## 發行與安裝

本輪預定標籤 `v2.0.0`、Pre-release，儲存庫保持 Private，僅供已授權接收者。下載後先比對 SHA-256；個人安裝依[使用說明](docs/USER_GUIDE.md)操作。未公證軟體可能遭 macOS 拒絕，僅在確認來源及系統政策允許時依 Apple 官方個別允許方式開啟，不關閉安全保護。對應來源預定置於同版標籤的 `source/2.0.0/`，先於或同時提供，並包含適用授權、修改聲明及必要重建／重新連結材料；詳[重建指南](docs/REBUILD_2.0.0.md)。未取得實際交付前不得視為已提供。

## English

The maintainer approved the first private closed beta of Sengen IME 2.0.0 (build 15) on 2026-12-05, with source-level conditional rights admission. The corresponding source and installer still await actual delivery; this file is not evidence of a published release. Supported scope is personal installation; system-wide installation and Intel hardware remain unverified. The fixed candidate checksum is shown above; it is not an approved download. App and Setup use ad hoc signing; the embedded system PKG is unsigned. This beta will not use Apple Developer ID or notarization. A local rebuild and LGPL relink test passed for both architectures, with actual modified-library loading verified on arm64 only. Default Gatekeeper assessment rejected the quarantined Setup and unsigned PKG; the maintainer subsequently reported successful installer and basic input-method testing in an isolated account on 2026-12-05. Individual approval mechanics, uninstall/data retention and system PKG deployment were not separately confirmed in that report. Personal installation is the beta support scope. Keep the repository private, use tag v2.0.0 and mark the release as a pre-release. Corresponding source and applicable notices must be available to recipients before or alongside the binary. No approved download is available yet.
