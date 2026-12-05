// SPDX-License-Identifier: MulanPSL-2.0
// S8 fixed public engineering comparison; no independent natural labels.
import Foundation
import Dispatch
import Darwin
import SengenPlatformContract
import LexiconAssembly
import SengenYukibaBridge

@MainActor func runS8Acceptance(_ args:[String]) throws {
  guard args.count==5 else { throw Failure.invalid }
  let factory=try Data(contentsOf:URL(fileURLWithPath:args[1]))
  let moe=try Data(contentsOf:URL(fileURLWithPath:args[2]))
  try check(hash(factory)=="5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a")
  try check(hash(moe)=="2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910")
  func modelBytes(_ p:String,_ pin:String) throws -> Data {
    let u=URL(fileURLWithPath:p).standardizedFileURL
    try check(u.resolvingSymlinksInPath().path==u.path)
    let a=try FileManager.default.attributesOfItem(atPath:u.path)
    try check(((a[.size] as? NSNumber)?.intValue ?? Int.max)<=16*1024*1024)
    let data=try Data(contentsOf:u)
    try check(hash(data)==pin)
    return data
  }
  let ld=try modelBytes(args[3],"d018260aa1375a65aa00c97247e7f93a8eeb1ee4b9e3c16e3fe06949e50340dc")
  let fd=try modelBytes(args[4],"2290e943472932f7aa8fbcdfb204e365845434396051b5ec54335354b8d33568")
  guard let local=YukibaS7GlyphArtifact.decode(ld),let fiction=YukibaS7FictionModel.decode(fd),
    let full=YukibaS7DualDecoder(local:local,fiction:fiction,localWeight:0.25,fictionWeight:0.25,diagnosticMerged:true),
    let compact=YukibaS7DualDecoder(local:local,fiction:fiction,localWeight:0.25,fictionWeight:0.25,diagnosticMerged:true,compactContext:true),
    let protected=YukibaS7DualDecoder(local:local,fiction:fiction,localWeight:0.25,fictionWeight:0.25,compactContext:true),
    let rule=YukibaS1Decoder(syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
      semanticModel:.pilot,weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!)
    else { throw Failure.invalid }
  // Optional comparison only; original --s8-real keeps its historical
  // memory and timing scope. Both representations coexist in parity mode.
  var storageParity: YukibaS7DualDecoder?
  var storageDiagnostic: YukibaS7DualDecoder?
  var storagePayload = 0
  var storageScores = [String:Int]()
  if args.first == "--s86-real" {
    guard let packedLocal=YukibaS7GlyphArtifact.decodeCompact(ld),
          let packedFiction=YukibaS7FictionModel.decodeCompact(fd),
          let packed=YukibaS7DualDecoder(compactLocal:packedLocal,compactFiction:packedFiction,
            localWeight:0.25,fictionWeight:0.25,compactContext:true),
          let diagnostic=YukibaS7DualDecoder(compactLocal:packedLocal,compactFiction:packedFiction,
            localWeight:0.25,fictionWeight:0.25,diagnosticMerged:true,compactContext:true)
    else { throw Failure.invalid }
    storageParity=packed
    storageDiagnostic=diagnostic
    guard let scores=s86CheckObservedScores(localData:ld,fictionData:fd,local:local,fiction:fiction,
      packedLocal:packedLocal,packedFiction:packedFiction),
      scores["local_observed_pair"]==39829, scores["fiction_observed_pair"]==25544,
      scores["fiction_context_probe"]==25544, scores["fiction_observed_triple"]==21437
    else { throw Failure.invalid }
    storageScores=scores
    storagePayload=packedLocal.payloadBytes+packedFiction.payloadBytes
  }
  let probe=try Probe(factory:factory,moe:moe)
  var stats=[String:Int](), paths=[[String]](), timings=[String:[Double]](), acceptedMargins=[String:[Double]]()
  func inc(_ k:String) { stats[k,default:0]+=1 }
  func count(_ k:String,_ n:Int) { stats[k,default:0]+=n }
  func peak(_ k:String,_ n:Int) { stats[k]=max(stats[k,default:0],n) }
  func sameEdges(_ a:YukibaCandidateLattice,_ b:YukibaCandidateLattice)->Bool {
    a.edges.count==b.edges.count && zip(a.edges,b.edges).allSatisfy { pair in
      let (x,y)=pair
      return x.id==y.id && x.start==y.start && x.end==y.end && x.text==y.text &&
        x.syllables==y.syllables && x.lexicalScore==y.lexicalScore
    }
  }
  func compare(_ a:YukibaS8Inspection,_ b:YukibaS8Inspection) throws {
    try check(a.baselineLattice==b.baselineLattice && a.lattice==b.lattice &&
      a.baseline==b.baseline && a.retainedBaseline==b.retainedBaseline &&
      a.retention==b.retention && a.rescue==b.rescue && a.agreement==b.agreement && a.protectedOrUnresolved==b.protectedOrUnresolved &&
      a.syntaxSemantic?.path==b.syntaxSemantic?.path && a.glyph?.path==b.glyph?.path && a.target==b.target)
  }
  let syntaxOnly=YukibaS1Decoder(syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!)!
  let semanticOnly=YukibaS1Decoder(semanticModel:.pilot,
    weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!)!
  let localOnly=YukibaS7DualDecoder(local:local,localWeight:0.5,compactContext:true)!
  let fictionOnly=YukibaS7DualDecoder(fiction:fiction,fictionWeight:0.5,compactContext:true)!
  func recordCoordination(_ audit:YukibaS8Inspection,_ target:String) throws {
    let d=audit.agreement, base=audit.retainedBaseline, grid=audit.lattice
    inc("agreement_"+d.reason.rawValue)
    if let glyph=audit.glyph {inc("coordination_glyph_"+glyph.reason)}
    if audit.protectedOrUnresolved {
      try check(d.reason == .protected && d.proposal==nil)
      return
    }
    func record(_ label:String,_ path:YukibaDecodedPath?) throws {
      guard let path else {inc(label+"_unavailable");return}
      try check(path.isComplete(on:grid))
      inc(label+"_complete")
      if path.text != base.text {inc(label+"_text_changed")}
      let ends=Dictionary(uniqueKeysWithValues:grid.edges.map{($0.id,$0.end)})
      if path.edgeIDs.map({ends[$0]}) != base.edgeIDs.map({ends[$0]}) {inc(label+"_boundaries_changed")}
      if path.text==target {inc(label+"_witness_match")}
      paths.append(path.edgeIDs)
    }
    try record("same_grid_lexical",base)
    try record("same_grid_syntax",syntaxOnly.decode(grid))
    try record("same_grid_semantic",semanticOnly.decode(grid))
    try record("same_grid_rules",audit.syntaxSemantic?.path)
    try record("same_grid_local",localOnly.decode(grid))
    try record("same_grid_fiction",fictionOnly.decode(grid))
    try record("same_grid_dual",audit.glyph?.path)
    try record("same_grid_agreement",d.proposal)
    if let p=d.proposal {
      guard let loss=d.lexicalLoss,let rd=d.ruleDelta,let gd=d.glyphDelta,
        let pd=d.posDelta,let sd=d.syntaxDelta,let sem=d.semanticDelta else {throw Failure.invalid}
      try check(d.reason == .agreed && p.edgeIDs==audit.syntaxSemantic?.path.edgeIDs &&
        p.edgeIDs==audit.glyph?.path.edgeIDs && loss<=0.5 && rd>0.1 && gd>0.1)
      for (name,value) in [("lexical_loss",loss),("rule_delta",rd),("glyph_delta",gd),
        ("pos_delta",pd),("syntax_delta",sd),("semantic_delta",sem)] {
        acceptedMargins[name,default:[]].append(value)
      }
    }
    let segmentation=YukibaS8Coordinator.compare(lattice:grid,baseline:base,
      protectedRaw:false,ruleDecoder:rule,glyphDecoder:protected,
      rules:audit.syntaxSemantic,glyph:audit.glyph,allowSegmentationOnly:true)
    inc("segmentation_experiment_"+segmentation.reason.rawValue)
    if segmentation.reason == .segmentationOnly {
      try check(segmentation.proposal?.text==base.text && segmentation.boundariesChanged &&
        !segmentation.textChanged)
      try record("same_grid_segmentation_only",segmentation.proposal)
    }
  }
  var inputs=[YukibaReadingInput]()
  for target in ["行","重","長","好","還","測試","工作","臺灣","學生","人民","大學","這碗湯","臺灣學生","人民大學"] {
    var readings=probe.readings(target)
    if let k=probe.wordWitness(target),!readings.contains(k) { readings.append(k) }
    for keys in readings {
      let input=YukibaReadingInput(generation:0,syllables:keys)!
      _=try probe.graph(keys,homaCheck:true,evaluateWinner:true)
      guard let lattice=probe.bridge.snapshot(for:input),let base=YukibaR2Decoder().decode(lattice),
        let a=full.analyze(lattice),let b=compact.analyze(lattice) else { throw Failure.invalid }
      inc("lattices"); inputs.append(input)
      try check(base.isComplete(on:lattice) && a.path.isComplete(on:lattice) && b.path.isComplete(on:lattice))
      try check(YukibaS6Projection.reachable(target,on:lattice)==true)
      if a.reason=="budget" { inc("full_budget"); try check(a.path==base) }
      if b.reason=="budget" { inc("compact_budget"); try check(b.path==base) }
      if a.reason != "budget" {
        try check(a.path==b.path && a.reason==b.reason)
        inc("exact_nonbudget_parity")
      } else if b.reason != "budget" { inc("budget_recovered") }
      peak("full_states",a.states); peak("compact_states",b.states)
      peak("full_transitions",a.transitions); peak("compact_transitions",b.transitions)
      paths.append(a.path.edgeIDs); paths.append(b.path.edgeIDs)
      // Audited production-path parity can be vacuous when protected.
      // Exercise the same fixed public grid with both storage backends in
      // the explicitly offline diagnostic lane (never personal or live).
      if let storageDiagnostic {
        guard let packed=storageDiagnostic.analyze(lattice) else { throw Failure.invalid }
        try check(b.path==packed.path && b.path.score.bitPattern==packed.path.score.bitPattern &&
          b.reason==packed.reason && b.states==packed.states && b.transitions==packed.transitions)
        try check(packed.path.isComplete(on:lattice))
        inc("storage_diagnostic_parity")
        if packed.transitions>0 { inc("storage_diagnostic_scored") }
        paths.append(packed.path.edgeIDs)
      }
      for start in keys.indices {
        for end in (start+1)...min(keys.count,start+10) {
          let reading=Array(keys[start..<end])
          let original=probe.facade.sengenYukibaReadOnlyCandidates(readings:reading)
          guard let audited=probe.facade.sengenYukibaAuditedCandidates(readings:reading)
          else { throw Failure.invalid }
          try check(original.count==audited.count)
          for (x,y) in zip(original,audited) {
            try check(x.keyArray==y.gram.keyArray && x.current==y.gram.current &&
              x.probability==y.gram.probability && x.previous==y.gram.previous && x.anterior==y.gram.anterior)
            switch y.origin {
            case .factory: inc("raw_factory")
            case .moe: inc("raw_moe")
            case .supplemental: inc("raw_supplemental")
            case .personal: inc("raw_personal")
            case .unresolved: inc("raw_unresolved")
            }
          }
          inc("supplier_spans_equal")
          let after=probe.facade.sengenYukibaReadOnlyCandidates(readings:reading)
          try check(after.count==original.count && zip(after,original).allSatisfy { pair in
            let (x,y)=pair
            return x.keyArray==y.keyArray && x.current==y.current && x.probability==y.probability &&
              x.previous==y.previous && x.anterior==y.anterior
          })
        }
      }
      if let audited=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,syntaxSemantic:rule,glyph:protected,diagnosticTarget:target) {
        try check(sameEdges(lattice,audited.baselineLattice) && audited.baseline==base)
        inc("audited_ready")
        try recordCoordination(audited,target)
        if let storageParity {
          guard let packed=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,
            syntaxSemantic:rule,glyph:storageParity,diagnosticTarget:target)
          else { throw Failure.invalid }
          try compare(audited,packed)
          try check(audited.glyph?.reason==packed.glyph?.reason &&
            audited.glyph?.states==packed.glyph?.states &&
            audited.glyph?.transitions==packed.glyph?.transitions &&
            audited.glyph?.path.score.bitPattern==packed.glyph?.path.score.bitPattern)
          inc("storage_parity")
        }
        let ends = Dictionary(uniqueKeysWithValues: audited.lattice.edges.map { ($0.id,$0.end) })
        let boundaries = audited.retainedBaseline.edgeIDs.compactMap { ends[$0] }
        guard let homaWinner = probe.lastHomaWinner, let homaBoundaries = probe.lastHomaBoundaries
        else { throw Failure.invalid }
        if audited.retainedBaseline.text == homaWinner && boundaries == homaBoundaries {
          inc("offline_homa_baseline_match")
          if audited.agreement.proposal != nil { inc("offline_homa_relative_proposal") }
        } else {
          inc("offline_homa_baseline_mismatch")
        }
        if audited.protectedOrUnresolved {
          try check(audited.glyph==nil && audited.syntaxSemantic==nil); inc("protected")
        }
        if YukibaS6Projection.reachable(target,on:audited.lattice)==true { inc("retained_target") }
        else { inc("retained_target_lost") }
        count("retention_promotions",audited.retention.scoreEvidencePromotions)
        count("glyph_rescue_evaluations",audited.rescue.evaluated)
        count("glyph_rescue_promotions",audited.rescue.promoted)
        if audited.rescue.budgetFallback { inc("glyph_rescue_budget_fallback") }
        if let d=audited.target {
          inc("target_"+d.status.rawValue)
          if d.rawReachable==true && d.baselineReachable==false && d.retainedReachable==true {
            inc("raw_target_recovered_after_pruning")
          }
          if d.retainedReachable==true && d.glyphChosen==false { inc("glyph_target_retained_but_lost") }
          if d.retainedReachable==true && d.rulesChosen==false { inc("rules_target_retained_but_lost") }
        }
        try check(audited.rescue.evaluated<=2048 && audited.rescue.promoted<=16)
        try check(audited.lattice.edges.count<=256)
        let spans = Dictionary(grouping: audited.lattice.edges) { [$0.start,$0.end] }
        try check(spans.values.allSatisfy { $0.count <= 12 })
        if audited.protectedOrUnresolved { try check(audited.rescue.promoted==0) }
        if let g=audited.glyph { paths.append(g.path.edgeIDs); inc("glyph_available") }
        if let s=audited.syntaxSemantic { paths.append(s.path.edgeIDs); inc("rules_available") }
      } else { inc("audited_rejected") }
      let manual=YukibaReadingInput(generation:1,syllables:keys,containsManualSelection:true)!
      try check(probe.bridge.inspectS8(for:manual,mode:.experimentalShadow,glyph:protected)==nil)
      try check(probe.bridge.inspectS8(for:input,glyph:protected)==nil)
      inc("manual_default_safe")
      // Fresh-vs-incremental comparison on the same sequence of actual keys.
      var session=YukibaS8RawSession()
      var generation:UInt64=0
      let sequence=Array(1...keys.count)+Array((1..<keys.count).reversed())
      for n in sequence {
        generation+=1
        let edit=YukibaReadingInput(generation:generation,syllables:Array(keys.prefix(n)))!
        let fresh=probe.bridge.inspectS8(for:edit,mode:.experimentalShadow,syntaxSemantic:rule,glyph:protected)
        guard let cached=probe.bridge.inspectS8Incrementally(session:&session,input:edit,cursor:n,
          mode:.experimentalShadow,syntaxSemantic:rule,glyph:protected) else { throw Failure.invalid }
        try check((fresh==nil)==(cached.inspection==nil))
        if let fresh,let got=cached.inspection { try compare(fresh,got) }
        inc("cache_parity"); count("cache_queries",cached.queried); count("cache_reuse",cached.reused)
      }
    }
  }
  try check(inputs.count==26)
  // Additional public engineering witnesses for the known pruning failure.
  // Unlike the original 26 cases, these may legitimately be missing at R1.
  for text in ["碗","這碗湯","一碗湯","喝一碗湯","那碗湯"] {
    var keys=[String](), valid=true
    for scalar in text {
      guard let witness=probe.readings(String(scalar)).first(where:{$0.count==1})
      else {valid=false;break}
      keys+=witness
    }
    guard valid,let input=YukibaReadingInput(generation:0,syllables:keys)
    else {inc("extra_rescue_no_witness");continue}
    inc("extra_rescue_witness")
    guard let off=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,diagnosticTarget:text),
      let on=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,glyph:protected,diagnosticTarget:text),
      let before=off.target,let after=on.target else {inc("extra_rescue_rejected");continue}
    try check(off.baselineLattice==on.baselineLattice && off.baseline==on.baseline &&
      before.rawReachable==after.rawReachable)
    try check(on.rescue.evaluated<=2048 && on.rescue.promoted<=16)
    inc("extra_rescue_"+after.status.rawValue)
    if let storageParity {
      guard let packed=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,
        glyph:storageParity,diagnosticTarget:text) else { throw Failure.invalid }
      try compare(on,packed)
      try check(on.glyph?.reason==packed.glyph?.reason &&
        on.glyph?.states==packed.glyph?.states && on.glyph?.transitions==packed.glyph?.transitions)
      inc("storage_extra_parity")
    }
    if before.retainedReachable==false && after.retainedReachable==true {inc("extra_rescue_restored")}
    if before.retainedReachable==true && after.retainedReachable==false {inc("extra_rescue_lost")}
    if on.protectedOrUnresolved {try check(on.rescue.promoted==0 && on.glyph==nil)}
    if let path=on.glyph?.path {try check(path.isComplete(on:on.lattice));paths.append(path.edgeIDs)}
  }
  for rep in 0..<12 {
    for input in inputs {
      let t=DispatchTime.now().uptimeNanoseconds
      _=probe.bridge.inspectS8(for:input,mode:.experimentalShadow,syntaxSemantic:rule,glyph:protected)
      if rep>=2 { timings["audited_capture_retention_decode",default:[]].append(Double(DispatchTime.now().uptimeNanoseconds-t)/1000) }
    }
  }
  let percentiles=timings.mapValues { a in
    let s=a.sorted(); return [0.5,0.95,0.99].map { s[Int(Double(s.count-1)*$0)] }
  }
  var usage=rusage(); getrusage(RUSAGE_SELF,&usage)
  if storageParity != nil {
    try check(stats["storage_parity"]==26 && stats["storage_diagnostic_parity"]==26 &&
      (stats["storage_diagnostic_scored"] ?? 0)>0)
  }
  try emit(["scope":storageParity == nil ? "S8_fixed_public_engineering_not_natural_quality" : "S86_storage_parity_both_models_resident_not_rss_comparison",
    "storage_payload_bytes":storagePayload,"storage_score_parity":storageScores,"stats":stats,
    "path_digest":hash(try JSONEncoder().encode(paths)),"p50_p95_p99_us":percentiles,
    "accepted_margin_min_max":acceptedMargins.mapValues { [$0.min()!, $0.max()!] },
    "rss_bytes":usage.ru_maxrss,"timed_samples":260,"warmup":52])
}
