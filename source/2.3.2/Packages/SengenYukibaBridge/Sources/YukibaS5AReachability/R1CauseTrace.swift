// SPDX-License-Identifier: MulanPSL-2.0
// Offline observation only. No production R1, Homa, Bridge or App changes.
import Darwin
import Dispatch
import Foundation
import SengenComposition
import LexiconAssembly
import YukibaEngine

struct CauseSpan {
  let start: Int, end: Int
  let keys: [String]
  let supplied: [YukibaLexicalHit]
  let ranked: [YukibaLexicalHit]
  let accumulated: Int
}
struct CauseObservation {
  let lattice: YukibaCandidateLattice?
  let reason: String
  let spans: [CauseSpan]
}

// Observer uses the REAL R1 builder. Ranking below only explains its result;
// every successful result is checked against the selected public edges.
func observeR1(_ keys: [String], manual: Bool = false,
               lookup: (Int, Int, [String]) -> [YukibaLexicalHit]) throws -> CauseObservation {
  guard let input = YukibaReadingInput(generation: 0, syllables: keys, containsManualSelection: manual) else {
    return CauseObservation(lattice: nil, reason: "INPUT_PHONETIC_CONTRACT_REJECTED", spans: [])
  }
  var spans = [CauseSpan](), accumulated = 0
  let lattice = YukibaR1LatticeBuilder.build(input: input) { start, end, reading in
    let hits = lookup(start, end, reading)
    let sorted = hits.enumerated().filter { $0.element.syllables == reading && $0.element.score.isFinite }
      .sorted { $0.element.score == $1.element.score ? $0.offset < $1.offset : $0.element.score > $1.element.score }
    var seen = Set<String>()
    let ranked = sorted.compactMap { seen.insert($0.element.text).inserted ? $0.element : nil }
    accumulated += min(ranked.count, YukibaR1LatticeBuilder.maximumPerSpan)
    spans.append(CauseSpan(start: start, end: end, keys: reading, supplied: hits, ranked: ranked, accumulated: accumulated))
    return hits
  }
  let reason: String
  if keys.isEmpty { reason = "INPUT_EMPTY" }
  else if keys.count > YukibaR1LatticeBuilder.maximumInputSyllables { reason = "INPUT_SYLLABLE_LIMIT" }
  else if let last = spans.last, last.accumulated > YukibaR1LatticeBuilder.maximumTotalEdges { reason = "R1_TOTAL_EDGE_LIMIT" }
  else if lattice == nil { throw Failure.invalid } // Never invent an unexplained reason.
  else { reason = "ACCEPTED" }
  if let lattice {
    let expected = spans.flatMap { span in
      span.ranked.prefix(YukibaR1LatticeBuilder.maximumPerSpan).enumerated().map { index, hit in
        YukibaCandidateEdge(id: "r1:\(span.start):\(span.end):\(index)", start: span.start, end: span.end,
                            syllables: hit.syllables, text: hit.text, lexicalScore: hit.score, origin: hit.origin)!
      }
    }
    guard lattice.edges == expected else { throw Failure.invalid }
  }
  return CauseObservation(lattice: lattice, reason: reason, spans: spans)
}

@MainActor func causeHits(_ probe: Probe, _ keys: [String]) -> [YukibaLexicalHit] {
  let moe = SengenMoeLexicon.unigrams(readings: keys)
  return probe.query(keys).compactMap { gram in
    guard gram.keyArray == keys && gram.probability.isFinite else { return nil }
    let isMoe = moe.contains { $0.keyArray == keys && $0.current == gram.current && $0.probability == gram.probability }
    return YukibaLexicalHit(text: gram.current, syllables: gram.keyArray, score: gram.probability,
                            origin: isMoe ? .moeConcised : .legacyMerged)
  }
}

