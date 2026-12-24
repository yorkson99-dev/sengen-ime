// Offline forensic probe only. No App dependency, output, P1 or user data access.
// SPDX-License-Identifier: MulanPSL-2.0
import CryptoKit
import Darwin
import Dispatch
import Foundation
import SengenComposition
import LexiconAssembly
import YukibaEngine
import SengenYukibaBridge
import TrieKit

struct Edge { let start: Int; let end: Int; let text: String }

// Independent text-path membership, NOT best-score prediction or forced insertion.
func reachable(_ text: String, count: Int, edges: [Edge]) -> Bool {
  let target = Array(text)
  var states = Array(repeating: Set<Int>(), count: count + 1)
  states[0].insert(0)
  let byStart = Dictionary(grouping: edges, by: \.start)
  for i in 0..<count {
    for offset in states[i] {
      for e in byStart[i] ?? [] {
        let word = Array(e.text), stop = offset + word.count
        if stop <= target.count && target[offset..<stop].elementsEqual(word) {
          states[e.end].insert(stop)
        }
      }
    }
  }
  return states[count].contains(target.count)
}

enum Failure: Error { case invalid, sourceChanged, cap, outputUnsafe, retiredHomaBaseline }
func hash(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

@MainActor final class Probe {
  let trie: VanguardTrie.TextMapTrie
  let facade: LXAssembly.LXFacade
  let bridge: YukibaExistingLexiconBridge
  var reverse = [String: [[String]]]()
  var queryCount = 0
  var peakEdges = 0
  var homaGraphsChecked = 0
  var lastHomaWinner: String?
  var lastHomaBoundaries: [Int]?
  init(factory: Data, moe: Data) throws {
    let t = try VanguardTrie.TextMapTrie(data: factory)
    trie = t
    let f = FactoryDictionary(); f.trie = t
    try SengenMoeLexicon.load(data: moe)
    guard factory.count > 512 * 1024, SengenMoeLexicon.entryCount >= 1800 else { throw Failure.invalid }
    LXAssembly.LXFacade.asyncLoadingUserData = false
    let lx = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: f)
    lx.setOptions {
      $0.isCassetteEnabled = false; $0.bypassUserPhrasesData = true
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
      $0.isPhraseReplacementEnabled = false; $0.partialMatchEnabled = false
    }
    facade = lx; bridge = YukibaExistingLexiconBridge(facade: lx)
    // Factory reverseLookup intentionally covers Han scalars only. Discover
    // existing symbol keys from the public TextMap, then query the real facade;
    // never invent punctuation candidates or strip punctuation from a sentence.
    let text = String(data:factory,encoding:.utf8)!
    var inKeys = false
    for line in text.split(separator:"\n") {
      if line == "#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP" { inKeys = true; continue }
      guard inKeys, line.hasPrefix("_") else { continue }
      let key = String(line.split(separator:"\t")[0])
      for gram in query([key]) where gram.keyArray == [key] {
        if !reverse[gram.current,default:[]].contains([key]) { reverse[gram.current,default:[]].append([key]) }
      }
    }
    guard query(["ㄨㄛˇ"]).contains(where: { $0.current == "我" }) else { throw Failure.invalid }
  }
  func query(_ keys: [String]) -> [SengenComposition.Gram] {
    queryCount += 1
    return facade.sengenYukibaReadOnlyCandidates(readings: keys)
  }
  func readings(_ word: String) -> [[String]] {
    if let value = reverse[word] { return value }
    var result = (trie.reverseLookup(for: word) ?? []).map { $0.components(separatedBy: "-") }
    result += SengenMoeLexicon.readings(for: word)
    var seen = Set<[String]>()
    // Reverse keys are only witnesses. Confirm every word with the actual supplier.
    result = result.filter { keys in
      (1...10).contains(keys.count) && seen.insert(keys).inserted &&
        query(keys).contains { $0.current == word && $0.keyArray == keys }
    }.sorted { $0.joined(separator: "-") < $1.joined(separator: "-") }
    if reverse.count < 20000 { reverse[word] = result }
    return result
  }
  func wordWitness(_ text: String) -> [String]? {
    let chars = Array(text), n = chars.count
    var paths = Array<[String]?>(repeating: nil, count: n+1); paths[n] = []
    for start in (0..<n).reversed() {
      // Deterministic longest-word-first witness, not a predicted natural reading.
      for end in stride(from: min(n,start+10), through: start+1, by: -1) {
        guard let suffix = paths[end], let keys = readings(String(chars[start..<end])).first else { continue }
        paths[start] = keys + suffix; break
      }
    }
    return paths[0]
  }
  func sharedCharacterWitness(_ a: String, _ b: String) -> [String]? {
    let x = Array(a), y = Array(b)
    guard x.count == y.count else { return nil }
    var keys = [String]()
    for (c,d) in zip(x,y) {
      let r = readings(String(c)).filter { $0.count == 1 }
      let s = Set(readings(String(d)).filter { $0.count == 1 })
      guard let common = r.first(where: { s.contains($0) }) else { return nil }
      keys += common
    }
    return keys
  }
  func graph(_ keys: [String], homaCheck: Bool, evaluateWinner: Bool = false) throws -> [Edge] {
    // Never report the current Yukiba answer as the retired Homa baseline.
    if evaluateWinner { throw Failure.retiredHomaBaseline }
    guard !keys.isEmpty, keys.count <= 64 else { throw Failure.cap }
    var edges = [Edge]()
    var grams = [String: [SengenComposition.Gram]]()
    for i in keys.indices {
      for j in (i+1)...min(keys.count,i+10) {
        let k = Array(keys[i..<j]), hits = query(k)
        grams[k.joined(separator: "-")] = hits
        edges += hits.filter { $0.keyArray == k }.map { Edge(start:i,end:j,text:$0.current) }
        guard edges.count <= 8192 else { throw Failure.cap }
      }
    }
    peakEdges = max(peakEdges,edges.count)
    if homaCheck {
      let assembler = SengenComposition.Assembler(gramQuerier: { possible in
        grams[possible.map(\.first).joined(separator: "-")] ?? []
      })
      for key in keys { try assembler.insertKey(key) }
      // Public Homa lattice and independently queried source must agree in smoke.
      var actual = [Edge]()
      for (i,segment) in assembler.segments.enumerated() {
        for (length,node) in segment {
          actual += node.grams.map { Edge(start:i,end:i+length,text:$0.current) }
        }
      }
      guard Set(actual.map { "\($0.start):\($0.end):\($0.text)" }) ==
        Set(edges.map { "\($0.start):\($0.end):\($0.text)" }) else { throw Failure.invalid }
      homaGraphsChecked += 1
    }
    return edges
  }
  func examine(_ a: String, _ b: String, homaCheck: Bool) throws -> [String: Any] {
    let start = DispatchTime.now().uptimeNanoseconds
    var witnesses = [[String]]()
    if let k = sharedCharacterWitness(a,b) { witnesses.append(k) }
    if let k = wordWitness(a), !witnesses.contains(k) { witnesses.append(k) }
    if let k = wordWitness(b), !witnesses.contains(k) { witnesses.append(k) }
    var positive = false, negative = false, both = false, cap = false
    var postPositive = false, postNegative = false, postBoth = false
    var eligible = 0, r1Rejected = 0, phoneticIneligible = 0, longIneligible = 0
    var positivePruned = false
    var clauseEligible = 0, clauseCaps = 0, clauseRejected = 0, clausePositiveLost = 0
    var clauseBoth = 0, allClausesBothWitness = false
    for k in witnesses {
      let edges: [Edge]
      do { edges = try graph(k,homaCheck:homaCheck) } catch Failure.cap { cap = true; continue }
      let p = reachable(a,count:k.count,edges:edges), n = reachable(b,count:k.count,edges:edges)
      positive = positive || p; negative = negative || n; both = both || (p && n)
      // R0 intentionally rejects punctuation. Separately test natural phonetic
      // runs on the SAME witness, preserving punctuation as hard boundaries.
      // This is clause-level R1 evidence, never a full-sentence R1 PASS.
      let ac = Array(a), bc = Array(b)
      if ac.count == k.count && bc.count == k.count {
        var i = 0, all = true, runs = 0
        while i < k.count {
          if YukibaReadingInput(generation:0,syllables:[k[i]]) == nil {
            if ac[i] != bc[i] { all = false }; i += 1; continue
          }
          let begin = i
          while i < k.count && YukibaReadingInput(generation:0,syllables:[k[i]]) != nil { i += 1 }
          runs += 1
          let sub = Array(k[begin..<i])
          guard sub.count <= YukibaR1LatticeBuilder.maximumInputSyllables else { clauseCaps += 1; all = false; continue }
          clauseEligible += 1
          guard let ci = YukibaReadingInput(generation:0,syllables:sub), let cl = bridge.snapshot(for:ci) else {
            clauseRejected += 1; all = false; continue
          }
          let ce = cl.edges.map { Edge(start:$0.start,end:$0.end,text:$0.text) }
          let pp = reachable(String(ac[begin..<i]),count:sub.count,edges:ce)
          let nn = reachable(String(bc[begin..<i]),count:sub.count,edges:ce)
          if pp && nn { clauseBoth += 1 } else { all = false }
          let raw = edges.filter { $0.start >= begin && $0.end <= i }.map {
            Edge(start:$0.start-begin,end:$0.end-begin,text:$0.text)
          }
          if !pp && reachable(String(ac[begin..<i]),count:sub.count,edges:raw) { clausePositiveLost += 1 }
        }
        if runs > 0 && all { allClausesBothWitness = true }
      }
      guard let input = YukibaReadingInput(generation:0,syllables:k) else { phoneticIneligible += 1; continue }
      guard k.count <= YukibaR1LatticeBuilder.maximumInputSyllables else { longIneligible += 1; continue }
      eligible += 1
      guard let lattice = bridge.snapshot(for:input) else { r1Rejected += 1; continue }
      let kept = lattice.edges.map { Edge(start:$0.start,end:$0.end,text:$0.text) }
      let pp = reachable(a,count:k.count,edges:kept), nn = reachable(b,count:k.count,edges:kept)
      postPositive = postPositive || pp; postNegative = postNegative || nn; postBoth = postBoth || (pp && nn)
      if p && !pp { positivePruned = true }
    }
    let category: String = both ? "BOTH_REACHABLE" : (cap ? "RESOURCE_CAP" :
      (positive ? "POSITIVE_ONLY" : (negative ? "NEGATIVE_ONLY" : "READING_UNDETERMINED")))
    return ["category":category,"positive_source_witness":positive,"negative_source_witness":negative,
      "both_same_witness":both,"witnesses_tested":witnesses.count,
      "reading_search_exhaustive":false,"r1_eligible_witnesses":eligible,"r1_rejected_witnesses":r1Rejected,
      "r1_nonphonetic_witnesses":phoneticIneligible,"r1_length_ineligible_witnesses":longIneligible,
      "post_positive":postPositive,"post_negative":postNegative,"post_both":postBoth,
      "positive_removed_on_some_accepted_lattice":positivePruned,
      "clause_eligible":clauseEligible,"clause_caps":clauseCaps,
      "clause_rejected":clauseRejected,"clause_both":clauseBoth,
      "clause_positive_removed":clausePositiveLost,"all_natural_clauses_both":allClausesBothWitness,
      "source_resource_cap":cap,"micros":Double(DispatchTime.now().uptimeNanoseconds-start)/1000]
  }
}

