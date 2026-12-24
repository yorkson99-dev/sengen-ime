# 川源輸入法 SENGEN IME

**讓引擎適應使用者，而非讓使用者適應引擎。**

川源文部院開發的 macOS 臺灣繁體中文注音輸入法，追求自然、流暢的文字輸入、精簡操作與低資源本機運算。將複雜留給開發者，將簡單留給使用者。

[English](README.en.md) ｜ [使用說明](docs/USER_GUIDE.md) ｜ [隱私](PRIVACY.md) ｜ [版本下載](https://github.com/yorkson99-dev/sengen-ime/releases)

## 目前版本

**2.3.1（Build 79）｜正式發行**

適用於 Apple 晶片與 Intel Mac。

- 修復軟體更新檢查，經使用者同意才連線查詢 GitHub，仍由使用者自行下載。
- 鍵序重播的觸發鍵可搭配數字及英文混輸；改善常用標點及提示文字大小設定。
- 更新「關於」、模組架構圖及開源致謝，縮短首次啟用的等待時間。首次冷啟動仍可能約一秒，Intel 實機完整驗收尚未完成。

下載並解壓縮 [SengenSetup-2.3.1.zip](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.3.1)，開啟 Setup 後選擇個人安裝。App 與 Setup 採 Ad Hoc 簽章，未經 Apple 公證。內附系統 PKG 未簽署。

- Setup ZIP SHA-256 `0ccc7a7ddec4f767b9b70b77fc065a0cd9c826d35ac7d86263c1ab8aeca02295`
- [對應來源](https://github.com/yorkson99-dev/sengen-ime/tree/v2.3.1/source/2.3.1)
- [重建與重新連結](https://github.com/yorkson99-dev/sengen-ime/blob/v2.3.1/docs/REBUILD_2.3.1.md)
- [來源與授權](SOURCE_AND_LICENSES.md)

## 核心設計

- **臺灣繁體中文注音**：連續組字、語境選路、動態詞界與原生候選窗。
- **可管理的個人化學習**：短效與長效選字記憶，可檢視、刪除及轉入自建詞庫。
- **精簡操作**：可設定的 Shift 中英文切換、候選窗向右展開、組字範圍標記與建詞。
- **資料自主**：管理自建字詞、罕用字、詞庫匯入及備份。
- **本機運算**：正常組字不依賴雲端語言模型，不要求使用者自行調校詞頻或模型。

實際操作與支援範圍以各版發行說明為準；目前不宣稱已通過完整準確率或效能量化門檻。

## 川源技術品牌

| 品牌 | 定位 |
| --- | --- |
| 川源 SENGEN | 臺灣繁體中文輸入法 |
| 雪牙 YUKIBA | 核心語意引擎・敏銳・迅捷・精準 |
| 千羽 CHIHANE | 整合式語言資產・匯聚・典藏・傳承 |

**雪牙引擎 Yukiba Engine** — 敏捷如狼，忠實於每一次輸入。

**千羽辭庫 Chihane Lexicon** — 聚千羽，成萬言。

千羽整合合法准入的語言資料，各來源原有權利與授權不因品牌統一而改變。

## 安裝與回饋

從 [2.3.0](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.3.1)取得 Setup ZIP。先核對檔案指紋並選擇個人安裝。macOS 可能阻擋未公證軟體。Windows 尚無可安裝版本。

一般問題請依[回報指南](CONTRIBUTING.md)提交 [Issues](https://github.com/yorkson99-dev/sengen-ime/issues)。安全或隱私問題請先參閱[安全回報](SECURITY.md)。

## 來源與授權

川源源自 [唯音（vChewing）](https://github.com/vChewing/vChewing-macOS) 的程式及元件，並非唯音官方版本。保留原作者、著作權及實際適用授權。主程式及相關元件涉及 MulanPSL-2.0、LGPLv3 等條款；詞庫、品牌及其他資產各依實際權利。

[授權及來源交付說明](SOURCE_AND_LICENSES.md) ｜ [版本紀錄](CHANGELOG.md)

本庫是川源獨立發布儲存庫。現階段僅提供產品整備文件，未發布安裝包或完整對應原始碼。
