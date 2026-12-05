# 授權及來源交付｜Source and licenses

川源源自 [唯音 vChewing](https://github.com/vChewing/vChewing-macOS) 的程式及元件，由川源文部院維護。川源不是唯音官方版本；獨立品牌與引擎不取代原有著作權、原作者與適用授權。

主程式及相關元件涉及 MulanPSL-2.0、LGPLv3 等授權，部分相依元件採 MIT、BSD 等條款。詞庫、辭典、語言資料、品牌及圖像另依個別來源與適用條款。本頁不取代任何授權全文，也不將所有資產統一改列單一授權。

## 目前交付狀態

本庫尚未散布程式成品或對應原始碼。封測發布前，須按實際發行物提供適用授權全文、原作者歸屬、修改聲明、完整對應來源及必要重建／重新連結材料。發行說明將標示相應版本及取得方式；不能以私人研發庫連結取代履約。

未清權或受限的資產不會隨發行物散布。完成權利核對與來源交付後才建立相應版本的來源目錄和授權清冊。

No binary or corresponding source has been distributed from this repository yet. Applicable notices, source and any required rebuilding or relinking materials must accompany the approved release or be made available as required by the applicable licenses.

## 預備授權原文（非成品清權證明）

目前先提供固定小麥快照的 [MIT 全文](licenses/McBopomofo-MIT.txt) 及既有 LibTaBE 0.2.6 [根授權](licenses/LibTaBE-COPYING.txt)、[詞庫 tsi 授權](licenses/LibTaBE-tsi-COPYING.txt)。小麥固定詞音來源的上游 [README](https://github.com/openvanilla/McBopomofo/blob/09629231d8a00bf07c728492990fe96e8909b012/Source/Data/README) 明載源自 LibTaBE 並經修改；此處保留兩組聲明，不把整合詞庫一律改列 MIT。

國家教育研究院《TBCL 華語文詞表 2026 修訂版》及《通用詞頻表》於[官方文件下載頁](https://coct.naer.edu.tw/page.jsp?ID=41) 標示姓名標示授權（CC BY）。具體版本、成品所用來源與相應署名及變更聲明以最終發行清冊為準。通用詞頻表定稿 1141208 依既有證據採 CC BY 4.0；不得將其版號逕推及 TBCL。詞形、詞音、去重、頻率轉權重、混合與個案校正須依實際來源記載。上述預備原文不等同已散布產品、完整授權清冊或對應原始碼。

## 2.0.0 重建準備

[對應來源與重建指南](docs/REBUILD_2.0.0.md) 已建立六項固定輸入的離線準備方式及 [擷取工具](tools/prepare-rebuild-inputs.py)。本工具不內含辭庫、原始碼匯出或二進位；只有依法取得同一已核准 ZIP 後才可準備相應資料。仍需完成實際來源交付與重新連結驗收，不等同已發布。

2026-12-05 集中本機驗收已證實固定六項輸入擷取、雙架構來源重建與 LGPL 重新連結技術路徑，arm64 修改版函式庫實際載入成功；Intel 實際載入未驗。這些證據不等於接收者已取得來源或混合辭庫權利已放行。原始碼及成品尚未交付。
