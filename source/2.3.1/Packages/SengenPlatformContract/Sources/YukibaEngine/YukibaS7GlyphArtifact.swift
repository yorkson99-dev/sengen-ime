// SPDX-License-Identifier: MulanPSL-2.0
import Foundation

/// Offline-only decoder for S7 restricted count artifacts. Caller verifies
/// artifact digest against the private build receipt before supplying bytes.
public enum YukibaS7GlyphArtifact {
  static let expectedAttribution = [
    "22b1c927-7be6-4393-87af-eb766f736a2b":
      "嘉義市政府；嘉義市觀光旅遊網－特色美食店家；政府資料開放授權條款第1版；來源 https://data.gov.tw/dataset/88320",
    "e6245157-5307-4ffb-a711-650c50330dc6":
      "嘉義市政府；嘉義市觀光旅遊網－特色旅遊景點；政府資料開放授權條款第1版；來源 https://data.gov.tw/dataset/52325"
  ]

  private struct Header: Decodable {
    let schema: String
    let scope: String
    let records: Int
    let scalars: Int
    let han: Int
    let seal_sha256: String
    let attribution: [String: String]
    let unigrams: [String: Int]
    let bigrams: [Pair]
  }
  private struct Pair: Decodable {
    let a: String
    let b: String
    let n: Int
    init(from decoder: Decoder) throws {
      var c = try decoder.unkeyedContainer()
      a = try c.decode(String.self)
      b = try c.decode(String.self)
      n = try c.decode(Int.self)
      guard c.isAtEnd else {
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "pair arity")
      }
    }
  }
  private static func han(_ text: String) -> Bool {
    guard text.unicodeScalars.count == 1, let s = text.unicodeScalars.first else { return false }
    switch s.value {
    case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x2A6DF,
      0x2A700...0x2B739, 0x2B740...0x2B81D, 0x2B820...0x2CEA1,
      0x2CEB0...0x2EBE0, 0x2EBF0...0x2EE5D, 0x30000...0x3134A,
      0x31350...0x323AF: return true
    default: return false
    }
  }
  private static func validatedHeader(_ data: Data) -> Header? {
    guard data.count <= 16 * 1024 * 1024,
      let h = try? JSONDecoder().decode(Header.self, from: data),
      h.schema == "sengen.s7.glyph-counts.v1", h.scope == "local-vocabulary-only",
      h.seal_sha256 == "532805a3fc732bf2e4ae9f0098bd0328d20a00ac96c4243283c25cfdef1a30be",
      h.records == 2544, (1...2_000_000).contains(h.scalars),
      (1...h.scalars).contains(h.han), h.unigrams.count <= 20_000,
      h.bigrams.count <= 200_000,
      h.attribution == expectedAttribution else { return nil }
    var sum = 0
    for (key, n) in h.unigrams {
      guard han(key), n > 0, n <= h.han - sum else { return nil }
      sum += n
    }
    guard sum == h.han else { return nil }
    return h
  }
  public static func decode(_ data: Data) -> YukibaS1CountModel? {
    guard let h = validatedHeader(data) else { return nil }
    var pairs = [YukibaS1WordPair: Int]()
    for p in h.bigrams {
      guard han(p.a), han(p.b), (1...h.han).contains(p.n) else { return nil }
      let key = YukibaS1WordPair(previous: p.a, current: p.b)
      guard pairs.updateValue(p.n, forKey: key) == nil else { return nil }
    }
    return YukibaS1CountModel(unigramCounts: h.unigrams, bigramCounts: pairs)
  }
  /// Same fixed source metadata and validation, without creating a legacy
  /// word-pair dictionary or retaining two copies of its counts.
  public static func decodeCompact(_ data: Data) -> YukibaS86CompactGlyphModel? {
    guard let h = validatedHeader(data) else { return nil }
    var pairs = [String: Int](minimumCapacity: h.bigrams.count)
    for p in h.bigrams {
      guard han(p.a), han(p.b), (1...h.han).contains(p.n),
            pairs.updateValue(p.n, forKey: p.a + p.b) == nil else { return nil }
    }
    return YukibaS86CompactGlyphModel(unigrams: h.unigrams, bigrams: pairs)
  }
  /// One-off offline parity check against counts independently rebuilt by S6.
  public static func matches(_ data: Data, native: YukibaS6GlyphCounts, records: Int) -> Bool {
    guard decode(data) != nil, let h = try? JSONDecoder().decode(Header.self, from: data),
      h.records == records, h.scalars == native.scalarCount, h.unigrams == native.unigrams,
      h.bigrams.count == native.bigrams.count else { return false }
    return h.bigrams.allSatisfy { native.bigrams[.init(previous: $0.a, current: $0.b)] == $0.n }
  }

}
