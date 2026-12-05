// 雪牙 S4：離線自然語料候選格重播與五項分數消融。
// SPDX-License-Identifier: MulanPSL-2.0
//
// Research-only Swift CLI. It consumes human-authorized OUTSIDE-repository
// Homa snapshots and train-only counts; outputs aggregated numeric evidence.
// No B0 file I/O, user memory, text logging, input client or live App writes.

import Foundation
import SengenPlatformContract
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

private enum S4Failure: Error {
  case invalidArguments
  case invalidCorpus
  case inconsistentProvenance
  case invalidGold
  case decoderUnavailable
}

private struct PairCount: Decodable {
  let previous: String
  let current: String
  let count: Int
}
private struct POSWeight: Decodable {
  let previous: String
  let current: String
  let weight: Double
}
private struct Counts: Decodable {
  let schema: Int
  let kind: String
  let source_manifest_sha256: String
  let records_sha256: String
  let unigram_counts: [String: Int]
  let bigram_counts: [PairCount]
  let pos_transition_weights: [POSWeight]
}
private struct Edge: Decodable {
  let id: String
  let start: Int
  let end: Int
  let text: String
  /// Must be the actual source-validated candidate reading, not inferred
  /// from the input span by the replay tool.
  let syllables: [String]
  let lexical_score: Double
  let origin: String
}
private struct CaseRecord: Decodable {
  let id: String
  let split: String
  let domain: String
  let source_id: String
  let document_id: String
  let family_id: String
  let target_reading_group: String
  let source_manifest_sha256: String
  let records_sha256: String
  let candidate_source: String
  let generator_sha256: String
  let lexicon_sha256: String
  let human_checked: Bool
  let gold_text: String
  let gold_edge_ids: [String]
  let syllables: [String]
  let edges: [Edge]
}
private struct Counters {
  var tested = 0
  var reachable = 0
  var exact = 0
  var baselineExact = 0
  var improvements = 0
  var regressions = 0
  var abstained = 0
  var baselineAbstained = 0
  var changed = 0
  var totalStates = 0
  var totalTransitions = 0

  mutating func accumulate(
    correct: Bool, baselineCorrect: Bool, reachable: Bool,
    abstained: Bool, baselineAbstained: Bool, changed: Bool,
    states: Int, transitions: Int
  ) {
    tested += 1
    if correct { exact += 1 }
    if baselineCorrect { baselineExact += 1 }
    if reachable { self.reachable += 1 }
    if correct && !baselineCorrect { improvements += 1 }
    if baselineCorrect && !correct { regressions += 1 }
    if abstained { self.abstained += 1 }
    if baselineAbstained { self.baselineAbstained += 1 }
    if changed { self.changed += 1 }
    totalStates += states
    totalTransitions += transitions
  }

  var json: [String: Int] {
    [
      "n": tested, "gold_reachable": reachable,
      "exact": exact, "lexical_baseline_exact": baselineExact,
      "improvements_vs_lexical": improvements,
      "regressions_vs_lexical": regressions,
      "changed_vs_lexical": changed,
      "abstained": abstained, "lexical_baseline_abstained": baselineAbstained,
      "total_states": totalStates, "total_transitions": totalTransitions,
    ]
  }
}

@main
struct S4Replay {
  static func shaValid(_ s: String) -> Bool {
    s.utf8.count == 64 && s.utf8.allSatisfy {
      (48...57).contains($0) || (97...102).contains($0)
    }
  }

  static func main() {
    do { try run() } catch {
      // Never print malformed private records or crash with a diagnostic dump.
      FileHandle.standardError.write(Data("S4_REPLAY_REJECTED\n".utf8))
      exit(2)
    }
  }

  static func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    let fixtureOnly = args.count == 9 && args[8] == "--fixture-only"
    guard (args.count == 8 || fixtureOnly),
      args[0] == "--counts", args[2] == "--replay",
      args[4] == "--split", args[6] == "--weights",
      ["calibration", "unseen_reading"].contains(args[5])
    else { throw S4Failure.invalidArguments }
    let countPath = args[1]
    let replayPath = args[3]
    // Refuse silently reading anything with a B0/gold filename. Full
    // separation of content still requires source/lineage review by humans.
    for path in [countPath, replayPath] {
      let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
      guard !["b0", "gold"].contains(where: {
        path.lowercased().contains($0) || resolved.path.lowercased().contains($0)
      }) else { throw S4Failure.invalidCorpus }
      var parent = resolved.deletingLastPathComponent()
      while parent.path != "/" {
        guard !FileManager.default.fileExists(atPath: parent.appendingPathComponent(".git").path)
        else { throw S4Failure.invalidCorpus }
        parent.deleteLastPathComponent()
      }
    }
    let fields = args[7].split(separator: ",", omittingEmptySubsequences: false)
    guard fields.count == 5, fields.allSatisfy({ Double($0) != nil })
    else { throw S4Failure.invalidArguments }
    let scales = fields.map { Double($0)! }
    guard
      let weights = YukibaS1Weights(
        lexical: scales[0], ngram: scales[1], pos: scales[2],
        syntax: scales[3], semantic: scales[4]
      )
    else { throw S4Failure.invalidArguments }

