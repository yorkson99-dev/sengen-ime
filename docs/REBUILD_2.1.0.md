# 川源 2.1.0／組建 18 重建與重新連結

同版來源位於 `source/2.1.0/`，797 檔逐檔指紋見 `SOURCE-MANIFEST.json`。來源依各元件原條款提供，含根 LICENSE、AUTHORS、docs/third-party、Packages/SengenCore/LICENSES、建置腳本與應用程式碼。重建不需私人儲存庫或簽署私鑰。

從公開 GitHub 發行頁取得 [v2.0.0 固定 Setup](https://github.com/yorkson99-dev/sengen-ime/releases/download/v2.0.0/SengenSetup-2.0.0.zip) 與 [v2.1.0 固定 Setup](https://github.com/yorkson99-dev/sengen-ime/releases/download/v2.1.0/SengenSetup-2.1.0.zip)。SHA-256 分別是：

- v2.0.0：`8742aa1eaf8027c08ab90dbd52f115239a4eca271ffe7ece19337668a58d7f94`
- v2.1.0：`e80900abea2aeefe76a46886882e48ea2314170c3497c3e59b8ca8e240cee8d6`

以 macOS、Xcode 27.2、Swift 6.4.2、Python 3 與 Node 執行：

```sh
python3 tools/prepare-rebuild-inputs-2.1.py /path/to/SengenSetup-2.0.0.zip /path/to/SengenSetup-2.1.0.zip source/2.1.0 ./new-overlay
```

工具擷取固定合併 TextMap、MOE 資產及教學影片，從既有分離程式重現語言與功能資產，並和新版包內資料核對。複製對應來源到新目錄，依相對路徑合入 overlay 的 LexiconZone、Packages、Scripts。若目的檔既有且指紋不同，停止覆疊。

```sh
make public-21-app
SENGEN_FINAL_APP_SHA256="$(shasum -a 256 dist/public-21/Sengen.app/Contents/MacOS/Sengen | cut -d' ' -f1)" make public-21-setup
```

保留兩個原始 ZIP。重建不要求位元組相同，不需更新詞庫。依 LGPLv3 §4(d)(0) 可修改適用函式庫並以同樣 App 入口重新編譯與連結。建置流程會使用本機 Ad Hoc 簽名。可在隔離副本以主程式 `--validate-bundled-lexicon` 核對載入，或在測試帳號依個人安裝流程試用；維持 macOS 安全設定。技術驗證涵蓋雙架構及 arm64 實際載入修改庫，未另外執行 Intel 實機。適用授權與例外隨原始碼 提供。