// Identify every raw edge which can participate in a complete target path,
// independently of lexical scores. A substring alone is not a valid witness.
func targetSupport(_ text: String, count: Int, edges: [Edge]) -> Set<String> {
  let chars = Array(text)
  var forward = Array(repeating: Set<Int>(), count: count + 1), back = forward
  forward[0].insert(0); back[count].insert(chars.count)
  for i in 0..<count {
    for offset in forward[i] {
      for edge in edges where edge.start == i {
        let w = Array(edge.text), stop = offset + w.count
        if stop <= chars.count && chars[offset..<stop].elementsEqual(w) { forward[edge.end].insert(stop) }
      }
    }
  }
  for i in (0..<count).reversed() {
    for edge in edges where edge.start == i {
      let w = Array(edge.text)
      for stop in back[edge.end] where stop >= w.count {
        let start = stop - w.count
        if chars[start..<stop].elementsEqual(w) { back[i].insert(start) }
      }
    }
  }
  var result = Set<String>()
  for edge in edges {
    let w = Array(edge.text)
    for offset in forward[edge.start] {
      let stop = offset + w.count
      if stop <= chars.count && back[edge.end].contains(stop) && chars[offset..<stop].elementsEqual(w) {
        result.insert("\(edge.start):\(edge.end):\(edge.text)")
      }
    }
  }
  return result
}

// Inspect only existing raw dictionary/MOE keys, bypassing Probe's symbol-key
// cache for this alternate witness. Never transliterate or add a candidate.
@MainActor func existingPhoneticWitness(_ text: String, probe: Probe,
                                      originalKeys: [String: [[String]]]) -> [String]? {
  let chars = Array(text), n = chars.count
  var paths = Array<[String]?>(repeating:nil,count:n+1); paths[n] = []
  for start in (0..<n).reversed() {
    for end in stride(from:min(n,start+10),through:start+1,by:-1) {
      guard let tail = paths[end] else { continue }
      let word = String(chars[start..<end])
      var routes = originalKeys[word] ?? []
      routes += (probe.trie.reverseLookup(for:word) ?? []).map { $0.components(separatedBy:"-") }
      routes += SengenMoeLexicon.readings(for:word)
      routes.sort { $0.joined(separator:"-") < $1.joined(separator:"-") }
      guard let route = routes.first(where: { keys in
        YukibaReadingInput(generation:0,syllables:keys) != nil &&
          probe.query(keys).contains { $0.current == word && $0.keyArray == keys }
      }) else { continue }
      paths[start] = route + tail; break
    }
  }
  return paths[0]
}