    let decoder = JSONDecoder()
    let counts = try decoder.decode(
      Counts.self, from: Data(contentsOf: URL(fileURLWithPath: countPath))
    )
    guard counts.schema == 1,
      counts.kind == "S4_TRAIN_ONLY_UNCALIBRATED_COUNTS",
      shaValid(counts.source_manifest_sha256),
      shaValid(counts.records_sha256)
    else { throw S4Failure.invalidCorpus }

    var bigrams = [YukibaS1WordPair: Int]()
    for pair in counts.bigram_counts {
      let key = YukibaS1WordPair(previous: pair.previous, current: pair.current)
      guard bigrams.updateValue(pair.count, forKey: key) == nil
      else { throw S4Failure.invalidCorpus }
    }
    guard let lm = YukibaS1CountModel(
      unigramCounts: counts.unigram_counts, bigramCounts: bigrams
    ) else { throw S4Failure.invalidCorpus }

    var posScores = [YukibaS1POSTransition: Double]()
    for transition in counts.pos_transition_weights {
      guard let prev = YukibaS0POS(rawValue: transition.previous),
        let next = YukibaS0POS(rawValue: transition.current)
      else { throw S4Failure.invalidCorpus }
      let key = YukibaS1POSTransition(previous: prev, current: next)
      guard posScores.updateValue(transition.weight, forKey: key) == nil
      else { throw S4Failure.invalidCorpus }
    }
    guard let pos = YukibaS1POSModel(weights: posScores),
      let syntax = YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus: 1.5),
      let mixed = YukibaS1Decoder(
        languageModel: lm, posModel: pos, syntaxModel: syntax,
        semanticModel: .pilot, weights: weights
      ), let baseline = YukibaS1Decoder(
        weights: YukibaS1Weights(
          lexical: 1, ngram: 0, pos: 0, syntax: 0, semantic: 0
        )!
      )
    else { throw S4Failure.decoderUnavailable }

    let raw = try String(contentsOfFile: replayPath, encoding: .utf8)
    let records = try raw.split(separator: "\n").map {
      try decoder.decode(CaseRecord.self, from: Data($0.utf8))
    }
    guard !records.isEmpty && records.count <= 100_000
    else { throw S4Failure.invalidCorpus }

    var global = Counters()
    var domains: [String: Counters] = [:]
    var firstGenerator: String?
    var firstLexicon: String?
    var ids = Set<String>()
    var readingGroups = Set<String>()
    var scoreSums = ["lexical": 0.0, "ngram": 0.0, "pos": 0.0,
                     "syntax": 0.0, "semantic": 0.0, "total": 0.0]
    for record in records {
      guard ids.insert(record.id).inserted,
        record.split == args[5],
        ["daily", "fiction", "service", "technology", "official"]
          .contains(record.domain),
        !record.target_reading_group.isEmpty,
        !record.source_id.isEmpty,
        !record.document_id.isEmpty,
        !record.family_id.isEmpty,
        record.human_checked,
        record.candidate_source == (
          fixtureOnly ? "synthetic_fixture" : "homa_actual"
        ),
        record.source_manifest_sha256 == counts.source_manifest_sha256,
        record.records_sha256 == counts.records_sha256,
        shaValid(record.generator_sha256), shaValid(record.lexicon_sha256)
      else { throw S4Failure.inconsistentProvenance }
      if let firstGenerator, firstGenerator != record.generator_sha256 {
        throw S4Failure.inconsistentProvenance
      }
      if let firstLexicon, firstLexicon != record.lexicon_sha256 {
        throw S4Failure.inconsistentProvenance
      }
      firstGenerator = record.generator_sha256
      firstLexicon = record.lexicon_sha256
      readingGroups.insert(record.target_reading_group)
      guard let input = YukibaReadingInput(
        generation: UInt64(global.tested + 1), syllables: record.syllables
      ), !input.syllables.isEmpty, record.edges.count <=
        YukibaR1LatticeBuilder.maximumTotalEdges
      else { throw S4Failure.invalidCorpus }
      var edges = [YukibaCandidateEdge]()
      for edge in record.edges {
        guard edge.start >= 0, edge.end <= input.syllables.count,
          edge.start < edge.end,
          // Never accept explicit user data, personal merged sources, or
          // mutable supplemental lexica in an external evaluation snapshot.
          ["factory", "moeConcised"].contains(edge.origin),
          let source = YukibaLexiconOrigin(rawValue: edge.origin),
          let built = YukibaCandidateEdge(
            id: edge.id, start: edge.start, end: edge.end,
            syllables: edge.syllables,
            text: edge.text, lexicalScore: edge.lexical_score, origin: source
          )
        else { throw S4Failure.invalidCorpus }
        edges.append(built)
      }
      guard let lattice = YukibaCandidateLattice(input: input, edges: edges),
        !record.gold_text.isEmpty, !record.gold_edge_ids.isEmpty,
        let gold = YukibaDecodedPath(
          generation: input.generation, edgeIDs: record.gold_edge_ids,
          text: record.gold_text, score: 0
        )
      else { throw S4Failure.invalidGold }
      // Gold must remain present even when the candidate generator MISSED it;
      // otherwise a "100% accurate" report could exclude precisely the
      // errors S4 is expected to quantify.
      let suppliedIDs = Set(lattice.edges.map(\.id))
      let allGoldIDsSupplied = record.gold_edge_ids.allSatisfy {
        suppliedIDs.contains($0)
      }
      if allGoldIDsSupplied && !gold.isComplete(on: lattice) {
        throw S4Failure.invalidGold
      }
      let isReachable = allGoldIDsSupplied && gold.isComplete(on: lattice)
      let a = mixed.analyze(lattice)
      let b = baseline.analyze(lattice)
      if let trace = a?.trace {
        let values = ["lexical": trace.lexical, "ngram": trace.signedNgram,
                      "pos": trace.posTransition, "syntax": trace.syntaxCompletion,
                      "semantic": trace.semanticSelection, "total": trace.total]
        for (name, value) in values {
          scoreSums[name, default: 0] += value
          guard scoreSums[name]!.isFinite else { throw S4Failure.invalidCorpus }
        }
      }
      let right = a?.path.edgeIDs == record.gold_edge_ids
      let oldRight = b?.path.edgeIDs == record.gold_edge_ids
      let changed = a?.path.edgeIDs != b?.path.edgeIDs
      global.accumulate(
        correct: right, baselineCorrect: oldRight,
        reachable: isReachable, abstained: a == nil,
        baselineAbstained: b == nil, changed: changed,
        states: a?.trace.retainedStates ?? 0,
        transitions: a?.trace.transitionsEvaluated ?? 0
      )
      var part = domains[record.domain] ?? Counters()
      part.accumulate(
        correct: right, baselineCorrect: oldRight,
        reachable: isReachable, abstained: a == nil,
        baselineAbstained: b == nil, changed: changed,
        states: a?.trace.retainedStates ?? 0,
        transitions: a?.trace.transitionsEvaluated ?? 0
      )
      domains[record.domain] = part
    }

    let report: [String: Any] = [
      "schema": 1, "kind": fixtureOnly
        ? "S4_SYNTHETIC_REPLAY_SELFTEST_NOT_QUALITY"
        : "S4_ACTUAL_DECODER_OFFLINE_REPLAY_NOT_PRODUCT_GATE",
      "split": args[5],
      "weights": scales,
      "source_manifest_sha256": counts.source_manifest_sha256,
      "records_sha256": counts.records_sha256,
      "generator_sha256": firstGenerator ?? "",
      "lexicon_sha256": firstLexicon ?? "",
      "distinct_target_reading_groups": readingGroups.count,
      "aggregate": global.json,
      "weighted_score_sums": scoreSums,
      "domains": domains.mapValues { $0.json },
      "no_case_level_text": true,
      "no_b0_gold": true,
      "fixture_only": fixtureOnly,
      "app_gate": "not_run",
    ]
    let json = try JSONSerialization.data(
      withJSONObject: report, options: [.sortedKeys]
    )
    print(String(decoding: json, as: UTF8.self))
  }
}
