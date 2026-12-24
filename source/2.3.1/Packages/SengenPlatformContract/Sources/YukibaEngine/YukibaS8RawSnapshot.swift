// SPDX-License-Identifier: MulanPSL-2.0
// S8.4: immutable snapshot and bounded single-flight lifecycle, no platform API.
public struct YukibaS8RawSnapshot: Sendable {
  public let input: YukibaReadingInput
  private let hits: [[String]:[YukibaLexicalHit]]

  public init?(input:YukibaReadingInput,hits:[[String]:[YukibaLexicalHit]]) {
    guard !input.containsManualSelection,(1...YukibaR1LatticeBuilder.maximumInputSyllables).contains(input.syllables.count)
    else {return nil}
    var required=Set<[String]>()
    for start in input.syllables.indices {
      for end in (start+1)...min(input.syllables.count,start+YukibaR1LatticeBuilder.maximumSpan) {
        required.insert(Array(input.syllables[start..<end]))
      }
    }
    guard Set(hits.keys)==required else {return nil}
    var total=0
    for (keys,values) in hits {
      guard values.count<=YukibaS0Retention.maximumSuppliedCandidates,
        values.allSatisfy({$0.syllables==keys && $0.text.unicodeScalars.prefix(65).count<=64})
      else {return nil}
      total+=values.count
      guard total<=4096 else {return nil}
    }
    self.input=input;self.hits=hits
  }

  /// Worker sees only copied value types, no facade, assembler, client or UI.
  public func inspect(rules:YukibaS1Decoder,glyph:YukibaS7DualDecoder?,
    classifierRuleLed: Bool = false,
    shouldContinue: () -> Bool = { true })->YukibaS8Inspection? {
    YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,syntaxSemantic:rules,glyph:glyph,
      classifierRuleLed:classifierRuleLed,shouldContinue:shouldContinue) {
      hits[$0]
    }
  }
}

/// Single-flight: invalidation makes the active ticket stale, but never
/// frees the slot until the real worker finishes. No queue of old requests.
public struct YukibaS8FlightGate: Sendable {
  public private(set) var generation:UInt64=0
  public private(set) var active:UInt64?
  public init() {}
  public mutating func invalidate() {
    generation &+= 1
  }
  public mutating func begin()->UInt64? {
    guard active==nil,generation<UInt64.max else {return nil}
    generation+=1
    active=generation
    return generation
  }
  public func isCurrent(_ ticket:UInt64)->Bool {
    active==ticket && generation==ticket
  }
  @discardableResult public mutating func finish(_ ticket:UInt64)->Bool {
    guard active==ticket else {return false}
    let current=isCurrent(ticket)
    active=nil
    return current
  }
}

/// Bounds the *cooperative slice*, not the whole 12 ms request deadline.
/// At most two synchronous fallback queries per slice; also yield when a
/// prior query took the slice beyond 0.5 ms. No partial candidate result.
public struct YukibaS86CaptureSlice: Sendable {
  public static let maximumQueries = 2
  public static let maximumNanoseconds: UInt64 = 500_000
  private var began: UInt64
  private var queries = 0
  public init(now: UInt64) { began = now }
  public func needsYield(now: UInt64) -> Bool {
    queries >= Self.maximumQueries ||
      (queries > 0 && (now < began || now - began >= Self.maximumNanoseconds))
  }
  public mutating func noteQuery() { queries = min(Self.maximumQueries, queries + 1) }
  public mutating func reset(now: UInt64) { began = now; queries = 0 }
}