@MainActor func causeSelfTest() throws {
  let key = ["ㄐㄧㄚˇ"]
  func hit(_ text: String, _ score: Double, _ origin: YukibaLexiconOrigin = .legacyMerged) -> YukibaLexicalHit {
    YukibaLexicalHit(text: text, syllables: key, score: score, origin: origin)!
  }
  let hits = (0..<13).map { hit("合成\($0)", Double(-$0)) }
  let first = try observeR1(key) { _,_,_ in hits }
  precondition(first.reason == "ACCEPTED" && first.lattice!.edges.count == 12)
  precondition(first.lattice!.edges.first!.text == "合成0" && !first.lattice!.edges.contains { $0.text == "合成12" })
  let again = try observeR1(key) { _,_,_ in hits }; precondition(first.lattice == again.lattice)
  let ties = try observeR1(key) { _,_,_ in [hit("甲", -1), hit("乙", -1), hit("甲", -2)] }
  precondition(ties.lattice!.edges.map(\.text) == ["甲", "乙"])
  let invalid = try observeR1(["_punctuation_"]) { _,_,_ in preconditionFailure("must not query") }
  precondition(invalid.reason == "INPUT_PHONETIC_CONTRACT_REJECTED")
  let long = try observeR1(Array(repeating: key[0], count: 17)) { _,_,_ in preconditionFailure("must not query") }
  precondition(long.reason == "INPUT_SYLLABLE_LIMIT")
  let overflow = try observeR1(Array(repeating: key[0], count: 16)) { _,_,keys in
    (0..<12).map { YukibaLexicalHit(text: "合成\($0)", syllables: keys, score: Double(-$0), origin: .legacyMerged)! }
  }
  precondition(overflow.reason == "R1_TOTAL_EDGE_LIMIT" && overflow.lattice == nil && overflow.spans.last!.accumulated > 256)
  let manual = try observeR1(key, manual: true) { _,_,_ in hits }
  precondition(YukibaR2Decoder().decode(manual.lattice!) == nil)
  let personal = Array(hits.prefix(12)) + [hit("人工必要合成", -20, .userDictionary)]
  let baseline = try observeR1(key) { _,_,_ in personal }
  precondition(!baseline.lattice!.edges.contains { $0.text == "人工必要合成" })
  // Existing isolated S0 protection safely REFUSES when all baseline slots are
  // mandatory. Do not solve this by dropping a fallback or expanding the cap.
  precondition(YukibaS0Retention.preview(reading: key, candidates: personal) == nil)
  let mixed = [Edge(start:0,end:1,text:"甲"), Edge(start:1,end:2,text:"乙"), Edge(start:0,end:2,text:"丙")]
  precondition(targetSupport("甲乙", count:2, edges:mixed) == Set(["0:1:甲", "1:2:乙"]))
  precondition(targetSupport("甲丁", count:2, edges:mixed).isEmpty)
  precondition(YukibaR1LatticeBuilder.maximumInputSyllables == 16 && YukibaR1LatticeBuilder.maximumSpan == 10 && YukibaR1LatticeBuilder.maximumPerSpan == 12 && YukibaR1LatticeBuilder.maximumTotalEdges == 256)
  let protectedPreview = YukibaS0Retention.preview(reading:key, candidates:[
    hit("甲",10),hit("希望",9),hit("工作",7),hit("比較",7),hit("碗",7),hit("人工必要合成",5,.userDictionary)
  ], maximumPerSpan:4)!
  precondition(protectedPreview.candidates.first!.text == "甲" && protectedPreview.candidates.contains { $0.text == "人工必要合成" })
  precondition(protectedPreview.candidates.count <= 4 && protectedPreview.userProtectedPromotions == 1)
  precondition(YukibaS0Retention.preview(reading:key,candidates:personal,containsManualSelection:true) == nil)
  print("S5C_R1_CAUSE_SELF_TEST_PASS=16 FAIL=0 SKIP=0")
}

