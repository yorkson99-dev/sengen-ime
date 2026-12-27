// SPDX-License-Identifier: MulanPSL-2.0
// Offline bounded state competition. No model, IO or runtime dependencies.
enum YukibaS88StateBeam {
  enum Expansion<Key, Value> {
    case states([(Key, Value)])
    case budget
    case invalid
  }
  struct Result<Value> {
    let winners: [Value]
    let transitions: Int
    let merged: Int
    let pruned: Int
    let peakStates: Int
    let budgetExhausted: Bool
  }

  // Key must contain every feature affecting future score. The caller must
  // provide a deterministic strict ordering, including equal-score ties.
  static func search<Key: Hashable, Value>(
    length: Int, spans: [(start: Int, end: Int)], width: Int, limit: Int,
    initial: (Key, Value), better: (Value, Value) -> Bool,
    advance: (Key, Value, Int, Int) -> Expansion<Key, Value>
  ) -> Result<Value>? {
    guard (1...32).contains(length), (1...64).contains(width),
      (1...32768).contains(limit), spans.count <= 4096,
      spans.allSatisfy({ $0.start >= 0 && $0.end > $0.start && $0.end <= length }) else { return nil }
    var outgoing = Array(repeating: [Int](), count: length)
    for (index, span) in spans.enumerated() { outgoing[span.start].append(index) }
    var tables = Array(repeating: [Key: Value](), count: length + 1)
    tables[0][initial.0] = initial.1
    var transitions = 0, merged = 0, pruned = 0, peak = 1
    func exhausted() -> Result<Value> {
      Result(winners: [], transitions: limit, merged: merged, pruned: pruned,
        peakStates: peak, budgetExhausted: true)
    }
    for start in 0..<length {
      // A boundary is final before expansion because edges always advance.
      let ordered = tables[start].sorted { better($0.value, $1.value) }
      for (key, prefix) in ordered {
        for index in outgoing[start] {
          guard transitions < limit else { return exhausted() }
          switch advance(key, prefix, index, limit - transitions) {
          case .budget: return exhausted()
          case .invalid: return nil
          case .states(let candidates):
            guard !candidates.isEmpty, candidates.count <= limit - transitions else { return nil }
            transitions += candidates.count
            let end = spans[index].end
            for (next, node) in candidates {
              if let old = tables[end][next] {
                merged += 1
                if better(node, old) { tables[end][next] = node }
              } else if tables[end].count < width {
                tables[end][next] = node
              } else {
                // Compare all live states, not lexical rank or insertion order.
                guard let worst = tables[end].max(by: { better($0.value, $1.value) }) else { return nil }
                pruned += 1
                if better(node, worst.value) {
                  tables[end].removeValue(forKey: worst.key)
                  tables[end][next] = node
                }
              }
              peak = max(peak, tables[end].count)
            }
          }
        }
      }
      // No future edge can arrive at a finished boundary.
      tables[start].removeAll(keepingCapacity: false)
    }
    return Result(winners: tables[length].values.sorted(by: better), transitions: transitions,
      merged: merged, pruned: pruned, peakStates: peak, budgetExhausted: false)
  }
}
