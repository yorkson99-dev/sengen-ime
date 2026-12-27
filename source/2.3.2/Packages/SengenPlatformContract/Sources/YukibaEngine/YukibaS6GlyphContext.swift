// 川源輸入法｜雪牙 S6：字形優先的離線投影與字級相對增益。
// SPDX-License-Identifier: MulanPSL-2.0
// Research only: existing candidate lattice in, complete existing path out.
// No corpus file reader, lexicon insertion, live Homa/IMK, P1 or network.
import Foundation

/// Model vocabulary is Han scalar text, never a reading or a segmentation.
/// Non-Han scalars break the context. No 臺/台 or numeral conversion.
private func s6Han(_ s: Unicode.Scalar) -> Bool {
  switch s.value {
  case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x2A6DF,
       0x2A700...0x2B739, 0x2B740...0x2B81D, 0x2B820...0x2CEA1,
       0x2CEB0...0x2EBE0, 0x2EBF0...0x2EE5D, 0x30000...0x3134A,
       0x31350...0x323AF: return true
  default: return false
  }
}

private func s6Bounded(_ lattice: YukibaCandidateLattice) -> Bool {
  let n = lattice.input.syllables.count
  guard !lattice.input.containsManualSelection,
    (1...YukibaR1LatticeBuilder.maximumInputSyllables).contains(n),
    lattice.edges.count <= YukibaR1LatticeBuilder.maximumTotalEdges
  else { return false }
  var counts = [Int: Int]()
  for edge in lattice.edges {
    let span = edge.end - edge.start
    guard (1...YukibaR1LatticeBuilder.maximumSpan).contains(span),
      edge.text.unicodeScalars.count <= 64 else { return false }
    let key = edge.start * 32 + edge.end
    counts[key, default: 0] += 1
    guard counts[key]! <= YukibaR1LatticeBuilder.maximumPerSpan else { return false }
  }
  return true
}

/// Only actual, reading-compatible edges of the supplied lattice are used.
/// nil = outside research scope; false = not present in this lattice.
/// Exact scalar comparison avoids homophone, 臺/台 and numeral substitution.
public enum YukibaS6Projection {
  public static func reachable(_ target: String, on lattice: YukibaCandidateLattice) -> Bool? {
    guard s6Bounded(lattice), !target.isEmpty,
      target.unicodeScalars.count <= 1024 else { return nil }
    let n = lattice.input.syllables.count
    let text = Array(target.unicodeScalars)
    let groups = Dictionary(grouping: lattice.edges, by: \.start)
    var offsets = Array(repeating: Set<Int>(), count: n + 1)
    offsets[0].insert(0)
    for i in 0..<n {
      for start in offsets[i] {
        for edge in groups[i] ?? [] {
          let chars = Array(edge.text.unicodeScalars)
          let end = start + chars.count
          if end <= text.count && text[start..<end].elementsEqual(chars) {
            offsets[edge.end].insert(end)
          }
        }
      }
    }
    return offsets[n].contains(text.count)
  }
}

/// Pure text-to-count reference. Caller must supply synthetic fixtures or
/// already independently cleared text; this method never grants admission.
/// No filesystem access and no inferred pronunciation or word boundaries.
public struct YukibaS6GlyphCounts: Sendable {
  public let unigrams: [String: Int]
  public let bigrams: [YukibaS1WordPair: Int]
  public let scalarCount: Int

  public static func count(_ texts: [String]) -> Self? {
    guard !texts.isEmpty, texts.count <= 50_000 else { return nil }
    var uni = [String: Int]()
    var bi = [YukibaS1WordPair: Int]()
    var total = 0
    for text in texts {
      var prev: String?
      let nfc = text.precomposedStringWithCanonicalMapping
      for scalar in nfc.unicodeScalars {
        total += 1
        guard total <= 2_000_000 else { return nil }
        guard s6Han(scalar) else { prev = nil; continue }
        let current = String(scalar)
        uni[current, default: 0] += 1
        if let previous = prev {
          bi[.init(previous: previous, current: current), default: 0] += 1
        }
        guard uni.count <= 20_000, bi.count <= 200_000 else { return nil }
        prev = current
      }
    }
    guard !uni.isEmpty else { return nil }
    return .init(unigrams: uni, bigrams: bi, scalarCount: total)
  }