@MainActor func runR1CauseTrace(_ args: [String]) throws {
  if args == ["--r1-cause-self-test"] { try causeSelfTest(); return }
  guard args.count == 6 && args[0] == "--r1-cause-trace" else { throw Failure.invalid }
  let urls = args.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL }
  for u in urls { guard u.resolvingSymlinksInPath().path == u.path else { throw Failure.outputUnsafe } }
  let parent = urls[4].deletingLastPathComponent()
  guard !FileManager.default.fileExists(atPath: urls[4].path),
    (try FileManager.default.attributesOfItem(atPath: parent.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700 else { throw Failure.outputUnsafe }
  var dir = parent
  while dir.path != "/" {
    guard !FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) else { throw Failure.outputUnsafe }
    dir.deleteLastPathComponent()
  }
  for u in urls[2...3] {
    guard (try FileManager.default.attributesOfItem(atPath:u.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600 else { throw Failure.outputUnsafe }
  }
  let data = try urls.prefix(4).map { try Data(contentsOf:$0) }
  guard data.map(hash) == ["5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a",
    "2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910",
    "72c92b7835976e6245f70d68b8a903fac9b41b280be1d430770e42b2ccfc3e44",
    "5b3904757277ce8b2771beb78083a867826911f07d347746f62cf87aa3cab341"] else { throw Failure.sourceChanged }
  func rows(_ raw: Data) throws -> [[String:Any]] {
    try raw.split(separator:10).map { guard let d = try JSONSerialization.jsonObject(with:Data($0)) as? [String:Any] else { throw Failure.invalid }; return d }
  }
  let decisions = try rows(data[2]), old = try rows(data[3])
  var selected = [(String,String,[String:Any])](), groups = [String:Int]()
  let oldIndex = Dictionary(uniqueKeysWithValues: old.map { ($0["surface"] as! String, $0) })
  for d in decisions {
    let group: String
    if d["action"] as? String == "REVIEW_R1_PATH_LOSS_FIRST" { group = "LOSS" }
    else if d["action"] as? String == "DIAGNOSE_R1_REJECTION_OR_RESOURCE_CAP" { group = "REJECTED" }
    else if d["path_removed_on_some_route"] as? Bool == true && d["r2_winner_on_some_route"] as? Bool == true { group = "RECOVERED_CONTROL" }
    else { continue }
    let word = d["surface"] as! String
    selected.append((word,group,oldIndex[word]!)); groups[group,default:0] += 1
  }
  guard groups == ["LOSS":12,"REJECTED":13,"RECOVERED_CONTROL":12] else { throw Failure.invalid }
  var wanted = Set(selected.map { $0.0 })
  for (word,group,_) in selected where group == "REJECTED" {
    let chars = Array(word)
    for i in chars.indices { for j in (i+1)...min(chars.count,i+10) { wanted.insert(String(chars[i..<j])) } }
  }
  let (_, factoryRoutes) = try factorySnapshot(data[0], wanted:wanted)
  let probe = try Probe(factory:data[0],moe:data[1])
  var result = [[String:Any]](), reasonCounts = [String:Int](), millis = [Double]()
  var topChecks = 0, comparisons = 0, protectedLost = 0, queried = 0
  var actualBridgeCalls = 0
  var originalFirstChecked = 0, originalFirstKept = 0, alternateCounts = [String:Int]()
  for (word,group,oldRow) in selected {
    var routes = probe.readings(word)
    for route in factoryRoutes[word] ?? [] where !routes.contains(route) {
      if YukibaReadingInput(generation:0,syllables:route) != nil && probe.query(route).contains(where: { $0.current == word && $0.keyArray == route }) { routes.append(route) }
    }
    routes.sort { $0.joined(separator:"-") < $1.joined(separator:"-") }
    if let route = probe.wordWitness(word), !routes.contains(route) { routes.append(route) }
    guard routes.count == oldRow["routes_tested"] as? Int else { throw Failure.invalid }
    var traced = [[String:Any]](), keptAny = false, lostAny = false, winnerAny = false, rejected = 0
    for keys in routes {
      let started = DispatchTime.now().uptimeNanoseconds
      let raw = try probe.graph(keys,homaCheck:true,evaluateWinner:true)
      let support = targetSupport(word,count:keys.count,edges:raw)
      let originalFirst = probe.lastHomaWinner
      let observation = try observeR1(keys) { _,_,reading in causeHits(probe, reading) }
      let snapshotInput = YukibaReadingInput(generation:0,syllables:keys)
      let snapshot = snapshotInput.flatMap { probe.bridge.snapshot(for:$0) }
      if snapshotInput != nil { actualBridgeCalls += 1 }
      guard snapshot == observation.lattice else { throw Failure.invalid }; comparisons += 1
      let repeatObservation = try observeR1(keys) { _,_,reading in causeHits(probe,reading) }
      guard repeatObservation.lattice == observation.lattice && repeatObservation.reason == observation.reason else { throw Failure.invalid }
      let kept = observation.lattice?.edges.map { Edge(start:$0.start,end:$0.end,text:$0.text) } ?? []
      let retained = observation.lattice != nil && reachable(word,count:keys.count,edges:kept)
      keptAny = keptAny || retained
      let lost = observation.lattice != nil && reachable(word,count:keys.count,edges:raw) && !retained
      lostAny = lostAny || lost
      if let lattice = observation.lattice { winnerAny = winnerAny || YukibaR2Decoder().decode(lattice)?.text == word } else { rejected += 1 }
      reasonCounts[observation.reason,default:0] += 1
      var invalidSyllables = [[String:Any]]()
      for (position,key) in keys.enumerated() where YukibaReadingInput(generation:0,syllables:[key]) == nil {
        var causes = [String]()
        if key.hasPrefix("_") { causes.append("SYMBOL_KEY_OUTSIDE_R0_PHONETIC_SCOPE") }
        if key.unicodeScalars.count > 12 { causes.append("SYLLABLE_SCALAR_LIMIT") }
        if causes.isEmpty { causes.append("OTHER_PHONETIC_CONTRACT_REJECTION") }
        invalidSyllables.append(["position":position,"reason_codes":causes])
      }
      var originalFirstPreserved: Any = NSNull()
      if observation.lattice != nil, let originalFirst {
        originalFirstChecked += 1
        let ok = reachable(originalFirst,count:keys.count,edges:kept)
        if ok { originalFirstKept += 1 }
        originalFirstPreserved = ok
      }
      var spans = [[String:Any]](), missingSupporting = 0
      for span in observation.spans {
        var supporting = [[String:Any]]()
        for (i,hit) in span.ranked.enumerated() where support.contains("\(span.start):\(span.end):\(hit.text)") {
          let retainedEdge = observation.lattice?.edges.first { $0.start == span.start && $0.end == span.end && $0.text == hit.text }
          let removed = i >= 12
          if removed { missingSupporting += 1 }
          if removed && hit.origin == .userDictionary { protectedLost += 1 }
          supporting.append(["text":hit.text,"keys":hit.syllables,"score":hit.score,"origin":hit.origin.rawValue,
                             "rank_one_based":i+1,"selected_edge_id":retainedEdge.map { $0.id as Any } ?? NSNull(),
                             "above_per_span_cap":removed,"exclusion_reason":removed ? "R1_PER_SPAN_TOP12" : "KEPT",
                             "explicit_user_origin":hit.origin == .userDictionary])
        }
        if observation.lattice != nil, let first = span.ranked.first {
          guard observation.lattice!.edges.first(where: { $0.start == span.start && $0.end == span.end })?.text == first.text else { throw Failure.invalid }; topChecks += 1
        }
        queried += 1
        spans.append(["start":span.start,"end":span.end,"keys":span.keys,"supplied_count":span.supplied.count,
                      "unique_ranked_count":span.ranked.count,"selected_count":min(12,span.ranked.count),
                      "accumulated_edges":span.accumulated,"target_supporting_edges":supporting,
                      "top_text":span.ranked.first.map { $0.text as Any } ?? NSNull(),
                      "source_hits":span.supplied.enumerated().map { i,hit -> [String:Any] in
                        ["text":hit.text,"keys":hit.syllables,"score":hit.score,"origin":hit.origin.rawValue,"supplier_index":i]
                      }])
      }
      traced.append(["keys":keys,"reason":observation.reason,"target_source_reachable":reachable(word,count:keys.count,edges:raw),
                     "target_retained":retained,"target_loss_on_accepted_lattice":lost,
                     "supporting_edges_above_per_span_cap":missingSupporting,"spans":spans,
                     "last_accumulated_edges":observation.spans.last?.accumulated ?? 0,
                     "invalid_syllables":invalidSyllables,"original_homa_first":originalFirst.map { $0 as Any } ?? NSNull(),
                     "original_homa_first_path_retained":originalFirstPreserved])
      millis.append(Double(DispatchTime.now().uptimeNanoseconds-started)/1e6)
    }
    guard keptAny == oldRow["r1_path_reachable"] as? Bool,
      lostAny == oldRow["path_removed_on_some_route"] as? Bool,
      winnerAny == oldRow["r2_winner_on_some_route"] as? Bool,
      rejected == oldRow["r1_rejected_routes"] as? Int else { throw Failure.invalid }
    var alternate: [String:Any] = ["status":"NOT_REQUESTED"]
    if group == "REJECTED" {
      if let keys = existingPhoneticWitness(word,probe:probe,originalKeys:factoryRoutes) {
        let raw = try probe.graph(keys,homaCheck:true,evaluateWinner:true)
        let observed = try observeR1(keys) { _,_,reading in causeHits(probe,reading) }
        let bridge = YukibaReadingInput(generation:0,syllables:keys).flatMap { probe.bridge.snapshot(for:$0) }
        guard bridge == observed.lattice else { throw Failure.invalid }; comparisons += 1; actualBridgeCalls += 1
        let repeatAlternate = try observeR1(keys) { _,_,reading in causeHits(probe,reading) }
        guard repeatAlternate.lattice == observed.lattice && repeatAlternate.reason == observed.reason else { throw Failure.invalid }
        let rawReach = reachable(word,count:keys.count,edges:raw)
        let kept = observed.lattice?.edges.map { Edge(start:$0.start,end:$0.end,text:$0.text) } ?? []
        let keptReach = observed.lattice != nil && reachable(word,count:keys.count,edges:kept)
        let label = keptReach ? "EXISTING_PHONETIC_WITNESS_R1_REACHABLE" : observed.reason
        alternateCounts[label,default:0] += 1
        alternate = ["status":label,"keys":keys,"source_reachable":rawReach,"r1_reachable":keptReach,
                     "r1_reason":observed.reason,"does_not_rewrite_original_c1_bucket":true]
      } else {
        alternateCounts["NO_EXISTING_PHONETIC_WITNESS_FOUND",default:0] += 1
        alternate = ["status":"NO_EXISTING_PHONETIC_WITNESS_FOUND","search_exhaustive":false]
      }
    }
    result.append(["surface":word,"group":group,"routes":traced,"c1_reproduction_verified":true,
                   "r2_winner":winnerAny,"r1_retained":keptAny,"r1_loss":lostAny,"admitted":false,
                   "alternate_phonetic_witness":alternate])
  }
  for i in 0..<4 { guard try Data(contentsOf:urls[i]) == data[i] else { throw Failure.sourceChanged } }
  let fd = open(urls[4].path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0o600); guard fd >= 0 else { throw Failure.outputUnsafe }
  let out = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
  for row in result { try out.write(contentsOf:JSONSerialization.data(withJSONObject:row,options:[.sortedKeys])); try out.write(contentsOf:Data([10])) }
  try out.synchronize(); try out.close(); millis.sort()
  func pct(_ p:Double)->Double { millis[min(millis.count-1,Int(Double(millis.count-1)*p))] }
  var usage = rusage(); getrusage(RUSAGE_SELF,&usage)
  let summary: [String:Any] = ["groups":groups,"processed":result.count,"route_reason_counts":reasonCounts,
    "boundary_equivalence_checks":comparisons,"actual_bridge_equivalence_checks":actualBridgeCalls,"same_route_repeat_determinism_checks":comparisons,
    "per_span_first_preservation_checks":topChecks,"original_homa_first_path_checks":originalFirstChecked,
    "original_homa_first_paths_retained":originalFirstKept,"alternate_existing_phonetic_results":alternateCounts,"span_observations":queried,"observed_explicit_personal_edges_lost":protectedLost,
    "legacy_merged_personal_identity":"NOT_ATTESTED_USER_DATA_DISABLED",
    "input_sha256":data.map(hash),"private_output_sha256":hash(try Data(contentsOf:urls[4])),
    "original_witness_timing_samples":millis.count,"trace_route_p50_ms":pct(0.5),"trace_route_p95_ms":pct(0.95),"trace_route_p99_ms":pct(0.99),
    "peak_rss_bytes":usage.ru_maxrss,"formal_lexicon_admitted":0,"training_admitted":0,
    "scope":"offline observer includes raw Homa, actual Bridge and repeated R1; not App keystroke latency"]
  print(String(data:try JSONSerialization.data(withJSONObject:summary,options:[.prettyPrinted,.sortedKeys]),encoding:.utf8)!)
}
