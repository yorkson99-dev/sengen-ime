// 川源雪牙 S8.7-A：有界量詞語義相容性。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Project-authored coarse hypotheses. No external corpus, fixed sentence
// rewrite, inferred pronunciation or user text. Retain all existing POS
// hypotheses (including 晚 as a duration classifier). This is not a parser.

public enum YukibaS87ClassifierFamily: String, Hashable, Sendable, CaseIterable {
  case duration, container, boundVolume
}

public enum YukibaS87ClassifierRelation: String, Equatable, Sendable {
  case compatible, incompatible, unknown
}

public enum YukibaS87ClassifierCompatibility {
  private enum HeadFamily: Hashable, Sendable {
    case consumable, written, duration
  }

  private static let classifiers: [String: YukibaS87ClassifierFamily] = {
    var index: [String: YukibaS87ClassifierFamily] = [:]
    for (family, words) in [
      (YukibaS87ClassifierFamily.duration, "年 月 日 天 夜 晚 週 星期 小時 分鐘 秒鐘"),
      (.container, "杯 碗 瓶 盒 包 袋 罐 盤"),
      (.boundVolume, "本 冊"),
    ] {
      for word in words.split(separator: " ") { index[String(word)] = family }
    }
    return index
  }()

  private static let heads: [String: HeadFamily] = {
    var index: [String: HeadFamily] = [:]
    for (family, words) in [
      (HeadFamily.consumable, "湯 飯 麵 麵包 粥 水 茶 咖啡 牛奶 果汁 水果 蘋果 香蕉 橘子 葡萄 草莓 蛋 肉 魚 蔬菜 青菜"),
      (.written, "書 小說 文章"),
      (.duration, "時間"),
    ] {
      for word in words.split(separator: " ") { index[String(word)] = family }
    }
    return index
  }()

  public static func family(for surface: String, pos: YukibaS0POS?) -> YukibaS87ClassifierFamily? {
    guard pos == .classifier else { return nil }
    return classifiers[surface]
  }

  public static func relation(classifier: YukibaS87ClassifierFamily?, head: String,
    pos: YukibaS0POS?) -> YukibaS87ClassifierRelation {
    guard pos == .noun, let classifier, let head = heads[head] else { return .unknown }
    switch (classifier, head) {
    case (.duration, .consumable), (.boundVolume, .consumable):
      return .incompatible
    case (.duration, .duration), (.container, .consumable), (.boundVolume, .written):
      return .compatible
    default:
      // E.g. 盒 + 書 is legitimate; unlisted pairs must not be penalized.
      return .unknown
    }
  }

  public struct Transition: Sendable, Equatable {
    public let step: YukibaS2SyntaxStep
    public let pendingFamily: YukibaS87ClassifierFamily?
  }

  /// Refine the EXISTING S2 positive completion reward; no second bonus
  /// for pairs already covered by S3. Known incompatibility loses only
  /// the generic completion reward. Unknown, ellipsis and all other
  /// constructions remain legal. The family is forgotten on every reset.
  public static func refine(baseStep: YukibaS2SyntaxStep,
    previousState: YukibaS2SyntaxState, previousFamily: YukibaS87ClassifierFamily?,
    currentPOS: YukibaS0POS?, surface: String) -> Transition {
    let nextFamily = baseStep.next == .awaitingNominalHead
      ? family(for: surface, pos: currentPOS) : nil
    if previousState == .awaitingNominalHead, baseStep.score > 0,
       relation(classifier: previousFamily, head: surface, pos: currentPOS) == .incompatible {
      return .init(step: .init(next: baseStep.next, score: 0), pendingFamily: nextFamily)
    }
    return .init(step: baseStep, pendingFamily: nextFamily)
  }
}

// T2-0B.4: independent, project-authored lexical hypotheses. No live
// decoder opt-in, no extra candidates and no learned probabilities.
public enum YukibaT2Measure: String, CaseIterable, Sendable, Hashable {
  case duration, vessel, package, boundVolume, person, animal, vehicle, flat, eventCount, length, mass, liquidVolume, currency, general
}

public enum YukibaT2Head: String, CaseIterable, Sendable, Hashable {
  case liquidFood, solidFood, written, person, animal, vehicle, flatObject, place, timePoint, duration, event, concrete
}

public enum YukibaT2Action: String, CaseIterable, Sendable, Hashable {
  case drinking, eating, resting, ongoing, acquiring, reading, motion, placing
}

/// Actual role on a proposed path, not a guessed POS or a predicted suffix.
public enum YukibaT2LocalRole: String, CaseIterable, Sendable, Hashable {
  case nominalModifier, mannerModifier, predicate, nominalHead, complement
  case place, timePoint, sequenceLead, countedAction, scalarDegree
}

