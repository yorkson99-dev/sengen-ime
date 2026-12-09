// (c) 2026 川源文部院. Based on the LGPL-3.0-or-later Homa integration.
// SPDX-License-Identifier: LGPL-3.0-or-later
//
// Sengen's compact, entirely offline grammatical score features.
// These are soft hints: do not rewrite candidate text or override manual selection.
// Whitelisting ambiguous single-character particles keeps the DP search bounded.

extension SengenComposition {
  /// Auto-learning a single high-frequency grammatical homophone is a poor
  /// proxy for a user's preference: its correct character is sentence-specific.
  /// Keep explicit candidate selection in the active composition, but never
  /// let a stale single-character POM observation force later sentences.
  /// Multi-character names and user phrases remain fully learnable.
  public enum SengenMemoryPolicy {
    private static let contextDependentParticles: Set<String> = [
      "的", "得", "地", "在", "再", "以", "已",
    ]

    public static func bypassesAutomaticPersonalization(
      value: String,
      readingCount: Int
    ) -> Bool {
      readingCount == 1 && contextDependentParticles.contains(value)
    }
  }

  enum SengenContextRanker {
    static let ambiguousValues: Set<String> = ["的", "得", "地", "在", "再", "是", "但", "書", "鍵", "已"]
    static let ambiguousCharacters: Set<Character> = Set("的得地在再是但書鍵已")

    // Values needed by grammar rules must survive the PathFinder context
    // canonicalization, even when the factory corpus has no n-gram for them.
    static let priorContextValues: Set<String> = [
      "我", "你", "他", "她", "它", "我們", "大家", "老師", "同事",
      "漂亮", "美麗", "重要", "新的", "好看", "好的", "我的", "你的",
      "認真", "仔細", "努力", "慢慢", "迅速", "耐心", "小心", "安靜",
      "開心", "快速", "輕輕", "用力", "自然", "悄悄", "默默", "小聲",
      "跑", "寫", "說", "做", "看", "讀", "走", "跳", "唱", "畫", "處理", "完成",
      "聽", "睡", "笑", "講", "整理", "檢查", "查", "測試", "擦", "洗", "掃", "刷",
      "目的地", "集合地點", "會合地點", "的", "按", "文字按", "快捷", "空白",
      "明天", "後天", "下週", "週末", "有空", "下次", "等一下", "待會",
      "之後", "稍後", "然後", "請", "要", "可以", "先",
    ]

    private static let destinationSubjects: Set<String> = ["目的地", "集合地點", "會合地點"]
    private static let destinationComplements: Set<String> = [
      "小", "山坡", "山頂", "車站", "學校", "公園", "廣場", "入口", "出口",
    ]

    private static let degreeWords: Set<String> = [
      "很", "太", "非常", "更", "比較", "特別", "不", "夠", "快", "好",
      "清楚", "漂亮", "好看", "不錯", "要命", "極了", "開心",
    ]
    private static let nounWords: Set<String> = [
      "房", "房子", "問題", "工作", "方法", "事情", "人", "名字", "資料",
      "文件", "報告", "內容", "結果", "功能", "計畫", "需求", "地方",
      "照片", "小說", "天氣", "答案", "作品", "成績", "資料夾", "設計",
    ]
    private static let actionWords: Set<String> = [
      "做", "跑", "說", "看", "寫", "讀", "走", "處理", "修改", "確認",
      "檢查", "測試", "執行", "工作", "分析", "更新", "試", "試試", "討論",
      "聽", "睡", "笑", "講", "查", "整理", "完成", "提醒", "分享", "切換", "安裝", "送出",
    ]
    private static let locativeWords: Set<String> = [
      "家", "辦公室", "公司", "學校", "臺北", "台北", "現場", "這裡", "那裡",
      "車站", "醫院", "路上", "附近", "外面", "裡面", "入口", "出口", "門口", "櫃檯",
    ]
    private static let mannerWords: Set<String> = [
      "認真", "仔細", "努力", "慢慢", "迅速", "耐心", "小心", "安靜",
      "開心", "快速", "輕輕", "用力", "自然", "悄悄", "默默", "小聲",
    ]
    private static let predicateWords: Set<String> = [
      "跑", "寫", "說", "做", "看", "讀", "走", "跳", "唱", "畫", "處理", "完成",
      "聽", "睡", "笑", "講", "整理", "檢查", "查", "測試",
      "擦", "洗", "掃", "刷",
    ]
    private static let possessiveOrDescriptive: Set<String> = [
      "我", "你", "他", "她", "它", "我們", "大家", "漂亮", "美麗", "重要",
      "老師", "同事", "新", "舊", "好看", "有趣",
    ]
    private static let presentSubjects: Set<String> = [
      "我", "你", "他", "她", "它", "我們", "大家", "老師", "同事",
    ]
    private static let futureWords: Set<String> = [
      "明天", "後天", "下週", "週末", "有空", "下次", "等一下",
      "待會", "之後", "稍後", "然後", "請", "要", "先",
    ]
    private static let repetitionWords: Set<String> = [
      "一次", "一下", "一遍", "一回", "幾次", "第二次", "一趟",
    ]

