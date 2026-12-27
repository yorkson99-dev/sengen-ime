// 川源繁體注音：經教育部公開字典逐字核對之罕用字低權重候選。
// © 2026 川源文部院。以下僅為少量「字／注音」對應，不重製詞典釋義。
// SPDX-License-Identifier: LGPL-3.0-or-later
import SengenComposition

package enum SengenVerifiedRareHanzi {
  // 資料來源（2026-11-06 查核）：
  // 霷：https://dict.variants.moe.edu.tw/dictView.jsp?ID=108199
  // 霂：https://dict.revised.moe.edu.tw/dictView.jsp?ID=1513
  // 霙：https://dict.revised.moe.edu.tw/dictView.jsp?ID=11195
  // 霈：https://dict.revised.moe.edu.tw/dictView.jsp?ID=663
  // 禕：https://dict.revised.moe.edu.tw/dictView.jsp?ID=10527
  // 彧：https://dict.revised.moe.edu.tw/dictView.jsp?ID=11704
  // 玥：https://dict.revised.moe.edu.tw/dictView.jsp?ID=11755
  private static let entries: [String: [String]] = [
    "ㄧㄤˊ": ["霷"],
    "ㄇㄨˋ": ["霂"],
    "ㄧㄥ": ["霙"],
    "ㄆㄟˋ": ["霈"],
    "ㄧ": ["禕"],
    "ㄩˋ": ["彧"],
    "ㄩㄝˋ": ["玥"],
  ]

  package static func hasEntry(readings: [String]) -> Bool {
    readings.count == 1 && entries[readings[0]] != nil
  }

  package static func unigrams(for readings: [String]) -> [SengenComposition.Gram] {
    guard readings.count == 1, let values = entries[readings[0]] else { return [] }
    return values.map { value in
      SengenComposition.Gram(keyArray: readings, current: value, probability: -11)
    }
  }
}
