// SPDX-License-Identifier: MulanPSL-2.0
// R29: one detached, read-only, paired A/B replay of the actual native bridge.
// The fixed regression is not a natural validation set and is never training.
import Foundation
import Dispatch
import SengenComposition
import LexiconAssembly
import SengenYukibaBridge
import YukibaEngine

private struct T2ABCase: Decodable, Sendable {
  let id: String
  let readings: [String]
  let expected: String
}

private struct T2ABCatalog: Decodable {
  let schema: String
  let cases: [T2ABCase]
}

private let t2ABFixed: [T2ABCase] = [
  .init(id:"K01",readings:["ㄓㄜˋ","ㄨㄢˇ","ㄇㄧㄢˋ"],expected:"這碗麵"),
  .init(id:"K02",readings:["ㄧ","ㄨㄢˇ","ㄇㄧㄢˋ"],expected:"一碗麵"),
  .init(id:"K03",readings:["ㄧ","ㄨㄢˇ","ㄊㄤ"],expected:"一碗湯"),
  .init(id:"K04",readings:["ㄕˊ","ㄨㄢˇ","ㄊㄤ"],expected:"十碗湯"),
  .init(id:"K05",readings:["ㄏㄜ","ㄌㄜ˙","ㄧ","ㄨㄢˇ"],expected:"喝了一碗"),
  .init(id:"K06",readings:["ㄕㄨㄟˋ","ㄌㄜ˙","ㄧ","ㄨㄢˇ"],expected:"睡了一晚"),
  .init(id:"K07",readings:["ㄓㄨˋ","ㄌㄜ˙","ㄙㄢ","ㄨㄢˇ"],expected:"住了三晚"),
  .init(id:"K08",readings:["ㄐㄧㄣ","ㄊㄧㄢ","ㄨㄢˇ","ㄕㄤˋ"],expected:"今天晚上"),
  .init(id:"K09",readings:["ㄋㄚˋ","ㄅㄟ","ㄕㄨㄟˇ"],expected:"那杯水"),
  .init(id:"K10",readings:["ㄙㄢ","ㄅㄣˇ","ㄕㄨ"],expected:"三本書"),
  .init(id:"K11",readings:["ㄧ","ㄓ","ㄇㄠ"],expected:"一隻貓"),
  .init(id:"K12",readings:["ㄧ","ㄨㄢˇ","ㄈㄢˋ"],expected:"一碗飯"),
  .init(id:"K13",readings:["ㄨㄛˇ","ㄗㄞˋ","ㄎㄢˋ","ㄕㄨ"],expected:"我在看書"),
  .init(id:"K14",readings:["ㄗㄞˋ","ㄕˋ","ㄧ","ㄘˋ"],expected:"再試一次"),
  .init(id:"K15",readings:["ㄒㄧㄥˊ","ㄕˇ","ㄑㄩㄢˊ","ㄌㄧˋ"],expected:"行使權利"),
  .init(id:"K16",readings:["ㄐㄧㄣ","ㄨㄢˇ","ㄒㄧㄡ","ㄒㄧˊ"],expected:"今晚休息"),
]

private enum T2ABError: Error { case arguments, asset, catalog, unsafePair, source }

private func t2ABPinned(_ path: String, sha: String, limit: Int) throws -> Data {
  let url = URL(fileURLWithPath:path).standardizedFileURL
  let attributes = try FileManager.default.attributesOfItem(atPath:url.path)
  guard url.resolvingSymlinksInPath().path == url.path,
    attributes[.type] as? FileAttributeType == .typeRegular,
    let size = (attributes[.size] as? NSNumber)?.intValue,
    size >= 0, size <= limit else { throw T2ABError.asset }
  let bytes = try Data(contentsOf:url,options:[.mappedIfSafe])
  guard bytes.count == size, hash(bytes) == sha else { throw T2ABError.asset }
  return bytes
}

