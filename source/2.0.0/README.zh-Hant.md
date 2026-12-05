# 川源輸入法 2.0.0｜本機對應原始碼

PRIVATE_NOT_FOR_DISTRIBUTION。組建 15，固定來源提交 22dad19fd230fe097c93d56eb39379b0dc0e1d24。保留上游原作者、授權全文、適用例外與修改來源；見 AUTHORS、COPYING、UPSTREAM_SNAPSHOT.md、SENGEN-RELEASE-NOTICES.txt、套件授權與 docs/third-party。

使用 macOS、Xcode 與 Swift 6.4。在有權使用固定資料的前提下，把千羽 TextMap 放在 LexiconZone/Build/VanguardFactoryDict4Typing.txtMap，將教育部索引、manifest、ZIP 及使用聲明放入 MainAssembly4Darwin 的 Resources，並以 SENGEN_SETUP_TUTORIAL 指定經授權教學 MP4。檔名及指紋見外層清冊。來源目錄沒有外部受限資料。執行 make final-app 可重建主程式及兩個動態函式庫，修改連結模組後也用同一入口共同重建。取得主執行檔 SHA-256 後以 SENGEN_FINAL_APP_SHA256 執行 make final-setup，產生私有 Ad Hoc 測試包。

此前置目錄只供本機移交，未從匯出目錄完整重建，也未驗證位元組可重現性。公開義務與資料散布仍需核對。
