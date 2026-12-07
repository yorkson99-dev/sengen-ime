// SPDX-License-Identifier: MulanPSL-2.0
// Restricted offline research only. No live IME, reading generation or data access.
import Foundation

public struct YukibaS7FictionModel: Sendable {
  private let uni: [String:Int]
  private let bi: [String:Int]
  private let tri: [String:Int]
  private let biTotal: [String:Int]
  private let triTotal: [String:Int]
  private let total: Double
  private let bigram: YukibaS1CountModel

  private struct Header: Decodable {
    let schema: String
    let scope: String
    let receipt_sha256: String
    let records: Int
    let original_distinct: [Int]
    let original_observations: [Int]
    let unigrams: [String:Int]
    let bigrams: [String:Int]
    let trigrams: [String:Int]
  }
  static func han(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x323AF: return true
    default: return false
    }
  }
  public init?(unigrams: [String:Int], bigrams: [String:Int], trigrams: [String:Int]) {
    guard !unigrams.isEmpty, unigrams.count <= 20_000,
      bigrams.count <= 200_000, trigrams.count <= 200_000 else { return nil }
    for (n,table) in [(1,unigrams),(2,bigrams),(3,trigrams)] {
      guard table.allSatisfy({ $0.key.unicodeScalars.count == n &&
        $0.key.unicodeScalars.allSatisfy(Self.han) && (1...2_000_000).contains($0.value) }),
        table.values.reduce(0,+) <= 2_000_000 else { return nil }
    }
    var pairs = [YukibaS1WordPair:Int]()
    var bt = [String:Int](), tt = [String:Int](), incoming = [String:Int]()
    for (k,v) in bigrams {
      let chars = k.unicodeScalars.map(String.init)
      pairs[.init(previous:chars[0],current:chars[1])] = v
      bt[chars[0],default:0] += v
    }
    guard let model = YukibaS1CountModel(unigramCounts:unigrams,bigramCounts:pairs) else { return nil }
    for (k,v) in trigrams {
      let chars = k.unicodeScalars.map(String.init)
      let prefix = chars[0]+chars[1], suffix = chars[1]+chars[2]
      tt[prefix,default:0] += v
      incoming[suffix,default:0] += v
    }
    guard tt.allSatisfy({ $0.value >= 3 && $0.value <= (bigrams[$0.key] ?? 0) }),
      incoming.allSatisfy({ $0.value <= (bigrams[$0.key] ?? 0) }) else { return nil }
    uni=unigrams; bi=bigrams; tri=trigrams; biTotal=bt; triTotal=tt
    total=Double(unigrams.values.reduce(0,+)); bigram=model
  }
  private static func validatedHeader(_ data: Data) -> Header? {
    guard data.count <= 16*1024*1024,
      let h=try? JSONDecoder().decode(Header.self,from:data),
      h.schema=="sengen.s7.2.compact-fiction.v1", h.scope=="restricted-research-only",
      h.receipt_sha256=="7aa2df9223a8bf6e38fb294d9f5ecc17c10a0350db98b8450aeb33e72b7a7e55",
      h.records==3659, h.original_distinct==[2316,25544,42958],
      h.original_observations==[74438,65820,57303],
      h.unigrams.count==2316, h.bigrams.count==25544, h.trigrams.count<=42958,
      h.unigrams.values.allSatisfy({ (1...74438).contains($0) }),
      h.bigrams.values.allSatisfy({ (1...74438).contains($0) }),
      h.trigrams.values.allSatisfy({ (1...74438).contains($0) }),
      h.unigrams.values.reduce(0,+)==74438, h.bigrams.values.reduce(0,+)==65820,
      h.trigrams.values.reduce(0,+)<=57303 else { return nil }
    return h
  }
  public static func decode(_ data: Data) -> Self? {
    guard let h = validatedHeader(data) else { return nil }
    return Self(unigrams:h.unigrams,bigrams:h.bigrams,trigrams:h.trigrams)
  }
  /// Same artifact validation; no allocation of the legacy score dictionaries.
  public static func decodeCompact(_ data: Data) -> YukibaS86CompactGlyphModel? {
    guard let h = validatedHeader(data) else { return nil }
    return YukibaS86CompactGlyphModel(unigrams:h.unigrams,bigrams:h.bigrams,trigrams:h.trigrams)
  }
  /// S8 exact state reduction: an unsupported pair has the same future
  /// scoring as nil older context. The previous glyph itself is still kept.
  public func supportsTrigramContext(older: String, previous: String) -> Bool {
    (triTotal[older + previous] ?? 0) >= 3
  }
  public func gain(older: String?, previous: String?, current: String) -> Double {
    guard let p=previous, let n=uni[current] else { return 0 }
    let back=bigram.signedDelta(previous:p,current:current)
    guard let o=older, let support=triTotal[o+p], support>=3 else { return back }
    let prior=Double(n)/total
    let p2=(Double(bi[p+current] ?? 0)+12*prior)/(Double(biTotal[p] ?? 0)+12)
    let p3=(Double(tri[o+p+current] ?? 0)+12*p2)/(Double(support)+12)
    let correction=Double(support)/(Double(support)+12)*log(p3/p2)
    return max(-4,min(4,back+correction))
  }
}

