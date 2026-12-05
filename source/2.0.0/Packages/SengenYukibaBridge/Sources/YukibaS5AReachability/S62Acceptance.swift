// SPDX-License-Identifier: MulanPSL-2.0
// Offline fixtures and aggregate-only factory replay.
import Darwin
import Dispatch
import Foundation
import SengenPlatformContract

private struct Comparison {
  let path: YukibaDecodedPath?
  let states: Int
  let transitions: Int
  var reason: String? = nil
}

private struct Models {
  let word: YukibaS1CountModel?
  let glyph: YukibaS1CountModel?

  init(wordEnabled: Bool, glyphEnabled: Bool) {
    let rows = Array(repeating: ["這","碗","湯"], count: 64)
      + Array(repeating: ["那","晚","活動"], count: 64)
    var uni = [String:Int](), bi = [YukibaS1WordPair:Int]()
    if wordEnabled {
      for row in rows {
        for token in row { uni[token, default: 0] += 1 }
        for (a,b) in zip(row, row.dropFirst()) { bi[.init(previous: a, current: b), default: 0] += 1 }
      }
    }
    word = wordEnabled ? YukibaS1CountModel(unigramCounts: uni, bigramCounts: bi)! : nil
    glyph = glyphEnabled ? YukibaS6GlyphCounts.count(rows.map { $0.joined() })!.model()! : nil
  }
}

private func graph(_ keys: [String], _ parts: [(Int, Int, String, Double, YukibaLexiconOrigin)]) -> YukibaCandidateLattice {
  let input = YukibaReadingInput(generation: 0, syllables: keys)!
  return YukibaCandidateLattice(input: input, edges: parts.enumerated().map { index, part in
    YukibaCandidateEdge(id: String(index), start: part.0, end: part.1, syllables: Array(keys[part.0..<part.1]),
                       text: part.2, lexicalScore: part.3, origin: part.4)!
  })!
}

private func independentFixtures() -> [(YukibaCandidateLattice, String)] {
  // No complete surface below appears in the corpus. Refuse the assumption
  // that a missing bigram licenses an edit or agreement makes an edit correct.
  let keys = ["ㄨㄛˇ","ㄓㄜˋ","ㄨㄢˇ","ㄈㄢˋ"]
  func choice(_ prefix: String, _ loss: Double, _ origin: YukibaLexiconOrigin = .factory) -> YukibaCandidateLattice {
    graph(keys, [(0,1,"我",0,.factory),(1,2,prefix,0,.factory),
                 (2,3,"晚",0,.factory),(2,3,"碗",-loss,origin),(3,4,"飯",0,.factory)])
  }
  let segmented = graph(["ㄓㄜˋ","ㄨㄢˇ","ㄈㄢˋ"], [
    (0,2,"這碗",0,.factory),(0,1,"這",0,.factory),(1,2,"碗",-0.1,.factory),(2,3,"飯",0,.factory)
  ])
  return [(choice("這",0.1),"我這碗飯"), (choice("這",0.1),"我這晚飯"),
          (choice("這",0.9),"我這碗飯"), (choice("某",0.1),"我某晚飯"),
          (choice("這",0.1,.userDictionary),"我這晚飯"), (segmented,"這碗飯")]
}

private func largeGraph() -> YukibaCandidateLattice {
  var parts = [(Int,Int,String,Double,YukibaLexiconOrigin)]()
  for start in 0..<16 {
    for alternative in 0..<12 {
      let base = alternative == 0
      let competing = alternative == 1 && !start.isMultiple(of: 2)
      let word = base ? (start.isMultiple(of: 2) ? "這" : "晚")
        : competing ? "碗" : String(Unicode.Scalar(0x4E10 + alternative)!)
      parts.append((start,start+1,word,base ? 0 : competing ? -0.025 : -5,.factory))
    }
    if start < 15 { parts.append((start,start+2,"這碗",-8,.factory)) }
    if start <= 6 { parts.append((start,start+10,String(repeating: "甲", count: 10),-20,.factory)) }
  }
  for start in 0..<14 {
    for value in ["這晚湯","這碗湯","那晚湯"] {
      parts.append((start,start+3,value,-10,.factory))
    }
  }
  return graph(Array(repeating: ["ㄓㄜˋ","ㄨㄢˇ"], count: 8).flatMap { $0 }, parts)
}

