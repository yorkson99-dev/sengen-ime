// 川源輸入法｜雪牙 S0：離線小型詞類假設表與候選標註。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Original project-authored label hypotheses; not derived from CKIP corpora,
// MOE definitions or B0 gold. Pronunciations are NOT stored or invented here.
// Labels apply ONLY to an existing, reading-validated candidate from R0/R1.
// No file I/O, external models, App, Homa or memory mutations.

/// S0 coarse POS hypotheses. TIME is a useful temporal semantic class, not
/// a claim that every phrase here has a unique syntactic part of speech.
public enum YukibaS0POS: String, CaseIterable, Sendable, Hashable {
  case determiner = "DET"
  case numeral = "NUM"
  case classifier = "CLF"
  case temporal = "TIME"
  case pronoun = "PRON"
  case noun = "N"
  case verb = "V"
  case adjective = "ADJ"
  case adverb = "ADV"
  // T2 opt-in tags; the historical S0 inventory and query remain unchanged.
  case auxiliary = "VAUX"
  case changeVerb = "VP"
  case preposition = "PREP"
  case conjunction = "CONJ"
  case particle = "PTC"
}

/// Functional hypotheses are orthogonal to lexical POS. A surface may have
/// several functions or ordinary lexical uses; no function is mandatory.
public enum YukibaT2Function: String, CaseIterable, Sendable, Hashable {
  case attributive, nominalizer, adverbial, complement, perfective, durative, experiential, sentenceFinal, negation, progressive, interrogative, disposal, passive, locative
  case iterative, sequential, incremental, sequenceLead
}