public struct YukibaS7DualAnalysis: Sendable {
  public let path: YukibaDecodedPath
  public let transitions: Int
  public let states: Int
  public let reason: String
}

public struct YukibaS7DualDecoder: YukibaDecoding, Sendable {
  struct Context: Hashable, Sendable {
    var older: String? = nil
    var previous: String? = nil
  }
  private struct Node {
    let lexical: Double
    let gain: Double
    let indices: [Int]
    var score: Double { lexical+gain }
  }
  private enum LocalStorage: Sendable {
    case legacy(YukibaS1CountModel)
    case compact(YukibaS86CompactGlyphModel)
    func gain(previous: String?, current: String) -> Double {
      switch self {
      case .legacy(let m): return m.signedDelta(previous:previous,current:current)
      case .compact(let m): return m.signedDelta(previous:previous,current:current)
      }
    }
  }
  private enum FictionStorage: Sendable {
    case legacy(YukibaS7FictionModel)
    case compact(YukibaS86CompactGlyphModel)
    func gain(older: String?, previous: String?, current: String) -> Double {
      switch self {
      case .legacy(let m): return m.gain(older:older,previous:previous,current:current)
      case .compact(let m): return m.gain(older:older,previous:previous,current:current)
      }
    }
    func supports(older: String, previous: String) -> Bool {
      switch self {
      case .legacy(let m): return m.supportsTrigramContext(older:older,previous:previous)
      case .compact(let m): return m.supportsTrigramContext(older:older,previous:previous)
      }
    }
  }
  private let local: LocalStorage?
  private let fiction: FictionStorage?
  private let lw: Double
  private let fw: Double
  private let diagnosticMerged: Bool
  private let compactContext: Bool
  public init?(local: YukibaS1CountModel? = nil, fiction: YukibaS7FictionModel? = nil,
    localWeight: Double = 0, fictionWeight: Double = 0, diagnosticMerged: Bool = false, compactContext: Bool = false) {
    guard localWeight.isFinite, fictionWeight.isFinite, localWeight>=0, fictionWeight>=0,
      localWeight+fictionWeight<=0.5, localWeight==0 || local != nil,
      fictionWeight==0 || fiction != nil else { return nil }
    self.local=local.map(LocalStorage.legacy); self.fiction=fiction.map(FictionStorage.legacy); lw=localWeight; fw=fictionWeight
    self.diagnosticMerged=diagnosticMerged; self.compactContext=compactContext
  }
  /// S8.6: the same decoder, with one compact representation per source.
  /// Legacy initialization remains available for independent parity tests.
  public init?(compactLocal: YukibaS86CompactGlyphModel?, compactFiction: YukibaS86CompactGlyphModel?,
    localWeight: Double = 0, fictionWeight: Double = 0,
    diagnosticMerged: Bool = false, compactContext: Bool = false) {
    guard localWeight.isFinite, fictionWeight.isFinite, localWeight>=0, fictionWeight>=0,
      localWeight+fictionWeight<=0.5, localWeight==0 || compactLocal != nil,
      fictionWeight==0 || compactFiction != nil else { return nil }
    self.local=compactLocal.map(LocalStorage.compact); self.fiction=compactFiction.map(FictionStorage.compact)
    lw=localWeight; fw=fictionWeight
    self.diagnosticMerged=diagnosticMerged; self.compactContext=compactContext
  }

  func step(_ text: String, _ seed: Context) -> (Context,Double) {
    var ctx=seed, gain=0.0
    for s in text.unicodeScalars {
      guard YukibaS7FictionModel.han(s) else { ctx=Context(); continue }
      let ch=String(s)
      let a=lw>0 ? (local?.gain(previous:ctx.previous,current:ch) ?? 0) : 0
      let b=fw>0 ? (fiction?.gain(older:ctx.older,previous:ctx.previous,current:ch) ?? 0) : 0
      gain += max(-2,min(2,lw*a+fw*b))
      var older = fw>0 ? ctx.previous : nil
      if compactContext, let candidate = older,
        fiction?.supports(older:candidate,previous:ch) != true {
        older=nil
      }
      ctx=Context(older:older,previous:ch)
    }
    return (ctx,gain)
  }
  /// S8 retention uses the identical bounded per-scalar gain as DP.
  /// Prefix is an actual complete lexical path up to this span. Only the
  /// candidate and at most two following scalars contribute to this score.
  var hasRetentionEvidence: Bool { lw+fw>0 }
  var eligibleForNativeUnified: Bool { !diagnosticMerged && hasRetentionEvidence }
  func retentionGain(prefix: String, candidate: String, following: String) -> Double? {
    guard lw+fw>0, prefix.unicodeScalars.count<=1024,
      (1...64).contains(candidate.unicodeScalars.count),
      following.unicodeScalars.count<=2 else { return nil }
    // Only the final two prefix scalars can affect a future transition.
    let seed=step(String(prefix.unicodeScalars.suffix(2)),Context()).0
    return step(candidate+following,seed).1
  }

