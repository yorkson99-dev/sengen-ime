// SPDX-License-Identifier: MulanPSL-2.0
// Offline research; deterministic bounded candidate diversity, not an exact oracle.
enum YukibaS88DiverseBeam {
  private struct Identity<Key: Hashable, Path: Hashable>: Hashable {
    let state: Key
    let path: Path
  }
  struct Result<Value> {
    let winners: [Value]
    let transitions: Int
    let merged: Int
    let pruned: Int
    let budgetPruned: Int
    let peakStates: Int
    let budgetExhausted: Bool
  }

  static func search<Key: Hashable, Path: Hashable, Value>(
    length: Int, spans: [(start: Int, end: Int)], width: Int, limit: Int,
    initial: (Key, Value), better: (Value, Value) -> Bool,
    path: (Value) -> Path, surface: (Value) -> String,
    advance: (Key, Value, Int, Int) -> YukibaS88StateBeam.Expansion<Key, Value>
  ) -> Result<Value>? {
    guard (1...32).contains(length), (1...64).contains(width),
      (1...32768).contains(limit), spans.count <= 4096,
      spans.allSatisfy({ $0.start >= 0 && $0.end > $0.start && $0.end <= length }) else { return nil }
    typealias ID = Identity<Key, Path>
    var outgoing = Array(repeating: [Int](), count: length)
    for (index, span) in spans.enumerated() { outgoing[span.start].append(index) }
    var tables = Array(repeating: [ID: Value](), count: length + 1)
    tables[0][ID(state:initial.0,path:path(initial.1))] = initial.1
    var transitions = 0, merged = 0, pruned = 0, budgetPruned = 0, peak = 1
    func exhausted() -> Result<Value> {
      Result(winners:[],transitions:transitions,merged:merged,pruned:pruned,
        budgetPruned:budgetPruned,peakStates:peak,budgetExhausted:true)
    }
    // Reserve roughly half the slots for score leaders, then distinct
    // surfaces, then fill. Limit each future-equivalent state to two paths.
    // This online bounded approximation may depend on fixed edge order.
    func select(_ pool: [ID: Value], capacity: Int) -> [ID: Value] {
      let ranked = pool.sorted { better($0.value,$1.value) }
      var selected = [ID:Value](), perState = [Key:Int](), surfaces = Set<String>()
      func add(_ id:ID,_ value:Value) {
        guard selected.count < capacity, selected[id] == nil,
          perState[id.state,default:0] < 2 else { return }
        selected[id] = value
        perState[id.state,default:0] += 1
        surfaces.insert(surface(value))
      }
      let leaders = max(1,(capacity+1)/2)
      for (id,value) in ranked where selected.count < leaders { add(id,value) }
      for (id,value) in ranked where !surfaces.contains(surface(value)) { add(id,value) }
      for (id,value) in ranked { add(id,value) }
      return selected
    }
    for start in 0..<length {
      guard !tables[start].isEmpty, !outgoing[start].isEmpty else {
        tables[start].removeAll(); continue
      }
      // Minimum edge-expansion cost, NOT a bound on semantic hypotheses.
      // Reserve some work for later boundaries; the hard transition cap
      // still governs every call and exhaustion never publishes a path.
      let remaining = limit - transitions
      let futureCost = outgoing.dropFirst(start+1).reduce(0) { $0 + $1.count }
      let reserve = min(remaining/2,futureCost)
      let affordable = max(1,(remaining-reserve)/outgoing[start].count)
      let selected = select(tables[start],capacity:min(width,affordable))
      budgetPruned += tables[start].count - selected.count
      for (id,prefix) in selected.sorted(by:{ better($0.value,$1.value) }) {
        for index in outgoing[start] {
          guard transitions < limit else { return exhausted() }
          switch advance(id.state,prefix,index,limit-transitions) {
          case .budget: return exhausted()
          case .invalid: return nil
          case .states(let candidates):
            guard !candidates.isEmpty,candidates.count <= limit-transitions else { return nil }
            transitions += candidates.count
            let end = spans[index].end
            for (state,node) in candidates {
              let key = ID(state:state,path:path(node))
              if let old = tables[end][key] {
                merged += 1
                if better(node,old) { tables[end][key] = node }
              } else {
                tables[end][key] = node
                let kept = select(tables[end],capacity:width)
                pruned += tables[end].count-kept.count
                tables[end] = kept
              }
              peak = max(peak,tables[end].count)
            }
          }
        }
      }
      tables[start].removeAll()
    }
    return Result(winners:tables[length].values.sorted(by:better),transitions:transitions,
      merged:merged,pruned:pruned,budgetPruned:budgetPruned,peakStates:peak,budgetExhausted:false)
  }
}