@MainActor func runS62Acceptance(_ args: [String]) throws {
  if args.first == "--s62-ablate" {
    guard args.count == 2 else { throw Failure.invalid }
    try ablate(args[1])
    return
  }
  guard args.count == 3 else { throw Failure.invalid }
  let source = try args.dropFirst().map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
  let pins = ["5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a",
              "2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910"]
  try check(source.map(hash) == pins)
  let probe = try Probe(factory: source[0], moe: source[1])
  let models = Models(wordEnabled: true, glyphEnabled: true)
  let decoder = YukibaS62Decoder(word: models.word, glyph: models.glyph, enabled: true)!
  let word = YukibaS1Decoder(languageModel: models.word, weights: YukibaS1Weights()!)!
  let glyph = YukibaS6Decoder(model: models.glyph, weight: 1)!
  var counts = [String:Int]()
  var largest = 0
  let targets = ["行","重","長","好","還","測試","工作","臺灣","學生","人民","大學","這碗湯",
                 "臺灣大學學生工作測試","這碗湯這碗湯這碗湯這碗湯這碗湯"]
  for target in targets {
    var routes = probe.readings(target)
    if let witness = probe.wordWitness(target), !routes.contains(witness) { routes.append(witness) }
    for keys in routes {
      let raw = try probe.graph(keys, homaCheck: true)
      guard let input = YukibaReadingInput(generation: 0, syllables: keys),
            let lattice = probe.bridge.snapshot(for: input) else {
        counts["bridge_rejected", default: 0] += 1
        continue
      }
      guard let base = YukibaR2Decoder().decode(lattice), let decision = decoder.analyze(lattice)
      else { throw Failure.invalid }
      let edges = lattice.edges.map { Edge(start:$0.start,end:$0.end,text:$0.text) }
      try check(YukibaS6Projection.reachable(target, on: lattice) == reachable(target, count: keys.count, edges: edges))
      try check(reachable(decision.path.text, count: keys.count, edges: raw) && decision.path.isComplete(on: lattice))
      largest = max(largest, lattice.edges.count)
      counts["lattices", default: 0] += 1
      counts[decision.reason.rawValue, default: 0] += 1
      if lattice.edges.contains(where: { $0.origin == .legacyMerged }) {
        try check(decision.reason == .protectedSource && decision.path == base)
        counts["legacy_lattices", default: 0] += 1
      }
      // Whole-lattice effects from single models, with original origins intact.
      if let w = word.decode(lattice), let g = glyph.decode(lattice) {
        if w.text != base.text { counts["word_would_change", default: 0] += 1 }
        if g.text != base.text { counts["glyph_would_change", default: 0] += 1 }
        if w.edgeIDs == g.edgeIDs && w.text != base.text { counts["agree_on_changed_path", default: 0] += 1 }
        if w.text == g.text && w.edgeIDs != g.edgeIDs { counts["same_surface_different_paths", default: 0] += 1 }
      }
      let manual = YukibaReadingInput(generation: 0, syllables: keys, containsManualSelection: true)!
      try check(decoder.decode(YukibaCandidateLattice(input: manual, edges: lattice.edges)!) == nil)
      counts["manual_refused", default: 0] += 1
      // Add no user data. Overlay explicit personal provenance on one existing edge.
      let overlay = lattice.edges.enumerated().map { i, e in
        YukibaCandidateEdge(id:e.id,start:e.start,end:e.end,syllables:e.syllables,text:e.text,
                            lexicalScore:e.lexicalScore,origin:i == 0 ? .userDictionary : e.origin)!
      }
      let marked = YukibaCandidateLattice(input: input, edges: overlay)!
      try check(decoder.analyze(marked)?.reason == .protectedSource && decoder.decode(marked) == base)
      counts["explicit_user_overlay", default: 0] += 1
    }
  }
  try check(counts["lattices", default: 0] >= 24)
  try emit(["counts": counts, "largest_edges": largest, "homa_graph_checks": probe.homaGraphsChecked, "source_sha256": pins])
}

private func baselineWork(_ lattice: YukibaCandidateLattice) -> Int {
  var reached: Set<Int> = [0]
  var visits = 0
  for start in lattice.input.syllables.indices where reached.contains(start) {
    for edge in lattice.edges where edge.start == start { reached.insert(edge.end); visits += 1 }
  }
  return visits
}