public enum YukibaT2Compatibility {
  private static func index<T: Hashable>(_ rows: [(T, String)]) -> [String: Set<T>] {
    var result = [String: Set<T>]()
    for (tag, words) in rows {
      for word in words.split(separator: " ") { result[String(word), default: []].insert(tag) }
    }
    return result
  }
  private static let measures = index([
    (YukibaT2Measure.duration, "年 月 日 天 夜 晚 週 星期 小時 分鐘 秒鐘 秒 分 刻 季"),
    (.vessel, "杯 碗 盞 勺 匙 壺 桶 鍋 盆 碟 瓶 罐 盤"),
    (.package, "盒 包 袋 箱 簍 籃 捲 卷"),
    (.boundVolume, "本 冊"),
    (.person, "位 名"), (.animal, "隻 匹 頭 尾"),
    (.vehicle, "輛 艘 架"), (.flat, "張 片 頁 幅"),
    (.eventCount, "次 回 遍 趟 場 局 輪 節 堂 齣"),
    (.length, "公里 公尺 公分 毫米 里"),
    (.mass, "公斤 公克 克 公噸 噸"), (.liquidVolume, "公升 毫升"),
    (.currency, "元 分"), (.general, "個 件 份 組 套 對 雙")
  ])
  private static let heads = index([
    (YukibaT2Head.liquidFood, "湯 水 茶 咖啡 牛奶 果汁 豆漿 奶茶 可可 濃湯 飲料 清水 果茶 熱茶 綠茶 紅茶 米酒 魚湯"),
    (.solidFood, "飯 麵 麵包 粥 水果 蘋果 香蕉 橘子 葡萄 草莓 蛋 肉 魚 蔬菜 青菜 沙拉 餃子 麵條 米飯 料理 點心 蛋糕 餅乾 糖果 芋頭 馬鈴薯 蘿蔔 玉米 香菇 豆腐 花生 蓮藕 地瓜 鳳梨 西瓜 柚子 檸檬 芒果"),
    (.written, "書 小說 文章 書本 文稿 文件 報告 課文 筆記 公文"),
    (.person, "人 朋友 同學 家人 爸爸 媽媽 父親 母親 孩子 老師 學生 先生 小姐 醫生 司機 店員 旅客 客人 老闆 同事 鄰居 住戶 職員 乘客 聽眾 觀眾 作家 讀者"),
    (.animal, "魚 貓 狗 鳥 馬 牛 羊 兔子 老虎 獅子 大象 熊 蝴蝶 蜜蜂 烏龜"), (.vehicle, "車 汽車 機車 腳踏車 火車 公車 捷運 飛機 船 車輛"),
    (.flatObject, "紙張 照片 圖片 地圖 票 票券 表格 圖表"),
    (.place, "家 房間 客廳 臥室 廚房 浴室 車站 機場 旅館 飯店 商店 市場 超市 餐廳 咖啡廳 學校 教室 圖書館 公園 街道 馬路 路口 橋 河 海 山 湖 森林 草地 湖泊 港口 城市 鄉村 社區"),
    (.timePoint, "昨天 今天 明天 後天 前天 昨日 今日 明日 現在 當時 目前 此刻 清晨 凌晨 上午 中午 下午 晚上 早上 深夜 午夜 今晚 今夜 昨晚 昨夜 明晚 明早 今早 今年 去年 明年 前年 後年 本週 上週 下週 週末 平日 假日 時刻"),
    (.duration, "時間 期間 時段 日子"), (.event, "工作 旅行 測試 活動"),
    (.concrete, "杯 碗 瓶 包 盒 盤子 桌子 椅子 床 手機 電腦 鍵盤 工具 設備 零件 機器 雨傘 外套 襯衫 裙子 褲子 眼鏡 毛巾")
  ])
  private static let actions = index([
    (YukibaT2Action.drinking, "喝 飲用 啜飲"), (.eating, "吃 吞 嚥 咬 嚼"),
    (.resting, "睡 休息 躺 留宿 住宿 居住 逗留"),
    (.ongoing, "工作 上班 學習 等 等待 說 講 聽 看 讀 寫 練習 持續 維持 陪伴 遊玩"),
    (.acquiring, "買 賣 借 還 拿 收 購買"), (.reading, "讀 閱讀 看"),
    (.motion, "走 跑 飛 游泳 走路 奔跑 開車 行駛"), (.placing, "放 擺 放置 貼 掛")
  ])
  private static let manners: Set<String> = Set("迅速 緩慢 慢慢 緩緩 悄悄 安靜 仔細 認真 溫柔 堅定 冷靜 精確 嚴謹 直接 故意 刻意".split(separator: " ").map(String.init))
  private static let degrees: Set<String> = Set("很 非常 太 更 最 稍微 有點 格外 尤其 較".split(separator: " ").map(String.init))

