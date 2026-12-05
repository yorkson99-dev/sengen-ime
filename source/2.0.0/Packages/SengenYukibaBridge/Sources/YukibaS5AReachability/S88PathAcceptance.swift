// SPDX-License-Identifier: MulanPSL-2.0
// Public fixed-catalog offline experiment; no IMK/runtime integration.
import Foundation
import Dispatch
import SengenPlatformContract

func s88ComparePaths(raw: YukibaCandidateLattice, retained: YukibaCandidateLattice?,
  decoder: YukibaS1Decoder, reference: String, contrast: String) -> [String: Any] {
  // Fixed-edge prefix rescoring uses exactly the current DP's total, including
  // its POS/semantic hypotheses and lexical scale, with no reference feedback.
  // This deliberately expensive offline comparator is NOT the production design.
  let workLimit = 32768
  func run(_ grid: YukibaCandidateLattice, width: Int?) -> [String: Any] {
    var calls = 0, transitions = 0
    var failure: String?
    func total(_ edges: [YukibaCandidateEdge]) -> Double? {
      guard failure == nil, let end = edges.last?.end,
        let input = YukibaReadingInput(generation: grid.input.generation,
          syllables: Array(grid.input.syllables.prefix(end))),
        let fixed = YukibaCandidateLattice(input: input, edges: edges) else {
        failure = failure ?? "INVALID_PREFIX"; return nil
      }
      // Reserve the maximum cost of a single DP invocation before running it.
      guard transitions <= workLimit - decoder.maximumEvaluatedTransitions else {
        failure = "SCORER_BUDGET"; return nil
      }
      calls += 1
      guard let analysis = decoder.analyze(fixed),
        analysis.path.edgeIDs == edges.map(\.id) else {
        failure = "FIXED_SCORE_UNAVAILABLE"; return nil
      }
      transitions += analysis.trace.transitionsEvaluated
      return analysis.trace.total
    }
    let result: YukibaS88PathResearch.Result?
    if let width {
      result = YukibaS88PathResearch.searchTotal(grid,width:width,totalScore:total)
    } else {
      result = YukibaS88PathResearch.exhaustiveSmall(grid,totalScore:total)
    }
    var row: [String: Any] = ["score_calls":calls,"score_transitions":transitions,
      "score_work_limit":workLimit,"edges":grid.edges.count]
    guard let result else {
      row["status"] = failure ?? "GRID_INELIGIBLE"
      return row
    }
    row["expansions"] = result.expansions
    row["discarded"] = result.discarded
    row["paths"] = result.paths.count
    row["distinct_texts"] = Set(result.paths.map(\.text)).count
    guard !result.budgetExhausted else { row["status"] = "SEARCH_BUDGET"; return row }
    guard let top = result.paths.first else { row["status"] = "NO_COMPLETE_PATH"; return row }
    row["status"] = "COMPLETE"
    row["reference"] = top.text == reference
    row["contrast"] = top.text == contrast
    row["reference_in_paths"] = result.paths.contains { $0.text == reference }
    row["winner_total"] = top.score
    row["winner_path_sha256"] = pathFingerprint(top.edgeIDs)
    let byID = Dictionary(uniqueKeysWithValues:grid.edges.map { ($0.id,$0.end) })
    row["winner_boundaries"] = top.edgeIDs.compactMap { byID[$0] }
    return row
  }

  func dp(_ grid: YukibaCandidateLattice) -> [String: Any] {
    guard let result = decoder.analyze(grid) else { return ["status":"DP_UNAVAILABLE"] }
    let byID = Dictionary(uniqueKeysWithValues:grid.edges.map { ($0.id,$0.end) })
    return ["status":"COMPLETE","reference":result.path.text == reference,
      "contrast":result.path.text == contrast,"winner_total":result.trace.total,
      "winner_path_sha256":pathFingerprint(result.path.edgeIDs),
      "winner_boundaries":result.path.edgeIDs.compactMap { byID[$0] },
      "score_transitions":result.trace.transitionsEvaluated]
  }
  func incremental(_ grid: YukibaCandidateLattice, width: Int, diversity: Bool = false) -> [String: Any] {
    let limit = 8192
    guard let result = decoder.researchStateBeam(grid,width:width,transitionLimit:limit,diversity:diversity) else {
      return ["status":"GRID_OR_SCORER_REJECTED","transition_limit":limit]
    }
    var row: [String: Any] = ["score_transitions":result.transitions,
      "transition_limit":limit,"merged":result.merged,"pruned":result.pruned,
      "budget_pruned":result.budgetPruned,"peak_states":result.peakStates,"paths":result.paths.count,
      "distinct_texts":Set(result.paths.map(\.text)).count]
    guard !result.budgetExhausted else { row["status"] = "SEARCH_BUDGET"; return row }
    guard let top = result.paths.first else { row["status"] = "NO_COMPLETE_PATH"; return row }
    row["status"] = "COMPLETE"
    row["reference"] = top.text == reference
    row["contrast"] = top.text == contrast
    row["reference_in_paths"] = result.paths.contains { $0.text == reference }
    row["winner_total"] = top.score
    row["winner_path_sha256"] = pathFingerprint(top.edgeIDs)
    let byID = Dictionary(uniqueKeysWithValues:grid.edges.map { ($0.id,$0.end) })
    row["winner_boundaries"] = top.edgeIDs.compactMap { byID[$0] }
    return row
  }
  func pathFingerprint(_ ids: [String]) -> String {
    hash(Data(ids.map { "\($0.utf8.count):\($0)" }.joined().utf8))
  }
  func measured(_ compare: () -> [String: Any]) -> [String: Any] {
    let start = DispatchTime.now().uptimeNanoseconds
    var row = compare()
    row["elapsed_ns"] = DispatchTime.now().uptimeNanoseconds - start
    return row
  }
  func arms(_ grid: YukibaCandidateLattice) -> [String: Any] {
    var rows: [String: Any] = ["dp":measured { dp(grid) }, "oracle":measured { run(grid,width:nil) }]
    for width in [4,8,16,32] {
      rows["beam_\(width)"] = measured { run(grid,width:width) }
      rows["state_beam_\(width)"] = measured { incremental(grid,width:width) }
      rows["diverse_beam_\(width)"] = measured { incremental(grid,width:width,diversity:true) }
    }
    return rows
  }
  var report: [String: Any] = ["status":"DIAGNOSTIC_ONLY",
    "score":"S8.7 shared DP transition scores; prefix replay and incremental state beam",
    "raw":arms(raw),"natural_quality":"NOT_EVALUATED","live":"NOT_RUN"]
  if let retained { report["retained"] = arms(retained) }
  else { report["retained"] = ["status":"PREPARATION_UNAVAILABLE"] }
  return report
}
