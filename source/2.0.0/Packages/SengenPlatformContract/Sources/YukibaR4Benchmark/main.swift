// 川源雪牙 R4：僅固定合成音碼的離線量測，絕不讀取個人資料。
// SPDX-License-Identifier: MulanPSL-2.0
import SengenPlatformContract
import Dispatch

private let syntheticSyllable = "ㄨㄛˇ"
private let short = Array(repeating: syntheticSyllable, count: 4)
private let long = Array(repeating: syntheticSyllable, count: 5)

private func lookup(_ keys: [String]) -> [YukibaLexicalHit] {
  let values: [(String, Double)]
  switch keys.count {
  case 1: values = [("甲", -1.0), ("乙", -1.2), ("丙", -1.5)]
  case 2: values = [("甲乙", -1.3), ("乙甲", -1.6)]
  case 3: values = [("甲乙丙", -1.8)]
  default: values = []
  }
  return values.compactMap {
    YukibaLexicalHit(text: $0.0, syllables: keys,
                     score: $0.1, origin: .factory)
  }
}

private func input(_ keys: [String], generation: UInt64) -> YukibaReadingInput {
  YukibaReadingInput(generation: generation, syllables: keys)!
}

private func microseconds(since start: UInt64) -> Double {
  let now = DispatchTime.now().uptimeNanoseconds
  guard now >= start else { return 0 }
  return Double(now - start) / 1_000
}

private func percentile(_ values: [Double], percent: Int) -> Double {
  guard !values.isEmpty, (0...100).contains(percent) else { return 0 }
  let sorted = values.sorted()
  // Integer nearest-rank interpolation avoids introducing libm solely for
  // a developer-only benchmark executable.
  let position = ((sorted.count - 1) * percent + 50) / 100
  return sorted[position]
}

private struct Sample {
  let micros: Double
  let queries: Int
  let edgeCount: Int
  let proposal: YukibaDecodedPath?
}

private func full() -> Sample {
  var session = YukibaR3Session()
  var calls = 0
  let start = DispatchTime.now().uptimeNanoseconds
  let result = session.inspect(
    input: input(long, generation: 2),
    cursorSyllableOffset: long.count,
    lexiconRevision: 1,
    mode: .experimentalShadow
  ) { keys in
    calls += 1
    return lookup(keys)
  }
  let elapsed = microseconds(since: start)
  precondition(result.route == .shadowEligible)
  precondition(result.metrics.queriedSpanCount == calls)
  return Sample(micros: elapsed, queries: calls,
                edgeCount: result.metrics.candidateCount,
                proposal: result.proposal)
}

private func incremental() -> Sample {
  var session = YukibaR3Session()
  _ = session.inspect(
    input: input(short, generation: 1),
    cursorSyllableOffset: short.count, lexiconRevision: 1,
    mode: .experimentalShadow, lookup: lookup
  )
  var calls = 0
  let start = DispatchTime.now().uptimeNanoseconds
  let result = session.inspect(
    input: input(long, generation: 2),
    cursorSyllableOffset: long.count, lexiconRevision: 1,
    mode: .experimentalShadow
  ) { keys in
    calls += 1
    return lookup(keys)
  }
  let elapsed = microseconds(since: start)
  precondition(result.route == .shadowEligible)
  precondition(result.metrics.build == .incremental)
  precondition(result.metrics.queriedSpanCount == calls)
  return Sample(micros: elapsed, queries: calls,
                edgeCount: result.metrics.candidateCount,
                proposal: result.proposal)
}

// Do not turn these into fixed latency gates: CI shared-host scheduling,
// thermal state, and Swift build configuration can heavily distort timings.
// Deterministic query-count and output-equivalence assertions ARE required.
let warmups = 25
let samples = 250
for _ in 0..<warmups {
  _ = full()
  _ = incremental()
}
var fullTimes = [Double]()
var incrementalTimes = [Double]()
var fullQueries = 0
var incrementalQueries = 0
var edgeCount = 0
for _ in 0..<samples {
  let baseline = full()
  let optimized = incremental()
  precondition(baseline.proposal == optimized.proposal,
               "Incremental path differs from cold Homa-candidate baseline")
  precondition(baseline.queries == 15)
  precondition(optimized.queries == 5)
  precondition(baseline.edgeCount == optimized.edgeCount)
  fullQueries += baseline.queries
  incrementalQueries += optimized.queries
  edgeCount = baseline.edgeCount
  fullTimes.append(baseline.micros)
  incrementalTimes.append(optimized.micros)
}

let baselineP50 = percentile(fullTimes, percent: 50)
let baselineP95 = percentile(fullTimes, percent: 95)
let optimizedP50 = percentile(incrementalTimes, percent: 50)
let optimizedP95 = percentile(incrementalTimes, percent: 95)
let reduction = 100 * Double(fullQueries - incrementalQueries) / Double(fullQueries)

// Pure numeric output. This benchmark measures lookup calls, wall time and
// lattice edge count; it DOES NOT estimate actual heap allocations/RSS.
print("YUKIBA_R4_NUMERIC_BENCH samples=\(samples) " +
  "fullQueries=\(fullQueries) incrementalQueries=\(incrementalQueries) " +
  "queryReductionPct=\(reduction) edgeCount=\(edgeCount) " +
  "fullP50us=\(baselineP50) fullP95us=\(baselineP95) " +
  "incrementalP50us=\(optimizedP50) incrementalP95us=\(optimizedP95)")