/// Compact project-authored seed inventory: word surfaces and POS hypotheses,
/// NOT an external licensed annotated corpus or a pronunciation dictionary.
/// Only existing R1 candidate edges supply reading and source identity.
public enum YukibaS0Lexicon {
  /// The table is built once and reused. No per-keystroke table construction.
  static let seedGroups: [(YukibaS0POS, String)] = [
      (.determiner, "這 那 此 彼 每 各 該 本 某 所有 全部 任何 這個 那個 這些 那些 每個 各個 某個"),
      (.numeral, "零 一 二 三 四 五 六 七 八 九 十 百 千 萬 億 兆 兩 半 幾 數 十一 十二 十三 十四 十五 十六 十七 十八 十九 二十 三十 四十 五十 六十 七十 八十 九十 一百 一千 一萬 第一 第二 第三 第四 第五"),
      (.classifier, "個 位 名 件 本 張 條 隻 支 根 枝 束 把 口 台 臺 輛 棟 間 座 所 家 片 塊 顆 粒 杯 碗 瓶 盒 包 袋 罐 盤 對 雙 副 組 套 份 冊 頁 篇 章 首 段 節 堂 課 場 次 回 遍 趟 步 層 樓 排 列 串 朵 株 棵 艘 架 輪 頭 匹 尾 元 年 月 日 天 夜 晚 週 星期 小時 分鐘 秒鐘 公里 公尺 公分 公斤 公克"),
      (.temporal, "昨天 今天 明天 後天 前天 昨日 今日 明日 現在 當時 剛才 剛剛 稍後 隨後 以前 以後 目前 此刻 過去 未來 近期 起初 最後 稍早 稍晚 清晨 凌晨 上午 中午 下午 晚上 早上 深夜 午夜 夜晚 今晚 今夜 昨晚 昨夜 明晚 明早 今早 今年 去年 明年 前年 後年 本週 上週 下週 週末 平日 假日 每天 每日 每週 每年 從前 往後 之前 之後 當天 隔天 翌日 頃刻 片刻 一會兒 不久 立刻 晚"),
      (.pronoun, "我 你 他 她 它 我們 你們 他們 她們 它們 自己 大家 彼此 誰 什麼 哪個 哪位 哪些 某人 別人 本人 各位 人家 對方 雙方 咱們 任何人 這個 那個 這些 那些"),
      (.noun, "人 朋友 同學 家人 爸爸 媽媽 父親 母親 孩子 老師 學生 先生 小姐 醫生 司機 店員 旅客 客人 老闆 同事 鄰居 家 房間 客廳 臥室 廚房 浴室 床 椅子 桌子 沙發 窗戶 門 鑰匙 鎖 車 汽車 機車 腳踏車 火車 公車 捷運 飛機 船 車站 機場 旅館 飯店 商店 市場 超市 餐廳 咖啡廳 學校 教室 圖書館 公園 街道 馬路 路口 橋 河 海 山 湖 森林 天空 雲 雨 風 雪 太陽 月亮 星星 光 燈 電話 手機 電腦 鍵盤 螢幕 網路 訊息 郵件 信 封面 書 小說 故事 文章 文字 句子 章節 角色 名字 照片 圖片 地圖 音樂 聲音 電影 遊戲 作品 問題 答案 方法 原因 結果 計畫 時間 日期 事情 工作 生活 心情 感覺 記憶 夢 希望 方向 距離 速度 溫度 身體 手 腳 眼睛 耳朵 嘴巴 頭髮 衣服 鞋子 帽子 包包 錢 票 票券 湯 飯 麵 麵包 粥 水 茶 咖啡 牛奶 果汁 水果 蘋果 香蕉 橘子 葡萄 草莓 蛋 肉 魚 蔬菜 青菜 菜單 盤子 碗 杯 瓶 包 盒 晚 權力 權利 政府 車輛"),
      (.verb, "吃 喝 看 聽 說 講 問 答 回 回答 讀 寫 畫 唱 跳 走 跑 坐 站 躺 睡 醒 起床 休息 工作 上班 下班 上課 放學 出門 回家 開 關 打開 關閉 拿 放 帶 收 找 找到 看見 聽見 知道 認識 了解 記得 忘記 想 思考 認為 相信 喜歡 討厭 愛 恨 笑 哭 叫 等 等待 來 去 到達 離開 出發 返回 旅行 搭車 開車 走路 飛 游泳 買 賣 付款 付錢 借 還 送 收到 給 拿到 選 選擇 使用 操作 安裝 更新 修改 儲存 刪除 搜尋 查詢 計算 整理 檢查 確認 測試 練習 學習 教 說明 解釋 分享 發現 發生 完成 開始 結束 停止 繼續 準備 安排 決定 比較 選定 需要 希望 討論 研究 設計 製作 編輯 發布 閱讀 行使 行駛"),
      (.adjective, "好 壞 大 小 高 低 長 短 快 慢 新 舊 多 少 遠 近 深 淺 厚 薄 冷 熱 暖 涼 早 晚 美 漂亮 好看 難看 開心 難過 高興 傷心 生氣 害怕 緊張 放心 安靜 熱鬧 乾淨 骯髒 明亮 昏暗 清楚 模糊 容易 困難 簡單 複雜 安全 危險 重要 普通 特別 自由 忙碌 空閒 疲倦 方便 麻煩 合適 正確 錯誤 便宜 昂貴"),
      (.adverb, "已 業已 曾 尚未 未曾 很 非常 太 更 最 比較 稍微 有點 不 沒有 已經 正在 曾經 從未 再 又 還 才 就 也 都 全都 仍然 依然 總是 經常 常常 偶爾 通常 可能 大概 或許 一定 必定 終於 馬上 立刻 緩緩 慢慢 悄悄 突然 直接 一起 分別 先 後"),
      // Temporal semantics are not a replacement for syntactic hypotheses.
      (.noun, "昨天 今天 明天 後天 前天 昨日 今日 明日 現在 當時 以前 以後 目前 此刻 過去 未來 近期 清晨 凌晨 上午 中午 下午 晚上 早上 深夜 午夜 夜晚 今晚 今夜 昨晚 昨夜 明晚 明早 今早 今年 去年 明年 前年 後年 本週 上週 下週 週末 平日 假日 從前 往後 之前 之後 當天 隔天 翌日 頃刻 片刻 一會兒"),
      (.adverb, "剛才 剛剛 稍後 隨後 起初 最後 稍早 稍晚 每天 每日 每週 每年 不久"),
    ]

  private static let index: [String: [YukibaS0POS]] = {
    var staged = [String: Set<YukibaS0POS>]()
    for (tag, words) in seedGroups {
      for word in words.split(separator: " ") {
        staged[String(word), default: []].insert(tag)
      }
    }
    return staged.mapValues { $0.sorted { $0.rawValue < $1.rawValue } }
  }()