// Observations are in memory only, in the private detached replay process.
// No candidate/reading/model contents are emitted. Lock covers Sendable
// provider callback state; no background worker or live input client.
private final class T2ABCapture: @unchecked Sendable {
  private let lock = NSLock()
  private var inputHash: String?
  private var inputCalls = 0
  private var rawReachable: Bool?
  private var rawCount: Int?
  private var preparation: YukibaS1Preparation?
  private var analysis: YukibaS1Analysis?

  func record(_ input: SengenComposition.PrimaryRouteInput, expected: String) {
    let rows: [[String:Any]] = input.candidates.map {
      ["s":$0.start,"e":$0.end,"g":$0.gram.current,"k":$0.gram.keyArray,
       "p":String($0.gram.probability.bitPattern),"b":String($0.gram.backoff.bitPattern)]
    }
    let payload: [String:Any] = [
      "readings":input.readings,"candidates":rows,
      "preceding":input.precedingContext ?? "","append":input.appendPrefix ?? "",
      "overflow":input.allowsNativeSingleReadingOverflow
    ]
    let digest = (try? JSONSerialization.data(withJSONObject:payload,options:[.sortedKeys])).map(hash)
    let raw = reachable(expected,count:input.readings.count,
      edges:input.candidates.map { Edge(start:$0.start,end:$0.end,text:$0.gram.current) })
    lock.lock(); defer { lock.unlock() }
    inputCalls += 1; inputHash = digest
    rawReachable = raw; rawCount = input.candidates.count
  }

  func observe(_ prep: YukibaS1Preparation, _ result: YukibaS1Analysis?) {
    lock.lock(); defer { lock.unlock() }
    preparation = prep; analysis = result
  }

  func report(expected: String) -> [String:Any] {
    lock.lock(); defer { lock.unlock() }
    var row: [String:Any] = ["provider_calls":inputCalls]
    if let inputHash { row["input_sha256"] = inputHash }
    if let rawReachable { row["raw_reachable"] = rawReachable }
    if let rawCount { row["raw_count"] = rawCount }
    if let preparation {
      row["preparation"] = preparation.failure.rawValue
      row["retained_count"] = preparation.metrics.candidatesRetained
      row["promotions"] = preparation.metrics.scoreEvidencePromotions
      row["retention_evaluations"] = preparation.metrics.nativeEvidenceEvaluations
      if let lattice = preparation.lattice {
        row["retained_reachable"] = reachable(expected,count:lattice.input.syllables.count,
          edges:lattice.edges.map { Edge(start:$0.start,end:$0.end,text:$0.text) })
      }
    }
    if let analysis {
      row["dp_correct"] = analysis.path.text == expected
      row["dp_transitions"] = analysis.trace.transitionsEvaluated
      row["dp_peak_states"] = analysis.trace.maximumBoundaryStates
      row["dp_score"] = analysis.trace.total
    }
    return row
  }
}

