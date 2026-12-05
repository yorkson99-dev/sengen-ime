// SPDX-License-Identifier: MulanPSL-2.0
// Fixed public diagnostic lattices, not natural-quality gold.
import Foundation
import Dispatch
import Darwin
import SengenPlatformContract

@MainActor func runS7DualAcceptance(_ args: [String]) throws {
  guard args.count == 7 else { throw Failure.invalid }
  let factory = try Data(contentsOf: URL(fileURLWithPath: args[1]))
  let moe = try Data(contentsOf: URL(fileURLWithPath: args[2]))
  try check(hash(factory) == "5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a")
  try check(hash(moe) == "2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910")
  func load(_ path: String, _ pin: String) throws -> Data {
    let u=URL(fileURLWithPath:path).standardizedFileURL
    try check(u.resolvingSymlinksInPath().path==u.path)
    let a=try FileManager.default.attributesOfItem(atPath:u.path)
    try check(((a[.size] as? NSNumber)?.intValue ?? Int.max)<=16*1024*1024)
    let d=try Data(contentsOf:u)
    try check(hash(d)==pin)
    return d
  }
  try check(args[4]=="d018260aa1375a65aa00c97247e7f93a8eeb1ee4b9e3c16e3fe06949e50340dc")
  let t=DispatchTime.now().uptimeNanoseconds
  guard let local=YukibaS7GlyphArtifact.decode(try load(args[3],args[4])),
    let fiction=YukibaS7FictionModel.decode(try load(args[5],args[6])) else { throw Failure.invalid }
  let loadMicros=Double(DispatchTime.now().uptimeNanoseconds-t)/1000
  let probe=try Probe(factory:factory,moe:moe)
  var lattices=[YukibaCandidateLattice](), stats=[String:Int]()
  for target in ["行","重","長","好","還","測試","工作","臺灣","學生","人民","大學","這碗湯","臺灣學生","人民大學"] {
    var readings=probe.readings(target)
    if let k=probe.wordWitness(target), !readings.contains(k) { readings.append(k) }
    for keys in readings {
      _=try probe.graph(keys,homaCheck:true)
      guard let input=YukibaReadingInput(generation:0,syllables:keys),
        let lattice=probe.bridge.snapshot(for:input),
        let base=YukibaR2Decoder().decode(lattice) else { throw Failure.invalid }
      try check(base.isComplete(on:lattice))
      try check(YukibaS6Projection.reachable(target,on:lattice)==true)
      lattices.append(lattice)
      for e in lattice.edges { stats["origin_"+e.origin.rawValue,default:0]+=1 }
    }
  }
  try check(lattices.count==26)
  var results=[String:[String:Int]](), timings=[String:[Double]](), pathDigests=[String:String]()
  for diagnostic in [false,true] {
    for (label,lw,fw) in [("A",0.0,0.0),("B",0.5,0.0),("C",0.0,0.5),("D",0.25,0.25)] {
      guard let decoder=YukibaS7DualDecoder(local:local,fiction:fiction,localWeight:lw,
        fictionWeight:fw,diagnosticMerged:diagnostic) else { throw Failure.invalid }
      let name=(diagnostic ? "diagnostic_" : "protected_")+label
      var s=[String:Int](), paths=[[String]]()
      for lattice in lattices {
        guard let base=YukibaR2Decoder().decode(lattice), let got=decoder.analyze(lattice)
        else { throw Failure.invalid }
        try check(got.path.isComplete(on:lattice))
        s["complete",default:0]+=1
        paths.append(got.path.edgeIDs)
        s["reason_"+got.reason,default:0]+=1
        s["max_states"]=max(s["max_states",default:0],got.states)
        s["max_transitions"]=max(s["max_transitions",default:0],got.transitions)
        s[got.path.text==base.text ? "same_text":"changed_text",default:0]+=1
        s[got.path.edgeIDs==base.edgeIDs ? "same_edges":"changed_edges",default:0]+=1
        let ends = Dictionary(uniqueKeysWithValues:lattice.edges.map { ($0.id,$0.end) })
        let sameSegmentation = got.path.edgeIDs.map { ends[$0] } == base.edgeIDs.map { ends[$0] }
        s[sameSegmentation ? "same_segmentation":"changed_segmentation",default:0]+=1
        if got.reason=="budget" {
          try check(got.path==base && got.states<=64 && got.transitions<=8192)
        }
        if label=="A" || (!diagnostic && lattice.edges.contains(where:{$0.origin == .legacyMerged || $0.origin == .userDictionary})) {
          try check(got.path==base)
        }
        let manual=YukibaReadingInput(generation:0,syllables:lattice.input.syllables,containsManualSelection:true)!
        try check(decoder.decode(YukibaCandidateLattice(input:manual,edges:lattice.edges)!)==nil)
        s["manual_abstained",default:0]+=1
      }
      results[name]=s
      pathDigests[name]=hash(try JSONEncoder().encode(paths))
      var samples=[Double]()
      for rep in 0..<110 {
        for lattice in lattices {
          let begin=DispatchTime.now().uptimeNanoseconds
          let p=decoder.decode(lattice)
          let elapsed=Double(DispatchTime.now().uptimeNanoseconds-begin)/1000
          try check(p?.isComplete(on:lattice)==true)
          if rep>=10 { samples.append(elapsed) }
        }
      }
      samples.sort()
      timings[name]=[0.5,0.95,0.99].map{samples[Int(Double(samples.count-1)*$0)]}
    }
  }
  var usage=rusage()
  getrusage(RUSAGE_SELF,&usage)
  try emit(["scope":"fixed_public_diagnostic_not_independent_quality",
    "lattices":lattices.count,"reachable":lattices.count,"origins":stats,"results":results,"path_digests":pathDigests,
    "p50_p95_p99_us":timings,"model_load_us":loadMicros,"rss_bytes":usage.ru_maxrss,
    "local_sha256":args[4],"fiction_sha256":args[6],"timed_samples_per_mode":2600,
    "warmup_per_mode":260,"weights":["A":[0.0,0.0],"B":[0.5,0.0],"C":[0.0,0.5],"D":[0.25,0.25]]])
}
