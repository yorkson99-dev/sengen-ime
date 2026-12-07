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
