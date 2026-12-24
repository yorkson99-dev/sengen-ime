// SPDX-License-Identifier: MulanPSL-2.0
// Offline fixed-list reranking, never a production decoder or supplier.
public enum YukibaS88GRUPathResearch {
  public struct Result: Sendable, Equatable {
    public let path: YukibaDecodedPath
    public let neuralGain: Double
    public let work: Int
  }

  // The baseline and alternatives must use the SAME existing scoring scale.
  // The caller supplies a bounded, reference-independent list, baseline first.
  public static func rerank(lattice: YukibaCandidateLattice,
    baseline: YukibaDecodedPath, alternatives: [YukibaDecodedPath],
    model: YukibaS88GRU, vocabulary: [Character:Int], committed: [Int?] = [],
    maximumGain: Double = 1, protected: Bool = false) -> Result? {
    let n=lattice.input.syllables.count
    guard !protected, !lattice.input.containsManualSelection, (1...32).contains(n),
      lattice.edges.count <= 256, alternatives.count <= 15, committed.count <= 64,
      vocabulary.count <= model.weights.vocabulary,
      Set(vocabulary.values).count == vocabulary.count,
      vocabulary.values.allSatisfy({ (0..<model.weights.vocabulary).contains($0) }),
      maximumGain.isFinite, (0...2).contains(maximumGain),
      lattice.edges.allSatisfy({ ($0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental)
        && $0.text.count == $0.end-$0.start && $0.end-$0.start <= 10 }) else { return nil }
    let paths=[baseline]+alternatives
    let byID=Dictionary(uniqueKeysWithValues:lattice.edges.map { ($0.id,$0) })
    let h=model.weights.hiddenSize, e=model.weights.embeddingSize
    let work=(committed.count+paths.count*n)*3*h*(e+h)+paths.count*n*h
    guard work <= 32_000_000 else { return nil }
    var seen=Set<[String]>()
    var tokenLists=[[Int]]()
    for path in paths {
      guard path.edgeIDs.count <= n, path.score <= baseline.score,
        seen.insert(path.edgeIDs).inserted, path.isComplete(on:lattice),
        path.edgeIDs.compactMap({byID[$0]?.text}).joined().unicodeScalars.elementsEqual(path.text.unicodeScalars)
      else { return nil }
      let tokens=path.text.compactMap { vocabulary[$0] }
      guard tokens.count == n else { return nil }
      tokenLists.append(tokens)
    }
    guard let seed=model.seed(committed:committed,composition:[]) else { return nil }
    var scores=[Double]()
    for tokens in tokenLists {
      var state=seed, sum=0.0
      for token in tokens {
        guard let logit=model.logit(token:token,state:state),
          let next=model.step(token:token,state:state) else { return nil }
        sum += Double(logit); state=next
      }
      guard sum.isFinite else { return nil }
      scores.append(sum)
    }
    var winner=0, best=baseline.score, gain=0.0
    for i in paths.indices.dropFirst() {
      let delta=max(-maximumGain,min(maximumGain,(scores[i]-scores[0])/Double(n)))
      let total=paths[i].score+delta
      guard total.isFinite else { return nil }
      // Stable baseline-first ties; no promotion solely for different segmentation.
      if total>best { winner=i;best=total;gain=delta }
    }
    let selected=paths[winner]
    guard let path=YukibaDecodedPath(generation:selected.generation,edgeIDs:selected.edgeIDs,
      text:selected.text,score:best),path.isComplete(on:lattice) else { return nil }
    return .init(path:path,neuralGain:gain,work:work)
  }
}


extension YukibaS88GRUPathResearch {
  public struct AutomaticResult: Sendable, Equatable {
    public let result: Result
    public let alternatives: Int
    public let expansions: Int
    public let discarded: Int
  }

  public struct Supply: Sendable, Equatable {
    public let paths: [YukibaDecodedPath]
    public let expansions: Int
    public let discarded: Int
  }

  // Reuse the S8.8-B offline beam on the unchanged retained lattice.
  // The caller must supply the baseline decoder's TOTAL prefix score,
  // not gold, not a neural score, and not an incremental contribution.
  public static func supply(lattice: YukibaCandidateLattice,
    baseline: YukibaDecodedPath, width: Int = 16, expansionLimit: Int = 8192,
    protected: Bool = false,
    totalScore: ([YukibaCandidateEdge]) -> Double?) -> Supply? {
    guard !protected, !lattice.input.containsManualSelection,
      (1...32).contains(lattice.input.syllables.count), lattice.edges.count <= 256,
      (1...16).contains(width), (1...8192).contains(expansionLimit),
      baseline.isComplete(on:lattice) else { return nil }
    let byID=Dictionary(uniqueKeysWithValues:lattice.edges.map { ($0.id,$0) })
    let baselineEdges=baseline.edgeIDs.compactMap { byID[$0] }
    // Do not silently compare scores from different scales.
    guard let score=totalScore(baselineEdges),score==baseline.score,
      let search=YukibaS88PathResearch.searchTotal(lattice,width:width,
        expansionLimit:expansionLimit,totalScore:totalScore),
      !search.budgetExhausted,!search.paths.isEmpty,
      search.paths.allSatisfy({ $0.score <= baseline.score }) else { return nil }
    // Different segmentations of identical glyph text do not consume all
    // the neural comparison slots. Keep the best score in search order.
    var surfaces=Set<String>([baseline.text])
    let alternatives=Array(search.paths.filter { surfaces.insert($0.text).inserted }.prefix(15))
    return .init(paths:[baseline]+alternatives,expansions:search.expansions,
      discarded:search.discarded)
  }

  public static func automatic(lattice: YukibaCandidateLattice,
    baseline: YukibaDecodedPath, model: YukibaS88GRU,
    vocabulary: [Character:Int], committed: [Int?] = [],
    width: Int = 16, expansionLimit: Int = 8192, maximumGain: Double = 1,
    protected: Bool = false,
    totalScore: ([YukibaCandidateEdge]) -> Double?) -> AutomaticResult? {
    guard let list=supply(lattice:lattice,baseline:baseline,width:width,
      expansionLimit:expansionLimit,protected:protected,totalScore:totalScore),
      let result=rerank(lattice:lattice,baseline:baseline,alternatives:Array(list.paths.dropFirst()),
        model:model,vocabulary:vocabulary,committed:committed,maximumGain:maximumGain,
        protected:protected) else {return nil}
    return .init(result:result,alternatives:list.paths.count-1,
      expansions:list.expansions,discarded:list.discarded)
  }
}
