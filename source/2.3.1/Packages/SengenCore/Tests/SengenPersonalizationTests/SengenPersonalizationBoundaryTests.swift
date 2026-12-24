// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Testing
@testable import SengenPersonalization

struct SengenPersonalizationBoundaryTests {
  @Test func timingAndKeysRemainStable() {
    let t = 1_800_000_000.0
    typealias P = SengenShortLongMemoryPolicy
    #expect(P.exactKey(readings: ["ㄧˇ", "ㄍㄥ", "ㄒㄧㄣ"], precedingContext: "已經")
      == "sengen-exact-v3:ㄧˇ\tㄍㄥ\tㄒㄧㄣ\n已經")
    #expect(P.shortChoiceKey(reading: "ㄧˇ") == "sengen-exact-v2:ㄧˇ")
    #expect(P.temporaryWeight(first: t, now: t + 599) == 1)
    #expect(P.temporaryWeight(first: t, now: t + 600) == 1)
    #expect(P.temporaryWeight(first: t, now: t + 900) < 1)
    #expect(P.temporaryWeight(first: t, now: t + 1800) == 0)
    #expect(P.temporaryWeight(first: t, now: t - 1) == 0)
    #expect(P.temporaryWeight(first: t, now: .nan) == 0)
  }

  @Test func localScopeRequiresValidHanReadings() {
    let text = "我去散步"
    let readings = ["ㄨㄛˇ", "ㄑㄩˋ", "ㄙㄢˋ", "ㄅㄨˋ"]
    let scope = YukibaLocalMemoryScope.resolve(text: text, readings: readings,
      start: 2, length: 1, lexicalSpans: [2..<4])
    #expect(scope?.surface == "散步")
    #expect(scope?.readings == Array(readings[2..<4]))
    #expect(YukibaLocalMemoryScope.resolve(text: "碗", readings: ["ㄨㄢˇ"], start: 0, length: 1) == nil)
    #expect(YukibaLocalMemoryScope.resolve(text: "A碗", readings: ["_letter_A", "ㄨㄢˇ"],
      start: 0, length: 2) == nil)
  }

  @Test func commitKeyRequiresVerifiedPrefixContext() throws {
    let readings = ["ㄑㄩㄢˊ", "ㄌㄧˋ"]
    let prefix = try #require(YukibaLocalMemoryScope.resolve(text:"權利",readings:readings,start:0,length:2))
    let local = try #require(YukibaLocalMemoryScope.resolve(text:"有權利",readings:["ㄧㄡˇ"]+readings,start:1,length:2))
    let expanded = try #require(YukibaLocalMemoryScope.resolve(text:"權利",readings:readings,start:1,length:1))
    let general = SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:nil)
    let specific = SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:"人民的")
    #expect(prefix.start==0 && expanded.start==0 && local.start==1)
    #expect(prefix.commitKey(precedingContext:"人民的",verified:true)==specific)
    #expect(expanded.commitKey(precedingContext:"人民的",verified:true)==specific)
    #expect(prefix.commitKey(precedingContext:"人民的",verified:false)==nil)
    #expect(prefix.commitKey(precedingContext:nil,verified:false)==general)
    #expect(local.commitKey(precedingContext:"人民的",verified:true)==general)
    #expect(prefix.commitKey(precedingContext:"",verified:true)==nil)
    #expect(prefix.commitKey(precedingContext:"A的",verified:true)==nil)
    #expect(prefix.commitKey(precedingContext:String(repeating:"甲",count:25),verified:true)==nil)
  }

  @Test func rejectionRequiresRealContextualManualChange() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let keys=["ㄑㄩㄢˊ","ㄌㄧˋ"]
    let evidence=try #require(R.capture(readings:keys,rejected:"權力",selected:"權利",
      precedingContext:"人民的",start:0,wasExplicit:false))
    #expect(evidence.key==SengenShortLongMemoryPolicy.exactKey(readings:keys,precedingContext:"人民的"))
    #expect(evidence.rejected=="權力")
    #expect(evidence.matches(readings:keys,surface:"權利",context:"人民的",verified:true))
    #expect(!evidence.matches(readings:keys,surface:"權利",context:"行使",verified:true))
    #expect(!evidence.matches(readings:keys,surface:"權利",context:"人民的",verified:false))
    #expect(!evidence.matches(readings:keys,surface:"權力",context:"人民的",verified:true))
    #expect(!evidence.matches(readings:keys.reversed().map { $0 },surface:"權利",context:"人民的",verified:true))
    for context in [nil,"","A的",String(repeating:"甲",count:25)] as [String?] {
      #expect(R.capture(readings:keys,rejected:"權力",selected:"權利",precedingContext:context,start:0,wasExplicit:false)==nil)
    }
    #expect(R.capture(readings:keys,rejected:"權力",selected:"權力",precedingContext:"人民的",start:0,wasExplicit:false)==nil)
    #expect(R.capture(readings:keys,rejected:"權力",selected:"權利",precedingContext:"人民的",start:1,wasExplicit:false)==nil)
    #expect(R.capture(readings:keys,rejected:"權力",selected:"權利",precedingContext:"人民的",start:0,wasExplicit:true)==nil)
    #expect(R.capture(readings:["ㄌㄧˋ"],rejected:"力",selected:"利",precedingContext:"人民的",start:0,wasExplicit:false)==nil)
    #expect(R.capture(readings:keys,rejected:"A力",selected:"權利",precedingContext:"人民的",start:0,wasExplicit:false)==nil)
  }

  @Test func singleGlyphRejectionNeedsVerifiedUnchangedPrefixWord() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let keys=["ㄑㄩㄢˊ","ㄌㄧˋ"]
    let e=try #require(R.captureSingleInPrefix(readings:keys,rejected:"權力",selected:"權利",
      selectedOffset:1,manualGlyph:"利",precedingContext:"保障人民",
      verifiedWordSpan:true,wasExplicit:false))
    #expect(e.selected=="權利")
    #expect(e.rejected=="權力")
    #expect(e.readings==keys)
    #expect(R.captureSingleInPrefix(readings:keys,rejected:"權力",selected:"全利",
      selectedOffset:1,manualGlyph:"利",precedingContext:"保障人民",
      verifiedWordSpan:true,wasExplicit:false)==nil)
    #expect(R.captureSingleInPrefix(readings:keys,rejected:"權力",selected:"權利",
      selectedOffset:1,manualGlyph:"利",precedingContext:"保障人民",
      verifiedWordSpan:false,wasExplicit:false)==nil)
    #expect(R.captureSingleInPrefix(readings:keys,rejected:"權力",selected:"權利",
      selectedOffset:1,manualGlyph:"利",precedingContext:"保障人民",
      verifiedWordSpan:true,wasExplicit:true)==nil)
    #expect(R.captureSingleInPrefix(readings:keys,rejected:"權力",selected:"權利",
      selectedOffset:0,manualGlyph:"權",precedingContext:"保障人民",
      verifiedWordSpan:true,wasExplicit:false)==nil)
    #expect(R.captureSingleInPrefix(readings:keys,rejected:"權力",selected:"權利",
      selectedOffset:1,manualGlyph:"利",precedingContext:"的",
      verifiedWordSpan:true,wasExplicit:false)==nil)
  }

  @Test func internalRejectionUsesActualUnchangedLeftPrefix() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let keys=["ㄅㄠˇ","ㄓㄤˋ","ㄑㄩㄢˊ","ㄌㄧˋ"]
    let e=try #require(R.captureWithinComposition(readings:keys,original:"保障權力",corrected:"保障權利",
      wordStart:2,wordLength:2,manualStart:3,manualLength:1,manualSurface:"利",
      precedingContext:nil,verifiedWordSpan:true,wasExplicit:false))
    #expect(e.context=="")
    #expect(e.rejected=="保障權力")
    #expect(e.selected=="保障權利")
    #expect(R.validStored(key:try #require(e.storageKey),surface:e.rejected))
    #expect(e.matches(readings:keys,surface:"保障權利",context:"",verified:true))
    #expect(!e.matches(readings:keys,surface:"寶障權利",context:"",verified:true))
    #expect(!e.matches(readings:keys,surface:"保障權利",context:"行使",verified:true))
    #expect(R.captureWithinComposition(readings:keys,original:"寶障權力",corrected:"保障權利",
      wordStart:2,wordLength:2,manualStart:3,manualLength:1,manualSurface:"利",
      precedingContext:nil,verifiedWordSpan:true,wasExplicit:false)==nil)
    #expect(R.captureWithinComposition(readings:keys,original:"保障權力",corrected:"保障權利",
      wordStart:2,wordLength:2,manualStart:3,manualLength:1,manualSurface:"利",
      precedingContext:nil,verifiedWordSpan:false,wasExplicit:false)==nil)
    #expect(R.storageKey(readings:Array(keys.suffix(2)),context:"")==nil)
    #expect(R.captureWithinComposition(readings:Array(keys.suffix(3)),original:"障權力",corrected:"障權利",
      wordStart:1,wordLength:2,manualStart:2,manualLength:1,manualSurface:"利",
      precedingContext:nil,verifiedWordSpan:true,wasExplicit:false)==nil)
  }

  @Test func disabledStorageNeverCreatesOrReturnsData() throws {
    let locator: any UserDataLocator = DisabledUserDataLocator()
    let url = URL(fileURLWithPath: "/sengen-personalization-disabled-test")
    let data = Data([0x41])
    #expect(!locator.isBackedByFileSystem)
    try locator.write(data, to: url)
    try locator.append(data, to: url)
    try locator.remove(at: url)
    #expect(!locator.exists(at: url))
    #expect(locator.byteSize(at: url) == nil)
    #expect(throws: CocoaError.self) { try locator.read(at: url) }
  }
}
