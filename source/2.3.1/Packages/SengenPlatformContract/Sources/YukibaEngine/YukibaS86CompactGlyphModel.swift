// SPDX-License-Identifier: MulanPSL-2.0
import Foundation

/// S8.6-A: restricted glyph counts, not a new statistical model.
/// Three 21-bit Unicode scalar fields fit in UInt64. Sorted parallel
/// arrays retain exactly one UInt32 count per key, without String or hash
/// table storage. Temporary construction dictionaries are not retained.
public struct YukibaS86CompactGlyphModel: Sendable {
  private struct Table: Sendable {
    let keys: [UInt64]
    let counts: [UInt32]
    init(_ values: [UInt64: UInt32]) {
      keys = values.keys.sorted()
      counts = keys.map { values[$0]! }
    }
    func count(_ key: UInt64) -> Int {
      var lo = 0, hi = keys.count
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        if keys[mid] < key { lo = mid + 1 } else { hi = mid }
      }
      return lo < keys.count && keys[lo] == key ? Int(counts[lo]) : 0
    }
    var payloadBytes: Int { keys.count * 8 + counts.count * 4 }
  }

  private let uni: Table
  private let bi: Table
  private let tri: Table
  private let biTotal: Table
  private let triTotal: Table
  private let total: Double

  // Swift String equality is canonical, including supplementary CJK
  // compatibility ideographs. NFC before packing preserves that equality.
  // Other admitted Han scalars have no canonical decomposition.
  private static func canonical(_ s: Unicode.Scalar) -> UInt64? {
    guard YukibaS7FictionModel.han(s) else { return nil }
    if (0x2F800...0x2FA1F).contains(s.value) {
      let normalized = String(s).precomposedStringWithCanonicalMapping.unicodeScalars
      guard normalized.count == 1, let value = normalized.first else { return nil }
      return UInt64(value.value)
    }
    return UInt64(s.value)
  }
  private static func key(_ text: String, arity: Int) -> UInt64? {
    guard text.unicodeScalars.count == arity else { return nil }
    var value: UInt64 = 0
    for s in text.unicodeScalars {
      guard let c = canonical(s) else { return nil }
      value = (value << 21) | c
    }
    return value
  }
  private static let mask: UInt64 = (1 << 21) - 1
  private static func pair(_ a: UInt64, _ b: UInt64) -> UInt64 { (a << 21) | b }

  public init?(unigrams: [String: Int], bigrams: [String: Int],
               trigrams: [String: Int] = [:]) {
    guard !unigrams.isEmpty, unigrams.count <= 20_000,
          bigrams.count <= 200_000, trigrams.count <= 200_000 else { return nil }
    func pack(_ source: [String: Int], _ arity: Int) -> [UInt64: UInt32]? {
      var result = [UInt64: UInt32](minimumCapacity: source.count)
      var sum = 0
      for (text, n) in source {
        guard (1...2_000_000).contains(n), n <= 2_000_000 - sum,
              let key = Self.key(text, arity: arity),
              result.updateValue(UInt32(n), forKey: key) == nil else { return nil }
        sum += n
      }
      return result
    }
    guard let u = pack(unigrams, 1), let b = pack(bigrams, 2),
          let t = pack(trigrams, 3) else { return nil }
    var bt = [UInt64: UInt32](), incoming = [UInt64: UInt32]()
    for (key, n) in b {
      let left = key >> 21, right = key & Self.mask
      guard let leftLimit = u[left], let rightLimit = u[right],
            n <= leftLimit - (bt[left] ?? 0),
            n <= rightLimit - (incoming[right] ?? 0) else { return nil }
      bt[left, default: 0] += n
      incoming[right, default: 0] += n
    }
    var tt = [UInt64: UInt32](), triIncoming = [UInt64: UInt32]()
    for (key, n) in t {
      let prefix = key >> 21, suffix = key & ((1 << 42) - 1)
      guard let leftLimit = b[prefix], let rightLimit = b[suffix],
            n <= leftLimit - (tt[prefix] ?? 0),
            n <= rightLimit - (triIncoming[suffix] ?? 0) else { return nil }
      tt[prefix, default: 0] += n
      triIncoming[suffix, default: 0] += n
    }
    guard tt.values.allSatisfy({ $0 >= 3 }) else { return nil }
    uni = Table(u); bi = Table(b); tri = Table(t)
    biTotal = Table(bt); triTotal = Table(tt)
    total = Double(u.values.reduce(0) { $0 + Int($1) })
  }

  /// Logical array payload only; does not claim allocator size or RSS.
  public var payloadBytes: Int {
    uni.payloadBytes + bi.payloadBytes + tri.payloadBytes
      + biTotal.payloadBytes + triTotal.payloadBytes
  }
  public var knownWordCount: Int { uni.keys.count }
  public var knownPairCount: Int { bi.keys.count }
  public var knownTrigramCount: Int { tri.keys.count }

  public func supportsTrigramContext(older: String, previous: String) -> Bool {
    guard let o = Self.key(older, arity: 1), let p = Self.key(previous, arity: 1)
    else { return false }
    return triTotal.count(Self.pair(o, p)) >= 3
  }

  /// Exact S1 default glyph formula, including signed absent-successor gain,
  /// minimum support 2, prior mass 12 and magnitude 4.
  private func backoff(previous: UInt64, current: UInt64, n: Int) -> Double {
    let observed = biTotal.count(previous)
    guard observed >= 2 else { return 0 }
    let prior = Double(n) / total
    let count = Double(bi.count(Self.pair(previous, current)))
    let smoothed = (count + 12 * prior) / (Double(observed) + 12)
    guard prior > 0, smoothed > 0 else { return 0 }
    let shrink = Double(observed) / (Double(observed) + 12)
    let delta = shrink * log(smoothed / prior)
    guard delta.isFinite else { return 0 }
    return max(-4, min(4, delta))
  }
  public func signedDelta(previous: String?, current: String) -> Double {
    guard let previous, let p = Self.key(previous, arity: 1),
          let c = Self.key(current, arity: 1) else { return 0 }
    let n = uni.count(c)
    return n > 0 ? backoff(previous: p, current: c, n: n) : 0
  }
  /// Exact S7 fiction correction; no rescaling or additional evidence.
  public func gain(older: String?, previous: String?, current: String) -> Double {
    guard let previous, let p = Self.key(previous, arity: 1),
          let c = Self.key(current, arity: 1) else { return 0 }
    let n = uni.count(c)
    guard n > 0 else { return 0 }
    let back = backoff(previous: p, current: c, n: n)
    guard let older, let o = Self.key(older, arity: 1) else { return back }
    let prefix = Self.pair(o, p)
    let support = triTotal.count(prefix)
    guard support >= 3 else { return back }
    let prior = Double(n) / total
    let p2 = (Double(bi.count(Self.pair(p, c))) + 12 * prior)
      / (Double(biTotal.count(p)) + 12)
    let p3 = (Double(tri.count(Self.pair(prefix, c))) + 12 * p2)
      / (Double(support) + 12)
    let correction = Double(support) / (Double(support) + 12) * log(p3 / p2)
    return max(-4, min(4, back + correction))
  }
}
