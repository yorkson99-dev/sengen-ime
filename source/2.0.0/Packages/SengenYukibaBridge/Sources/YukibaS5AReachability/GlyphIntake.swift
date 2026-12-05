// Offline S5-C.1 mode on the existing Probe/LXFacade. Never linked to the App.
import CryptoKit
import Darwin
import Foundation
import SengenPlatformContract
import TrieKit

func factorySnapshot(_ data: Data, wanted: Set<String> = []) throws -> (Set<String>, [String: [[String]]]) {
  // Existing canonical parser covers grouped values and public original keys.
  let trie = try VanguardTrie.TrieIO.deserializeFromTextMap(data)
  var surfaces = Set<String>(), routes = [String: [[String]]]()
  for node in trie.nodes.values {
    for entry in node.entries {
      surfaces.insert(entry.value)
      if wanted.contains(entry.value) {
        let keys = node.readingKey.components(separatedBy: String(trie.readingSeparator))
        if !routes[entry.value, default: []].contains(keys) { routes[entry.value, default: []].append(keys) }
      }
    }
  }
  return (surfaces, routes)
}

@MainActor func runGlyphIntake(_ args: [String]) throws {
  if args == ["--glyph-self-test"] {
    let fixture = VanguardTrie.Trie(separator: "-")
    fixture.insert(entry: .init(value: "甲", typeID: .langNeutral, probability: -3), readings: ["ㄐㄧㄚˇ"])
    fixture.insert(entry: .init(value: "乙", typeID: .langNeutral, probability: -4), readings: ["ㄧˇ"])
    let sample = Data(try VanguardTrie.TrieIO.serializeToTextMap(fixture).utf8)
    let (parsed, direct) = try factorySnapshot(sample, wanted: ["甲"])
    precondition(parsed == Set(["甲", "乙"]))
    precondition(direct["甲"] == [["ㄐㄧㄚˇ"]])
    let edges = [Edge(start: 0, end: 1, text: "甲"), Edge(start: 1, end: 2, text: "乙")]
    precondition(reachable("甲乙", count: 2, edges: edges))
    precondition(!reachable("甲丙", count: 2, edges: edges))
    precondition(!edges.contains { $0.start == 0 && $0.end == 2 && $0.text == "甲乙" })
    precondition(!reachable("甲乙", count: 2, edges: Array(edges.dropLast())))
    print("S5C1_GLYPH_SELF_TEST_PASS=6 FAIL=0 SKIP=0"); return
  }
  guard args.count == 5, args[0] == "--glyph-intake" else { throw Failure.invalid }
  let urls = args.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL }
  for u in urls { guard u.resolvingSymlinksInPath().path == u.path else { throw Failure.outputUnsafe } }
  guard !FileManager.default.fileExists(atPath: urls[3].path) else { throw Failure.outputUnsafe }
  let parent = urls[3].deletingLastPathComponent()
  guard (try FileManager.default.attributesOfItem(atPath: parent.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700 else { throw Failure.outputUnsafe }
  var dir = parent
  while dir.path != "/" {
    guard !FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) else { throw Failure.outputUnsafe }
    dir.deleteLastPathComponent()
  }
  let data = try urls.prefix(3).map { try Data(contentsOf: $0) }
  let words = try JSONDecoder().decode([String].self, from: data[2])
  guard words.count == 284, Set(words).count == 284,
    words.allSatisfy({ !$0.isEmpty && $0.count <= 16 && $0.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) }) else { throw Failure.invalid }
  let (surfaces, factoryRoutes) = try factorySnapshot(data[0], wanted: Set(words))
  let probe = try Probe(factory: data[0], moe: data[1])
  var output = [[String: Any]](), counts = [String: Int](), times = [Double]()
  for word in words {
    let start = Date()
    var routes = probe.readings(word)
    // Reverse lookup is Han-only. Inspect existing keys too, but every route
    // must pass the real supplier and phonetic contract; never insert an edge.
    for route in factoryRoutes[word] ?? [] where !routes.contains(route) {
      guard YukibaReadingInput(generation: 0, syllables: route) != nil,
        probe.query(route).contains(where: { $0.current == word && $0.keyArray == route }) else { continue }
      routes.append(route)
    }
    routes.sort { $0.joined(separator: "-") < $1.joined(separator: "-") }
    let wholeRoutes = routes.count
    if let route = probe.wordWitness(word), !routes.contains(route) { routes.append(route) }
    var rawReachable = false, keptReachable = false, wholeRaw = false, wholeKept = false
    var lost = false, best = false, homaBest = false, rejected = 0, caps = 0
    for route in routes {
      let raw: [Edge]
      do { raw = try probe.graph(route, homaCheck: true, evaluateWinner: true) } catch Failure.cap { caps += 1; continue }
      homaBest = homaBest || probe.lastHomaWinner == word
      let present = reachable(word, count: route.count, edges: raw)
      rawReachable = rawReachable || present
      wholeRaw = wholeRaw || raw.contains { $0.start == 0 && $0.end == route.count && $0.text == word }
      guard let input = YukibaReadingInput(generation: 0, syllables: route), let lattice = probe.bridge.snapshot(for: input) else { rejected += 1; continue }
      let edges = lattice.edges.map { Edge(start: $0.start, end: $0.end, text: $0.text) }
      let kept = reachable(word, count: route.count, edges: edges)
      keptReachable = keptReachable || kept
      wholeKept = wholeKept || edges.contains { $0.start == 0 && $0.end == route.count && $0.text == word }
      lost = lost || (present && !kept)
      best = best || (YukibaR2Decoder().decode(lattice)?.text == word)
    }
    let category = rawReachable ? "VALID_READING_ROUTE_REACHABLE" : (routes.isEmpty || caps > 0 ? "NOT_VERIFIED" : "UNREACHABLE_ON_TESTED_ROUTES_ONLY")
    let r1Status = keptReachable ? "RETAINED" : (lost ? "PRUNED_ON_ACCEPTED_LATTICE" : "NOT_VERIFIED_R1_REJECTED_OR_INELIGIBLE")
    let row: [String: Any] = ["surface": word, "factory_surface_found": surfaces.contains(word), "whole_word_legal_routes": wholeRoutes,
      "routes_tested": routes.count, "source_path_reachable": rawReachable, "r1_path_reachable": keptReachable,
      "whole_lexeme_generated": wholeRaw, "whole_lexeme_retained": wholeKept, "path_removed_on_some_route": lost,
      "r2_winner_on_some_route": best, "homa_winner_on_some_route": homaBest, "r1_status": r1Status, "r1_rejected_routes": rejected, "resource_capped_routes": caps,
      "category": category, "reading_search_exhaustive": false, "historical_keys": "UNKNOWN", "admitted": false]
    output.append(row); counts[category, default: 0] += 1; counts[r1Status, default: 0] += 1
    for (key, value) in row where value as? Bool == true { counts[key, default: 0] += 1 }
    times.append(Date().timeIntervalSince(start) * 1000)
  }
  for i in 0..<3 { guard try Data(contentsOf: urls[i]) == data[i] else { throw Failure.sourceChanged } }
  let fd = open(urls[3].path, O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW, 0o600)
  guard fd >= 0 else { throw Failure.outputUnsafe }
  let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  for row in output { try out.write(contentsOf: JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])); try out.write(contentsOf: Data([10])) }
  try out.synchronize(); try out.close(); times.sort()
  func pct(_ p: Double) -> Double { times[min(times.count-1, Int(Double(times.count-1)*p))] }
  var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
  let summary: [String: Any] = ["processed": words.count, "counts": counts, "input_sha256": data.map(hash),
    "output_sha256": hash(try Data(contentsOf: urls[3])), "homa_graph_equivalence_checks": probe.homaGraphsChecked,
    "p50_ms": pct(0.5), "p95_ms": pct(0.95), "p99_ms": pct(0.99), "peak_rss_bytes": usage.ru_maxrss,
    "scope": "conditional legal routes; composed path is not a missing whole-lexeme proof; R2 winner is not installed Homa output",
    "training_admitted": 0, "lexicon_admitted": 0]
  print(String(data: try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
}