@MainActor func runT2RetentionAB(_ args: [String]) throws {
  // R6 has a genuinely EMPTY MOE delta: do not reuse the old Probe's
  // 1800-entry condition or the retired Homa winner modes.
  #if !SENGEN_T1_R6_ASSETS || !SENGEN_SPLIT_ASSETS || !SENGEN_YUKIBA_EXCLUSIVE_BUILD
  throw T2ABError.arguments
  #else
  guard (4...5).contains(args.count) else { throw T2ABError.arguments }
  let directory = URL(fileURLWithPath:args[1]).standardizedFileURL
  let specs: [(String,String,Int)] = [
    (directory.appendingPathComponent("ChihaneLanguage.txtMap").path,
      "4485648b54a633e58424b8ab5f939f9cbacca934425fa80ed462c7e8ab22f7de",128*1024*1024),
    (directory.appendingPathComponent("SengenFunctional.txtMap").path,
      "ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf",4*1024*1024),
    (directory.appendingPathComponent("MOE/SengenMOEIndex.tsv").path,
      "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",0),
    (args[2],"d018260aa1375a65aa00c97247e7f93a8eeb1ee4b9e3c16e3fe06949e50340dc",664314),
    (args[3],"2290e943472932f7aa8fbcdfb204e365845434396051b5ec54335354b8d33568",602260)
  ]
  let assets = try specs.map { try t2ABPinned($0.0,sha:$0.1,limit:$0.2) }
  guard let local = YukibaS7GlyphArtifact.decodeCompact(assets[3]),
    let fiction = YukibaS7FictionModel.decodeCompact(assets[4]),
    let glyph = YukibaS7DualDecoder(compactLocal:local,compactFiction:fiction,
      localWeight:0.25,fictionWeight:0.25,compactContext:true),
    let syntax = YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5,
      aspectVerbBonus:2,standaloneNumeralEnabled:true),
    let weights = YukibaS1Weights(lexical:1,ngram:0,pos:0),
    let light = YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
      classifierCompatibility:true,nativeUnified:true,weights:weights,
      maximumStatesPerBoundary:16,maximumEvaluatedTransitions:2048),
    let full = YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
      classifierCompatibility:true,nativeUnified:true,glyphDecoder:glyph,weights:weights,
      maximumStatesPerBoundary:64,maximumEvaluatedTransitions:8192)
  else { throw T2ABError.asset }

  var additional = [T2ABCase]()
  var catalogHash: String?
  if args.count == 5 {
    let url = URL(fileURLWithPath:args[4]).standardizedFileURL
    let attributes = try FileManager.default.attributesOfItem(atPath:url.path)
    guard url.resolvingSymlinksInPath().path == url.path,
      attributes[.type] as? FileAttributeType == .typeRegular,
      let size = (attributes[.size] as? NSNumber)?.intValue, size > 0, size <= 2*1024*1024
    else { throw T2ABError.catalog }
    let bytes = try Data(contentsOf:url)
    guard bytes.count == size else { throw T2ABError.catalog }
    let catalog = try JSONDecoder().decode(T2ABCatalog.self,from:bytes)
    guard catalog.schema == "sengen.t2.ab.local-catalog.v1",
      (1...1000).contains(catalog.cases.count),
      Set(catalog.cases.map(\.id)).count == catalog.cases.count,
      Set(catalog.cases.map(\.expected)).count == catalog.cases.count,
      catalog.cases.allSatisfy({ item in
        item.id.hasPrefix("N") && item.id.count <= 24 &&
        item.id.utf8.allSatisfy { (48...57).contains($0) || $0 == 78 } &&
        (1...32).contains(item.readings.count) && item.expected.count == item.readings.count &&
        item.expected.unicodeScalars.allSatisfy { $0.properties.isIdeographic } &&
        YukibaReadingInput(generation:0,syllables:item.readings) != nil &&
        !t2ABFixed.contains(where: { $0.expected == item.expected })
      }) else { throw T2ABError.catalog }
    additional = catalog.cases; catalogHash = hash(bytes)
  }

  let factory = FactoryDictionary()
  try factory.connectSplit(language:assets[0],functional:assets[1])
  try SengenMoeLexicon.load(data:assets[2])
  guard factory.isComplete, SengenMoeLexicon.entryCount == 0 else { throw T2ABError.asset }
  LXAssembly.LXFacade.asyncLoadingUserData = false
  let facade = LXAssembly.LXFacade(isCHS:false,locator:DisabledUserDataLocator(),factory:factory)
  facade.setOptions {
    $0.isCassetteEnabled = false; $0.bypassUserPhrasesData = true
    $0.fetchSuggestionsFromPerceptionOverrideModel = false
    $0.isPhraseReplacementEnabled = false; $0.partialMatchEnabled = false
  }
  typealias Batch = YukibaNativePrimaryPrototype.AuthorizedGram
  let revision = facade.sengenYukibaReadOnlyRevision
  var rows = [[String:Any]]()
  var summaries = [String:[String:Int]]()

  func runArm(_ item:T2ABCase, source:[[String]:[Batch]], decoder:YukibaS1Decoder,
              strategy:YukibaNativeRetentionStrategy, light:Bool) -> [String:Any] {
    let capture = T2ABCapture()
    let keys = item.readings
    let a = SengenComposition.Assembler(gramQuerier:{ possible in
      source[possible.map(\.first)]?.map(\.gram) ?? []
    })
    a.yukibaExclusiveEnabled = true
    a.yukibaEventUsesLightContext = light
    a.primaryEventRouteProvider = { input in
      guard input.readings == keys else { return nil }
      capture.record(input,expected:item.expected)
      return YukibaNativePrimaryPrototype.decode(input,batches:source,contextDecoder:decoder,
        researchRetention:strategy,researchObservation:{ prep,result in
          capture.observe(prep,result)
        })
    }
    let start = DispatchTime.now().uptimeNanoseconds
    var threw = false
    do { try a.insertKeys(keys.map { .singleKey($0) }) } catch { threw = true }
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    var row = capture.report(expected:item.expected)
    let complete = !threw && a.actualKeys == keys && a.assembledSentence.flatMap(\.keyArray) == keys
    row["complete"] = complete
    row["effective_correct"] = complete && a.assembledSentence.values.joined() == item.expected
    row["adopted"] = a.lastPrimaryRoute == .adopted
    row["outcome"] = a.lastExclusiveOutcome.rawValue
    row["primary_rejection"] = a.lastPrimaryRejection.rawValue
    row["homa_runs"] = a.totalAssemblyHomaRuns
    row["elapsed_ns"] = elapsed
    return row
  }

  // One real supplier snapshot per case; both arms/lanes consume it verbatim.
  // Explicit reading probes, not recovered historical IMK key events.
  for (index,item) in (t2ABFixed + additional).enumerated() {
    let group = index < t2ABFixed.count ? "regression" : "local_catalog"
    let keys = item.readings
    var source = [[String]:[Batch]]()
    var sourceFailure: String?
    var count = 0
    spanLoop: for start in keys.indices {
      for end in (start+1)...min(keys.count,start+10) {
        let reading = Array(keys[start..<end])
        if source[reading] == nil {
          guard let audited = facade.sengenYukibaAuditedCandidates(readings:reading) else {
            sourceFailure = "SOURCE_AUDIT_REJECTED"; break spanLoop
          }
          var batch = [Batch]()
          for hit in audited {
            let origin: YukibaLexiconOrigin
            switch hit.origin {
            case .factory: origin = .factory
            case .moe: origin = .moeConcised
            case .supplemental: origin = .supplemental
            case .personal, .unresolved:
              sourceFailure = "SOURCE_ORIGIN_REJECTED"; break spanLoop
            }
            guard hit.gram.isUnigram, hit.gram.keyArray == reading,
              hit.gram.probability.isFinite, hit.gram.backoff.isFinite else {
              sourceFailure = "SOURCE_GRAM_REJECTED"; break spanLoop
            }
            batch.append(.init(gram:hit.gram,origin:origin))
          }
          source[reading] = batch
        }
        let size = source[reading]?.count ?? 0
        guard size <= (reading.count == 1 ? 768 : 256),
          count <= 4096 - size else {
          sourceFailure = "SOURCE_CAP"; break spanLoop
        }
        count += size
      }
    }
    guard facade.sengenYukibaReadOnlyRevision == revision else { throw T2ABError.source }

    for (lane,decoder) in [("light",light),("full",full)] {
      let bucket = group + "_" + lane
      summaries[bucket,default:[:]]["cases",default:0] += 1
      if let sourceFailure {
        summaries[bucket,default:[:]][sourceFailure,default:0] += 1
        rows.append(["id":item.id,"group":group,"lane":lane,"status":sourceFailure])
        continue
      }
      let a: [String:Any], b: [String:Any]
      if index % 2 == 0 {
        a = runArm(item,source:source,decoder:decoder,strategy:.baseline,light:lane=="light")
        b = runArm(item,source:source,decoder:decoder,strategy:.sameSpanAlternatives,light:lane=="light")
      } else {
        b = runArm(item,source:source,decoder:decoder,strategy:.sameSpanAlternatives,light:lane=="light")
        a = runArm(item,source:source,decoder:decoder,strategy:.baseline,light:lane=="light")
      }
      guard (a["homa_runs"] as? UInt64 ?? UInt64.max) == 0, (b["homa_runs"] as? UInt64 ?? UInt64.max) == 0
      else { throw T2ABError.unsafePair }
      let ac = a["provider_calls"] as? Int ?? 0, bc = b["provider_calls"] as? Int ?? 0
      var status = "PROVIDER_UNAVAILABLE"
      if ac == 1, bc == 1 {
        guard let ah = a["input_sha256"] as? String, let bh = b["input_sha256"] as? String,
          ah == bh else { throw T2ABError.unsafePair }
        status = "PAIRED_INPUT"
        summaries[bucket,default:[:]]["paired_inputs",default:0] += 1
        if a["raw_reachable"] as? Bool == true {
          summaries[bucket,default:[:]]["raw_reachable",default:0] += 1
        }
        if a["retained_reachable"] as? Bool == true {
          summaries[bucket,default:[:]]["a_retained",default:0] += 1
        }
        if b["retained_reachable"] as? Bool == true {
          summaries[bucket,default:[:]]["b_retained",default:0] += 1
        }
        if a["retained_reachable"] as? Bool == true && b["retained_reachable"] as? Bool == false {
          summaries[bucket,default:[:]]["retention_lost",default:0] += 1
        }
        if a["retained_reachable"] as? Bool == false && b["retained_reachable"] as? Bool == true {
          summaries[bucket,default:[:]]["retention_recovered",default:0] += 1
        }
        if let adp = a["dp_correct"] as? Bool, let bdp = b["dp_correct"] as? Bool {
          summaries[bucket,default:[:]]["paired_dp",default:0] += 1
          if adp { summaries[bucket,default:[:]]["a_dp_correct",default:0] += 1 }
          if bdp { summaries[bucket,default:[:]]["b_dp_correct",default:0] += 1 }
          if !adp && bdp { summaries[bucket,default:[:]]["dp_fixed",default:0] += 1 }
          if adp && !bdp { summaries[bucket,default:[:]]["dp_broken",default:0] += 1 }
        }
      } else if ac != bc || ac > 1 || bc > 1 {
        status = "PROVIDER_CALL_COUNT_UNPAIRED"
      }
      for (name,arm) in [("a",a),("b",b)] {
        if arm["adopted"] as? Bool == true {
          summaries[bucket,default:[:]][name+"_adopted",default:0] += 1
        }
        if arm["complete"] as? Bool == true {
          summaries[bucket,default:[:]][name+"_complete",default:0] += 1
        }
        if arm["effective_correct"] as? Bool == true {
          summaries[bucket,default:[:]][name+"_effective_correct",default:0] += 1
        }
      }
      if status == "PAIRED_INPUT", a["complete"] as? Bool == true, b["complete"] as? Bool == true {
        let aa = a["effective_correct"] as? Bool == true, bb = b["effective_correct"] as? Bool == true
        summaries[bucket,default:[:]]["paired_complete",default:0] += 1
        if !aa && bb { summaries[bucket,default:[:]]["effective_fixed",default:0] += 1 }
        if aa && !bb { summaries[bucket,default:[:]]["effective_broken",default:0] += 1 }
      }
      rows.append(["id":item.id,"group":group,"lane":lane,"status":status,
        "source_count":count,"a":a,"b":b])
    }
  }
  for spec in specs { _ = try t2ABPinned(spec.0,sha:spec.1,limit:spec.2) }
  guard facade.sengenYukibaReadOnlyRevision == revision else { throw T2ABError.source }
  let report: [String:Any] = [
    "schema":"sengen.t2.ab.replay.v1","asset_sha256":specs.map { $0.1 },
    "fixed_cases":t2ABFixed.count,"local_catalog_cases":additional.count,
    "local_catalog_sha256":catalogHash as Any? ?? NSNull(),
    "local_catalog_independence":"CALLER_ATTESTATION_REQUIRED",
    "natural_quality":"NOT_CERTIFIED","imk":"NOT_RUN","training_admitted":0,
    "timing":"one-shot detached assembler; alternating order, not key-to-client latency",
    "summaries":summaries,"rows":rows
  ]
  let bytes = try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
  guard let output = String(data:bytes,encoding:.utf8) else { throw T2ABError.source }
  print(output)
  #endif
}