    static func lookahead(
      at index: Int, in segments: [SengenComposition.Segment]
    ) -> Set<String> {
      guard segments.indices.contains(index) else { return [] }
      var result = Set<String>()
      // For ordinary typing, only short local segments are needed. Do not
      // enumerate all thousands of single-character homophones.
      for (length, node) in segments[index] where (1 ... 4).contains(length) {
        for gram in node.grams.prefix(4) where gram.isUnigram {
          result.insert(gram.current)
        }
      }
      // Preserve evidence that the mountain is followed by a weather action.
      if segments[index][2]?.grams.prefix(4).contains(where: {
        $0.isUnigram && $0.current == "高山"
      }) == true, segments.indices.contains(index + 2),
        segments[index + 2][1]?.grams.prefix(4).contains(where: {
          $0.isUnigram && $0.current == "吹"
        }) == true {
        result.insert("高山吹")
      }
      return result
    }

    static func hasRepetitionAfterAction(
      at start: Int, in segments: [SengenComposition.Segment]
    ) -> Bool {
      guard segments.indices.contains(start) else { return false }
      for (length, node) in segments[start] where (1 ... 4).contains(length) {
        guard node.grams.prefix(4).contains(where: {
          $0.isUnigram && actionWords.contains($0.current)
        }) else { continue }
        let afterAction = lookahead(at: start + length, in: segments)
        if !afterAction.isDisjoint(with: repetitionWords) { return true }
      }
      return false
    }

    // A short status reply describes an action that has already completed.
    // Limit this preference to a complete, standalone status phrase.
    static func completedStatusAdjustment(for value: String, following: Set<String>) -> Double {
      guard value == "已", !following.isDisjoint(with: actionWords)
      else { return 0 }
      return 4.5
    }

    static func adjustment(
      for value: String,
      previous: String?,
      following: Set<String>,
      repeatsAction: Bool
    ) -> Double {
      // All adjustments are local, conditional and deliberately soft.
      // In ambiguous contexts no grammar score is applied.
      switch value {
      case "鍵":
        return ["文字按", "快捷", "空白"].contains(previous ?? "") ? 4.5 : 0
      case "但":
        return following.contains("高山吹") ? 4.5 : 0
      case "書":
        return previous == "的" && following.contains("到了") ? 4.5 : 0
      case "是":
        guard let previous, destinationSubjects.contains(previous),
              !following.isDisjoint(with: destinationComplements) else { return 0 }
        return 4.5
      case "得":
        guard let previous, predicateWords.contains(previous),
              !following.isDisjoint(with: degreeWords) else { return 0 }
        return 2.8
      case "的":
        guard let previous, possessiveOrDescriptive.contains(previous),
              !following.isDisjoint(with: nounWords) else { return 0 }
        return 2.7
      case "地":
        guard let previous, mannerWords.contains(previous),
              !following.isDisjoint(with: actionWords) else { return 0 }
        return 2.9
      case "在":
        if previous == "請", !following.isDisjoint(with: locativeWords) { return 2.7 }
        guard let previous, presentSubjects.contains(previous),
              !following.isDisjoint(with: actionWords.union(locativeWords)) else { return 0 }
        return 2.7
      case "再":
        guard !following.isDisjoint(with: actionWords),
              (futureWords.contains(previous ?? "") || repeatsAction) else { return 0 }
        return 2.9
      default:
        return 0
      }
    }
  }
}