  public static func measureHypotheses(_ surface: String, pos: YukibaS0POS?) -> Set<YukibaT2Measure> {
    guard pos == .classifier else { return [] }
    return measures[surface] ?? []
  }
  public static func headHypotheses(_ surface: String, pos: YukibaS0POS?) -> Set<YukibaT2Head> {
    guard pos == .noun else { return [] }
    return heads[surface] ?? []
  }
  public static func actionHypotheses(_ surface: String, pos: YukibaS0POS?) -> Set<YukibaT2Action> {
    guard pos == .verb || pos == .changeVerb else { return [] }
    return actions[surface] ?? []
  }
  public static func hasManner(_ surface: String, pos: YukibaS0POS?) -> Bool {
    (pos == .adjective || pos == .adverb) && manners.contains(surface)
  }
  public static func hasDegree(_ surface: String, pos: YukibaS0POS?) -> Bool {
    pos == .adverb && degrees.contains(surface)
  }
  public static var measureSurfaceCount: Int { measures.count }
  public static var headSurfaceCount: Int { heads.count }
  public static var actionSurfaceCount: Int { actions.count }
  public static var measureAssignmentCount: Int { measures.values.reduce(0) { $0 + $1.count } }
  public static var headAssignmentCount: Int { heads.values.reduce(0) { $0 + $1.count } }
  public static var actionAssignmentCount: Int { actions.values.reduce(0) { $0 + $1.count } }
  public static var mannerSurfaceCount: Int { manners.count }
  public static var degreeSurfaceCount: Int { degrees.count }

  /// Evidence for an actual quantity+noun construction only. A temporal
  /// adjunct in a larger construction must not use this relation.
  public static func nominalRelation(measure: YukibaT2Measure?, head: YukibaT2Head?) -> YukibaT2POSRelation {
    guard let measure, let head else { return .neutral }
    switch (measure, head) {
    case (.vessel, .liquidFood), (.vessel, .solidFood), (.package, .solidFood),
         (.boundVolume, .written), (.person, .person), (.animal, .animal),
         (.vehicle, .vehicle), (.flat, .flatObject), (.duration, .duration),
         (.eventCount, .event), (.liquidVolume, .liquidFood): return .compatible
    case (.duration, .liquidFood), (.duration, .solidFood), (.boundVolume, .liquidFood),
         (.boundVolume, .solidFood), (.person, .liquidFood), (.person, .solidFood): return .lowCompatibility
    case (.package, .written), (.package, .concrete), (.vessel, .written),
         (.general, _), (.mass, .solidFood), (.mass, .liquidFood): return .conditional
    default: return .neutral
    }
  }

  /// An actual predicate+quantity phrase relation, not an adjacent-word
  /// bigram. Drinking/eating for a duration is a valid competing reading.
  public static func actionRelation(action: YukibaT2Action?, measure: YukibaT2Measure?) -> YukibaT2POSRelation {
    guard let action, let measure else { return .neutral }
    switch (action, measure) {
    case (.drinking, .vessel), (.drinking, .liquidVolume), (.eating, .vessel),
         (.eating, .package), (.resting, .duration), (.ongoing, .duration),
         (.reading, .boundVolume), (.motion, .length), (.motion, .duration): return .compatible
    case (.resting, .vessel), (.resting, .liquidVolume): return .lowCompatibility
    case (.drinking, .duration), (.eating, .duration), (.reading, .duration),
         (.acquiring, _), (.placing, _), (_, .eventCount), (_, .general): return .conditional
    default: return .neutral
    }
  }

  /// Local evidence for a real marker role and actual neighboring groups.
  /// No probabilities, weights, candidate deletion, or imagined right word.
  public static func markerRelation(surface: String, pos: YukibaS0POS?,
    left: YukibaT2LocalRole?, right: YukibaT2LocalRole?) -> YukibaT2POSRelation {
    if pos == .particle && ["的", "地", "得"].contains(surface) {
      switch (left, right) {
      case (.nominalModifier?, .nominalHead?), (.predicate?, .nominalHead?), (.mannerModifier?, .nominalHead?):
        return surface == "的" ? .compatible : .lowCompatibility
      case (.mannerModifier?, .predicate?):
        return surface == "地" ? .compatible : (surface == "的" ? .conditional : .lowCompatibility)
      case (.predicate?, .complement?):
        return surface == "得" ? .compatible : .lowCompatibility
      case (.nominalModifier?, nil), (.predicate?, nil), (.mannerModifier?, nil):
        return surface == "的" ? .conditional : .neutral
      default: return .neutral
      }
    }
    if surface == "在", pos == .preposition || pos == .verb {
      if right == .place || (pos == .preposition && right == .timePoint) { return .compatible }
      return .neutral
    }
    if pos == .adverb && (surface == "在" || surface == "再") {
      if right == .predicate {
        if left == .sequenceLead { return surface == "再" ? .compatible : .conditional }
        return .conditional
      }
      if right == .countedAction { return surface == "再" ? .compatible : .conditional }
      if right == .scalarDegree { return surface == "再" ? .compatible : .lowCompatibility }
      // A time/place expression can itself be a discourse adjunct; not a
      // proof that an adverb is illegal. Only the actual locative reading wins.
    }
    return .neutral
  }
}