  public static var wordCount: Int { index.count }
  public static let assignmentCount = index.values.reduce(0) { $0 + $1.count }

  /// Deterministic inventory for offline auditing; never reconstructed per query.
  public static let surfaces = index.keys.sorted()

  /// Empty means unknown or not yet tagged, NEVER forbidden or low quality.
  public static func partsOfSpeech(for surface: String) -> [YukibaS0POS] {
    index[surface] ?? []
  }


  // T2-0B.3 project-authored hypotheses, not copied textbook entries or
  // inferred pronunciations. Keep the old query intact: it also controls
  // retention and unknown-edge protection. No live consumer opts in yet.
  private static let t2Groups: [(YukibaS0POS, String)] = [
    (.auxiliary, "會 能 能夠 可以 可 得 應 應該 應當 必須 須 要 想 願 願意 肯 敢 打算 可能 不必 毋須 不用 不得 宜 不宜"),
    (.changeVerb, "變 變成 成為 變得 增加 減少 上升 下降 降低 提高 消失 出現 恢復 改變 改善 發生 結束 完成 破 裂 斷 壞 死 醒 冷卻 融化 結冰 凝固 枯萎 成長 痊癒 生病 康復 退休 畢業 結婚 分手 離婚 倒 塌 漲 跌"),
    (.preposition, "在 從 自 由 向 往 朝 對 對於 關於 至 到 離 距 沿 沿著 順著 依 按 按照 依照 根據 依據 為 為了 替 給 跟 和 同 與 比 把 將 被 讓 受 經由 透過 通過 藉 藉由 靠 憑 以 用 除 除了 就 針對 截至"),
    (.conjunction, "和 與 及 以及 或 或者 還是 並 並且 而 而且 而是 但 但是 然而 不過 可是 卻 因為 所以 因此 由於 如果 假如 若 倘若 要是 即使 縱使 雖然 儘管 既然 除非 否則 不然 只要 只有 無論 不論 不管 況且 何況 再者 乃至 甚至 以免 以便 以致"),
    (.particle, "的 地 得 了 著 過 嗎 呢 吧 啊 呀 喔 哦 嘛 啦 耶 唷 欸 哎 嚕 嗯 罷 矣 之 所 似的 般 而已 罷了 來著 者 等 們"),
    (.verb, "飲用 購買 放置 掛 活動 是 有 無 在 到 離 比 對 跟 和 同 與 讓 被 受 給 為 用 靠 憑 把 將 會 得 過 著 要 倒 斷 破 死 喝完 吃完 煮 煎 炒 蒸 烤 燉 泡 沖 舀 盛 倒入 啜飲 品嚐 吞 嚥 咬 嚼 擦 洗 掃 拖 擺 捧 抱 抬 搬 推 拉 扛 拆 組裝 剪 縫 撕 貼 折 按 握 搖 換 修 擦拭 擷取 下載 上傳 開啟 關掉 點擊 拜訪 參觀 集合 通知 聯絡 抵達 逗留 居住 留宿 住宿 延續 持續 維持 忍耐 陪伴 遊玩 奔跑 閃避 攀爬 轉身 揮動 沒"),
    (.noun, "旅行 測試 活動 貓 狗 鳥 馬 牛 羊 兔子 老虎 獅子 大象 熊 蝴蝶 蜜蜂 烏龜 地 會 過 被 齒 日子 書本 詞語 文稿 文件 段落 報告 表格 圖表 資料 內容 語句 詞彙 課文 紙張 筆記 信件 公文 頁面 目錄 檔案 雨傘 外套 襯衫 裙子 褲子 襪子 背包 皮包 眼鏡 口罩 毛巾 牙刷 肥皂 藥品 藥水 枕頭 棉被 沙拉 餃子 麵條 米飯 魚湯 豆漿 奶茶 可可 濃湯 飲料 清水 果茶 熱茶 綠茶 紅茶 米酒 料理 點心 蛋糕 餅乾 糖果 芋頭 馬鈴薯 蘿蔔 玉米 香菇 豆腐 花生 蓮藕 地瓜 鳳梨 西瓜 柚子 檸檬 芒果 草地 樹木 花朵 石頭 枝葉 湖泊 港口 月光 燭光 風景 城市 鄉村 社區 住戶 職員 乘客 聽眾 觀眾 作家 讀者 司機 設備 工具 零件 機器 界面 介面 時段 時刻 期間 年代 年份 路程 體積 長度 重量 價格 數量 上 下 前 後 內 外 中 裡 旁 邊 間 左 右 以上 以下 以內 以外"),
    (.adjective, "甜 酸 苦 辣 鹹 淡 香 臭 脆 軟 硬 黏 滑 粗 細 重 輕 濕 乾 鮮 濃 稀 滿 空 整齊 凌亂 柔軟 堅硬 平坦 陡峭 明顯 自然 溫柔 堅定 冷靜 熱情 慷慨 認真 仔細 嚴謹 精確 迅速 緩慢 清新 透明 濃郁 新鮮 熟悉 陌生 特殊 平常 健康 瘦 胖 髒 亮 暗"),
    (.adverb, "在 再次 再度 然後 接著 更加 正 正好 剛 才剛 正要 快要 將要 即將 即刻 隨即 依舊 照常 照樣 繼續 陸續 逐漸 漸漸 逐步 一向 向來 往往 時常 偶然 忽然 竟然 果然 居然 反而 卻 只 僅 皆 共 一共 總共 各自 一律 一概 特地 故意 無意 刻意 儘量 盡量 盡可能 幾乎 未必 恐怕 也許 大約 約 至少 至多 恰好 剛好 尤其 格外 甚至 不僅 不只 互相 相互 彼此 並 並未 並不 沒 未 別 勿 毋 莫 非 並非 怎麼 怎樣 如何 為何 是否 較"),
    (.determiner, "全 整 整個 全體 其 其餘 另外 另一 其他 別的 別 某些 其一 如此 同一 每一 各種"),
    (.numeral, "數百 數千 數萬 幾十 幾百 幾千 幾萬 十幾 二十幾 三十幾 百萬 千萬 億萬 雙倍 兩倍 三倍 一半"),
    (.classifier, "盞 勺 匙 壺 桶 鍋 盆 碟 罈 簍 籃 箱 車 船 捲 卷 針 劑 管 局 輪 集 期 季 屆 齣 尊 輛 匹 群 批 簇 疊 沓 叢 頂 幅 面 扇 把 里 公升 毫升 毫米 公噸 噸 克 秒 分 刻 晌"),
    (.pronoun, "之 何 誰人 何人 何者 哪 何處 哪裡 哪兒 何時 什麼人 什麼事 這裡 那裡 此處 此人 其 自身 其餘 你我 他人 眾人 怎樣"),
  ]
  private static let t2FunctionGroups: [(YukibaT2Function, String)] = [
    (.attributive, "的 之"),
    (.nominalizer, "的 者 所"),
    (.adverbial, "地 的"),
    (.complement, "得"),
    (.perfective, "了"),
    (.durative, "著"),
    (.experiential, "過"),
    (.sentenceFinal, "了 嗎 呢 吧 啊 呀 喔 哦 嘛 啦 耶 唷 欸 罷 矣"),
    (.negation, "不 沒 沒有 未 尚未 別 勿 毋 莫 非 無 並非 並不 未曾"),
    (.progressive, "在 正 正在"),
    (.interrogative, "嗎 呢 誰 什麼 哪 哪個 哪位 哪些 哪裡 哪兒 何 何時 何處 何人 何者 怎麼 怎樣 如何 為何 是否"),
    (.disposal, "把 將"),
    (.passive, "被 讓 受"),
    (.locative, "在 上 下 前 後 內 外 中 裡 旁 邊 間 左 右 以上 以下 之前 之後 以內 以外"),
    (.iterative, "再 又 再次 再度"),
    (.sequential, "再 然後 接著 隨後"),
    (.incremental, "再 更 更加"),
    (.sequenceLead, "先"),
  ]

