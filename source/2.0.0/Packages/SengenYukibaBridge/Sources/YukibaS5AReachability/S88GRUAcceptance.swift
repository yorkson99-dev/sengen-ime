// SPDX-License-Identifier: MulanPSL-2.0
// Existing public development runner; zero-weight pipeline check only.
import Foundation
import Dispatch
import SengenPlatformContract

func s88GRUPipeline(_ lattice: YukibaCandidateLattice, decoder: YukibaS1Decoder,
  reference: String, rawReachable: Bool) -> [String:Any] {
  let started=DispatchTime.now().uptimeNanoseconds
  var calls=0, transitions=0
  let workLimit=32768
  func report(_ status:String)->[String:Any] {
    ["status":status,"model":"ZERO_WEIGHT_SYNTHETIC_NOT_TRAINED",
      "score_calls":calls,"score_transitions":transitions,
      "elapsed_ns":DispatchTime.now().uptimeNanoseconds-started,
      "scope":"development_pipeline_only"]
  }
  guard let baseline=decoder.analyze(lattice)?.path else {return report("DP_UNAVAILABLE")}
  func total(_ edges:[YukibaCandidateEdge])->Double? {
    guard let end=edges.last?.end,
      transitions<=workLimit-decoder.maximumEvaluatedTransitions,
      let input=YukibaReadingInput(generation:lattice.input.generation,
        syllables:Array(lattice.input.syllables.prefix(end))),
      let fixed=YukibaCandidateLattice(input:input,edges:edges) else {return nil}
    calls+=1
    guard let result=decoder.analyze(fixed),result.path.edgeIDs==edges.map(\.id) else {return nil}
    transitions+=result.trace.transitionsEvaluated
    return result.trace.total
  }
  guard let list=YukibaS88GRUPathResearch.supply(lattice:lattice,baseline:baseline,
    totalScore:total) else {return report("SUPPLY_DECLINED")}
  let glyphs=Set(lattice.edges.flatMap { Array($0.text) }).sorted {String($0)<String($1)}
  let v=max(2,glyphs.count)
  guard v<=8192,let w=YukibaS88GRU.Weights(vocabulary:v,embeddingSize:1,hiddenSize:1,
    embedding:Array(repeating:0,count:v),inputMatrix:[0,0,0],recurrentMatrix:[0,0,0],
    inputBias:[0,0,0],recurrentBias:[0,0,0],outputMatrix:Array(repeating:0,count:v),
    outputBias:Array(repeating:0,count:v)) else {return report("FIXTURE_UNAVAILABLE")}
  let vocabulary=Dictionary(uniqueKeysWithValues:glyphs.enumerated().map{($0.element,$0.offset)})
  guard let result=YukibaS88GRUPathResearch.rerank(lattice:lattice,baseline:baseline,
    alternatives:Array(list.paths.dropFirst()),model:.init(weights:w),vocabulary:vocabulary)
    else {return report("RERANK_DECLINED")}
  let label=YukibaS88GRUSample.label(lattice:lattice,paths:list.paths,
    reference:reference,rawReachable:rawReachable)
  var row=report(result.path==baseline ? "NEUTRAL_EQUIVALENT" : "NEUTRAL_REGRESSION")
  row["paths"]=list.paths.count;row["expansions"]=list.expansions
  row["discarded"]=list.discarded;row["label_status"]=label.status.rawValue
  row["reference_in_list"]=list.paths.contains{$0.text==reference}
  row["baseline_reference"]=baseline.text==reference
  row["neural_work"]=result.work
  return row
}
