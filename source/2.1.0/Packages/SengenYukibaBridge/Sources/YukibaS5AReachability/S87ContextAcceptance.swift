// SPDX-License-Identifier: MulanPSL-2.0
// Public development regression diagnostics. Not training, B0 or natural gold.
import Foundation
import Dispatch
import SengenComposition
import LexiconAssembly
import YukibaEngine
import SengenYukibaBridge

private struct S87ContextCatalog: Decodable {
  struct Item: Decodable {
    let id: String
    let category: String
    let reference: String
    let contrast: String
    let expectation: String
  }
  let schema: String
  let cases: [Item]
}

@MainActor func runS87Context(_ args:[String]) throws {
  guard args.count==6 else {throw Failure.invalid}
  func pinned(_ path:String,_ expected:String,_ maxBytes:Int)throws->Data {
    let url=URL(fileURLWithPath:path).standardizedFileURL
    guard url.resolvingSymlinksInPath().path==url.path,
      let size=(try FileManager.default.attributesOfItem(atPath:url.path)[.size] as? NSNumber)?.intValue,
      size>0,size<=maxBytes else {throw Failure.invalid}
    let data=try Data(contentsOf:url)
    guard hash(data)==expected else {throw Failure.sourceChanged}
    return data
  }
  let factory=try pinned(args[1],"5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a",128*1024*1024)
  let moe=try pinned(args[2],"2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910",16*1024*1024)
  let local=try pinned(args[3],"d018260aa1375a65aa00c97247e7f93a8eeb1ee4b9e3c16e3fe06949e50340dc",16*1024*1024)
  let fiction=try pinned(args[4],"2290e943472932f7aa8fbcdfb204e365845434396051b5ec54335354b8d33568",16*1024*1024)
  let catalogBytes=try Data(contentsOf:URL(fileURLWithPath:args[5]))
  guard catalogBytes.count<=256*1024 else {throw Failure.cap}
  let catalog=try JSONDecoder().decode(S87ContextCatalog.self,from:catalogBytes)
  guard catalog.schema=="sengen.s87.context-regression-plan.v1",
    catalog.cases.count==44,Set(catalog.cases.map(\.id)).count==44,
    Set(catalog.cases.map(\.category)).count==25,
    catalog.cases.allSatisfy({["exact","review","protect","split"].contains($0.expectation) &&
      !$0.reference.isEmpty && $0.reference.count<=64 && !$0.contrast.isEmpty &&
      $0.contrast.count<=64 && $0.reference != $0.contrast})
  else {throw Failure.invalid}
  guard let lm=YukibaS7GlyphArtifact.decodeCompact(local),
    let fm=YukibaS7FictionModel.decodeCompact(fiction),
    let glyph=YukibaS7DualDecoder(compactLocal:lm,compactFiction:fm,
      localWeight:0.25,fictionWeight:0.25,compactContext:true),
    let syntax=YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    let weights=YukibaS1Weights(lexical:1,ngram:0,pos:0),
    let old=YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,weights:weights),
    let new=YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
      classifierCompatibility:true,weights:weights),
    let nativeSyntax=YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5,aspectVerbBonus:2),
    let unified=YukibaS1Decoder(syntaxModel:nativeSyntax,semanticModel:.pilot,
      classifierCompatibility:true,nativeUnified:true,glyphDecoder:glyph,weights:weights)
  else {throw Failure.invalid}
  let probe=try Probe(factory:factory,moe:moe)
  var rows=[[String:Any]](), summary=[String:[String:Int]]()
  let none=NSNull()
  // Offline public-fixture fingerprints only; no candidate text in the report.
  func fingerprint(_ value: Any) -> String? {
    guard let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return nil }
    return hash(bytes)
  }
  func record(_ c:S87ContextCatalog.Item,_ status:String,_ parts:[[String:Any]]) {
    rows.append(["id":c.id,"category":c.category,"expectation":c.expectation,
      "status":status,"witnesses":parts,"native":"OFFLINE_FIXTURE_DIAGNOSTICS_ONLY"])
    summary[c.category,default:[:]][status,default:0]+=1
  }

  func exclusiveArm(_ lane: String, _ keys: [String], _ positive: String, _ negative: String,
                    grams: [[String]: [SengenComposition.Gram]], provider: SengenComposition.PrimaryRouteProvider? = nil)
    -> [String: Any] {
    let trial = SengenComposition.Assembler(gramQuerier: { keys in grams[keys.map(\.first)] ?? [] })
    trial.yukibaExclusiveEnabled = true
    trial.yukibaEventUsesLightContext = lane == "light"
    trial.primaryEventRouteProvider = provider
    var item: [String: Any] = ["requested": lane]
    do {
      try trial.insertKeys(keys.map { .singleKey($0) })
      let path = trial.assembledSentence
      let text = path.values.joined()
      item["reference"] = text == positive
      item["contrast"] = text == negative
      item["complete"] = path.flatMap(\.keyArray) == keys
    } catch {
      item["complete"] = false
      item["transaction_rejected"] = true
      item["rolled_back"] = trial.actualKeys.isEmpty && trial.assembledSentence.isEmpty
    }
    item["outcome"] = trial.lastExclusiveOutcome.rawValue
    item["primary_route"] = String(describing: trial.lastPrimaryRoute)
    item["primary_rejection"] = trial.lastPrimaryRejection.rawValue
    item["filtered_grams"] = trial.lastPrimaryFilteredGrams
    item["homa_runs"] = trial.totalAssemblyHomaRuns
    return item
  }

  // Independent native-primary arm. The reference is used only AFTER the
  // source snapshot and preparation; never passed into candidate selection.
  func nativeArm(_ input: YukibaReadingInput, _ positive: String, _ negative: String) -> [String: Any] {
    var row: [String: Any] = ["native_status":"SOURCE_AUDIT_REJECTED"]
    let keys = input.syllables
    let revision = probe.facade.sengenYukibaReadOnlyRevision
    var batches = [[String]: [YukibaNativePrimaryPrototype.AuthorizedGram]]()
    var rawCount = 0
    for start in keys.indices {
      for end in (start+1)...min(keys.count,start+10) {
        let reading = Array(keys[start..<end])
        guard let audited = probe.facade.sengenYukibaAuditedCandidates(readings:reading) else { return row }
        guard audited.count <= 256, rawCount <= 4096 - audited.count else {
          row["native_status"]="RAW_CAP"; return row
        }
        rawCount += audited.count
        var batch = [YukibaNativePrimaryPrototype.AuthorizedGram]()
        for item in audited {
          let origin: YukibaLexiconOrigin
          switch item.origin {
          case .factory: origin = .factory
          case .moe: origin = .moeConcised
          case .supplemental: origin = .supplemental
          case .personal, .unresolved: return row
          }
          guard item.gram.isUnigram, item.gram.keyArray == reading,
            item.gram.probability.isFinite, item.gram.backoff.isFinite else { return row }
          batch.append(.init(gram:item.gram,origin:origin))
        }
        batches[reading] = batch
      }
    }
    guard probe.facade.sengenYukibaReadOnlyRevision == revision else { return row }
    let snapshot = batches
    // Include order, origin, exact score bits and input spans. Do not hash
    // dictionary iteration order or include any personal source.
    var rawFingerprintRows = [[String: Any]]()
    for start in keys.indices {
      for end in (start+1)...min(keys.count,start+10) {
        let reading = Array(keys[start..<end])
        for item in snapshot[reading] ?? [] {
          rawFingerprintRows.append(["start":start,"end":end,"reading":reading,
            "text":item.gram.current,"origin":item.origin.rawValue,
            "probability":String(item.gram.probability.bitPattern),
            "backoff":String(item.gram.backoff.bitPattern)])
        }
      }
    }
    row["native_raw_fingerprint"] = fingerprint(rawFingerprintRows)
    let lightDecoder = YukibaS1Decoder(syntaxModel: nativeSyntax, semanticModel: .pilot,
      classifierCompatibility: true, nativeUnified: true, weights: weights,
      maximumStatesPerBoundary: 16, maximumEvaluatedTransitions: 2048)
    let grams = snapshot.mapValues { $0.map(\.gram) }
    row["exclusive_lanes"] = [
      exclusiveArm("contextual", keys, positive, negative, grams: grams,
        provider: YukibaNativePrimaryPrototype.provider(
          readings: keys, batches: snapshot, contextDecoder: unified)),
      exclusiveArm("light", keys, positive, negative, grams: grams,
        provider: lightDecoder.map { decoder in
          YukibaNativePrimaryPrototype.provider(readings: keys, batches: snapshot, contextDecoder: decoder)
        }),
      exclusiveArm("base", keys, positive, negative, grams: grams),
    ]
    let raw = keys.indices.flatMap { start in
      ((start + 1)...min(keys.count, start + 10)).flatMap { end in
        (snapshot[Array(keys[start..<end])] ?? []).map {
          Edge(start: start, end: end, text: $0.gram.current)
        }
      }
    }
    let rawReference=reachable(positive,count:keys.count,edges:raw)
    row["native_raw_reference"] = rawReference
    row["native_raw_contrast"] = reachable(negative,count:keys.count,edges:raw)
    // Development witness only, never a label for arbitrary user text.
    row["native_reference_stage"] = rawReference ? "PREPARATION_UNAVAILABLE" : "SOURCE_MISSING"
    let lookup: (Int,Int,[String]) -> [YukibaLexicalHit] = { _,_,reading in
      (snapshot[reading] ?? []).compactMap {
        YukibaLexicalHit(text:$0.gram.current,syllables:reading,score:$0.gram.probability,origin:$0.origin)
      }
    }
    // Diagnostic preparation and ablation are a separate offline arm, not
    // a prerequisite or a result used by the actual primary-route provider.
    let prep = YukibaS1LatticeBuilder.prepare(input:input,decoder:unified,lookupSpan:lookup)
    row["native_preparation"] = prep.failure.rawValue
    row["native_promoted"] = prep.metrics.scoreEvidencePromotions
    row["native_raw_count"] = rawCount
    if args[0] == "--s88-gru" {
      if let lattice=prep.lattice {
        row["s88_gru_pipeline"]=s88GRUPipeline(lattice,decoder:unified,reference:positive,rawReachable:rawReference)
      } else {row["s88_gru_pipeline"]=["status":"PREPARATION_UNAVAILABLE"]}
    }

    // Explicit offline research mode only. The normal baseline report
    // remains unchanged; no user data or reference label enters scoring.
    if args[0] == "--s88-path" {
      var rawEdges = [YukibaCandidateEdge]()
      var valid = true
      for start in keys.indices {
        for end in (start+1)...min(keys.count,start+10) {
          let reading = Array(keys[start..<end])
          for (i, item) in (snapshot[reading] ?? []).enumerated() {
            guard let edge = YukibaCandidateEdge(id:"raw:\(start):\(end):\(i)",
              start:start,end:end,syllables:reading,text:item.gram.current,
              lexicalScore:item.gram.probability,origin:item.origin) else {
              valid = false; continue
            }
            rawEdges.append(edge)
          }
        }
      }
      if valid, let grid = YukibaCandidateLattice(input:input,edges:rawEdges) {
        row["s88_path_research"] = s88ComparePaths(raw:grid, retained:prep.lattice,
          decoder:unified, reference:positive, contrast:negative)
      } else {
        row["s88_path_research"] = ["status":"RAW_CONTRACT_REJECTED"]
      }
    }
    if args[0] == "--s88-context", let lattice = prep.lattice {
      let arms: [(String, YukibaS1Decoder?)] = [
        ("lexical", .init(nativeUnified: true, weights: weights)),
        ("glyph", .init(nativeUnified: true, glyphDecoder: glyph, weights: weights)),
        ("rules", .init(syntaxModel: nativeSyntax, semanticModel: .pilot,
                        classifierCompatibility: true, nativeUnified: true, weights: weights)),
        ("combined", unified),
      ]
      row["s88_context_ablation"] = Dictionary(uniqueKeysWithValues: arms.map { name, decoder -> (String, [String: Any]) in
        let start = DispatchTime.now().uptimeNanoseconds
        guard let result = decoder?.analyze(lattice) else { return (name, ["status": "DECLINED"]) }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        return (name, [
          "status": "COMPLETE", "reference": result.path.text == positive,
          "contrast": result.path.text == negative,
          "path_fingerprint": fingerprint(result.path.edgeIDs) ?? "",
          "elapsed_ns": elapsed, "transitions": result.trace.transitionsEvaluated,
          "boundary_states": result.trace.maximumBoundaryStates,
        ])
      })
    }
    if args[0] == "--s88-context", let lattice = prep.lattice {
      let glyphOnly = YukibaS1Decoder(nativeUnified: true, glyphDecoder: glyph, weights: weights)
      func arm(_ build: () -> YukibaCandidateLattice?, decoder: YukibaS1Decoder?,
               preceding: String? = nil) -> [String: Any] {
        let begin = DispatchTime.now().uptimeNanoseconds
        guard let grid = build(), let result = decoder?.analyze(grid,
          allowVerifiedPersonalMemory: false, precedingContext: preceding),
          result.path.isComplete(on: grid) else { return ["status": "DECLINED"] }
        let elapsed = DispatchTime.now().uptimeNanoseconds - begin
        let shape = Dictionary(uniqueKeysWithValues: grid.edges.map { ($0.id, $0.end) })
        return ["status": "COMPLETE", "reference": result.path.text == positive,
          "contrast": result.path.text == negative,
          "surface_fingerprint": fingerprint([result.path.text]) ?? "",
          "word_boundaries": result.path.edgeIDs.compactMap { shape[$0] },
          "elapsed_ns": elapsed, "transitions": result.trace.transitionsEvaluated,
          "boundary_states": result.trace.maximumBoundaryStates,
          "reference_reachable": YukibaS6Projection.reachable(positive, on: grid) == true,
          "changed_edges": zip(lattice.edges, grid.edges).filter { $0 != $1 }.count]
      }
      func exchanged() -> YukibaCandidateLattice? {
        var supply = [YukibaCandidateEdge]()
        for start in keys.indices {
          for end in (start+1)...min(keys.count,start+10) {
            let reading = Array(keys[start..<end])
            for (i, item) in (snapshot[reading] ?? []).enumerated() {
              guard let edge = YukibaCandidateEdge(id: "raw:\(start):\(end):\(i)", start: start,
                end: end, syllables: reading, text: item.gram.current,
                lexicalScore: item.gram.probability, origin: item.origin) else { return nil }
              supply.append(edge)
            }
          }
        }
        return YukibaS88ContextResearch.exchange(lattice, raw: supply, glyph: glyph)
      }
      row["s88_context_extensions"] = [
        "within_only": arm({ lattice }, decoder: glyphOnly),
        // Uniform probes independent of witness targets. Sensitivity only,
        // since the catalog has no independently labeled preceding text.
        "preceding_today": arm({ lattice }, decoder: glyphOnly, preceding: "今天"),
        "preceding_earlier": arm({ lattice }, decoder: glyphOnly, preceding: "剛才"),
        "cohesion_only": arm({ YukibaS88ContextResearch.cohesion(lattice, glyph: glyph) },
                            decoder: .init(nativeUnified: true, weights: weights)),
        "cohesion_mixed": arm({ YukibaS88ContextResearch.cohesion(lattice, glyph: glyph) },
                             decoder: glyphOnly),
        "exchange": arm(exchanged, decoder: unified),
      ]
    }
    if let lattice = prep.lattice {
      let retainedFingerprintRows: [[String: Any]] = lattice.edges.map {
        ["id":$0.id,"start":$0.start,"end":$0.end,"reading":$0.syllables,
         "text":$0.text,"origin":$0.origin.rawValue,
         "score":String($0.lexicalScore.bitPattern)]
      }
      row["native_retained_fingerprint"] = fingerprint(retainedFingerprintRows)
      let edges = lattice.edges.map { Edge(start:$0.start,end:$0.end,text:$0.text) }
      let retainedReference=reachable(positive,count:keys.count,edges:edges)
      row["native_retained_reference"] = retainedReference
      row["native_retained_contrast"] = reachable(negative,count:keys.count,edges:edges)
      if rawReference {
        row["native_reference_stage"] = retainedReference ? "DP_UNAVAILABLE" : "RETENTION_MISSING"
      }
      if let analysis = unified.analyze(lattice) {
        row["native_dp_reference"] = analysis.path.text == positive
        row["native_dp_contrast"] = analysis.path.text == negative
        row["native_dp_transitions"] = analysis.trace.transitionsEvaluated
        row["native_dp_states"] = analysis.trace.maximumBoundaryStates
        row["native_score_lexical"] = analysis.trace.lexical
        row["native_score_pos"] = analysis.trace.posTransition
        row["native_score_syntax"] = analysis.trace.syntaxCompletion
        row["native_score_semantic"] = analysis.trace.semanticSelection
        row["native_score_glyph"] = analysis.trace.glyphContext
        row["native_pos_unknown"] = analysis.chosenPOS.filter { $0 == nil }.count
        // Diagnostic ONLY: optimize segmentation/hypotheses on the fixed
        // reference surface, on the SAME retained lattice. Never feed the
        // reference or its scores into selection.
        func score(_ surface:String)->[String:Any]? {
          let chars=Array(surface)
          guard chars.count==keys.count else {return nil}
          let matching=lattice.edges.filter {
            $0.start>=0 && $0.end<=chars.count && $0.start<$0.end &&
            $0.text.unicodeScalars.elementsEqual(String(chars[$0.start..<$0.end]).unicodeScalars)
          }
          guard let restricted=YukibaCandidateLattice(input:input,edges:matching),
            let result=unified.analyze(restricted),result.path.text==surface else {return nil}
          return ["lexical":result.trace.lexical,"pos":result.trace.posTransition,
            "syntax":result.trace.syntaxCompletion,"semantic":result.trace.semanticSelection,
            "glyph":result.trace.glyphContext,"stability":result.trace.stabilityAdjustment,
            "total":result.trace.total]
        }
        row["native_winner_total"]=analysis.trace.total
        let referenceScores=score(positive)
        row["native_reference_scores"]=referenceScores
        row["native_contrast_scores"]=score(negative)
        if rawReference && retainedReference {
          if analysis.path.text==positive {
            row["native_reference_stage"]="REFERENCE_SELECTED"
          } else if let referenceTotal=referenceScores?["total"] as? Double {
            let margin=analysis.trace.total-referenceTotal
            row["native_reference_score_margin"]=margin
            // The restricted diagnostic DP can retain different states
            // from the unrestricted bounded DP; a higher reference score
            // is search divergence, not evidence of an incorrect weight.
            row["native_reference_stage"]=margin > 0.000001 ? "LOWER_REFERENCE_SCORE" :
              (margin < -0.000001 ? "BOUNDED_SEARCH_DIVERGENCE" : "TIE_OR_SEARCH_DIVERGENCE")
          } else {
            row["native_reference_stage"]="REFERENCE_SCORE_UNAVAILABLE"
          }
        }
      } else { row["native_dp_status"] = "DECLINED" }
    }
    let assembler = SengenComposition.Assembler(gramQuerier: { possible in
      snapshot[possible.map(\.first)]?.map(\.gram) ?? []
    })
    assembler.primaryRouteProvider = YukibaNativePrimaryPrototype.provider(
      readings:keys,batches:snapshot,contextDecoder:unified)
    do {
      let t = DispatchTime.now().uptimeNanoseconds
      try assembler.insertKeys(keys.map { .singleKey($0) })
      let result = assembler.assembledSentence
      row["native_insert_ms"] = Double(DispatchTime.now().uptimeNanoseconds-t)/1_000_000
      let adopted = assembler.lastPrimaryRoute == .adopted
      let runs = assembler.lastAssemblyHomaRuns
      row["native_status"] = (adopted ? runs == 0 : runs == 1) ?
        (adopted ? "ADOPTED" : "FALLBACK") : "ROUTE_CONTRACT_FAILED"
      row["native_homa_runs"] = runs
      let text = result.map(\.value).joined()
      row["native_effective_reference"] = text == positive
      row["native_effective_contrast"] = text == negative
    } catch { row["native_status"]="ASSEMBLY_ERROR" }
    return row
  }

  // At most three supplier-confirmed witnesses. No inferred reading labels.
  // Same-phonetic comparisons only count as such when both raw paths exist.
  func evaluate(_ positive:String,_ negative:String)->[[String:Any]] {
    var candidates=[[String]]()
    for witness in [probe.sharedCharacterWitness(positive,negative),
                    probe.wordWitness(positive),probe.wordWitness(negative)] {
      if let witness,!candidates.contains(witness) { candidates.append(witness) }
    }
    var details=[[String:Any]]()
    for (index,keys) in candidates.enumerated() {
      var row:[String:Any]=["witness":index+1,"syllables":keys.count,
        "within_live_length":(2...6).contains(keys.count)]
      row["reading_fingerprint"] = fingerprint(keys)
      if let input = YukibaReadingInput(generation: UInt64(index + 1), syllables: keys),
         keys.count <= YukibaS1LatticeBuilder.maximumNativeInputSyllables {
        for (key, value) in nativeArm(input, positive, negative) { row[key] = value }
      } else {
        row["native_status"] = "LENGTH_OR_READING_UNSUPPORTED"
        // The base route also handles legitimate factory keys outside the
        // contextual reading contract. Probe uses a fixed public-only facade.
        var grams = [[String]: [SengenComposition.Gram]]()
        for start in keys.indices {
          for end in (start + 1)...min(keys.count, start + 10) {
            let span = Array(keys[start..<end])
            if grams[span] == nil { grams[span] = probe.query(span) }
          }
        }
        row["exclusive_lanes"] = [exclusiveArm("base", keys, positive, negative, grams: grams)]
      }
      guard let input = YukibaReadingInput(generation: UInt64(index + 1), syllables: keys),
        keys.count <= YukibaR1LatticeBuilder.maximumInputSyllables else {
        row["status"] = "LENGTH_OR_READING_UNSUPPORTED"
        details.append(row)
        continue
      }
      do {
        let raw=try probe.graph(keys,homaCheck:true,evaluateWinner:true)
        let rawRef=reachable(positive,count:keys.count,edges:raw)
        let rawAlt=reachable(negative,count:keys.count,edges:raw)
        row["raw_reference"]=rawRef;row["raw_contrast"]=rawAlt
        row["homa_reference"]=probe.lastHomaWinner==positive
        row["homa_contrast"]=probe.lastHomaWinner==negative
        guard rawRef else {row["status"]="SOURCE_MISSING";details.append(row);continue}
        guard rawAlt else {row["status"]="NO_SHARED_READING_WITNESS";details.append(row);continue}
        guard let baseline=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,
          syntaxSemantic:old,glyph:glyph,diagnosticTarget:positive),
          let revised=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,
          syntaxSemantic:new,glyph:glyph,diagnosticTarget:positive,classifierRuleLed:true)
        else {row["status"]="AUDIT_OR_BUDGET_REJECTED";details.append(row);continue}
        guard let target=revised.target else {throw Failure.invalid}
        row["r1_reference"]=target.baselineReachable as Any? ?? none
        row["retained_reference"]=target.retainedReachable as Any? ?? none
        row["rule_reference"]=revised.syntaxSemantic.map{$0.path.text==positive} as Any? ?? none
        row["glyph_reference"]=revised.glyph.map{$0.path.text==positive} as Any? ?? none
        row["old_proposal_reference"]=baseline.agreement.proposal.map{$0.text==positive} as Any? ?? none
        row["proposal_reference"]=revised.agreement.proposal.map{$0.text==positive} as Any? ?? none
        row["decision"]=revised.agreement.reason.rawValue
        row["glyph_reason"]=revised.glyph?.reason as Any? ?? none
        row["rescue_count"]=revised.rescue.promoted
        row["rescue_budget"]=revised.rescue.budgetFallback
        row["rule_syntax"]=revised.syntaxSemantic?.trace.syntaxCompletion as Any? ?? none
        row["rule_semantic"]=revised.syntaxSemantic?.trace.semanticSelection as Any? ?? none
        if let rules = revised.syntaxSemantic {
          row["rule_pos_known_edges"] = rules.chosenPOS.compactMap { $0 }.count
          row["rule_pos_unknown_edges"] = rules.chosenPOS.filter { $0 == nil }.count
          row["rule_pos_transition"] = rules.trace.posTransition
        }
        let byID=Dictionary(uniqueKeysWithValues:revised.lattice.edges.map{($0.id,$0.end)})
        row["homa_r2_same"]=probe.lastHomaWinner==revised.retainedBaseline.text &&
          probe.lastHomaBoundaries==revised.retainedBaseline.edgeIDs.compactMap{byID[$0]}
        let effective=revised.agreement.proposal?.text ?? revised.retainedBaseline.text
        row["offline_reference"]=effective==positive
        row["offline_contrast"]=effective==negative
        row["reference_to_other"]=probe.lastHomaWinner==positive && effective != positive
        row["status"]=revised.protectedOrUnresolved ? "PROTECTED_OR_UNRESOLVED" :
          target.retainedReachable != true ? (target.retainedReachable == false ? "PRUNED" : "REACHABILITY_UNAVAILABLE") :
          effective==positive ? "OFFLINE_REFERENCE" : "OFFLINE_OTHER"
      } catch Failure.cap {row["status"]="RESOURCE_CAP"}
      catch {row["status"]="SOURCE_OR_HOMA_GRAPH_REJECTED"}
      details.append(row)
    }
    return details
  }
  for c in catalog.cases {
    if c.expectation=="protect" {
      // These require actual manual/personal state, not a public lexicon guess.
      record(c,"NATIVE_PROTECTION_NOT_RUN",[])
      continue
    }
    if c.expectation=="split" {
      let a=c.reference.split(whereSeparator:{"，。！？；、".contains($0)})
      let b=c.contrast.split(whereSeparator:{"，。！？；、".contains($0)})
      let ap=c.reference.filter{"，。！？；、".contains($0)}
      let bp=c.contrast.filter{"，。！？；、".contains($0)}
      guard a.count==b.count,ap==bp,a.count>1 else {
        record(c,"BOUNDARY_UNSUPPORTED",[]);continue
      }
      var details=[[String:Any]]()
      for (i,pair) in zip(a,b).enumerated() {
        for var row in evaluate(String(pair.0),String(pair.1)) {
          row["clause"]=i+1;details.append(row)
        }
      }
      record(c,"CLAUSE_DIAGNOSTIC_ONLY",details)
      continue
    }
    let details=evaluate(c.reference,c.contrast)
    if c.expectation=="review" {record(c,"AMBIGUOUS_REVIEW_ONLY",details);continue}
    let statuses=Set(details.compactMap{$0["status"] as? String})
    // Never mask an adverse eligible witness by picking only a successful one.
    let status:String
    if details.isEmpty {status="NO_READING_WITNESS"}
    else if statuses==["OFFLINE_REFERENCE"] {status="ALL_TESTED_WITNESSES_REFERENCE"}
    else if statuses.contains("OFFLINE_OTHER") {status="HAS_OFFLINE_OTHER"}
    else if statuses.contains("OFFLINE_REFERENCE") {status="MIXED_OR_UNVERIFIED"}
    else {status="NO_VALID_REFERENCE_RESULT"}
    record(c,status,details)
  }
  let result:[String:Any]=["schema":"sengen.s87.context-diagnostic.v1",
    "catalog_sha256":hash(catalogBytes),"cases":rows,"category_counts":summary,
    "natural_quality":"NOT_EVALUATED","native_output":"NOT_RUN",
    "native_offline_primary_arm":true,
    "reading_search_exhaustive":false,"fingerprint_schema":"sengen.s88.ordered-grid.v1","scope":"development regression only"]
  let bytes=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys])
  print(String(decoding:bytes,as:UTF8.self))
}