  private static let t2Index: [String: [YukibaS0POS]] = {
    var staged = index.mapValues { Set($0.filter { $0 != .temporal }) }
    for (tag, words) in t2Groups {
      for word in words.split(separator: " ") {
        staged[String(word), default: []].insert(tag)
      }
    }
    // AI-authored additions are root POS hypotheses only. Preserve every
    // earlier surface's established tags; gather all new alternatives first.
    var additions = [String: Set<YukibaS0POS>]()
    for (tag, words) in YukibaT2AIPOS.groups where tag != .temporal {
      for word in words.split(separator: " ") {
        let surface = String(word)
        guard staged[surface] == nil else { continue }
        additions[surface, default: []].insert(tag)
      }
    }
    for (surface, tags) in additions { staged[surface] = tags }
    // Add new roots without overwriting earlier hypotheses. Only explicitly
    // authored alternate roots can extend an already tagged surface.
    var batch2 = [String: Set<YukibaS0POS>]()
    let roots = YukibaT2AIPOS.batch2Roots + YukibaT2AIPOS.batch2Semantics.map { ($0.0, $0.2) }
    for (tag, words) in roots {
      for word in words.split(separator: " ") {
        let surface = String(word)
        guard staged[surface] == nil else { continue }
        batch2[surface, default: []].insert(tag)
      }
    }
    for (surface, tags) in batch2 { staged[surface] = tags }
    for (tag, words) in YukibaT2AIPOS.batch2Alternates {
      for word in words.split(separator: " ") {
        let surface = String(word)
        if staged[surface] != nil { staged[surface]?.insert(tag) }
      }
    }
    // Batch 3 deliberately adds explicit alternate roots, never replaces them.
    for (tag, words) in YukibaT2AIPOS.batch3Roots + YukibaT2AIPOS.batch3Semantics.map({ ($0.0, $0.2) }) {
      for word in words.split(separator: " ") {
        staged[String(word), default: []].insert(tag)
      }
    }
    return staged.filter { !$0.value.isEmpty }
      .mapValues { $0.sorted { $0.rawValue < $1.rawValue } }
  }()
  private static let t2FunctionIndex: [String: [YukibaT2Function]] = {
    var staged = [String: Set<YukibaT2Function>]()
    for (tag, words) in t2FunctionGroups {
      for word in words.split(separator: " ") {
        staged[String(word), default: []].insert(tag)
      }
    }
    return staged.mapValues { $0.sorted { $0.rawValue < $1.rawValue } }
  }()
  public static let t2Surfaces = t2Index.keys.sorted()
  public static let t2AssignmentCount = t2Index.values.reduce(0) { $0 + $1.count }
  public static let t2FunctionSurfaces = t2FunctionIndex.keys.sorted()
  public static let t2FunctionAssignmentCount = t2FunctionIndex.values.reduce(0) { $0 + $1.count }
  public static func t2PartsOfSpeech(for surface: String) -> [YukibaS0POS] {
    t2Index[surface] ?? []
  }
  public static func t2Functions(for surface: String) -> [YukibaT2Function] {
    t2FunctionIndex[surface] ?? []
  }
  /// TIME from the old inventory is retained as a semantic hypothesis, not
  /// a competing syntactic tag in the new inventory. B.4 will enrich it.
  public static func t2HasTemporalMeaning(_ surface: String) -> Bool {
    index[surface]?.contains(.temporal) == true
  }

  /// Operates on existing candidate edges only; does not infer word readings.
  public static func annotate(_ lattice: YukibaCandidateLattice) -> [YukibaS0AnnotatedEdge] {
    lattice.edges.map { edge in
      YukibaS0AnnotatedEdge(edge: edge, posHypotheses: partsOfSpeech(for: edge.text))
    }
  }
}

public struct YukibaS0AnnotatedEdge: Sendable, Equatable {
  public let edge: YukibaCandidateEdge
  public let posHypotheses: [YukibaS0POS]
}

/// Lightweight lexical context for future S1 scoring. It does NOT add a DP
/// dimension or change R2's lexical-only winner and tie-breaking rules.
public struct YukibaS0LexicalContext: Sendable, Equatable {
  public let previous: String?
  public let anterior: String?

  public init(previous: String? = nil, anterior: String? = nil) {
    self.previous = previous
    self.anterior = anterior
  }

  public var previousPOS: [YukibaS0POS] {
    previous.map { YukibaS0Lexicon.partsOfSpeech(for: $0) } ?? []
  }

  public var anteriorPOS: [YukibaS0POS] {
    anterior.map { YukibaS0Lexicon.partsOfSpeech(for: $0) } ?? []
  }
}
