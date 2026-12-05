// SPDX-License-Identifier: MulanPSL-2.0
import Foundation
import Testing
@testable import SengenPlatformContract

private func artifact(_ pairs: [[Any]] = [["甲","乙",2]], han: Int = 4, attribution: [String: String] = YukibaS7GlyphArtifact.expectedAttribution) throws -> Data {
  try JSONSerialization.data(withJSONObject: [
    "schema":"sengen.s7.glyph-counts.v1", "scope":"local-vocabulary-only",
    "records":2544,"scalars":4,"han":han,
    "seal_sha256":"532805a3fc732bf2e4ae9f0098bd0328d20a00ac96c4243283c25cfdef1a30be",
    "attribution":attribution,
    "unigrams":["甲":2,"乙":2],"bigrams":pairs
  ])
}
@Test func s7ArtifactValid() throws {
  let m = YukibaS7GlyphArtifact.decode(try artifact())
  #expect(m?.knownWordCount == 2)
  #expect(m?.knownPairCount == 1)
  #expect((m?.signedDelta(previous:"甲",current:"乙") ?? 0) > 0)
}
@Test func s7ArtifactRejectsDuplicateAndImpossibleCounts() throws {
  #expect(YukibaS7GlyphArtifact.decode(try artifact([["甲","乙",1],["甲","乙",1]])) == nil)
  #expect(YukibaS7GlyphArtifact.decode(try artifact([["甲","乙",3]])) == nil)
  #expect(YukibaS7GlyphArtifact.decode(try artifact(han:3)) == nil)
}
@Test func s7ArtifactRejectsMalformed() throws {
  #expect(YukibaS7GlyphArtifact.decode(Data()) == nil)
  #expect(YukibaS7GlyphArtifact.decode(try artifact([["甲","乙",1,2]])) == nil)
  #expect(YukibaS7GlyphArtifact.decode(try artifact([["甲","A",1]])) == nil)
}

@Test func s7ArtifactRejectsAttributionSubstitutionAndOversizedBytes() throws {
  var wrong = YukibaS7GlyphArtifact.expectedAttribution
  wrong[wrong.keys.sorted()[0]] = "unverified attribution"
  #expect(YukibaS7GlyphArtifact.decode(try artifact(attribution: wrong)) == nil)
  #expect(YukibaS7GlyphArtifact.decode(Data(count: 16 * 1024 * 1024 + 1)) == nil)
}

@Test func s7NativeParityDetectsDifferentPairCounts() throws {
  let native = YukibaS6GlyphCounts.count(["甲乙", "甲乙"])!
  #expect(YukibaS7GlyphArtifact.matches(try artifact(), native: native, records: 2544))
  #expect(!YukibaS7GlyphArtifact.matches(try artifact([["甲","乙",1]]), native: native, records: 2544))
}

@Test func s86LocalArtifactParityAndValidation() throws {
  let data = try artifact()
  let old = try #require(YukibaS7GlyphArtifact.decode(data))
  let compact = try #require(YukibaS7GlyphArtifact.decodeCompact(data))
  #expect(compact.knownWordCount==old.knownWordCount)
  #expect(compact.knownPairCount==old.knownPairCount)
  for p in ["甲","乙","丙"] {
    for c in ["甲","乙","丙"] {
      #expect(compact.signedDelta(previous:p,current:c).bitPattern == old.signedDelta(previous:p,current:c).bitPattern)
    }
  }
  #expect(YukibaS7GlyphArtifact.decodeCompact(try artifact([["甲","乙",1],["甲","乙",1]]))==nil)
  #expect(YukibaS7GlyphArtifact.decodeCompact(try artifact([["甲","乙",3]]))==nil)
  #expect(YukibaS7GlyphArtifact.decodeCompact(try artifact(han:3))==nil)
  #expect(YukibaS7GlyphArtifact.decodeCompact(try artifact([["甲","A",1]]))==nil)
  #expect(YukibaS7GlyphArtifact.decodeCompact(try artifact(attribution: [:]))==nil)
  #expect(YukibaS7GlyphArtifact.decodeCompact(Data())==nil)
}
