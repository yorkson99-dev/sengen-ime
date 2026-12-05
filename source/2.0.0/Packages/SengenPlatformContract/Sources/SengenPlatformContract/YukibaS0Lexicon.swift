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
