// S0 offline public/synthetic-only resource measurement; never an App latency probe.
// SPDX-License-Identifier: MulanPSL-2.0
import Foundation
import SengenPlatformContract
#if os(macOS)
import Darwin
#endif

@main
struct Benchmark {
  @inline(never) static func lookup(_ word: String) -> Int {
    YukibaS0Lexicon.partsOfSpeech(for: word).count
  }
  static func heapBytes() -> Int64 {
    #if os(macOS)
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return Int64(stats.size_in_use)
    #else
    return -1
    #endif
  }
  static func rssBytes() -> Int64 {
    #if os(macOS)
    var stats = rusage()
    getrusage(RUSAGE_SELF, &stats)
    return Int64(stats.ru_maxrss)
    #else
    return -1
    #endif
  }
  static func quantiles(_ values: [Double]) -> [String: Double] {
    let ordered = values.sorted()
    return Dictionary(uniqueKeysWithValues: [50, 95, 99].map {
      ("p\($0)_ns", ordered[(ordered.count - 1) * $0 / 100])
    })
  }
  static func measure(_ count: Int, _ work: () -> Void) -> [String: Double] {
    var values = [Double]()
    values.reserveCapacity(count)
    for _ in 0..<count {
      let start = DispatchTime.now().uptimeNanoseconds
      work()
      values.append(Double(DispatchTime.now().uptimeNanoseconds - start))
    }
    return quantiles(values)
  }
  static func main() throws {
    #if !os(macOS)
    throw NSError(domain: "S0_MAC_REQUIRED", code: 1)
    #endif
    let heapBefore = heapBytes(), rssBefore = rssBytes()
    let coldStart = DispatchTime.now().uptimeNanoseconds
    let words = YukibaS0Lexicon.wordCount
    let coldNs = DispatchTime.now().uptimeNanoseconds - coldStart
    let heapAfter = heapBytes(), rssAfter = rssBytes()
    var checksum = words
    let surfaces = ["碗", "工作", "今天", "比較", "未知專名", "𠀀"]
    for i in 0..<1_000 { checksum &+= lookup(surfaces[i % surfaces.count]) }
    var iteration = 0
    let single = measure(10_000) {
      checksum &+= lookup(surfaces[iteration % surfaces.count]); iteration += 1
    }
    let batch = measure(2_000) {
      for i in 0..<100 { checksum &+= lookup(surfaces[i % surfaces.count]) }
    }
    let empty = measure(10_000) { checksum &+= 1 }
    let reading = ["ㄨㄢˇ"]
    var cases = [[String: Any]]()
    for count in [1, 12, 64, 256, 257] {
      let hits = (0..<count).map { i in
        YukibaLexicalHit(text: "合成候選\(i)", syllables: reading,
                         score: -Double(i), origin: .factory)!
      }
      var kept = 0, suppressed = 0, rejected = 0
      for _ in 0..<100 {
        checksum &+= YukibaS0Retention.preview(reading: reading, candidates: hits)?.candidates.count ?? 0
      }
      let timing = measure(1_000) {
        if let result = YukibaS0Retention.preview(reading: reading, candidates: hits) {
          kept += result.candidates.count; suppressed += result.suppressedByBudget
        } else { rejected += 1 }
      }
      let edges = (count <= 256 ? hits : []).enumerated().map { i, hit in
        YukibaCandidateEdge(id: "synthetic:\(i)", start: 0, end: 1, syllables: reading,
                            text: hit.text, lexicalScore: hit.score, origin: hit.origin)!
      }
      let input = YukibaReadingInput(generation: 1, syllables: reading)!
      let lattice = YukibaCandidateLattice(input: input, edges: edges)!
      if count <= 256 {
        for _ in 0..<100 { checksum &+= YukibaS0Lexicon.annotate(lattice).count }
      }
      let annotation = count <= 256
        ? measure(1_000) { checksum &+= YukibaS0Lexicon.annotate(lattice).count }
        : [:]
      cases.append(["supplied": count, "annotation_edges": edges.count,
                    "preview": timing, "annotation": annotation,
                    "retained_total": kept, "suppressed_total": suppressed,
                    "rejected_calls": rejected])
    }
    let report: [String: Any] = [
      "schema": 1, "kind": "S0_SYNTHETIC_RELEASE_MODULE_COST_NOT_APP_LATENCY",
      "words": words, "assignments": YukibaS0Lexicon.assignmentCount,
      "cold_index_ns": coldNs, "heap_delta_bytes": heapAfter - heapBefore,
      "heap_before_bytes": heapBefore, "heap_after_bytes": heapAfter,
      "rss_before_bytes": rssBefore, "rss_after_index_bytes": rssAfter,
      "process_peak_rss_bytes": rssBytes(), "checksum": checksum,
      "lookup_warmup": 1_000, "single_lookup_samples": 10_000,
      "batch_samples": 2_000, "lookups_per_batch": 100,
      "operation_warmup": 100, "operation_samples": 1_000,
      "clock_and_closure_overhead": empty, "single_lookup": single,
      "batch_100_lookups": batch, "cases": cases,
    ]
    let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
  }
}
