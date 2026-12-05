# 川源輸入法 2.0.0｜首輪封閉測試

**私人封閉測試，限既有授權接收者。** [GitHub Pre-release](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.0.0)

川源文部院開發的 macOS 臺灣繁體中文注音輸入法，以雪牙引擎與千羽辭庫為核心。本輪封測著重日常輸入體驗、操作流程、個人化記憶及安裝管理。

| 項目 | 內容 |
| --- | --- |
| 產品版本 | 2.0.0 |
| 組建 | 15 |
| 架構 | arm64／x86_64 |
| 支援範圍 | 首輪以個人安裝為限；Apple silicon 已有本機建置與基本操作證據，Intel 實機及其他 macOS 版本未全面驗證 |
| 唯一產品附件 | SengenSetup-2.0.0.zip |
| SHA-256 | `8742aa1eaf8027c08ab90dbd52f115239a4eca271ffe7ece19337668a58d7f94` |
| App／Setup 簽章 | Ad Hoc（非 Developer ID） |
| 內附系統 PKG | 未簽署；不列入本輪支援範圍 |
| Apple 公證 | 不採用 |
| 隔離帳號實機 | 維護者回報個人安裝及基本輸入通過；解除安裝及資料保留未有本版分項證據 |
| Gatekeeper 預設評估 | 拒絕未公證 Setup 與未簽 PKG；不等同個別允許後安裝失敗 |
| 來源重建／重新連結 | 雙架構重建及重新連結 PASS；arm64 修改庫載入 PASS；Intel 實際載入未驗 |
| 來源及授權 | 維護者採認來源級條件准入；依實際授權交付完整對應來源及必要聲明，詳見 SOURCE_AND_LICENSES.md |

使用方式、回報與資料自主見 [README](README.md)、[使用說明](docs/USER_GUIDE.md) 與 [隱私](PRIVACY.md)。一般選字品質及完整量化效能尚在精進，不宣稱已達正式品質門檻。

## 發行與安裝

標籤為 `v2.0.0`。下載後請先比對 SHA-256，並參照[使用說明](docs/USER_GUIDE.md)進行個人安裝。macOS 可能拒絕未公證軟體；僅在來源可信且系統政策允許時，依 Apple 官方個別允許方式開啟。[同版對應原始碼](https://github.com/yorkson99-dev/sengen-ime/tree/v2.0.0/source/2.0.0)含逐檔清冊及適用聲明，詳見[重建指南](docs/REBUILD_2.0.0.md)。

## English

The [v2.0.0 prerelease](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.0.0) is a private closed beta for personal installation. The installer is ad hoc signed and not notarized. System-wide installation and Intel runtime have not been verified. [Corresponding source](https://github.com/yorkson99-dev/sengen-ime/tree/v2.0.0/source/2.0.0) and applicable notices are available in the same repository.
