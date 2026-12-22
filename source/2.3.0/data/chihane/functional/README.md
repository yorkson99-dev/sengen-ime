# 功能性字元

`vanguard-4.9.2.tsv` 是先鋒 4.9.2 既有 TextMap 的功能資產節錄，保留來源的候選順序與轉義。每行依序為讀音或特殊鍵、TextMap 類型及候選值。固定上游提交為 `2882bcf7fcda3d880cca739cfebe82d951ff11bb`。來源檔為 `data-punctuations.txt`、`data-symbols.txt` 及 `data-zhuyinwen.txt`。來源權利及通知見 [VanguardLexicon 隨附文件](../../../docs/third-party/VanguardLexicon/) 與 [上游固定版本](https://github.com/vChewing/vChewing-VanguardLexicon/tree/2882bcf7fcda3d880cca739cfebe82d951ff11bb)。

| 類型 | 群組 | 用途 |
| --- | ---: | --- |
| 4 | 223 | Shift 英文字母、標點、特殊鍵、鍵盤布局及全半形變體 |
| 9 | 728 | 符號、表情及讀音索引 |
| 10 | 8 | 注音文 |

比較原 RC1 先鋒基準時，功能群組、候選順序及權重均逐列相等。原始上游符號檔另有兩個讀音群組未進入受測先鋒 TextMap，另有一組顏文字的反斜線由上游編譯器重複跳脫。此處維持實際產品舊行為。先鋒基準無第 8 類型條目。第 7、11 類是字音資產，`_BUILD_TIMESTAMP` 及 `_NORM` 是中繼資料。

以 `python3 Scripts/sengen-rc2-textmap.py RC1.txtMap RC2.txtMap` 組合現有私有千羽 TextMap。私有 RC 建置前後均驗證固定 SHA-256。

RC3 可獨立執行 `python3 Scripts/sengen-check-functional-textmap.py 路徑.txtMap`。檢查固定來源指紋、TextMap 鍵與列數、功能類型、預設權重及每組候選原始順序。私有 RC 在建置前與封裝後各執行一次。RC3 沿用 RC2 的 TextMap，品牌自製詞由既有 Swift 自主詞層提供。
