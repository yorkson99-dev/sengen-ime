// SPDX-License-Identifier: MulanPSL-2.0
// Offline fixed-source comparison. No personal source relabeling or live adoption.
import Foundation
import Dispatch
import Darwin
import SengenPlatformContract

private struct S7TrainText: Decodable {
  let text: String
}

func runS7CountCheck(_ args: [String]) throws {
  guard args.count == 4 else { throw Failure.invalid }
  let archive = URL(fileURLWithPath: args[1])
  let seal = try Data(contentsOf: archive.appendingPathComponent("SHA256.json"))
  try check(hash(seal) == "532805a3fc732bf2e4ae9f0098bd0328d20a00ac96c4243283c25cfdef1a30be")
  let name = "local-vocabulary.train.jsonl"
  let pins = try JSONDecoder().decode([String:String].self, from: seal)
  let train = try Data(contentsOf: archive.appendingPathComponent(name))
  try check(hash(train) == pins[name])
  let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
  try check(hash(data) == args[3])
  let json = JSONDecoder()
  let texts = try train.split(separator: 10).map { try json.decode(S7TrainText.self, from: Data($0)).text }
  guard let native = YukibaS6GlyphCounts.count(texts) else { throw Failure.invalid }
  try check(YukibaS7GlyphArtifact.matches(data, native: native, records: texts.count))
  try emit(["records":texts.count, "scalars":native.scalarCount,
            "han":native.unigrams.values.reduce(0,+), "unigrams":native.unigrams.count,
            "bigrams":native.bigrams.count, "exact_all_counts":true,
            "train_sha256":hash(train), "model_sha256":hash(data)])
}

@MainActor func runS7Acceptance(_ args: [String]) throws {
  guard args.count == 5 else { throw Failure.invalid }
  let factory = try Data(contentsOf: URL(fileURLWithPath: args[1]))
  let moe = try Data(contentsOf: URL(fileURLWithPath: args[2]))
  try check(hash(factory) == "5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a")
  try check(hash(moe) == "2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910")
  let url = URL(fileURLWithPath: args[3]).standardizedFileURL
  try check(url.resolvingSymlinksInPath().path == url.path)
  let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
  try check(((attrs[.size] as? NSNumber)?.intValue ?? Int.max) <= 16 * 1024 * 1024)
  let start = DispatchTime.now().uptimeNanoseconds
  let data = try Data(contentsOf: url)
  try check(hash(data) == args[4])
  guard let model = YukibaS7GlyphArtifact.decode(data),
    let decoder = YukibaS6Decoder(model: model, weight: 1) else { throw Failure.invalid }
  let loadMicros = Double(DispatchTime.now().uptimeNanoseconds-start)/1000
  let probe = try Probe(factory: factory, moe: moe)
  let targets = ["行","重","長","好","還","測試","工作","臺灣","學生","人民","大學","這碗湯","臺灣學生","人民大學"]
  var lattices = [YukibaCandidateLattice]()
  var stats = [String:Int]()
  for target in targets {
    var readings = probe.readings(target)
    if let k = probe.wordWitness(target), !readings.contains(k) { readings.append(k) }
    for keys in readings {
      _ = try probe.graph(keys, homaCheck: true)
      guard let input = YukibaReadingInput(generation: 0, syllables: keys),
        let lattice = probe.bridge.snapshot(for: input) else {
        stats["rejected",default:0] += 1; continue
      }
      guard let base = YukibaR2Decoder().decode(lattice) else {
        stats["no_baseline",default:0] += 1; continue
      }
      try check(base.isComplete(on:lattice))
      stats["r2_complete",default:0] += 1
      stats["r2_max_states"] = 1
      var positions: Set<Int> = [0]
      var transitions = 0
      for i in keys.indices where positions.contains(i) {
        for edge in lattice.edges where edge.start == i {
          positions.insert(edge.end)
          transitions += 1
        }
      }
      stats["r2_max_transitions"] = max(stats["r2_max_transitions", default:0],transitions)
      lattices.append(lattice)
      for edge in lattice.edges { stats["origin_"+edge.origin.rawValue,default:0] += 1 }
      if YukibaS6Projection.reachable(target,on:lattice) == true { stats["target_reachable",default:0] += 1 }
      if let a = decoder.analyze(lattice) {
        try check(a.path.isComplete(on:lattice))
        stats["s6_complete",default:0] += 1
        if a.path.edgeIDs != base.edgeIDs { stats["edge_path_changed",default:0] += 1 }
        stats[a.path.text == base.text ? "unchanged" : "changed",default:0] += 1
        stats["max_states"] = max(stats["max_states",default:0],a.maximumBoundaryStates)
        stats["max_transitions"] = max(stats["max_transitions",default:0],a.transitions)
      } else { stats["unavailable",default:0] += 1 }
      let manual = YukibaReadingInput(generation:0,syllables:keys,containsManualSelection:true)!
      try check(decoder.decode(YukibaCandidateLattice(input:manual,edges:lattice.edges)!) == nil)
      try check(YukibaR2Decoder().decode(YukibaCandidateLattice(input:manual,edges:lattice.edges)!) == nil)
      stats["manual_abstained",default:0] += 1
    }
  }
  try check(!lattices.isEmpty)
  var timings = [String:[Double]]()
  for (name,d) in [("R2",YukibaR2Decoder() as any YukibaDecoding),("S6",decoder as any YukibaDecoding)] {
    var samples = [Double]()
    for rep in 0..<110 {
      for lattice in lattices {
        let t = DispatchTime.now().uptimeNanoseconds
        let path = d.decode(lattice)
        let elapsed = DispatchTime.now().uptimeNanoseconds-t
        try check(path?.isComplete(on:lattice) == true)
        if rep >= 10 { samples.append(Double(elapsed)/1000) }
      }
    }
    samples.sort()
    timings[name] = [0.5,0.95,0.99].map { samples[Int(Double(samples.count-1)*$0)] }
  }
  var usage = rusage()
  getrusage(RUSAGE_SELF,&usage)
  try emit(["scope":"fixed_public_diagnostic_not_independent_quality",
    "model_sha256":args[4],"model_load_us":loadMicros,"lattices":lattices.count,
    "stats":stats,"p50_p95_p99_us":timings,"rss_bytes":usage.ru_maxrss,
    "source_policy":"legacyMerged unchanged; no production provenance attestation",
    "s1":"NOT_RUN_NO_ADMITTED_WORD_MODEL","s6_2":"NOT_RUN_NO_ADMITTED_WORD_MODEL",
    "factory_sha256":hash(factory),"moe_sha256":hash(moe),
    "timed_samples_per_model":100*lattices.count,"warmup_per_model":10*lattices.count])
}
