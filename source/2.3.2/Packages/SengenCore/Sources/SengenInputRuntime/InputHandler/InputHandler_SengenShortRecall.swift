// SPDX-License-Identifier: LGPL-3.0-or-later
// S8.7-C: a bounded exact-context recall using only existing Homa nodes.
// No dictionary insertion, no global unigram weighting, no new readings.
import Foundation
import Dispatch

extension InputHandlerProtocol {
  /// P1 already matched the complete reading vector and preceding context.
  /// Reconstruct the remembered glyphs from actually retained unigram nodes.
  /// Work on a copy and publish only if every glyph, reading and boundary
  /// is verified. The old composition is preserved on any failure.
  func applySengenExactMemoryPath(_ value: String) -> Bool {
    let original = assembler
    let path = original.assembledSentence
    let readings = path.flatMap(\.keyArray)
    let n = readings.count
    guard (2...32).contains(n), original.keys.count == n,
      original.length == n, original.cursor == n,
      original.keys.allSatisfy({ $0.count == 1 }),
      original.keys.map(\.first) == readings, value.count == n,
      original.segments.count == n,
      !path.contains(where: { $0.isExplicit || $0.isReadingMismatched })
    else { return false }
    if path.values.joined() == value { return true }

    guard let plan = original.sengenExactMemoryPlan(value) else { return false }
    var position = 0

    // Verify both the displayed path and the replacement path against the
    // existing source audit. Protect personal/unresolved batches rather than
    // treating unknown provenance as public. No more than 16 distinct queries.
    var authorized = [[String]: Set<String>]()
    let revision = currentLM.sengenYukibaReadOnlyRevision
    let began=DispatchTime.now().uptimeNanoseconds
    func within()->Bool {
      let now=DispatchTime.now().uptimeNanoseconds
      return now>=began && now-began<=2_000_000
    }
    var misses=0
    for pair in path.map(\.asCandidatePair) + plan {
      guard within(),!currentLM.containsSengenUserPhrase((pair.keyArray,pair.value)) else {return false}
      if let known = authorized[pair.keyArray] {
        guard known.contains(pair.value) else { return false }
        continue
      }
      guard authorized.count<16 else {return false}
      var captured: [(gram:SengenComposition.Gram,origin:SengenYukibaAuditedOrigin)]?
      #if SENGEN_YUKIBA_RUNTIME
      switch currentLM.sengenYukibaSharedBatch(readings:pair.keyArray) {
      case .personal?,.unresolved?: return false
      case .publicGrams(let grams)?: captured=grams
      case nil: break
      }
      #endif
      if captured == nil {
        guard misses<16,within() else {return false}
        misses+=1
        #if SENGEN_YUKIBA_RUNTIME
        // The policy bit asyncLoadingUserData remains true after completion.
        // The live audit checks actual pending loads and warm P1 revision.
        captured=currentLM.sengenYukibaAuditedCandidates(readings:pair.keyArray,liveShadow:true)
        #else
        captured=currentLM.sengenYukibaAuditedCandidates(readings:pair.keyArray)
        #endif
      }
      guard within(),let hits=captured,hits.count<=256,
        !hits.contains(where:{$0.origin == .personal || $0.origin == .unresolved}),
        currentLM.sengenYukibaReadOnlyRevision==revision else {return false}
      let values = Set(hits.filter { $0.gram.isUnigram && $0.gram.keyArray == pair.keyArray }
        .map { $0.gram.current })
      guard values.contains(pair.value) else { return false }
      authorized[pair.keyArray] = values
    }
    let trial = original.copy
    // An automatic short recall is never a manual POM observation.
    trial.perceptor = nil
    position = 0
    for pair in plan {
      guard within(),trial.overrideCandidate(pair, at: position, overrideType: .withSpecified,
        isExplicitlyOverridden: false, enforceRetokenization: true) else { return false }
      position += pair.keyArray.count
    }
    guard within(),currentLM.sengenYukibaReadOnlyRevision == revision,
      trial.actualKeys == readings, trial.assembledSentence.values.joined() == value,
      trial.assembledSentence.map(\.asCandidatePair) == plan,
      !trial.assembledSentence.contains(where: \.isExplicit)
    else { return false }
    trial.perceptor = original.perceptor
    trial.cursor = original.cursor
    trial.marker = original.marker
    trial.limitExactRecallToCurrentReadings(original: original)
    assembler = trial
    return true
  }
}

extension SengenComposition.Assembler {
  /// The same planner serves every exact memory surface, not a word-specific
  /// override. Source authorization is a separate mandatory handler step.
  func sengenExactMemoryPlan(_ value: String) -> [SengenComposition.CandidatePair]? {
    let readings = actualKeys
    let n = readings.count
    guard (2...32).contains(n), keys.count == n, length == n,
      cursor == n, keys.allSatisfy({ $0.count == 1 }), keys.map(\.first) == readings,
      value.count == n, segments.count == n,
      !assembledSentence.contains(where: { $0.isExplicit || $0.isReadingMismatched })
    else { return nil }
    // Reachability over the fixed remembered surface, not a new language DP.
    // At most 32 positions x 10 spans; each examined gram consumes budget.
    let chars = Array(value)
    var next = Array<SengenComposition.CandidatePair?>(repeating: nil, count: n)
    var reachable = Array(repeating: false, count: n + 1)
    reachable[n] = true
    var inspected = 0
    for start in (0..<n).reversed() {
      for length in stride(from: min(10, n-start), through: 1, by: -1) {
        guard reachable[start+length], let node = segments[start][length] else { continue }
        let keys = Array(readings[start..<start+length])
        let text = String(chars[start..<start+length])
        var exists = false
        for gram in node.grams {
          guard inspected < 4096 else { return nil }
          inspected += 1
          if gram.isUnigram && gram.keyArray == keys && gram.current == text {
            exists = true
            break
          }
        }
        if exists {
          next[start] = .init(keyArray: keys, value: text)
          reachable[start] = true
          break
        }
      }
    }
    guard reachable[0] else { return nil }
    var plan: [SengenComposition.CandidatePair] = []
    var position = 0
    while position < n {
      guard let pair = next[position], !pair.keyArray.isEmpty else { return nil }
      plan.append(pair)
      position += pair.keyArray.count
    }

    return plan
  }
}
