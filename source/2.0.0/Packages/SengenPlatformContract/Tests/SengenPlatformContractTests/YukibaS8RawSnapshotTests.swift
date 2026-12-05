// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s8SnapshotInput(manual:Bool=false)->YukibaReadingInput {
  YukibaReadingInput(generation:1,syllables:["ㄧˇ","ㄨㄛˇ"],containsManualSelection:manual)!
}
private func s8SnapshotHits()->[[String]:[YukibaLexicalHit]] {
  [["ㄧˇ"]:[YukibaLexicalHit(text:"以",syllables:["ㄧˇ"],score:-1,origin:.factory)!],
   ["ㄨㄛˇ"]:[YukibaLexicalHit(text:"我",syllables:["ㄨㄛˇ"],score:-1,origin:.factory)!],
   ["ㄧˇ","ㄨㄛˇ"]:[]]
}
@Test func s8SnapshotRequiresCompleteRawSpanCoverage() {
  let input=s8SnapshotInput()
  let raw=s8SnapshotHits()
  #expect(YukibaS8RawSnapshot(input:input,hits:raw) != nil)
  var missing=raw;missing.removeValue(forKey:["ㄧˇ","ㄨㄛˇ"])
  #expect(YukibaS8RawSnapshot(input:input,hits:missing)==nil)
  var extra=raw;extra[["ㄊㄚ"]]=[]
  #expect(YukibaS8RawSnapshot(input:input,hits:extra)==nil)
  #expect(YukibaS8RawSnapshot(input:s8SnapshotInput(manual:true),hits:raw)==nil)
}
@Test func s8SnapshotRejectsWrongReadingAndOverlongText() {
  var raw=s8SnapshotHits()
  raw[["ㄧˇ"]]=raw[["ㄨㄛˇ"]]
  #expect(YukibaS8RawSnapshot(input:s8SnapshotInput(),hits:raw)==nil)
  raw=s8SnapshotHits()
  raw[["ㄧˇ"]]=[YukibaLexicalHit(text:String(repeating:"以",count:65),
    syllables:["ㄧˇ"],score:0,origin:.factory)!]
  #expect(YukibaS8RawSnapshot(input:s8SnapshotInput(),hits:raw)==nil)
}
@Test func s8SnapshotRejectsOversizedSupply() {
  var raw=s8SnapshotHits()
  raw[["ㄧˇ"]]=Array(repeating:raw[["ㄧˇ"]]![0],count:257)
  #expect(YukibaS8RawSnapshot(input:s8SnapshotInput(),hits:raw)==nil)
}
@Test func s8SnapshotWorkerUsesSameGridAsDirectInspection() throws {
  let input=s8SnapshotInput(),raw=s8SnapshotHits()
  let snap=try #require(YukibaS8RawSnapshot(input:input,hits:raw))
  let rule=YukibaS1Decoder(weights:YukibaS1Weights()!)!
  let glyph=YukibaS7DualDecoder()!
  let result=try #require(snap.inspect(rules:rule,glyph:glyph))
  let direct=try #require(YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,
    syntaxSemantic:rule,glyph:glyph){raw[$0]})
  #expect(result.lattice==direct.lattice)
  #expect(result.agreement==direct.agreement)
}
@Test func s8FlightInvalidationDoesNotFreeBusySlot() throws {
  var gate = YukibaS8FlightGate()
  let firstTicket = gate.begin()
  let first = try #require(firstTicket)
  #expect(gate.isCurrent(first))
  let busy = gate.begin()
  #expect(busy == nil)
  gate.invalidate()
  #expect(!gate.isCurrent(first))
  let invalidatedButBusy = gate.begin()
  #expect(invalidatedButBusy == nil)
  let staleCompletion = gate.finish(first)
  #expect(!staleCompletion)
  let secondTicket = gate.begin()
  let second = try #require(secondTicket)
  #expect(second != first)
  let repeatedCompletion = gate.finish(first)
  #expect(!repeatedCompletion)
  #expect(gate.isCurrent(second))
  let currentCompletion = gate.finish(second)
  #expect(currentCompletion)
  #expect(gate.active == nil)
}

@Test func s8FlightNeverAcceptsStaleAfterMultipleInvalidations() throws {
  var gate = YukibaS8FlightGate()
  let firstTicket = gate.begin()
  let first = try #require(firstTicket)
  for _ in 0..<20 {
    gate.invalidate()
    let busy = gate.begin()
    #expect(busy == nil)
  }
  let staleCompletion = gate.finish(first)
  #expect(!staleCompletion)
  let nextTicket = gate.begin()
  let next = try #require(nextTicket)
  #expect(!gate.isCurrent(first))
  let currentCompletion = gate.finish(next)
  #expect(currentCompletion)
}

@Test func s86CooperativeSliceCountTimeAndClockRegression() {
  var slice=YukibaS86CaptureSlice(now:100)
  #expect(!slice.needsYield(now:900_000))
  slice.noteQuery()
  #expect(!slice.needsYield(now:500_099))
  #expect(slice.needsYield(now:500_100))
  #expect(slice.needsYield(now:99))
  slice.reset(now:1_000_000)
  slice.noteQuery()
  #expect(!slice.needsYield(now:1_000_001))
  slice.noteQuery()
  #expect(slice.needsYield(now:1_000_001))
  slice.reset(now:2_000_000)
  #expect(!slice.needsYield(now:2_000_000))
}
@Test func s86SnapshotCancellationReturnsNoPartialInspection() throws {
  let input=s8SnapshotInput(),raw=s8SnapshotHits()
  let snap=try #require(YukibaS8RawSnapshot(input:input,hits:raw))
  let rules=YukibaS1Decoder(weights:YukibaS1Weights()!)!
  let glyph=YukibaS7DualDecoder()!
  #expect(snap.inspect(rules:rules,glyph:glyph,shouldContinue:{false})==nil)
  var checkpoints=0
  let reference=try #require(snap.inspect(rules:rules,glyph:glyph) {
    checkpoints+=1;return true
  })
  #expect(checkpoints>5)
  for limit in 0..<checkpoints {
    var count=0
    #expect(snap.inspect(rules:rules,glyph:glyph) {
      count+=1;return count<=limit
    }==nil)
  }
  let normal=try #require(snap.inspect(rules:rules,glyph:glyph))
  #expect(reference.lattice==normal.lattice && reference.agreement==normal.agreement)
}
