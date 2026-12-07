# 川源輸入法 2.1.0

公開預發行，組建 18。適用 macOS，內附 arm64／x86_64 兩種架構。

- 核心架構模組化，組字、詞庫、平台介面與個人化各自分工。
- 千羽語言資產與功能字元分離。內建符號選單樹按需初始化。
- 個人安裝完成後，由使用者選擇何時開啟鍵盤設定；系統安裝等原生 Installer 退出才交接。
- 私有驗收基準累計 606 PASS、0 FAIL、4 SKIP。維護者已驗證真 IMK、記憶、一般組字、標點及英文；體感延遲改善，尚未完成定量真 IMK 效能驗證。公開組建另通過版本、封裝及固定資產定向驗證。

唯一產品附件為 `SengenSetup-2.1.0.zip`，SHA-256 為 `e80900abea2aeefe76a46886882e48ea2314170c3497c3e59b8ca8e240cee8d6`。App 與 Setup 採 Ad Hoc 簽章，未經 Apple 公證，內附系統 PKG 未簽署。建議使用個人安裝。此版本為 Pre-release。

[對應原始碼](https://github.com/yorkson99-dev/sengen-ime/tree/v2.1.0/source/2.1.0) · [授權與來源](https://github.com/yorkson99-dev/sengen-ime/blob/v2.1.0/SOURCE_AND_LICENSES.md) · [重建指南](https://github.com/yorkson99-dev/sengen-ime/blob/v2.1.0/docs/REBUILD_2.1.0.md)

## English

Public prerelease, build 18. This release separates the composition, lexicon, platform and personalization responsibilities, splits Chihane language resources from functional characters, and defers nonessential resource initialization. Setup gives users control over when keyboard settings open after personal installation and waits for Installer to exit after a successful system installation. The universal Setup is ad hoc signed and not notarized. Its embedded system PKG is unsigned. Prefer personal installation and verify the SHA-256 above.
