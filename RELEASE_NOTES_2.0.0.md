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
| 發行附件 SHA-256 | 待最終合格成品 |
| App／Setup 簽章 | Ad Hoc（非 Developer ID） |
| 內附系統 PKG | 未簽署；可用性待驗 |
| Apple 公證 | 不採用 |
| 下載後安裝驗收 | Gatekeeper 預設拒絕；個別允許後實機待驗 |
| 來源重建／重新連結 | 雙架構重建及重新連結 PASS；arm64 修改庫載入 PASS；Intel 實際載入未驗 |
| 來源及授權 | 待實際發行閉包確認 |

使用方式、回報與資料自主見 [README](README.md)、[使用說明](docs/USER_GUIDE.md) 與 [隱私](PRIVACY.md)。一般選字品質及完整量化效能尚在精進，不宣稱已達正式品質門檻。

## English

Sengen IME 2.0.0 (build 15) is being prepared for a first closed beta. The universal candidate has been built, but the final supported macOS versions, download/install validation, corresponding source, distribution rights and release checksum are pending. App and Setup use ad hoc signing; the embedded system PKG is unsigned. This beta will not use Apple Developer ID or notarization. A local rebuild and LGPL relink test passed for both architectures, with actual modified-library loading verified on arm64 only. Default Gatekeeper assessment rejected the quarantined Setup and unsigned PKG; installation after individual user approval has not been tested. Personal installation is the primary beta validation target. No approved download is available yet.