@main struct Main {
  @MainActor static func main() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    // These historical reports require actual Homa winner evidence.
    // Reproduce them at the fixed pre-retirement Git revision instead.
    let retiredWinnerModes: Set<String> = [
      "--r1-cause-trace", "--glyph-intake", "--s8-real", "--s86-real",
      "--s87-context", "--s88-path", "--s88-context", "--s88-gru",
    ]
    if retiredWinnerModes.contains(args.first ?? "") {
      FileHandle.standardError.write(Data("HOMA_BASELINE_RETIRED: use historical Git revision 8b77822fb5f41fd6d2f6a57ff19717e9bea886f0; do not substitute Yukiba.\n".utf8))
      exit(2)
    }
    if args.first == "--t2-ab" {
      do { try runT2RetentionAB(args) } catch {
        FileHandle.standardError.write(Data("T2_AB_REJECTED: \(error)\n".utf8))
        exit(2)
      }
      return
    }
    if args.first == "--pilot-public-audit" {
      do { try runPilotPublicAudit(args) } catch {
        FileHandle.standardError.write(Data("Pilot supplier audit rejected\n".utf8))
        exit(2)
      }
      return
    }
    if ["--s87-context", "--s88-path", "--s88-context", "--s88-gru"].contains(args.first ?? "") {
      do { try runS87Context(args) } catch {
        FileHandle.standardError.write(Data("S87 context diagnostic rejected: \(error)\n".utf8))
        exit(2)
      }
      return
    }
    if args.first == "--s86-storage" {
      do { try runS86Storage(args) } catch {
        FileHandle.standardError.write(Data("S86 storage acceptance rejected\n".utf8))
        exit(2)
      }
      return
    }
    if args.first == "--s8-real" || args.first == "--s86-real" {
      do { try runS8Acceptance(args) } catch {
        FileHandle.standardError.write(Data("S8 offline acceptance rejected: \(error)\n".utf8))
        exit(2)
      }
      return
    }
    if args.first == "--s7-dual-real" {
      do { try runS7DualAcceptance(args) } catch {
        FileHandle.standardError.write(Data("S7 dual offline acceptance rejected: \(error)\n".utf8))
        exit(2)
      }
      return
    }
    if args.first == "--s7-real" || args.first == "--s7-count-check" {
      do {
        if args.first == "--s7-real" { try runS7Acceptance(args) }
        else { try runS7CountCheck(args) }
      } catch {
        FileHandle.standardError.write(Data("S7 offline acceptance rejected: \(error)\n".utf8))
        exit(2)
      }
      return
    }
    if ["--s6-real", "--s6-ablate", "--s62-real", "--s62-ablate"].contains(args.first ?? "") {
      do { try runS6Acceptance(args) } catch {
        FileHandle.standardError.write(Data("S6 acceptance failed: \(error)\n".utf8))
        exit(2)
      }
      return
    }
    if args.first == "--r1-cause-trace" || args == ["--r1-cause-self-test"] {
      do { try runR1CauseTrace(args) } catch {
        FileHandle.standardError.write(Data("S5C_R1_CAUSE_HOLD: \(error)\n".utf8)); exit(2)
      }; return
    }
    if args.first == "--glyph-intake" || args == ["--glyph-self-test"] {
      do { try runGlyphIntake(args) } catch {
        FileHandle.standardError.write(Data("S5C1_GLYPH_HOLD: \(error)\n".utf8)); exit(2)
      }; return
    }
    if args == ["--self-test"] {
      let e = [Edge(start:0,end:1,text:"甲"),Edge(start:1,end:2,text:"乙"),Edge(start:0,end:2,text:"丙丁")]
      precondition(reachable("甲乙",count:2,edges:e))
      precondition(reachable("丙丁",count:2,edges:e))
      precondition(!reachable("甲丁",count:2,edges:e))
      precondition(!reachable("甲",count:2,edges:e))
      precondition(!reachable("甲乙",count:2,edges:Array(e.dropFirst())))
      precondition(YukibaReadingInput(generation:0,syllables:["_punctuation_"]) == nil)
      precondition(YukibaR1LatticeBuilder.maximumInputSyllables == 16)
      precondition(!reachable("甲乙",count:2,edges:[]))
      print("S5A_SELF_TEST_PASS=8 FAIL=0 SKIP=0"); return
    }
    guard args.count == 6, let limit = Int(args[5]), limit > 0 else { throw Failure.invalid }
    let urls = args.prefix(5).map { URL(fileURLWithPath:$0).standardizedFileURL }
    for u in urls {
      guard u.resolvingSymlinksInPath().path == u.path else { throw Failure.outputUnsafe }
    }
    let parent = urls[4].deletingLastPathComponent()
    var dir = parent
    while dir.path != "/" {
      guard !FileManager.default.fileExists(atPath:dir.appendingPathComponent(".git").path) else { throw Failure.outputUnsafe }
      dir.deleteLastPathComponent()
    }
    let attrs = try FileManager.default.attributesOfItem(atPath:parent.path)
    guard (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700 else { throw Failure.outputUnsafe }
    let data = try urls.prefix(4).map { try Data(contentsOf:$0) }
    guard hash(data[2]) == "9363571d583c79e628706437061d8d58ec08805687f99e740dbf60623accccb5",
      hash(data[3]) == "e3fb9e74f7715926f597c009e3889663ec829f45a79895ec9454d506d66861b8" else { throw Failure.invalid }
    let probe = try Probe(factory:data[0],moe:data[1])
    let fd = open(urls[4].path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0o600)
    guard fd >= 0 else { throw Failure.outputUnsafe }
    let out = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    var counters = [String:Int](), times = [Double](), total = 0
    for split in 0..<2 {
      guard let text = String(data:data[split+2],encoding:.utf8) else { throw Failure.invalid }
      let lines = text.split(separator:"\n",omittingEmptySubsequences:false)
      guard lines.first == "正句\t錯句" else { throw Failure.invalid }
      for (index,line) in lines.dropFirst().enumerated() where !line.isEmpty {
        if total >= limit { break }
        let fields = line.split(separator:"\t",omittingEmptySubsequences:false)
        guard fields.count == 2 else { throw Failure.invalid }
        var r = try probe.examine(String(fields[0]),String(fields[1]),homaCheck:limit <= 64)
        r["split"] = split == 0 ? "train" : "validation"; r["row"] = index+1
        counters[r["category"] as! String,default:0] += 1
        for key in ["positive_source_witness","negative_source_witness","both_same_witness","post_positive","post_negative","post_both","positive_removed_on_some_accepted_lattice","source_resource_cap","all_natural_clauses_both"] {
          if r[key] as? Bool == true { counters[key,default:0] += 1 }
        }
        for key in ["r1_eligible_witnesses","r1_rejected_witnesses","r1_nonphonetic_witnesses","r1_length_ineligible_witnesses","clause_eligible","clause_caps","clause_rejected","clause_both","clause_positive_removed"] { counters[key,default:0] += r[key] as! Int }
        times.append(r["micros"] as! Double); total += 1
        try out.write(contentsOf:JSONSerialization.data(withJSONObject:r,options:[.sortedKeys]))
        try out.write(contentsOf:Data([10]))
      }
    }
    try out.synchronize(); try out.close()
    if limit <= 64 && probe.homaGraphsChecked == 0 { throw Failure.invalid }
    for i in 0..<4 { guard try Data(contentsOf:urls[i]) == data[i] else { throw Failure.sourceChanged } }
    times.sort()
    func pct(_ p:Double)->Double { times[min(times.count-1,Int(Double(times.count-1)*p))] }
    var usage = rusage(); getrusage(RUSAGE_SELF,&usage)
    let summary: [String:Any] = ["processed":total,"counts":counters,
      "mean_micros":times.reduce(0,+)/Double(times.count),"p50_micros":pct(0.5),"p95_micros":pct(0.95),"p99_micros":pct(0.99),
      "peak_rss_bytes":usage.ru_maxrss,"peak_raw_edges":probe.peakEdges,"queries":probe.queryCount,
      "input_sha256":data.map(hash),"output_sha256":hash(try Data(contentsOf:urls[4])),
      "historical_keys":"UNKNOWN","reading_search":"UP_TO_THREE_LEGAL_WITNESSES_NOT_EXHAUSTIVE",
      "training_admitted":0,"homa_lattices_equivalence_checked":probe.homaGraphsChecked]
    print(String(data:try JSONSerialization.data(withJSONObject:summary,options:[.prettyPrinted,.sortedKeys]),encoding:.utf8)!)
  }
}
