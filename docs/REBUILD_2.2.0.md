# 川源 2.2.0／組建 23 重建與重新連結

同版對應來源位於 `source/2.2.0/`，逐檔指紋見 `SOURCE-MANIFEST.json`。從[發行頁](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.2.0)取得 `SengenSetup-2.2.0.zip`，核對 SHA-256 `5dccc9b82b8f6f646d1f167425bafb66a0ffa6d8eae4b085d339421558a59989`。

使用 macOS、Xcode 27.2、Swift 6.4.2、Python 3 與 Node：

```sh
python3 tools/prepare-rebuild-inputs-2.2.py /path/to/SengenSetup-2.2.0.zip source/2.2.0 ./new-overlay
```

工具從同版 Setup 擷取固定語言與功能資產、教育部原件與授權、教學影片，帶入對應來源中的兩份必要准入表，再使用 R6 v2 守衛核對完整內容。將 `source/2.2.0/` 複製到新目錄，再按相對路徑合入 overlay。目的檔如已有不同內容，停止覆疊。

```sh
make public-22-app
SENGEN_FINAL_APP_SHA256="$(shasum -a 256 dist/public-22/Sengen.app/Contents/MacOS/Sengen | cut -d' ' -f1)" make public-22-setup
```

依 LGPLv3 §4(d)(0)，可修改適用函式庫後使用同一入口重建並重新連結。成品採本機 Ad Hoc 簽章，可用重建 App 的 `--validate-bundled-lexicon` 檢查載入。重建不需私人儲存庫或簽署私鑰，也不要求 ZIP 逐位元組一致。維持 macOS 安全設定。可使用測試帳號的個人安裝流程驗證安裝。適用授權、例外、作者與修改聲明隨來源提供。

重建流程只需同版 Setup 與對應來源。未提供私人研究原始輸入、語料、小說、B0 或其他保留資料。
