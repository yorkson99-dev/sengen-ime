// SPDX-License-Identifier: LGPL-3.0-or-later
#if SENGEN_YUKIBA_RUNTIME
import Foundation
import Testing
import SengenComposition
import TrieKit
@testable import LexiconAssembly

@MainActor
@Suite(.serialized)
struct LXFacadeS8LiveSourceTests {
  private enum Source: String, CaseIterable {
    case phrases, filter, symbols, associates, replacements

    @MainActor func read(from facade: LXAssembly.LXFacade, at path: String) {
      switch self {
      case .phrases: facade.loadUserPhrasesData(path: path, filterPath: nil, async: true)
      case .filter: facade.loadUserPhrasesData(path: path, filterPath: path, async: true)
      case .symbols: facade.loadUserSymbolData(path: path)
      case .associates: facade.loadUserAssociatesDataAsync(path: path)
      case .replacements: facade.loadReplacementsData(path: path)
      }
    }
  }

  @Test("S8 tracks async sources through success and missing-file completion", arguments: Source.allCases)
  private func pendingReadsBalance(_ source: Source) async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let valid = dir.appendingPathComponent("empty.txt")
    try Data().write(to: valid)
    let missing = dir.appendingPathComponent("absent.txt")
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: .init())
    facade.asyncLoadingUserData = true
    for url in [valid, missing] {
      let before = facade.sengenYukibaReadOnlyRevision
      source.read(from: facade, at: url.path)
      #expect(facade.sengenYukibaReadOnlyRevision != before)
      #expect((0...2).contains(facade.sengenYukibaPendingReadCountForTesting))
      if url == valid {
        #expect(facade.sengenYukibaPendingReadCountForTesting == (source == .filter ? 2 : 1))
      }
      #expect(!facade.sengenYukibaAllowsLiveShadow)
      for _ in 0..<200 {
        if facade.sengenYukibaPendingReadCountForTesting == 0 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(facade.sengenYukibaPendingReadCountForTesting == 0)
      #expect(!facade.sengenYukibaReadTrackingFailedForTesting)
      #expect(!facade.sengenYukibaAllowsLiveShadow)
    }
  }
  @Test("S8 live audit protects warm P1 and rejects an expired minute without refresh",
        .enabled(if: ProcessInfo.processInfo.environment["SENGEN_P0_FACTORY_MAP"] != nil))
  func liveWarmMemory() throws {
    let mapPath = try #require(ProcessInfo.processInfo.environment["SENGEN_P0_FACTORY_MAP"])
    let factory = FactoryDictionary()
    factory.trie = try VanguardTrie.TextMapTrie(data: Data(contentsOf: URL(fileURLWithPath: mapPath)))
    let facade = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: factory)
    facade.setOptions {
      $0.fetchSuggestionsFromPerceptionOverrideModel = true
      $0.bypassUserPhrasesData = false
      $0.isPhraseReplacementEnabled = false
      $0.partialMatchEnabled = false
    }
    let keys = ["ㄘㄜˋ","ㄕˋ"]
    let key = keys.joined(separator: "-")
    #if !SENGEN_YUKIBA_EXCLUSIVE_BUILD

    facade.legacyPOMEnabled = false
    #endif

    facade.rememberedGramGeneration = facade.pomGeneration
    facade.rememberedGramMinute = Int(Date().timeIntervalSince1970 / 60)
    facade.rememberedGramIndex[key] = [SengenComposition.Gram(keyArray: keys, current: "測試", probability: 0)]
    let revision = facade.sengenYukibaReadOnlyRevision
    let warm = try #require(facade.sengenYukibaAuditedCandidates(readings: keys, liveShadow: true))
    #expect(warm.contains { $0.gram.current == "測試" && $0.origin == .personal })
    facade.rememberedGramMinute -= 1
    let expiredMinute = facade.rememberedGramMinute
    #expect(facade.sengenYukibaAuditedCandidates(readings: keys, liveShadow: true) == nil)
    #expect(facade.rememberedGramMinute == expiredMinute)
    #expect(facade.sengenYukibaReadOnlyRevision == revision)
  }

  @Test("Native ordinary user dictionary attestation excludes P1 and transformed collisions")
  func nativeExplicitUserPhraseAudit() {
    let user=SengenComposition.Gram(keyArray:["ㄧˇ"],current:"以",probability:-1)
    let other=SengenComposition.Gram(keyArray:["ㄧˇ"],current:"以",probability:-2)
    var trace=SengenYukibaSourceTrace()
    trace.protectUserPhrases([user])
    #expect(trace.isVerifiedUserPhrase(user))
    #expect(!trace.isVerifiedUserPhrase(other))
    #expect(trace.audited([user]).first?.origin == .personal)
    var collision=trace
    collision.protect([other])
    #expect(!collision.isVerifiedUserPhrase(user))
    trace.transformed.insert("以")
    #expect(!trace.isVerifiedUserPhrase(user))
  }

  @Test("T2 exact overflow projection keeps original grams and source protection")
  func nativeExactOverflowAuditProjection() throws {
    let keys = ["ㄧˋ"]
    let grams = (0..<363).map { index in
      SengenComposition.Gram(keyArray:keys,current:String(UnicodeScalar(0x4E00+index)!),probability: -Double(index))
    }
    let target = grams[362]
    #expect(SengenYukibaSourceTrace.nativeExactAuditProjection(grams,targets:nil) == nil)
    #expect(SengenYukibaSourceTrace.nativeExactAuditProjection(grams,targets:[]) == nil)
    let selected = try #require(SengenYukibaSourceTrace.nativeExactAuditProjection(grams,targets:[target]))
    #expect(selected.count == 1 && selected[0].id == target.id)
    #expect(SengenYukibaSourceTrace.nativeExactAuditProjection(grams,targets:Set(grams.prefix(257))) == nil)
    #expect(SengenYukibaSourceTrace.nativeExactAuditProjection(grams,targets:[.init(keyArray:keys,current:target.current,probability:0)]) == nil)
    #expect(SengenYukibaSourceTrace.nativeExactAuditProjection(Array(repeating:target,count:4097),targets:[target]) == nil)
    #expect(SengenYukibaSourceTrace.nativeExactAuditProjection(Array(repeating:target,count:257),targets:[target]) == nil)
    var trace = SengenYukibaSourceTrace()
    trace.factory = grams
    #expect(trace.audited(selected).first?.origin == .factory)
    trace.obscure([target])
    #expect(trace.audited(selected).first?.origin == .unresolved)
    trace.protect([target])
    #expect(trace.audited(selected).first?.origin == .personal)
  }

  @Test("T2 native overflow audit supplies all original single-reading grams or declines")
  func nativeOrdinaryOverflowAuditSupply() {
    let keys = ["ㄧˋ"]
    let grams = (0..<769).map { index in
      SengenComposition.Gram(keyArray:keys,current:String(UnicodeScalar(0x4E00+index)!),probability: -Double(index))
    }
    let bounded = Array(grams.prefix(768))
    #expect(SengenYukibaSourceTrace.nativeAuditSupply(bounded,readings:keys,exactTargets:nil,
      allowsNativeSingleReadingOverflow:false) == nil)
    #expect(SengenYukibaSourceTrace.nativeAuditSupply(bounded,readings:keys,exactTargets:nil,
      allowsNativeSingleReadingOverflow:true)?.map(\.id) == bounded.map(\.id))
    #expect(SengenYukibaSourceTrace.nativeAuditSupply(grams,readings:keys,exactTargets:nil,
      allowsNativeSingleReadingOverflow:true) == nil)
    #expect(SengenYukibaSourceTrace.nativeAuditSupply(bounded,readings:keys+keys,exactTargets:nil,
      allowsNativeSingleReadingOverflow:true) == nil)
  }

  @Test("S8.6 transformed output is local to its value and personal wins")
  func sourceTracePerValue() {
    let key = ["ㄧˇ"]
    let original = SengenComposition.Gram(keyArray:key,current:"以",probability:-1)
    let converted = SengenComposition.Gram(keyArray:key,current:"已",probability:-2)
    var trace = SengenYukibaSourceTrace()
    trace.factory = [original,converted]
    trace.transformed.insert(converted.current)
    #expect(trace.origin(original) == .factory)
    #expect(trace.origin(converted) == .unresolved)
    trace.protect([converted])
    #expect(trace.origin(converted) == .personal)
    trace.obscure([original])
    #expect(trace.origin(original) == .unresolved)
  }

  @Test("S8.6 shared batches retain only proven public text and respect caps and epoch")
  func sharedBatchProtection() {
    let keys = ["ㄧˇ"]
    let publicGram = SengenComposition.Gram(keyArray:keys,current:"以",probability:-1)
    let privateGram = SengenComposition.Gram(keyArray:keys,current:"已",probability:0)
    var trace = SengenYukibaSourceTrace()
    trace.factory = [publicGram]
    var capture = SengenYukibaHomaCapture(revision:1,minute:2)
    capture.record(readings:keys,grams:[publicGram],trace:trace)
    if case .publicGrams(let grams)? = capture.batch(for:keys,revision:1,minute:2) {
      #expect(grams.count == 1 && grams.first?.gram.current == "以")
    } else { Issue.record("public capture missing") }
    #expect(capture.batch(for:keys,revision:2,minute:2) == nil)
    #expect(capture.batch(for:keys,revision:1,minute:3) == nil)
    var unknown = SengenYukibaHomaCapture(revision:1,minute:2)
    unknown.record(readings:keys,grams:[publicGram,privateGram],trace:trace)
    if case .unresolved? = unknown.batch(for:keys,revision:1,minute:2) {} else {
      Issue.record("unknown not protected")
    }
    trace.protect([privateGram])
    var personal = SengenYukibaHomaCapture(revision:1,minute:2)
    personal.record(readings:keys,grams:[publicGram,privateGram],trace:trace)
    if case .personal? = personal.batch(for:keys,revision:1,minute:2) {} else {
      Issue.record("personal not protected")
    }
    var capped = SengenYukibaHomaCapture(revision:1,minute:2)
    capped.record(readings:keys,grams:Array(repeating:publicGram,count:257),trace:trace)
    #expect(capped.batch(for:keys,revision:1,minute:2) == nil)
  }

  @Test("S8.6 normal Homa supply matches independent audit; unaudited LRU is a miss",
        .enabled(if: ProcessInfo.processInfo.environment["SENGEN_P0_FACTORY_MAP"] != nil))
  func sharedSupplierParity() throws {
    let mapPath = try #require(ProcessInfo.processInfo.environment["SENGEN_P0_FACTORY_MAP"])
    let factory = FactoryDictionary()
    factory.trie = try VanguardTrie.TextMapTrie(data: Data(contentsOf: URL(fileURLWithPath:mapPath)))
    let facade = LXAssembly.LXFacade(isCHS:false,locator:DisabledUserDataLocator(),factory:factory)
    facade.setOptions {
      $0.fetchSuggestionsFromPerceptionOverrideModel = false
      $0.bypassUserPhrasesData = true
      $0.isPhraseReplacementEnabled = false
      $0.partialMatchEnabled = false
    }
    let key = ["ㄘㄜˋ","ㄕˋ"]
    let possible = key.map { SengenComposition.PossibleKey.singleKey($0) }
    let audit = try #require(facade.sengenYukibaAuditedCandidates(readings:key,liveShadow:true))
    facade.sengenYukibaBeginHomaCapture()
    let normal = facade.lxQuerier.grams(for:possible)
    let captured = try #require(facade.sengenYukibaEndHomaCapture())
    #expect(normal.count == audit.count)
    #expect(zip(normal,audit).allSatisfy { pair in
      pair.0.keyArray == pair.1.gram.keyArray && pair.0.current == pair.1.gram.current &&
      pair.0.probability == pair.1.gram.probability &&
      pair.0.previous == pair.1.gram.previous && pair.0.anterior == pair.1.gram.anterior
    })
    let exact = audit.filter { $0.gram.keyArray == key }
    if case .publicGrams(let grams)? = captured.batch(for:key,revision:captured.revision,minute:captured.minute) {
      #expect(grams.count == exact.count)
      #expect(zip(grams,exact).allSatisfy { $0.0.gram.current == $0.1.gram.current &&
        $0.0.gram.probability == $0.1.gram.probability && $0.0.origin == $0.1.origin })
    } else if case .personal? = captured.batch(for:key,revision:captured.revision,minute:captured.minute) {
      #expect(exact.contains { $0.origin == .personal })
    } else if case .unresolved? = captured.batch(for:key,revision:captured.revision,minute:captured.minute) {
      #expect(exact.contains { $0.origin == .unresolved } && !exact.contains { $0.origin == .personal })
    } else { Issue.record("ordinary miss did not capture") }
    facade.sengenYukibaBeginHomaCapture()
    let cached = facade.lxQuerier.grams(for:possible)
    let second = try #require(facade.sengenYukibaEndHomaCapture())
    #expect(cached == normal)
    #expect(second.batch(for:key,revision:second.revision,minute:second.minute) == nil)
    facade.sengenYukibaBeginHomaCapture()
    facade.setOptions { $0.partialMatchEnabled = true }
    #expect(facade.sengenYukibaEndHomaCapture() == nil)
  }

  @Test("S8.6 indexed audit agrees with original linear source matching")
  func indexedSourceParity() {
    let key=["ㄧˇ"],different=["ㄧˋ"]
    let publicGram=SengenComposition.Gram(keyArray:key,current:"以",probability:-1)
    let second=SengenComposition.Gram(keyArray:key,current:"已",probability:-2)
    let overlap=SengenComposition.Gram(keyArray:key,current:"乙",probability:-3)
    let unknown=SengenComposition.Gram(keyArray:key,current:"椅",probability:-1)
    let context=SengenComposition.Gram(keyArray:key,current:"以",previous:"我",probability:-1)
    var trace=SengenYukibaSourceTrace()
    trace.factory=[publicGram,overlap]
    trace.moe=[second,overlap]
    trace.publicSupplement=[publicGram,second,overlap]
    let batch=[publicGram,second,overlap,unknown,context,
      SengenComposition.Gram(keyArray:different,current:"以",probability:-1),
      SengenComposition.Gram(keyArray:key,current:"以",probability:-2),
      SengenComposition.Gram(keyArray:key,current:"以",probability:.nan)]
    #expect(trace.audited(batch).map(\.origin)==batch.map{trace.origin($0)})
    trace.transformed.insert(second.current)
    trace.obscure([overlap])
    trace.protect([overlap])
    #expect(trace.audited(batch).map(\.origin)==batch.map{trace.origin($0)})
    #expect(trace.audited(batch).prefix(3).map(\.origin)==[.factory,.unresolved,.personal])
  }
  @Test("S8.6 large source index stops additional synchronous capture")
  func sharedClassificationCap() {
    let key=["ㄧˇ"],gram=SengenComposition.Gram(keyArray:["ㄧˇ"],current:"以",probability:-1)
    var trace=SengenYukibaSourceTrace()
    trace.factory=Array(repeating:gram,count:SengenYukibaHomaCapture.maximumSourceRecords+1)
    var capture=SengenYukibaHomaCapture(revision:1,minute:2)
    capture.record(readings:key,grams:[gram],trace:trace)
    #expect(!capture.canCaptureMore)
    #expect(capture.batch(for:key,revision:1,minute:2)==nil)
  }
}
#endif
