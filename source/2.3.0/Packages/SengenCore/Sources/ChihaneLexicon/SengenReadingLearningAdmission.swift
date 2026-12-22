// SPDX-License-Identifier: LGPL-3.0-or-later
// Generated internal R6-E admission subset. Do not edit by hand.
// Combined R6-A/E decision ledger SHA-256: db5104c186440b86a7faa6c33ee83b7a6db50311225d43cf5d790465abd00671
// The excluded R6-A pairs are intentionally not in this set.
package enum SengenReadingLearningAdmission {
  private static let limited: Set<[UInt8]> = Set("""
    些\tㄙㄨㄛˋ
    亡\tㄨˊ
    伯\tㄅㄚˋ
    倡\tㄔㄤ
    傍\tㄆㄤˊ
    六\tㄌㄨˋ
    其\tㄐㄧ
    副\tㄆㄧˋ
    南\tㄋㄚˊ
    參\tㄘㄣ
    句\tㄍㄡˋ
    可\tㄎㄜˋ
    告\tㄍㄨˋ
    單\tㄔㄢˊ
    夏\tㄐㄧㄚˇ
    大\tㄉㄞˋ
    夫\tㄈㄨˊ
    女\tㄋㄩˋ
    女\tㄖㄨˇ
    妻\tㄑㄧˋ
    委\tㄨㄟ
    宛\tㄩㄢ
    射\tㄧˋ
    徵\tㄓˇ
    思\tㄙㄞ
    戲\tㄏㄨ
    放\tㄈㄤˇ
    於\tㄨ
    施\tㄧˊ
    景\tㄧㄥˇ
    有\tㄧㄡˋ
    比\tㄆㄧˊ
    混\tㄎㄨㄣ
    無\tㄇㄛˊ
    紅\tㄍㄨㄥ
    胖\tㄆㄢˊ
    衰\tㄘㄨㄟ
    被\tㄆㄧ
    語\tㄩˋ
    請\tㄐㄧㄥˋ
    論\tㄌㄨㄣˊ
    讀\tㄉㄡˋ
    谷\tㄩˋ
    身\tㄐㄩㄢ
    鈷\tㄍㄨˇ
    齊\tㄗ
    龜\tㄑㄧㄡ
    """.split(separator: "\n").map { Array($0.utf8) })

  package static func allows(readings: [String], surface: String) -> Bool {
    guard readings.count == 1, surface.count == 1 else { return true }
    return !limited.contains(Array((surface + "\t" + readings[0]).utf8))
  }
}
