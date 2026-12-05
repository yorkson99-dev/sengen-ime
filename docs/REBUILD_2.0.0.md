# 2.0.0 對應來源與重建指南（發行整備中）

本文件是首輪未公證封測的交付規格，不代表成品或對應來源已放行。適用唯一固定的 2.0.0／組建 15 候選；若權利問題導致詞庫更換，本指南與指紋須重新核定。不得以本文件推定任何受限資料已取得散布授權。

## 發行交付

正式放行後，接收者由同一獨立發布庫取得唯一 Setup ZIP、對應該版本的完整必要來源、授權全文、修改聲明、逐檔清冊及重建與重新連結說明。規劃使用 `source/2.0.0/` 存放經審核的對應來源，目前目錄尚未交付；不要求取得私人研發庫或歷史、不另附第二個產品安裝包。對應來源的既有本機清冊為 782 檔，與已封版產品相符；交付範圍最終依實際授權及來源履約確認。

LGPLv3 依 [第 4 節](https://www.gnu.org/licenses/lgpl-3.0.html) 優先採 4(d)(0)，提供適用 LGPL 元件的 Minimal Corresponding Source、允許重新組合／重新連結的 Corresponding Application Code、所需工具腳本及適用安裝資訊；其他元件各依實際授權。不得限制依法修改相關函式庫及為除錯此等修改進行的逆向工程。接收者可在自己的環境重新編譯、重新連結及 Ad Hoc 簽署測試版，無需川源私鑰或 Apple 付費會員。不得用提取二進位代替依法必須交付的可修改來源。

## 六項固定重建輸入

在合法散布放行後，從同一合法取得的 Setup ZIP 擷取下列固定資料，無須重新下載舊整庫、調整詞權、重訓或重產 MOE 索引。此安排不擴大原資料的授權範圍。

| 檔案 | 重建樹相對目的地 |
| --- | --- |
| VanguardFactoryDict4Typing.txtMap | LexiconZone/Build/ |
| SengenMOEIndex.tsv | MainAssembly4Darwin/Resources/ |
| SengenMOEManifest.json | MainAssembly4Darwin/Resources/ |
| dict_concised_2014_20260929.zip | MainAssembly4Darwin/Resources/ |
| MOE-Use-Statement.pdf | MainAssembly4Darwin/Resources/ |
| SengenActivationTutorial.mp4 | Scripts/Resources/ |

MOE 的完整相對目錄為 `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Resources/`。MOE 原始 ZIP 與使用聲明亦見 [教育部原始下載頁](https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/download/dict_concised_2014_20260929.zip)、[使用聲明 PDF](https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/conciseddict_10312.pdf)；版本須固定，不能隨意替換。MOE manifest 是歷史固定補充層，其 factory 指紋不必等於後來的千羽 TextMap，不自行更新。

### 離線準備工具

```sh
python3 tools/prepare-rebuild-inputs.py "/合法取得的/SengenSetup-2.0.0.zip" "./rebuild-inputs-2.0.0"
```

工具以固定外層 SHA-256、內附個人 payload SHA-256、五個有獨立固定指紋的輸入及 MOE manifest 內容核對，產生六檔相對路徑 overlay 與 `REBUILD-INPUTS-RECEIPT.json`。只擷取指定檔名與位置範圍；拒絕重複、缺件、指紋不符、符號連結、路徑跳脫及既有輸出目錄。使用固定外層指紋綁定 manifest 並在收據記錄其實際 SHA-256；非宣稱已取得本機 manifest 的獨立原始清冊。沒有網路請求、建置、安裝、上傳或執行 App。不得把未放行的 ZIP 交給第三方。

固定候選 SHA-256（不是已發布下載公告）：
```
8742aa1eaf8027c08ab90dbd52f115239a4eca271ffe7ece19337668a58d7f94
```

## 重建及重新連結

在來源依法交付後，複製至新的獨立來源工作目錄，將六項 overlay 依相對路徑置入（若已存在須先核對，不覆寫不同指紋的檔案）。保留原始來源與發布成品。完整 Xcode、Swift 6.4+、macOS 與工具鏈版本依實際驗收收據；最低部署目標不代表每個 macOS 版本均已實機測試。

既有固定資產建置入口：

```sh
make final-app
# 使用本次重建 App 的實際主執行檔 SHA-256，不套用發行原件的執行檔指紋。
SENGEN_FINAL_APP_SHA256="<本次重建的64位SHA-256>" make final-setup
```

第二行為待填範本。不可執行歷史 `make assets`／`make setup` 來替換固定詞庫；不使用未採用的 Developer ID 工程。上述為已完成本機驗證的固定資產建置入口。修改版函式庫的驗證應在另一份獨立來源樹，以無害可辨識的修改證明重新編譯、連結、Ad Hoc 重新簽署及實際載入；不可修改或替換正式成品、日常安裝或他人的資料。不要求與官方成品位元組一致。若需額外建置輸入、腳本、安裝資訊或授權，須在正式交付前補齊。

## 現行驗收狀態

- 私有成品與對應來源完整性已有收據；本工具 Linux 合成案例 10/10 通過及 Python 語法驗證通過，並非本機真實 ZIP 測試。
- 2026-12-05 本機集中驗收：固定真實 ZIP 六項輸入擷取 PASS；782 檔來源副本的 2.0.0／15 App 與 Setup 雙架構重建、Ad Hoc、雙 payload、影片、959 組功能索引及定向自檢 PASS；第二份來源副本修改 LGPL LibVanguard 後雙架構重編與重新連結 PASS，arm64 實際載入修改庫並通過詞庫驗證。Intel 實際載入 NOT_RUN。環境為 Apple silicon、macOS 27.2.1、Xcode 27.2。接收者實際取得來源仍待完成；不宣稱已履約或已放行。
- 預設 Gatekeeper 拒絕帶下載隔離屬性的 Setup 及未簽 PKG；2026-12-05 維護者另回報隔離帳號安裝程式及輸入法基本功能通過（OWNER_ACCEPTED_INSTALL_AND_BASIC_IME）；個別允許操作、移除及資料處置等未取得分項確認，系統 PKG 部署 NOT_RUN。預設安全評估 FAIL 不等於實際安裝失敗，也不是來源重建失敗。
- TBCL 2026 官方明示 CC BY 但版號未決；LibTaBE／小麥明示 BSD／MIT，較早 IOME／Xcin 未有獨立來源權利證明。保留上游聲明與權利不確定性，不逐詞追查、不冒列完整散布 PASS。正式散布與來源交付仍待裁定，不因採 Ad Hoc 而免除。