private func ablate(_ variant: String) throws {
  try check(["R2","S1","S6","S62"].contains(variant))
  let models = Models(wordEnabled: variant == "S1" || variant == "S62", glyphEnabled: variant == "S6" || variant == "S62")
  let word = models.word.map { YukibaS1Decoder(languageModel: $0, weights: YukibaS1Weights()!)! }
  let glyph = models.glyph.map { YukibaS6Decoder(model: $0, weight: 1)! }
  let consensus = variant == "S62" ? YukibaS62Decoder(word: models.word, glyph: models.glyph, enabled: true) : nil
  let decoder: any YukibaDecoding
  switch variant {
  case "S1": decoder = word!
  case "S6": decoder = glyph!
  case "S62": decoder = consensus!
  default: decoder = YukibaR2Decoder()
  }
  func compare(_ lattice: YukibaCandidateLattice) -> Comparison {
    switch variant {
    case "S1":
      let d = word!.analyze(lattice)
      return Comparison(path:d?.path,states:d?.trace.maximumBoundaryStates ?? 0,transitions:d?.trace.transitionsEvaluated ?? 0)
    case "S6":
      let d = glyph!.analyze(lattice)
      return Comparison(path:d?.path,states:d?.maximumBoundaryStates ?? 0,transitions:d?.transitions ?? 0)
    case "S62":
      let d = consensus!.analyze(lattice)
      return Comparison(path:d?.path,states:max(1,d?.maximumModelBoundaryStates ?? 0),
                        transitions:baselineWork(lattice)+(d?.modelTransitions ?? 0),reason:d?.reason.rawValue)
    default: return Comparison(path:decoder.decode(lattice), states:1, transitions:baselineWork(lattice))
    }
  }
  func evaluate(_ fixtures: [(YukibaCandidateLattice, String)]) throws -> [String: Any] {
    var counts = ["correct":0,"improved":0,"regressed":0,"preserved_surface":0,"preserved_path":0]
    var reasons = [String:Int]()
    var cases = [[String:Any]]()
    for (lattice, gold) in fixtures {
      let d = compare(lattice)
      let base = YukibaR2Decoder().decode(lattice)
      try check(d.path?.isComplete(on: lattice) == true)
      if d.path?.text == gold { counts["correct",default:0] += 1 }
      if d.path?.text == gold && base?.text != gold { counts["improved",default:0] += 1 }
      if d.path?.text != gold && base?.text == gold { counts["regressed",default:0] += 1 }
      if d.path?.text == base?.text { counts["preserved_surface",default:0] += 1 }
      if d.path?.edgeIDs == base?.edgeIDs { counts["preserved_path",default:0] += 1 }
      if let reason = d.reason { reasons[reason,default:0] += 1 }
      cases.append(["correct":d.path?.text == gold, "base_correct":base?.text == gold,
                    "same_surface":d.path?.text == base?.text, "same_path":d.path?.edgeIDs == base?.edgeIDs,
                    "reason":d.reason ?? "single_model"])
    }
    return ["cases": fixtures.count, "counts": counts, "reasons": reasons, "case_results": cases]
  }
  let large = largeGraph()
  try check(large.edges.count == 256 && large.input.syllables.count == 16)
  if let consensus {
    let edge = large.edges.first { $0.end - $0.start == 2 }!
    let overflow = YukibaCandidateEdge(id:"overflow",start:edge.start,end:edge.end,syllables:edge.syllables,
                                       text:edge.text,lexicalScore:edge.lexicalScore,origin:edge.origin)!
    try check(consensus.decode(YukibaCandidateLattice(input:large.input,edges:large.edges+[overflow])!) == nil)
  }
  let observed = compare(large)
  try check(observed.path?.isComplete(on: large) == true)
  var times = [Double]()
  var checksum = 0
  for index in 0..<330 {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = decoder.decode(large)
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    checksum += result?.edgeIDs.count ?? 0
    if index >= 30 { times.append(Double(elapsed)/1000) }
  }
  times.sort()
  func pct(_ p: Double) -> Double { times[Int(Double(times.count-1)*p)] }
  var usage = rusage()
  getrusage(RUSAGE_SELF, &usage)
  try emit(["variant":variant,"original":evaluate(s6OriginalFixtures()),"independent":evaluate(independentFixtures()),
            "total_edge_overflow_checked":consensus != nil,"large_edges":large.edges.count,"large_syllables":16,"max_states":observed.states,
            "transitions":observed.transitions,"large_reason":observed.reason ?? "single_model",
            "samples":times.count,"warmup":30,"checksum":checksum,"rss_bytes":usage.ru_maxrss,
            "p50_us":pct(0.50),"p95_us":pct(0.95),"p99_us":pct(0.99)])
}
