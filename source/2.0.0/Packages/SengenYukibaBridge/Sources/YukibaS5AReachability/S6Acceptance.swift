// SPDX-License-Identifier: MulanPSL-2.0
// Reproducible offline acceptance. Fixed public lexical examples and synthetic counts.
import Darwin
import Dispatch
import Foundation
import SengenPlatformContract

func check(_ condition: Bool) throws {
  guard condition else { throw Failure.invalid }
}

@MainActor func runS6Acceptance(_ args: [String]) throws {
  if args.first == "--s62-real" || args.first == "--s62-ablate" {
    try runS62Acceptance(args)
    return
  }
  if args.first == "--s6-ablate" {
    guard args.count == 2 else { throw Failure.invalid }
    try runAblation(args[1])
    return
  }
  guard args.count == 3 else { throw Failure.invalid }
  let source = try args.dropFirst().map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
  try check(source.map(hash) == [
    "5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a",
    "2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910"
  ])
  let probe = try Probe(factory: source[0], moe: source[1])
  let targets = ["行", "重", "長", "好", "還", "測試", "工作", "臺灣", "學生", "人民", "大學", "這碗湯"]
  var stats = ["lattices":0, "reachable":0, "absent":0, "r0_boundary_rejections":0,
               "r1_rejections":0, "multiple_retained_readings":0, "segmentation_pairs":0,
               "zero_weight_equal":0, "manual_protected":0, "missing_target_rejected":0,
               "missing_edges_rejected":0, "over_budget_rejected":0, "nonzero_segmentation_pairs":0]
  let model = YukibaS6GlyphCounts.count(Array(repeating: "測試工作臺灣學生人民大學", count: 32))!.model()!
  let zero = YukibaS6Decoder(model: model)!
  let weighted = YukibaS6Decoder(model: model, weight: 1)!
  for target in targets {
    var readings = probe.readings(target)
    if let composed = probe.wordWitness(target), !readings.contains(composed) { readings.append(composed) }
    var retained = 0
    for keys in readings {
      let raw = try probe.graph(keys, homaCheck: true)
      guard let input = YukibaReadingInput(generation: 0, syllables: keys) else {
        stats["r0_boundary_rejections", default:0] += 1
        continue
      }
      guard let lattice = probe.bridge.snapshot(for: input) else {
        stats["r1_rejections", default:0] += 1
        continue
      }
      stats["lattices", default:0] += 1
      let edges = lattice.edges.map { Edge(start: $0.start, end: $0.end, text: $0.text) }
      let expected = reachable(target, count: keys.count, edges: edges)
      try check(YukibaS6Projection.reachable(target, on: lattice) == expected)
      if expected {
        try check(reachable(target, count: keys.count, edges: raw))
        retained += 1
      }
      stats[expected ? "reachable" : "absent", default:0] += 1
      try check(zero.decode(lattice) == YukibaR2Decoder().decode(lattice))
      stats["zero_weight_equal", default:0] += 1
      let empty = YukibaCandidateLattice(input: input, edges: [])!
      try check(YukibaS6Projection.reachable(target, on: empty) == false && zero.decode(empty) == nil)
      stats["missing_edges_rejected", default:0] += 1
      try check(YukibaS6Projection.reachable(String(repeating: "甲", count: 1025), on: lattice) == nil)
      stats["over_budget_rejected", default:0] += 1
      let impossible = String(repeating: "甲", count: 1024)
      try check(YukibaS6Projection.reachable(impossible, on: lattice) == false)
      stats["missing_target_rejected", default:0] += 1
      let manual = YukibaReadingInput(generation: 0, syllables: keys, containsManualSelection: true)!
      let locked = YukibaCandidateLattice(input: manual, edges: lattice.edges)!
      try check(weighted.decode(locked) == nil && YukibaS6Projection.reachable(target, on: locked) == nil)
      stats["manual_protected", default:0] += 1
      // Compare existing one-edge and split paths for the exact same spelling and reading.
      if keys.count > 1, let whole = lattice.edges.first(where: {
        $0.start == 0 && $0.end == keys.count && $0.text == target
      }) {
        func split(_ start: Int, _ remaining: Substring) -> [YukibaCandidateEdge]? {
          if start == keys.count { return remaining.isEmpty ? [] : nil }
          for edge in lattice.edges where edge.start == start && edge.id != whole.id && remaining.hasPrefix(edge.text) {
            if let tail = split(edge.end, remaining.dropFirst(edge.text.count)) {
              return [edge] + tail
            }
          }
          return nil
        }
        if let parts = split(0, target[...]) {
          let a = weighted.analyze(YukibaCandidateLattice(input: input, edges: [whole])!)!
          let b = weighted.analyze(YukibaCandidateLattice(input: input, edges: parts)!)!
          try check(a.path.text == b.path.text && abs(a.glyphGain - b.glyphGain) < 1e-10)
          stats["segmentation_pairs", default:0] += 1
          if abs(a.glyphGain) > 1e-10 { stats["nonzero_segmentation_pairs", default:0] += 1 }
        }
      }
    }
    if retained > 1 { stats["multiple_retained_readings", default:0] += 1 }
  }
  try check(stats["multiple_retained_readings", default:0] > 0 && stats["nonzero_segmentation_pairs", default:0] > 0)
  try emit(["stats":stats, "source_sha256":source.map(hash), "targets":targets.count,
            "homa_graph_checks":probe.homaGraphsChecked])
}

func emit(_ result: [String: Any]) throws {
  print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
}

