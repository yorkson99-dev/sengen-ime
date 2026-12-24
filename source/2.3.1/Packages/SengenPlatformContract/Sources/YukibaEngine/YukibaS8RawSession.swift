// SPDX-License-Identifier: MulanPSL-2.0
// S8: cache raw audited hits, never a clipped R1 or scored S1 lattice.
// Every edit rebuilds retention and decoding from the complete raw snapshot.
public struct YukibaS8CacheResult: Sendable {
  public let inspection: YukibaS8Inspection?
  public let queried: Int
  public let reused: Int
}

public struct YukibaS8RawSession {
  private struct Entry {
    let input: YukibaReadingInput
    let revision: UInt64
    let raw: [[String]: [YukibaLexicalHit]]
  }
  private var entry: Entry?
  public init() {}
  public mutating func reset() { entry=nil }

  public mutating func inspect(input: YukibaReadingInput, cursor: Int, revision: UInt64,
    mode: YukibaR0Mode = .homaOnly, reuseAllowed: Bool = false,
    syntaxSemantic: YukibaS1Decoder? = nil, glyph: YukibaS7DualDecoder? = nil,
    lookup: ([String]) -> [YukibaLexicalHit]?) -> YukibaS8CacheResult {
    let empty=YukibaS8CacheResult(inspection:nil,queried:0,reused:0)
    guard mode == .experimentalShadow, !input.containsManualSelection,
      cursor==input.syllables.count, (1...16).contains(cursor) else {
      reset(); return empty
    }
    if let old=entry, input.generation<=old.input.generation { return empty }
    var oldRaw=[[String]:[YukibaLexicalHit]]()
    if reuseAllowed, let old=entry, old.revision==revision,
      old.input.generation<UInt64.max, input.generation==old.input.generation+1 {
      let a=old.input.syllables, b=input.syllables
      if (a.count+1==b.count && Array(b.dropLast())==a) ||
         (b.count+1==a.count && Array(a.dropLast())==b) { oldRaw=old.raw }
    }
    var fresh=[[String]:[YukibaLexicalHit]]()
    var queried=0,reused=0
    let result=YukibaS8Inspector.inspect(input:input,mode:mode,
      syntaxSemantic:syntaxSemantic,glyph:glyph) { keys in
      // Only memoize within this request for explicitly stable sources.
      if reuseAllowed, let hits=fresh[keys] ?? oldRaw[keys] {
        fresh[keys]=hits; reused+=1; return hits
      }
      queried+=1
      guard let hits=lookup(keys), hits.count<=YukibaS0Retention.maximumSuppliedCandidates
      else { return nil }
      if reuseAllowed { fresh[keys]=hits }
      return hits
    }
    if let result, !result.protectedOrUnresolved, reuseAllowed {
      entry=Entry(input:input,revision:revision,raw:fresh)
    } else { reset() }
    return .init(inspection:result,queried:queried,reused:reused)
  }
}
