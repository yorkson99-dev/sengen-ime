# 川源輸入法 2.0.0｜首輪封閉測試（發行整備稿）

**尚未發布。此文件不是下載授權或已放行公告。**

川源文部院開發的 macOS 臺灣繁體中文注音輸入法，以雪牙引擎與千羽辭庫為核心。本輪封測著重日常輸入體驗、操作流程、個人化記憶及安裝管理。

| 項目 | 預定內容 |
| --- | --- |
| 產品版本 | 2.0.0 |
| 組建 | 15 |
| 架構 | arm64／x86_64 候選已建置 |
| 支援 macOS | 發行前依實際成品確認 |
| 唯一產品附件 | SengenSetup-2.0.0.zip |
| 固定候選 SHA-256 | `8742aa1eaf8027c08ab90dbd52f115239a4eca271ffe7ece19337668a58d7f94`（尚未發布） |
| App／Setup 簽章 | Ad Hoc（非 Developer ID） |
| 內附系統 PKG | 未簽署；可用性待驗 |
| Apple 公證 | 不採用 |
| 隔離帳號實機 | 維護者回報安裝程式及輸入法基本功能通過；個別分項與實際 GitHub 下載未另驗 |
| Gatekeeper 預設評估 | 拒絕未公證 Setup 與未簽 PKG；不等同個別允許後安裝失敗 |
| 來源重建／重新連結 | 雙架構重建及重新連結 PASS；arm64 修改庫載入 PASS；Intel 實際載入未驗 |
| 來源及授權 | 待實際發行閉包確認 |

使用方式、回報與資料自主見 [README](README.md)、[使用說明](docs/USER_GUIDE.md) 與 [隱私](PRIVACY.md)。一般選字品質及完整量化效能尚在精進，不宣稱已達正式品質門檻。

## English

Sengen IME 2.0.0 (build 15) is being prepared for a first closed beta. The universal candidate has been built, but the final supported macOS versions, actual GitHub download validation, corresponding-source delivery and distribution rights are pending. The fixed candidate checksum is shown above; it is not an approved download. App and Setup use ad hoc signing; the embedded system PKG is unsigned. This beta will not use Apple Developer ID or notarization. A local rebuild and LGPL relink test passed for both architectures, with actual modified-library loading verified on arm64 only. Default Gatekeeper assessment rejected the quarantined Setup and unsigned PKG; the maintainer subsequently reported successful installer and basic input-method testing in an isolated account on 2026-12-05. Individual approval mechanics, uninstall/data retention and system PKG deployment were not separately confirmed in that report. Personal installation is the primary beta support target. No approved download is available yet.