  /// Reuse S1's validated smoothing, signed gain and missing-context fallback.
  public func model() -> YukibaS1CountModel? {
    YukibaS1CountModel(unigramCounts: unigrams, bigramCounts: bigrams)
  }
}

public struct YukibaS6Analysis: Sendable, Equatable {
  public let path: YukibaDecodedPath
  public let lexical: Double
  public let glyphGain: Double
  public let transitions: Int
  public let maximumBoundaryStates: Int
}

/// Bounded exact DP within the already supplied lattice. State is the last
/// Han scalar, so contextual gain is independent of word segmentation.
/// Model never generates readings, edges or candidate text.
public struct YukibaS6Decoder: YukibaDecoding, Sendable {
  private struct Node {
    let lexical: Double
    let gain: Double
    let indices: [Int]
    var score: Double { lexical + gain }
  }
  private struct Feature {
    let first: String?
    let last: String?
    let internalGain: Double
  }
  private let model: YukibaS1CountModel?
  private let weight: Double
  public init?(model: YukibaS1CountModel? = nil, weight: Double = 0) {
    guard weight.isFinite, (0...1).contains(weight) else { return nil }
    self.model = model
    self.weight = weight
  }

  public func decode(_ lattice: YukibaCandidateLattice) -> YukibaDecodedPath? {
    analyze(lattice)?.path
  }

  /// Optional one-character already-committed context, explicitly supplied
  /// by a research caller. Never reads client text or user memory.
  public func analyze(_ lattice: YukibaCandidateLattice, preceding: String? = nil) -> YukibaS6Analysis? {
    guard s6Bounded(lattice) else { return nil }
    guard let model, weight > 0 else {
      guard let path = YukibaR2Decoder().decode(lattice) else { return nil }
      return .init(path: path, lexical: path.score, glyphGain: 0, transitions: 0, maximumBoundaryStates: 1)
    }
    let n = lattice.input.syllables.count
    // Precompute each edge's internal evidence once, not per predecessor.
    let features = lattice.edges.map { edge -> Feature in
      var prev: String?
      var gain = 0.0
      let scalars = edge.text.unicodeScalars
      for scalar in scalars {
        guard s6Han(scalar) else { prev = nil; continue }
        let current = String(scalar)
        gain += weight * model.signedDelta(previous: prev, current: current)
        prev = current
      }
      let first = scalars.first.flatMap { s6Han($0) ? String($0) : nil }
      return .init(first: first, last: prev, internalGain: gain)
    }
    var tables = Array(repeating: [String?: Node](), count: n + 1)
    var seed: String?
    if let preceding, preceding.unicodeScalars.count == 1,
      let scalar = preceding.unicodeScalars.first, s6Han(scalar) { seed = preceding }
    tables[0][seed] = .init(lexical: 0, gain: 0, indices: [])
    let outgoing = Dictionary(grouping: lattice.edges.indices, by: { lattice.edges[$0].start })
    var transitions = 0
    func better(_ a: Node, _ b: Node) -> Bool {
      a.score > b.score || (a.score == b.score && a.indices.lexicographicallyPrecedes(b.indices))
    }
    for i in 0..<n {
      for (previous, prefix) in tables[i] {
        for idx in outgoing[i] ?? [] {
          transitions += 1
          guard transitions <= 8192 else { return nil }
          let edge = lattice.edges[idx], f = features[idx]
          let cross = f.first.map { weight * model.signedDelta(previous: previous, current: $0) } ?? 0
          let candidate = Node(lexical: prefix.lexical + edge.lexicalScore,
                               gain: prefix.gain + f.internalGain + cross,
                               indices: prefix.indices + [idx])
          guard candidate.score.isFinite else { continue }
          if let old = tables[edge.end][f.last], !better(candidate, old) { continue }
          tables[edge.end][f.last] = candidate
          guard tables[edge.end].count <= 64 else { return nil }
        }
      }
    }
    guard let best = tables[n].values.sorted(by: better).first else { return nil }
    let edges = best.indices.map { lattice.edges[$0] }
    guard let path = YukibaDecodedPath(generation: lattice.input.generation,
      edgeIDs: edges.map(\.id), text: edges.map(\.text).joined(), score: best.score),
      path.isComplete(on: lattice) else { return nil }
    return .init(path: path, lexical: best.lexical, glyphGain: best.gain, transitions: transitions,
                 maximumBoundaryStates: tables.map(\.count).max() ?? 0)
  }
}