  /// Fixed-path score uses the exact edge-wise accumulation used by DP.
  /// No model inference over new candidates and no adoption decision here.
  func scoreExistingPath(_ path: YukibaDecodedPath,
    on lattice: YukibaCandidateLattice) -> (lexical:Double,gain:Double)? {
    guard hasRetentionEvidence,!diagnosticMerged,
      !lattice.input.containsManualSelection,path.isComplete(on:lattice),
      !lattice.edges.contains(where:{$0.origin == .userDictionary || $0.origin == .legacyMerged})
    else {return nil}
    let byID=Dictionary(uniqueKeysWithValues:lattice.edges.map{($0.id,$0)})
    var ctx=Context(),lexical=0.0,gain=0.0
    for id in path.edgeIDs {
      guard let edge=byID[id],edge.text.unicodeScalars.count<=64 else {return nil}
      let (next,delta)=step(edge.text,ctx)
      ctx=next;lexical+=edge.lexicalScore;gain+=delta
      guard lexical.isFinite,gain.isFinite,(lexical+gain).isFinite else {return nil}
    }
    return (lexical,gain)
  }

  public func decode(_ lattice: YukibaCandidateLattice) -> YukibaDecodedPath? { analyze(lattice)?.path }
  public func analyze(_ lattice: YukibaCandidateLattice) -> YukibaS7DualAnalysis? {
    guard YukibaS6Projection.reachable("甲",on:lattice) != nil,
      let base=YukibaR2Decoder().decode(lattice) else { return nil }
    var transitions=0, states=1
    func keep(_ reason: String) -> YukibaS7DualAnalysis {
      .init(path:base,transitions:transitions,states:states,reason:reason)
    }
    guard lw+fw>0 else { return keep("disabled") }
    guard !lattice.edges.contains(where: { $0.origin == .userDictionary ||
      (!diagnosticMerged && $0.origin == .legacyMerged) }) else { return keep("protected") }
    let n=lattice.input.syllables.count
    var tables=Array(repeating:[Context:Node](),count:n+1)
    tables[0][Context()]=Node(lexical:0,gain:0,indices:[])
    let outgoing=Dictionary(grouping:lattice.edges.indices,by:{ lattice.edges[$0].start })
    func better(_ a:Node,_ b:Node)->Bool {
      a.score>b.score || (a.score==b.score && a.indices.lexicographicallyPrecedes(b.indices))
    }
    for i in 0..<n {
      // Traversal order is observable when a resource cap stops the search.
      let prefixes = tables[i].sorted {
        $0.value.indices.lexicographicallyPrecedes($1.value.indices)
      }
      for (ctx,prefix) in prefixes {
        for idx in outgoing[i] ?? [] {
          guard transitions<8192 else { return keep("budget") }
          transitions += 1
          let edge=lattice.edges[idx]
          let (next,gain)=step(edge.text,ctx)
          let node=Node(lexical:prefix.lexical+edge.lexicalScore,gain:prefix.gain+gain,indices:prefix.indices+[idx])
          guard node.score.isFinite else { continue }
          if let old=tables[edge.end][next] {
            if !better(node,old) { continue }
          } else if tables[edge.end].count>=64 {
            return keep("budget")
          }
          tables[edge.end][next]=node
          states=max(states,tables[edge.end].count)
        }
      }
    }
    guard let best=tables[n].values.sorted(by:better).first else { return keep("unavailable") }
    let edges=best.indices.map { lattice.edges[$0] }
    let baseGain=step(base.text,Context()).1
    guard base.score-best.lexical<=0.5, best.score>base.score+baseGain+0.1 else { return keep("weakOrLoss") }
    guard let path=YukibaDecodedPath(generation:lattice.input.generation,edgeIDs:edges.map(\.id),
      text:edges.map(\.text).joined(),score:best.score),path.isComplete(on:lattice) else { return keep("unavailable") }
    return .init(path:path,transitions:transitions,states:states,reason:"adopted")
  }
}
