# 第三方資產來源及授權補充 / Third-party asset provenance

本文件說明現行保留的資產及來源，不是所有權利已放行的證明。上游固定提交：vChewing/vChewing-macOS 8c1bb7285bac0c59f2965629e8ccdc7f59ce0617（https://github.com/vChewing/vChewing-macOS/tree/8c1bb7285bac0c59f2965629e8ccdc7f59ce0617）。

## Hotenka
- NCChineseConverter 原始程式：Copyright (c) 2013 Yanan Cheng aka. nickcheng；MIT，https://github.com/nickcheng/NCChineseConverter/blob/master/LICENSE；完整授權 NCChineseConverter-MIT.txt（Git blob 7616d12221f56ae27fb0f23e2dded0f11f2a9653）。
- Hotenka：Shiki Suen / The vChewing Project 自 2022 年以 Swift 重寫，依原檔頭 MulanPSL-2.0 及適用授權。保留原 Hotenka-LICENSE 及 AUTHORS。
- 轉換資料衍生自 OpenCC，依上游 Hotenka README 為 Apache License 2.0 且曾修改。https://github.com/vChewing/vChewing-macOS/blob/8c1bb7285bac0c59f2965629e8ccdc7f59ce0617/Packages/vChewing_Hotenka/README.md 。完整 Apache 條款 OpenCC-Apache-2.0.txt 取自 OpenCC ver.1.1.9 LICENSE（Git blob 9f7a310eb2b143dfc4b73551ea60ca17eb2b981f）；此標籤僅為條款原件出處，非已確認實際轉換資料版本。原始 OpenCC 詞表、上游修改/另增字詞與六區域轉換資料的具體來源範圍仍待核對；不得把本聲明視為清權整個資料庫。
- 現行 Resources/convdict.stringmap Git blob 145db68874d735267ba8ba492ecd1c2c54802227，與上游原件相同，未改轉換內容。

## BPMFVS
But Ko，Copyright 2020；https://github.com/ButTaiwan/bpmfvs 。phonic_table_Z.txt blob 7f0d334978709b622d3abd57a30b63fcbeb8c93f。衍生與原聲明見 LibVanguard/BPMFVS-LICENSE.txt、Apache-2.0-BPMFVS.txt；原聲明提醒其參考資料另有各自授權。川源沿用原件，不宣稱全表為川源原創。

## 鍵盤與音效
五套 Ukelele 編輯的鍵盤配置及附屬檔案、Beep.m4a 與 Fart.m4a 均直接承襲上述固定唯音快照，保留 AUTHORS、CREDITS 與原專案授權。上游鍵盤名稱為系統相容性識別，不代表上游官方產品或任何商標許可。音效錄音的最初創作或素材權利並未由現存歷史明確確認，不將 SFX 程式貢獻者視為錄音作者。此文件不是原始錄音授權。

## CNS11643
數位發展部，CNS11643 中文標準交換碼全字庫網站，https://www.cns11643.gov.tw/ 。
資料集：https://data.gov.tw/dataset/5961 。授權說明：https://www.cns11643.gov.tw/pageView.jsp?ID=59&la=0&lang=en 。
對所使用的全字庫開放資料，選擇政府資料開放授權條款－第 1 版：https://data.gov.tw/license 。先鋒 4.9.2 的原始 README.MD 亦標記 OGDv1。川源不因此主張其他資料集、字型或第三方資料已清權。

### 2026-12-03 音效替換更新

舊 Beep.m4a 與 Fart.m4a 已從目前來源樹及正常封裝入口移除；系統提示音使用 NSSound.beep()，不附系統錄音檔。前述音效來源記載僅供追溯歷史，不表示舊錄音可散布。新成品仍待 Mac 封裝及播放確認。
