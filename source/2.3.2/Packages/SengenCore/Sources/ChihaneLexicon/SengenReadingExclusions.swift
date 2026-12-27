// SPDX-License-Identifier: LGPL-3.0-or-later
// Generated from R6-A common-exclusion-pairs.tsv. Do not edit by hand.
// SHA-256: 384ab0c064a2d4b4e6de3201f4494da142423b3921bb3b6ad611c42279695497
import Foundation
package enum SengenReadingExclusions {
  #if SENGEN_T1_R6_ASSETS
  private static let excluded: Set<[UInt8]> = Set("""
    三\tㄙㄚ
    並\tㄅㄤˋ
    乎\tㄏㄨˊ
    亞\tㄧㄚ
    京\tㄩㄢˊ
    亮\tㄌㄧㄤˊ
    他\tㄊㄨㄛ
    份\tㄅㄧㄣ
    休\tㄒㄧㄡˇ
    休\tㄒㄩˇ
    伯\tㄅㄞˇ
    值\tㄓˋ
    先\tㄒㄧㄢˋ
    入\tㄖˋ
    入\tㄖㄨˇ
    內\tㄋㄚˋ
    凸\tㄉㄧㄝˊ
    劇\tㄐㄧˊ
    北\tㄅㄛˋ
    北\tㄅㄟˋ
    原\tㄩㄢˋ
    反\tㄈㄢ
    反\tㄈㄢˋ
    吱\tㄑㄧˋ
    嗟\tㄐㄧㄝˋ
    嘁\tㄗㄚˊ
    嘁\tㄗㄨˊ
    壞\tㄍㄨㄞˋ
    大\tㄊㄞˋ
    始\tㄕˋ
    守\tㄕㄡˋ
    害\tㄏㄜˊ
    家\tㄍㄨ
    幕\tㄇㄛˋ
    底\tㄉㄜ˙
    庫\tㄕㄜˋ
    廁\tㄙˋ
    張\tㄓㄤˋ
    復\tㄈㄡˋ
    微\tㄨㄟ
    感\tㄏㄢˋ
    我\tㄜˇ
    扔\tㄖㄥˊ
    扔\tㄖㄥˋ
    拍\tㄅㄛˊ
    拍\tㄆㄚ
    拍\tㄆㄛˋ
    摘\tㄊㄧˋ
    撮\tㄗㄨㄛˇ
    撮\tㄗㄨㄛˊ
    撮\tㄗㄨㄟˋ
    旁\tㄆㄥˊ
    會\tㄍㄨㄟˋ
    枳\tㄐㄧˇ
    標\tㄆㄧㄠˇ
    樣\tㄒㄧㄤˋ
    次\tㄗ
    歐\tㄡˇ
    濤\tㄉㄠˋ
    濤\tㄔㄡˊ
    濤\tㄕㄡˋ
    獲\tㄏㄨㄞˊ
    疏\tㄙㄨ
    益\tㄧˊ
    碌\tㄌㄨㄛˋ
    示\tㄑㄧˊ
    票\tㄆㄧㄠ
    究\tㄍㄨㄟˇ
    紀\tㄐㄧˇ
    胖\tㄆㄢˋ
    胖\tㄆㄤ
    腌\tㄚ
    苦\tㄎㄨˋ
    草\tㄓㄨˊ
    草\tㄗㄠˋ
    術\tㄙㄨㄟˋ
    言\tㄧㄣˊ
    說\tㄩㄝˋ
    貿\tㄇㄡˋ
    跑\tㄆㄠˊ
    軸\tㄓㄡˋ
    較\tㄐㄩㄝˊ
    迎\tㄧㄥˋ
    造\tㄘㄠˋ
    遮\tㄓㄜˇ
    避\tㄅㄟˋ
    闖\tㄔㄣˋ
    陳\tㄓㄣˋ
    雀\tㄑㄧㄠ
    雙\tㄕㄨㄤˋ
    需\tㄖㄨˊ
    非\tㄈㄟˇ
    革\tㄐㄧˊ
    音\tㄧㄣˋ
    額\tㄜˋ
    黑\tㄏㄜˋ
    """.split(separator: "\n").map { Array(String($0).precomposedStringWithCanonicalMapping.utf8) })
  #endif

  package static func excludes(readings: [String], surface: String) -> Bool {
    #if SENGEN_T1_R6_ASSETS
    guard readings.count == 1, surface.count == 1 else { return false }
    return excluded.contains(Array((surface.precomposedStringWithCanonicalMapping + "\t" + readings[0]).utf8))
    #else
    return false
    #endif
  }
}