private func runAblation(_ variant: String) throws {
  try check(["R2","S1","S6"].contains(variant))
  let rows = Array(repeating: ["這","碗","湯"], count: 64)
    + Array(repeating: ["那","晚","活動"], count: 64)
  let s1: YukibaS1Decoder?
  if variant == "S1" {
    var uni = [String:Int](), bi = [YukibaS1WordPair:Int]()
    for row in rows {
      for word in row { uni[word, default:0] += 1 }
      for (a,b) in zip(row,row.dropFirst()) { bi[.init(previous:a,current:b), default:0] += 1 }
    }
    s1 = YukibaS1Decoder(languageModel: YukibaS1CountModel(unigramCounts: uni, bigramCounts: bi)!,
                          weights: YukibaS1Weights(syntax: 0, semantic: 0)!)!
  } else {
    s1 = nil
  }
  let s6 = variant == "S6"
    ? YukibaS6Decoder(model: YukibaS6GlyphCounts.count(rows.map { $0.joined() })!.model()!, weight: 1)
    : nil
  let fixtures = s6OriginalFixtures()
  func run(_ lattice: YukibaCandidateLattice) -> (YukibaDecodedPath?, Int, Int) {
    switch variant {
    case "S1":
      let result = s1!.analyze(lattice)
      return (result?.path,result?.trace.maximumBoundaryStates ?? 0,result?.trace.transitionsEvaluated ?? 0)
    case "S6":
      let result = s6!.analyze(lattice)
      return (result?.path,result?.maximumBoundaryStates ?? 0,result?.transitions ?? 0)
    default:
      let result = YukibaR2Decoder().decode(lattice)
      var reached: Set<Int> = [0]
      var transitions = 0
      for start in lattice.input.syllables.indices where reached.contains(start) {
        for edge in lattice.edges where edge.start == start {
          reached.insert(edge.end)
          transitions += 1
        }
      }
      return (result,1,transitions)
    }
  }
  var correct = 0, improved = 0, regressed = 0, states = 0, transitions = 0
  for (lattice,gold) in fixtures {
    let (result,boundary,steps) = run(lattice)
    try check(result?.isComplete(on:lattice) == true)
    let baseline = YukibaR2Decoder().decode(lattice)?.text == gold
    let hit = result?.text == gold
    correct += hit ? 1 : 0
    improved += hit && !baseline ? 1 : 0
    regressed += baseline && !hit ? 1 : 0
    states = max(states,boundary)
    transitions = max(transitions,steps)
  }
  let decoder: any YukibaDecoding
  switch variant {
  case "S1": decoder = s1!
  case "S6": decoder = s6!
  default: decoder = YukibaR2Decoder()
  }
  var times = [Double]()
  var checksum = 0
  for rep in 0..<550 {
    for (lattice,_) in fixtures {
      let start = DispatchTime.now().uptimeNanoseconds
      let result = decoder.decode(lattice)
      let elapsed = DispatchTime.now().uptimeNanoseconds - start
      checksum += result?.edgeIDs.count ?? 0
      if rep >= 50 { times.append(Double(elapsed)/1000) }
    }
  }
  times.sort()
  func percentile(_ p: Double) -> Double { times[Int(Double(times.count-1)*p)] }
  var usage = rusage()
  getrusage(RUSAGE_SELF,&usage)
  try emit(["variant":variant,"cases":fixtures.count,"correct":correct,"improved_vs_r2":improved,
            "regressed_vs_r2":regressed,"max_states":states,"max_transitions":transitions,
            "samples":times.count,"warmup":300,"checksum":checksum,"rss_bytes":usage.ru_maxrss,
            "p50_us":percentile(0.50),"p95_us":percentile(0.95),"p99_us":percentile(0.99)])
}

func s6OriginalFixtures() -> [(YukibaCandidateLattice, String)] {
  // Same source glyphs for both models. Expectations include deliberately
  // counter-distribution cases to expose risk rather than measure language quality.
  let cases = [
    ("這","湯","這碗湯",true,false), ("這","湯","這晚湯",true,false),
    ("那","活動","那晚活動",false,false), ("那","活動","那碗活動",false,false),
    ("這","湯","這碗湯",true,true), ("那","活動","那晚活動",false,true)
  ]
  return cases.map { prefix, suffix, gold, favorsWrong, joined in
    let keys = [prefix == "這" ? "ㄓㄜˋ" : "ㄋㄚˋ", "ㄨㄢˇ"] + (suffix == "湯" ? ["ㄊㄤ"] : ["ㄏㄨㄛˊ","ㄉㄨㄥˋ"])
    let input = YukibaReadingInput(generation: 0, syllables: keys)!
    func edge(_ id: String, _ start: Int, _ end: Int, _ word: String, _ score: Double) -> YukibaCandidateEdge {
      YukibaCandidateEdge(id:id,start:start,end:end,syllables:Array(keys[start..<end]),
                          text:word,lexicalScore:score,origin:.factory)!
    }
    let heads = joined ? [edge("b",0,2,prefix+"碗",favorsWrong ? -0.2 : 0),
                          edge("w",0,2,prefix+"晚",favorsWrong ? 0 : -0.2)]
      : [edge("a",0,1,prefix,0),edge("b",1,2,"碗",favorsWrong ? -0.2 : 0),
         edge("w",1,2,"晚",favorsWrong ? 0 : -0.2)]
    return (YukibaCandidateLattice(input:input,edges:heads+[edge("z",2,keys.count,suffix,0)])!,gold)
  }
}
