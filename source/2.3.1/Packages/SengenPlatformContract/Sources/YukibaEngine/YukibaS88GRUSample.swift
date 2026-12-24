// SPDX-License-Identifier: MulanPSL-2.0
// Research-only listwise sample contract. No storage, admission or training.
public enum YukibaS88GRUSample {
  public enum Split: String, Sendable { case train, calibration, holdout, development }
  public enum Status: String, Sendable {
    case eligible, sourceMissing, retainedMissing, listMissing, noCompetition, invalid
  }
  public struct Label: Sendable, Equatable {
    public let status: Status
    public let positiveIndex: Int?
  }
  public struct Group: Sendable {
    public let family: String
    public let split: Split
    public init(family: String, split: Split) { self.family=family; self.split=split }
  }
  // Identity must come from a separately verified source/event ledger.
  public static func isolated(_ groups: [Group]) -> Bool {
    var seen=[String:Split]()
    for g in groups {
      guard !g.family.isEmpty,g.family.utf8.count<=256 else {return false}
      if let old=seen[g.family],old != g.split {return false}
      seen[g.family]=g.split
    }
    return !groups.isEmpty
  }
  // Label only AFTER reference-independent supply. Raw reachability is a
  // caller-audited diagnostic, not training or source permission.
  public static func label(lattice: YukibaCandidateLattice,
    paths: [YukibaDecodedPath], reference: String, rawReachable: Bool) -> Label {
    let n=lattice.input.syllables.count
    func status(_ s:Status)->Label {.init(status:s,positiveIndex:nil)}
    guard !lattice.input.containsManualSelection,(1...32).contains(n),
      reference.count==n,lattice.edges.count<=256,paths.count<=16,
      lattice.edges.allSatisfy({ ($0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental)
        && $0.text.count==$0.end-$0.start }),
      paths.allSatisfy({$0.isComplete(on:lattice)}),
      Set(paths.map(\.text)).count==paths.count else {return status(.invalid)}
    let chars=Array(reference)
    var reachable=Array(repeating:false,count:n+1);reachable[0]=true
    for start in 0..<n where reachable[start] {
      for edge in lattice.edges where edge.start==start {
        if edge.text.unicodeScalars.elementsEqual(String(chars[edge.start..<edge.end]).unicodeScalars) {
          reachable[edge.end]=true
        }
      }
    }
    if !rawReachable {return status(reachable[n] ? .invalid : .sourceMissing)}
    if !reachable[n] {return status(.retainedMissing)}
    guard let positive=paths.firstIndex(where:{$0.text.unicodeScalars.elementsEqual(reference.unicodeScalars)})
      else {return status(.listMissing)}
    guard paths.count>=2 else {return status(.noCompetition)}
    return .init(status:.eligible,positiveIndex:positive)
  }
}
