// SPDX-License-Identifier: MulanPSL-2.0
import Foundation
import Darwin
import Dispatch
import SengenPlatformContract

/// Model-only load measurements in independent Release processes.
/// This cannot establish the App's peak RSS or end-to-end latency.
@MainActor func runS86Storage(_ args:[String]) throws {
  guard args.count==4, ["legacy","compact"].contains(args[1]) else { throw Failure.invalid }
  func bytes(_ p:String,_ size:Int,_ pin:String) throws -> Data {
    let u=URL(fileURLWithPath:p).standardizedFileURL
    let attributes=try FileManager.default.attributesOfItem(atPath:u.path)
    try check(u.resolvingSymlinksInPath().path==u.path &&
      attributes[.type] as? FileAttributeType == .typeRegular &&
      (attributes[.size] as? NSNumber)?.intValue==size)
    let d=try Data(contentsOf:u)
    try check(d.count==size && hash(d)==pin)
    return d
  }
  func rssPeak()->Int {
    var usage=rusage()
    getrusage(RUSAGE_SELF,&usage)
    return Int(usage.ru_maxrss)
  }
  let before=rssPeak(),start=DispatchTime.now().uptimeNanoseconds
  let lp="d018260aa1375a65aa00c97247e7f93a8eeb1ee4b9e3c16e3fe06949e50340dc"
  let fp="2290e943472932f7aa8fbcdfb204e365845434396051b5ec54335354b8d33568"
  var payload=0
  let model:YukibaS7DualDecoder
  if args[1]=="compact" {
    let l=try autoreleasepool { YukibaS7GlyphArtifact.decodeCompact(try bytes(args[2],664314,lp)) }
    let f=try autoreleasepool { YukibaS7FictionModel.decodeCompact(try bytes(args[3],602260,fp)) }
    guard let l,let f,let d=YukibaS7DualDecoder(compactLocal:l,compactFiction:f,
      localWeight:0.25,fictionWeight:0.25,compactContext:true) else { throw Failure.invalid }
    payload=l.payloadBytes+f.payloadBytes; model=d
  } else {
    let l=try autoreleasepool { YukibaS7GlyphArtifact.decode(try bytes(args[2],664314,lp)) }
    let f=try autoreleasepool { YukibaS7FictionModel.decode(try bytes(args[3],602260,fp)) }
    guard let l,let f,let d=YukibaS7DualDecoder(local:l,fiction:f,
      localWeight:0.25,fictionWeight:0.25,compactContext:true) else { throw Failure.invalid }
    model=d
  }
  let loaded=Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000
  let after=withExtendedLifetime(model) { rssPeak() }
  try emit(["scope":"S86_model_only_separate_process_peak_not_app_rss",
    "storage":args[1],"peak_before_bytes":before,"peak_after_bytes":after,
    "load_ms":loaded,"compact_logical_payload_bytes":payload])
}


// Private fixed assets are examined in memory. Emit only aggregate counts,
// never model strings, private paths, or counts by individual glyph.
private struct S86LocalWitnessHeader: Decodable {
  struct Pair: Decodable {
    let a: String
    let b: String
    init(from decoder: Decoder) throws {
      var c=try decoder.unkeyedContainer()
      a=try c.decode(String.self); b=try c.decode(String.self)
      _=try c.decode(Int.self)
      guard c.isAtEnd else { throw Failure.invalid }
    }
  }
  let bigrams: [Pair]
}
private struct S86FictionWitnessHeader: Decodable {
  let unigrams: [String:Int]
  let bigrams: [String:Int]
  let trigrams: [String:Int]
}

@MainActor func s86CheckObservedScores(localData:Data,fictionData:Data,
  local:YukibaS1CountModel,fiction:YukibaS7FictionModel,
  packedLocal:YukibaS86CompactGlyphModel,packedFiction:YukibaS86CompactGlyphModel
)->[String:Int]? {
  guard let l=try? JSONDecoder().decode(S86LocalWitnessHeader.self,from:localData),
    let f=try? JSONDecoder().decode(S86FictionWitnessHeader.self,from:fictionData),
    l.bigrams.count==packedLocal.knownPairCount,
    f.unigrams.count==packedFiction.knownWordCount,
    f.bigrams.count==packedFiction.knownPairCount,
    f.trigrams.count==packedFiction.knownTrigramCount else { return nil }
  var stats=[String:Int]()
  func same(_ a:Double,_ b:Double,_ key:String)->Bool {
    guard a.isFinite,b.isFinite,a.bitPattern==b.bitPattern else { return false }
    stats[key,default:0]+=1
    return true
  }
  for p in l.bigrams {
    guard same(local.signedDelta(previous:p.a,current:p.b),
      packedLocal.signedDelta(previous:p.a,current:p.b),"local_observed_pair") else { return nil }
  }
  let chars=f.unigrams.keys.sorted()
  guard !chars.isEmpty else { return nil }
  for (i,key) in f.bigrams.keys.sorted().enumerated() {
    let p=key.unicodeScalars.map(String.init)
    guard p.count==2,
      same(fiction.gain(older:nil,previous:p[0],current:p[1]),
        packedFiction.gain(older:nil,previous:p[0],current:p[1]),"fiction_observed_pair"),
      fiction.supportsTrigramContext(older:p[0],previous:p[1]) ==
        packedFiction.supportsTrigramContext(older:p[0],previous:p[1]) else { return nil }
    let probe=chars[i % chars.count]
    guard same(fiction.gain(older:p[0],previous:p[1],current:probe),
      packedFiction.gain(older:p[0],previous:p[1],current:probe),"fiction_context_probe")
    else { return nil }
  }
  for key in f.trigrams.keys {
    let p=key.unicodeScalars.map(String.init)
    guard p.count==3,
      same(fiction.gain(older:p[0],previous:p[1],current:p[2]),
        packedFiction.gain(older:p[0],previous:p[1],current:p[2]),"fiction_observed_triple")
    else { return nil }
  }
  return stats
}
