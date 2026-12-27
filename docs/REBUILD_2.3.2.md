# 川源 2.3.2／Build 96 重建與重新連結

[同版來源](../source/2.3.2/) 提供 837 個固定來源檔及逐檔清冊。`rebuild/RELEASE-MANIFEST.json` 記錄正式發行核准、成品指紋、資產映射與重建驗證檔。舊清冊與歷史驗證檔保留原指紋及當時的待核准狀態。現行核准與授權見[來源與授權](../SOURCE_AND_LICENSES.md)。

## 從來源重建 R91 資產

將 `source/2.3.2/rebuild/Sengen-R91-CorrespondingSource.zip` 解壓至空目錄，在該目錄用 Python 3 依 `PUBLIC-SOURCE.json` 的 `rebuild_steps` 順序執行。核對兩項輸出：

- `R91-rebuilt.txtMap` — `602928c1b3237d988fee3dbae208176fb48de0fe3a879024a7bbe504a975ae6e`
- `rebuilt-functional/SengenFunctional.txtMap` — `ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf`

兩項資產已有離線重建逐位元一致的證據。本版沿用相同 R91 資產；App 與 Setup 由公開來源入口重新建置。

## 建置與 LGPL 重新連結

在 macOS 安裝 Xcode（含命令列工具）、Swift、Python 3 和 Node。取得 [同版 Setup ZIP](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.3.2)。從本公開庫根目錄執行，`ENGINE` 請使用新路徑：

```sh
ENGINE=/absolute/path/to/new-engine-checkout
SETUP=/absolute/path/to/SengenSetup-2.3.2.zip
DELIVERY="$PWD"
mkdir "$ENGINE"
rsync -a --exclude=/rebuild/ source/2.3.2/ "$ENGINE/"
git -C "$ENGINE" init
git -C "$ENGINE" add .
git -C "$ENGINE" commit -m "Import Sengen 2.3.2 Build 96 engine"
RECEIPT="$(python3 "$DELIVERY/tools/prepare-rebuild-inputs-2.3.2.py" "$SETUP" "$ENGINE")"
export SENGEN_PUBLIC_23_INPUT_RECEIPT="$RECEIPT"
export SENGEN_PUBLIC_23_INPUT_RECEIPT_SHA256="$(shasum -a 256 "$RECEIPT" | cut -d' ' -f1)"
cd "$ENGINE"
make public-23-app-preflight
make public-23-app
```

準備工具從 Setup 的 App 負載取固定隨附資料，從來源 ZIP 取兩張准入表，並核對所有輸入指紋。可用上述 R91 重建輸出逐位元比對或替換兩個相符的 TextMap。簡編本也可由教育部取得同指紋原件，版本 `2014_20260929`，SHA-256 `5bab99dac44ad7a6ccdcf481e770e8aca05ede7445c4cc25b8199e0e5df64cf2`。[官方下載頁](https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/dict_concised_download.html) · [固定版 ZIP](https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/download/dict_concised_2014_20260929.zip) · [教育部使用聲明](https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/conciseddict_10312.pdf)

依 LGPLv3 §4(d)(0)，可在獨立引擎 checkout 修改適用函式庫，提交修改後重新執行準備工具，更新指向實際 Git HEAD 的輸入清冊及其 SHA-256，再透過 `make public-23-app` 重編並重新連結。請使用另一個新引擎目錄執行修改版，以免碰到既有 Build 96 輸出。

要另建 Setup，先從已核對的 ZIP 取出原教學影片，再以本機 App 收據指紋執行：

```sh
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export SENGEN_SETUP_TUTORIAL="$ENGINE/LexiconZone/Build/SengenActivationTutorial.mp4"
unzip -p "$SETUP" SengenSetup.app/Contents/Resources/SengenActivationTutorial.mp4 > "$SENGEN_SETUP_TUTORIAL"
export SENGEN_PUBLIC_23_APP_RECEIPT_SHA256="$(shasum -a 256 dist/public-23/96/app-receipt.json | cut -d' ' -f1)"
make public-23-setup
```
