// SPDX-License-Identifier: MulanPSL-2.0
#if SENGEN_YUKIBA_RUNTIME
#if SENGEN_P4_TRIAL || SENGEN_MACBERT_TRIAL || SENGEN_COLLOCATION_TRIAL || SENGEN_DIAGNOSTICS
#error("Yukiba runtime cannot be combined with retired experimental flags")
#endif
import Foundation
import CryptoKit
import Darwin
import Dispatch
import SengenComposition
import SengenInputRuntime
import LexiconAssembly
import Shared
import OSLog
import YukibaEngine
import SengenYukibaBridge

nonisolated struct SengenS8Models: Sendable {
  let rule: YukibaS1Decoder
  let glyph: YukibaS7DualDecoder
}

nonisolated enum SengenS8ModelLoader {
  // Both model files remain outside the repository and App bundle.
  static func load() -> SengenS8Models? {
    // NSHomeDirectory can name the sandbox container instead of the
    // account home covered by Sengen's home-relative entitlement.
    var account = passwd()
    var result: UnsafeMutablePointer<passwd>?
    var buffer = [CChar](repeating: 0, count: 16_384)
    let home = buffer.withUnsafeMutableBufferPointer { storage -> String? in
      guard getpwuid_r(getuid(), &account, storage.baseAddress, storage.count, &result) == 0,
            result != nil, let directory = account.pw_dir else { return nil }
      return String(cString: directory)
    }
    guard let home, home.hasPrefix("/") else { return nil }
    #if SENGEN_STG_BUILD
      guard Bundle.main.bundleIdentifier == "dev.yorkson99.inputmethod.SengenSTG",
            let observed = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            let support = SengenSTGStorage.checkedSupport(realHome: URL(fileURLWithPath: home), observedSupport: observed) else { return nil }
      let dir = SengenSTGStorage.dataRoot(under: support).appendingPathComponent("Sengen/YukibaResearch", isDirectory: true).standardizedFileURL
      guard SengenSTGStorage.checkedPath(dir, under: support, allowMissing: false) else { return nil }
    #else
      let dir = URL(fileURLWithPath: home,isDirectory:true)
        .appendingPathComponent("Library/Application Support/Sengen/YukibaResearch",isDirectory:true)
        .standardizedFileURL
    #endif
    let fm=FileManager.default
    guard dir.resolvingSymlinksInPath().path==dir.path,
      let a=try? fm.attributesOfItem(atPath:dir.path),
      a[.type] as? FileAttributeType == .typeDirectory,
      (a[.ownerAccountID] as? NSNumber)?.uint32Value==getuid(),
      (a[.posixPermissions] as? NSNumber)?.intValue==0o700 else {return nil}
    func bytes(_ name:String,_ size:Int,_ pin:String)->Data? {
      let u=dir.appendingPathComponent(name)
      #if SENGEN_STG_BUILD
        guard SengenSTGStorage.checkedPath(u, under: dir, allowMissing: false) else { return nil }
      #endif
      guard u.resolvingSymlinksInPath().path==u.path,
        let a=try? fm.attributesOfItem(atPath:u.path),
        a[.type] as? FileAttributeType == .typeRegular,
        (a[.ownerAccountID] as? NSNumber)?.uint32Value==getuid(),
        (a[.posixPermissions] as? NSNumber)?.intValue==0o600,
        (a[.size] as? NSNumber)?.intValue==size,
        let d=try? Data(contentsOf:u),d.count==size,
        SHA256.hash(data:d).map({String(format:"%02x",$0)}).joined()==pin
      else {return nil}
      return d
    }
    // Parse one pinned asset at a time. The worker retains only the compact
    // tables, never a second legacy model or decoded JSON headers.
    let local = autoreleasepool {
      bytes("local.json",664314,"d018260aa1375a65aa00c97247e7f93a8eeb1ee4b9e3c16e3fe06949e50340dc")
        .flatMap(YukibaS7GlyphArtifact.decodeCompact)
    }
    guard let local else { return nil }
    let fiction = autoreleasepool {
      bytes("fiction.json",602260,"2290e943472932f7aa8fbcdfb204e365845434396051b5ec54335354b8d33568")
        .flatMap(YukibaS7FictionModel.decodeCompact)
    }
    guard let fiction,
      let glyph=YukibaS7DualDecoder(compactLocal:local,compactFiction:fiction,localWeight:0.25,
        fictionWeight:0.25,compactContext:true),
      let syntax=YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
      let weights=YukibaS1Weights(lexical:1,ngram:0,pos:0),
      let rule=YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,weights:weights)
    else {return nil}
    return .init(rule:rule,glyph:glyph)
  }
}

nonisolated struct SengenS8WorkerReport: Sendable {
  let outcome:String
  let proposal:Bool
  let differentFromHoma:Bool
  var replacement: [YukibaCandidateEdge]? = nil
  private static let productRule = YukibaS1Decoder(
    syntaxModel:YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5),
    semanticModel:.pilot,classifierCompatibility:true,
    weights:YukibaS1Weights(lexical:1,ngram:0,pos:0)!)!
  static func evaluate(snapshot:YukibaS8RawSnapshot,models:SengenS8Models,
    homaText:String,homaBoundaries:[Int],productMode:Bool=false,shouldContinue: () -> Bool = { true })->Self {
    func current() -> Bool { !Task.isCancelled && shouldContinue() }
    guard current(),let inspection=snapshot.inspect(rules:productMode ? productRule : models.rule,glyph:models.glyph,
      classifierRuleLed:productMode,shouldContinue:current),current()
    else {return .init(outcome:"unavailable",proposal:false,differentFromHoma:false)}
    guard !inspection.protectedOrUnresolved else {
      return .init(outcome:"protected",proposal:false,differentFromHoma:false)
    }
    // R2 and actual Homa are different engines. Do not call an R2-only
    // improvement a Homa-relative proposal if their starting paths differ.
    let edges=Dictionary(uniqueKeysWithValues:inspection.lattice.edges.map{($0.id,$0.end)})
    let baseline=inspection.retainedBaseline
    guard baseline.text==homaText,baseline.edgeIDs.compactMap({edges[$0]})==homaBoundaries else {
      return .init(outcome:"homa_baseline_mismatch",proposal:false,differentFromHoma:false)
    }
    guard let p=inspection.agreement.proposal,p.isComplete(on:inspection.lattice)
    else {return .init(outcome:inspection.agreement.reason.rawValue,proposal:false,differentFromHoma:false)}
    let byID=Dictionary(uniqueKeysWithValues:inspection.lattice.edges.map{($0.id,$0)})
    let replacement=p.edgeIDs.compactMap{byID[$0]}
    return .init(outcome:inspection.agreement.reason.rawValue,proposal:true,
      differentFromHoma:p.text != homaText,
      replacement:productMode && replacement.count==p.edgeIDs.count ? replacement : nil)
  }
}

/// Reuse only provenance-checked hits from the most recent successful capture.
nonisolated struct SengenS8SpanCache {
  struct Scope: Equatable {
    let session: ObjectIdentifier
    let revision: UInt64
    let minute: Int
  }

  private var scope: Scope?
  private var hits: [[String]: [YukibaLexicalHit]] = [:]

  func batch(_ reading: [String], in scope: Scope) -> [YukibaLexicalHit]? {
    self.scope == scope ? hits[reading] : nil
  }

  mutating func replace(with batches: [[String]: [YukibaLexicalHit]], in scope: Scope) {
    self.scope = scope
    hits = batches.filter { _, batch in
      !batch.isEmpty && batch.allSatisfy { $0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental }
    }
  }
}

nonisolated struct SengenS8ColdGate {
  var sourceInitializationScheduled = false
  var firstCommitSent = false

  var canLoad: Bool { sourceInitializationScheduled && firstCommitSent }
}

@MainActor enum SengenYukibaRuntime {
  static let preferenceKey="SengenS8ShadowEnabled"
  static let nativePrimaryKey="SengenYukibaNativePrimaryTrialEnabled"
  static var nativePrimaryEnabled: Bool {
    #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
    return true
    #else
    return UserDefaults.standard.bool(forKey:nativePrimaryKey) ||
      UserDefaults.standard.bool(forKey:"SengenYukibaExclusiveTrialEnabled")
    #endif
  }
  private static var modelRequested: Bool { enabled || nativePrimaryEnabled }
  // Research scoring and visible adoption are independent. Neither defaults on.
  static let productKey="SengenS87ProductResearchEnabled"
  static let visibleKey="SengenS87VisibleTrialEnabled"
  static var productEnabled:Bool {UserDefaults.standard.bool(forKey:productKey)}
  static var visibleEnabled:Bool {enabled && productEnabled && UserDefaults.standard.bool(forKey:visibleKey)}
  #if SENGEN_STG_BUILD
    private static let logger=Logger(subsystem:"dev.yorkson99.inputmethod.SengenSTG",category:"S8Shadow")
  #else
    private static let logger=Logger(subsystem:"dev.yorkson99.inputmethod.Sengen",category:"S8Shadow")
  #endif
  private static var gate=YukibaS8FlightGate()
  private static var spanCache = SengenS8SpanCache()
  private static var pending:Task<Void,Never>?
  private static var models:SengenS8Models?
  private struct NativeScope:Equatable {
    let session:ObjectIdentifier
    let assembler:ObjectIdentifier
    let facade:ObjectIdentifier
    let revision:UInt64
    let minute:Int
    let light:Bool
  }
  private final class NativeRouteCache {
    var scope:NativeScope?
    var dp:YukibaS1Decoder.NativeIncrementalSession?
    var publicBatches=[[String]:[(gram:SengenComposition.Gram,origin:SengenYukibaAuditedOrigin,verifiedUserPhrase:Bool)]]()
    var publicBatchGramCount=0
    func clear() { scope=nil;dp=nil;publicBatches.removeAll(keepingCapacity:false);publicBatchGramCount=0 }
  }
  private static let liveNativeCache = NativeRouteCache()
  static func clearNativeCache() { liveNativeCache.clear() }
  private static var loading=false
  private static var cold = SengenS8ColdGate()
  private static var firstKeySeen = false

  static var enabled:Bool {!nativePrimaryEnabled && UserDefaults.standard.bool(forKey:preferenceKey)}
  static func sourceInitializationScheduled(coreMs: Double, userSourceMs: Double) {
    cold.sourceInitializationScheduled = true
    if nativePrimaryEnabled {
      logger.debug("cold_phase=source_scheduled core_call_ms=\(coreMs, privacy:.public) user_source_ms=\(userSourceMs, privacy:.public)")
    }
    if enabled {
      logger.notice("cold_phase=source_scheduled core_ms=\(coreMs, privacy:.public) user_source_ms=\(userSourceMs, privacy:.public)")
    }
    configure()
  }
  static func noteFirstHomaKey(start: UInt64, eventTimestamp: TimeInterval) {
    guard !firstKeySeen else { return }
    firstKeySeen = true
    let beforeCallbackMs = max(0, Double(start) / 1_000_000 - eventTimestamp * 1_000)
    if nativePrimaryEnabled {
      let handlerMs = elapsed(start)
      logger.debug("cold_phase=first_native_key before_callback_ms=\(beforeCallbackMs, privacy:.public) handler_ms=\(handlerMs, privacy:.public)")
    }
    if enabled {
      logger.notice("cold_phase=first_homa_key before_callback_ms=\(beforeCallbackMs, privacy:.public) handler_ms=\(elapsed(start), privacy:.public)")
    }
  }
  static func didSendFirstHomaCommit() {
    guard !cold.firstCommitSent else { return }
    cold.firstCommitSent = true
    if enabled { logger.notice("cold_phase=first_commit_sent") }
    configure()
  }
  /// Keep model decoding out of the initial Homa composition.
  static func configure() {
    invalidate()
    guard modelRequested else {models=nil;spanCache = .init();return}
    guard cold.canLoad else {return}
    guard models==nil,!loading else {return}
    loading=true
    Task {
      await Task.yield()
      guard modelRequested else { loading = false; return }
      let loadStart = DispatchTime.now().uptimeNanoseconds
      let loaded=await Task.detached(priority:.background){SengenS8ModelLoader.load()}.value
      loading=false
      if modelRequested {models=loaded}
      logger.notice("model_ready=\(loaded != nil && modelRequested ? 1:0, privacy:.public) load_ms=\(elapsed(loadStart), privacy:.public)")
    }
  }
  static func invalidate(preserveNative:Bool=false) {
    if !preserveNative {clearNativeCache()}
    // Keep the slot occupied until the real worker returns.
    guard pending != nil else {return}
    gate.invalidate()
    pending?.cancel()
  }
  private static func elapsed(_ start:UInt64)->Double {
    Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000
  }
  private static func eligible(_ session:InputSession)->Bool {
    guard cold.sourceInitializationScheduled,enabled,session.isActivated,session.isCurrentSession,
      InputSession.current?.id==session.id,!session.host.isSecureInputActive(),
      session.inputMode == .imeModeCHT,!session.isASCIIMode,session.state.type == .ofInputting,
      let handler=session.inputHandler,handler.composer.isEmpty,
      handler.currentTypingMethod == .vChewingFactory,!handler.suppressesCompositionMemory,
      (!productEnabled || (handler.pendingExactCorrection == nil && handler.pendingSengenCharacterSelections.isEmpty)),
      handler.currentLM.sengenYukibaAllowsLiveShadow else {return false}
    let a=handler.assembler
    return (2...6).contains(a.length) && a.cursor==a.length && !a.hasExactRecall &&
      !a.assembledSentence.contains {
        $0.isExplicit || $0.isReadingMismatched ||
          handler.currentLM.containsSengenUserPhrase(($0.keyArray,$0.value))
      }
  }
  /// Single live route: exact P1, or ordinary unified DP, never a preliminary
  /// Homa winner. Explicit native spans are immutable. Unsupported cases fall back.
  static func beginNativeMemoryEvent(_ session: InputSession, keyStart: UInt64,
                                     detached: Bool = false) -> SengenComposition.Assembler? {
    let cache = detached ? NativeRouteCache() : liveNativeCache
    let eligibleSession: @MainActor @Sendable () -> Bool = {
      if detached { return session.hasVerifiedRecoverySourceSnapshot }
      return session.isActivated && session.isCurrentSession && InputSession.current?.id==session.id
    }
    guard nativePrimaryEnabled, eligibleSession(), !session.host.isSecureInputActive(),
      session.inputMode == .imeModeCHT,!session.isASCIIMode,
      session.state.type == .ofInputting || session.state.type == .ofEmpty,
      let handler=session.inputHandler,handler.currentTypingMethod == .vChewingFactory,
      (detached || !handler.suppressesCompositionMemory),
      (handler.assembler.yukibaExclusiveEnabled || (models != nil && SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey))),
      let syntax=YukibaS2FiniteSyntaxModel(completedNominalPhraseBonus:1.5,aspectVerbBonus:handler.assembler.yukibaExclusiveEnabled ? 2:0,
        standaloneNumeralEnabled:true),
      let weights=YukibaS1Weights(lexical:1,ngram:0,pos:0)
    else {
      if !detached && nativePrimaryEnabled {logger.notice("native_entry=no_provider eligibility")}
      return nil
    }
    let assembler=handler.assembler, facade=handler.currentLM
    let auditProvider: any SengenCandidateAuditProvider = facade
    // The light lane is selected before any decoder runs. No sequential
    // full/light retry or extra deadline. Rule-only, no external model.
    let light=models==nil || (assembler.yukibaExclusiveEnabled && elapsed(keyStart)>4)
    guard let decoder=YukibaS1Decoder(syntaxModel:syntax,semanticModel:.pilot,
      classifierCompatibility:true,nativeUnified:true,glyphDecoder:light ? nil : models?.glyph,
      weights:weights,maximumStatesPerBoundary:light ? 16 : 64,
      maximumEvaluatedTransitions:light ? 2048 : 8192,productQuantityEnabled:true),
      assembler.primaryEventRouteProvider == nil,
      (assembler.yukibaExclusiveEnabled || assembler.cursor==assembler.length),
      !assembler.hasExactRecall else {
        if !detached { logger.notice("native_entry=no_provider assembler_or_decoder") }
        return nil
      }
    assembler.yukibaEventUsesLightContext=light
    let sessionID=session.id, address=session.inputControllerAssignedAddr
    let resolve: @MainActor @Sendable (SengenComposition.PrimaryRouteInput) -> SengenComposition.PrimaryRoutePlan? = { input in
      @MainActor func current() -> Bool {
        nativePrimaryEnabled && eligibleSession() && session.id==sessionID &&
          session.inputControllerAssignedAddr==address && session.inputHandler===handler &&
          handler.assembler===assembler && handler.currentLM===facade &&
          (detached || !handler.suppressesCompositionMemory) && facade.sengenYukibaAllowsLiveShadow &&
          elapsed(keyStart)<=12
      }
      // Consolidation and manual edit transactions use the native base lane
      // rather than racing a P1 lookup over an intermediate composition.
      @MainActor func decline(_ reason:String)->SengenComposition.PrimaryRoutePlan? {
        if !detached { logger.notice("native_decline=\(reason,privacy:.public)") }
        return nil
      }
      guard current(),!assembler.yukibaExactMemorySuppressed else {return decline("lease_budget_or_edit")}
      let revision=facade.sengenYukibaReadOnlyRevision
      let scope=NativeScope(session:ObjectIdentifier(session),assembler:ObjectIdentifier(assembler),
        facade:ObjectIdentifier(facade),revision:revision,minute:Int(Date().timeIntervalSince1970/60),light:light)
      if cache.scope != scope {
        cache.clear();cache.scope=scope
        cache.dp=YukibaS1Decoder.NativeIncrementalSession(decoder:decoder)
      }
      var published=false
      defer {if !published {cache.clear()}}
      let manual=Set(input.manualCandidateIndices)
      if manual.isEmpty && (handler.pendingExactCorrection != nil || !handler.pendingSengenCharacterSelections.isEmpty || !handler.pendingYukibaLocalSelections.isEmpty) {return decline("pending_manual")}
      let memoryEnabled=SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey)
      let decision:LXAssembly.LXFacade.NativeExactMemoryDecision = manual.isEmpty && memoryEnabled
        ? facade.sengenNativeExactMemory(readings:input.readings,
            precedingContext:input.precedingContext,timestamp:Date().timeIntervalSince1970) : .none
      let required: String?
      switch decision {
      case .learned(let value),.temporary(let value): required=value
      case .unavailable: return decline("memory_unavailable")
      case .none: required=nil
      }
      if let required {
        guard required.count==input.readings.count, required.unicodeScalars.count<=64 else {return nil}
      } else if input.hasContextualGrams {return decline("conditional_gram")}
      if let projected=input.exactOverflowProjectionSurface {
        guard let required, manual.isEmpty,
          projected.unicodeScalars.elementsEqual(required.unicodeScalars) else {return decline("projection_lease")}
      }
      let chars=required.map{Array($0)}
      // Exact recall restricts matching spans; otherwise all eligible spans
      // participate. Verify native gram identity; personal stays personal.
      var targetGrams=[[String]:Set<SengenComposition.Gram>]()
      var manualGrams=Set<SengenComposition.Gram>()
      for (index,candidate) in input.candidates.enumerated() {
        guard candidate.start>=0,candidate.end>candidate.start,candidate.end<=input.readings.count else {return nil}
        if manual.contains(index) {manualGrams.insert(candidate.gram)}
        if let chars, !candidate.gram.current.unicodeScalars.elementsEqual(
          String(chars[candidate.start..<candidate.end]).unicodeScalars) {continue}
        targetGrams[candidate.gram.keyArray,default:[]].insert(candidate.gram)
      }
      guard !targetGrams.isEmpty,targetGrams.count<=275 else {return decline("span_cap_or_empty")}
      var auditMisses=0
      var batches=[[String]:[YukibaNativePrimaryPrototype.AuthorizedGram]]()
      for keys in targetGrams.keys.sorted(by:{$0.lexicographicallyPrecedes($1)}) {
        guard current(),facade.sengenYukibaReadOnlyRevision==revision,
          let expected=targetGrams[keys] else {return decline("audit_lease")}
        let hits:[(gram:SengenComposition.Gram,origin:SengenYukibaAuditedOrigin,verifiedUserPhrase:Bool)]
        let sharedBatch = input.allowsNativeSingleReadingOverflow && keys.count == 1
          ? nil : auditProvider.sengenYukibaSharedBatch(readings:keys)
        if case .publicGrams(let shared)?=sharedBatch,
          expected.isSubset(of:Set(shared.lazy.map(\.gram))) {
          hits=shared.map{($0.gram,$0.origin,false)}
        } else if !(input.allowsNativeSingleReadingOverflow && keys.count == 1),
          sharedBatch==nil,
          let cached=cache.publicBatches[keys],expected.isSubset(of:Set(cached.lazy.map(\.gram))) {
          hits=cached
        } else {
          // Reaudit missing spans at most 16 times, including personal batches.
          // Never treat a missing capture as an empty span.
          guard auditMisses<16 else {return decline("audit_budget_or_source")}
          let audit = required == nil && !input.allowsNativeSingleReadingOverflow
            ? auditProvider.sengenYukibaNativeAuditedCandidates(readings:keys)
            : facade.sengenYukibaNativeAuditedCandidates(readings:keys,
                exactTargets:required == nil ? nil : expected,
                allowsNativeSingleReadingOverflow:input.allowsNativeSingleReadingOverflow)
          guard let audited=audit else {return decline("audit_budget_or_source")}
          auditMisses+=1;hits=audited
        }
        let supplyLimit = input.allowsNativeSingleReadingOverflow && keys.count == 1
          ? SengenComposition.PrimaryRouteInput.maximumNativeSingleReadingSupply : 256
        guard hits.count<=supplyLimit else {return nil}
        // Exact-memory audits may contain only a subset, never cache them as full supply.
        if required == nil, hits.count <= 256, hits.allSatisfy({$0.origin == .factory || $0.origin == .moe || $0.origin == .supplemental}),
          cache.publicBatches.count<275 {
          let oldCount=cache.publicBatches[keys]?.count ?? 0
          let nextCount=cache.publicBatchGramCount-oldCount+hits.count
          if nextCount<=4096 {
            cache.publicBatches[keys]=hits;cache.publicBatchGramCount=nextCount
          }
        }
        var accepted=[YukibaNativePrimaryPrototype.AuthorizedGram]()
        for item in hits where expected.contains(item.gram) {
          let origin:YukibaLexiconOrigin
          switch item.origin {
          case .factory: origin = .factory
          case .moe: origin = .moeConcised
          case .supplemental: origin = .supplemental
          case .personal:
            guard required != nil || manualGrams.contains(item.gram) || item.verifiedUserPhrase else {return decline("personal_source")}
            origin = .userDictionary
          case .unresolved: return decline("unresolved_source")
          }
          accepted.append(.init(gram:item.gram,origin:origin))
        }
        guard Set(accepted.lazy.map(\.gram))==expected else {return decline("source_identity")}
        batches[keys]=accepted
      }
      let plan=YukibaNativePrimaryPrototype.decode(input,batches:batches,contextDecoder:decoder,
        exactMemory:required.map{.required(surface:$0)} ?? .none,allowVerifiedUserDictionary:true,
        incrementalSession:cache.dp)
      guard current(),facade.sengenYukibaReadOnlyRevision==revision,
        Int(Date().timeIntervalSince1970/60)==scope.minute,
        !session.host.isSecureInputActive(),
        (manual.isEmpty && memoryEnabled ? facade.sengenNativeExactMemory(readings:input.readings,
          precedingContext:input.precedingContext,timestamp:Date().timeIntervalSince1970)==decision : true)
      else {return decline("final_lease")}
      if plan != nil {
        published=true
        if !detached { logger.notice("native_reused_transitions=\(cache.dp?.reusedTransitions ?? 0, privacy:.public) audit_misses=\(auditMisses,privacy:.public)") }
      }
      return plan ?? decline("lattice_decode_or_plan")
    }
    assembler.primaryEventRouteProvider = { input in
      guard Thread.isMainThread else {return nil}
      return MainActor.assumeIsolated { resolve(input) }
    }
    return assembler
  }

  /// Same actual native route; all candidate and incremental state belongs
  /// to the detached handler. Do not start a worker, clear live caches,
  /// register a selection ticket, or touch IMK.
  static func beginRecoveryNativeEvent(_ session: InputSession) -> (() -> Void)? {
    guard session.hasVerifiedRecoverySourceSnapshot, let facade = session.inputHandler?.currentLM,
          let assembler = beginNativeMemoryEvent(session,keyStart:DispatchTime.now().uptimeNanoseconds,
                                                 detached:true) else { return nil }
    facade.sengenYukibaBeginHomaCapture()
    return {
      assembler.primaryEventRouteProvider = nil
      _ = facade.sengenYukibaEndHomaCapture()
    }
  }

  /// Start only for the ordinary live composition path. Capture is scoped
  /// to the synchronous Homa event, never the background worker.
  static func beginHomaCapture(_ session: InputSession) -> LXAssembly.LXFacade? {
    guard (enabled || nativePrimaryEnabled), (models != nil || SengenComposition.Assembler.yukibaExclusiveBuild || session.inputHandler?.assembler.yukibaExclusiveEnabled == true), pending == nil, session.isActivated, session.isCurrentSession,
      InputSession.current?.id == session.id, !session.host.isSecureInputActive(),
      session.inputMode == .imeModeCHT, !session.isASCIIMode,
      (session.state.type == .ofInputting || (nativePrimaryEnabled && session.state.type == .ofEmpty)),
      let handler = session.inputHandler, handler.currentTypingMethod == .vChewingFactory,
      !handler.suppressesCompositionMemory, !handler.assembler.hasExactRecall,
      (handler.assembler.yukibaExclusiveEnabled || handler.assembler.cursor == handler.assembler.length),
      handler.currentLM.sengenYukibaAllowsLiveShadow else { return nil }
    let facade = handler.currentLM
    facade.sengenYukibaBeginHomaCapture()
    return facade
  }
  /// A same-event fast path uses ONLY already audited Homa/cached public
  /// batches. No fallback dictionary query or worker hop. If incomplete,
  /// the original bounded asynchronous path remains available.
  static func trySharedProduct(_ session:InputSession,keyStart:UInt64,
    sharedCapture:SengenYukibaHomaCapture?)->Bool {
    guard enabled,productEnabled,let models,pending==nil,let capture=sharedCapture,
      eligible(session),let handler=session.inputHandler,elapsed(keyStart)<=12 else {return false}
    let visibleAtStart=visibleEnabled
    let policy=YukibaS87ObservationPolicy(productMode:true,visibleAtStart:visibleAtStart)
    let start=DispatchTime.now().uptimeNanoseconds
    func within()->Bool {
      let now=DispatchTime.now().uptimeNanoseconds
      return now>=start && now-start<=2_000_000 &&
        now>=keyStart && now-keyStart<=12_000_000
    }
    let a=handler.assembler,keys=a.actualKeys,path=a.assembledSentence
    let id=session.id,addr=session.inputControllerAssignedAddr
    let facade=handler.currentLM
    let revision=facade.sengenYukibaReadOnlyRevision
    let minute=Int(Date().timeIntervalSince1970/60)
    let scope=SengenS8SpanCache.Scope(session:ObjectIdentifier(session),revision:revision,minute:minute)
    let bridge=YukibaExistingLexiconBridge(facade:handler.currentLM)
    var hits=[[String]:[YukibaLexicalHit]]()
    var shared=0,total=0
    guard keys.count==a.length,let input=YukibaReadingInput(generation:0,syllables:keys) else {return false}
    for i in keys.indices {
      for j in (i+1)...keys.count {
        guard within() else {return false}
        let reading=Array(keys[i..<j])
        if hits[reading] != nil {continue}
        let batch:[YukibaLexicalHit]
        switch capture.batch(for:reading,revision:revision,minute:minute) {
        case .personal?,.unresolved?:
          logger.notice("s87_fast=protected applied=0")
          return true
        case .publicGrams(let grams)?:
          guard let publicHits=bridge.convertS8SharedPublic(grams,readings:reading) else {return false}
          batch=publicHits
          shared+=1
        case nil:
          guard let cached=spanCache.batch(reading,in:scope) else {return false}
          batch=cached
        }
        total+=batch.count
        guard total<=4096 else {return false}
        hits[reading]=batch
      }
    }
    guard shared>0,within(),let snapshot=YukibaS8RawSnapshot(input:input,hits:hits)
      else {return false}
    spanCache.replace(with:hits,in:scope)
    var end=0
    let report=SengenS8WorkerReport.evaluate(snapshot:snapshot,models:models,
      homaText:path.values.joined(),homaBoundaries:path.map{end += $0.segLength;return end},
      productMode:true,shouldContinue:within)
    // If budget is exhausted do not retry the same expensive decode this key.
    func localCurrent()->Bool {
      within() && eligible(session) && session.id==id &&
        session.inputControllerAssignedAddr==addr && session.inputHandler===handler &&
        handler.currentLM===facade && handler.assembler===a && a.actualKeys==keys &&
        a.assembledSentence==path && facade.sengenYukibaReadOnlyRevision==revision &&
        minute==Int(Date().timeIntervalSince1970/60) && within()
    }
    let completed=localCurrent() && report.outcome != "unavailable" &&
      report.outcome != "protected" && report.outcome != "homa_baseline_mismatch"
    let observed=policy.observationOnly && completed
    var applied=false,clientVerifiedProposal=false
    if !policy.observationOnly,visibleAtStart,visibleEnabled,completed,let edges=report.replacement,
      let controller=session.inputController,controller.hasClient() {
      let selected=controller.clientSelectedRange(),marked=controller.clientMarkedRange()
      if selected.location != NSNotFound,selected.length==0,marked.location != NSNotFound,marked.length>0,
        within(),eligible(session),handler.assembler===a,a.assembledSentence==path,
        handler.currentLM.sengenYukibaReadOnlyRevision==revision,
        minute==Int(Date().timeIntervalSince1970/60),
        let staged=stagedReplacement(in:a,edges:edges),within(),
        controller.clientSelectedRange()==selected,controller.clientMarkedRange()==marked,
        visibleEnabled,within(),eligible(session),session.inputController===controller,
        session.inputHandler===handler,handler.assembler===a,a.assembledSentence==path,
        handler.currentLM.sengenYukibaReadOnlyRevision==revision,
        minute==Int(Date().timeIntervalSince1970/60) {
        if policy.permitsWrite(visibleNow:visibleEnabled,clientVerified:localCurrent()) {
          clientVerifiedProposal=true
          handler.assembler=staged
          session.switchState(handler.generateStateOfInputting())
          applied=true
        }
      }
    }
    logger.notice("s87_fast=1 outcome=\(completed ? report.outcome : (within() ? report.outcome : "fast_deadline"),privacy:.public) proposal=\(clientVerifiedProposal ? 1:0,privacy:.public) applied=\(applied ? 1:0,privacy:.public) observation_only=\(policy.observationOnly ? 1:0,privacy:.public) observation_result=\(observed ? 1:0,privacy:.public) observed_proposal=\(observed && report.proposal ? 1:0,privacy:.public) client_verified_proposal=\(clientVerifiedProposal ? 1:0,privacy:.public) elapsed_ms=\(elapsed(start),privacy:.public) key_to_result_ms=\(elapsed(keyStart),privacy:.public)")
    return true
  }

  /// For the first visible trial, accept only one existing same-span change.
  /// Do not create grams, commit text, trigger POM, or change the original.
  static func stagedReplacement(in original:SengenComposition.Assembler,
    edges:[YukibaCandidateEdge])->SengenComposition.Assembler? {
    let path=original.assembledSentence
    guard !original.hasExactRecall,original.cursor==original.length,
      original.keys.allSatisfy({$0.count==1}),
      path.count==edges.count,!path.isEmpty,
      !path.contains(where:{$0.isExplicit || $0.isReadingMismatched}),
      edges.allSatisfy({$0.origin == .factory || $0.origin == .moeConcised || $0.origin == .supplemental})
      else {return nil}
    var location=0
    let baseline=path.map { gram -> YukibaS87NativePlan.Span in
      let start=location;location+=gram.segLength
      return .init(start:start,end:location,readings:gram.keyArray,text:gram.value)
    }
    let proposed=edges.map { YukibaS87NativePlan.Span(start:$0.start,end:$0.end,
      readings:$0.syllables,text:$0.text) }
    guard location==original.length,let i=YukibaS87NativePlan.replacementIndex(
      original:baseline,proposed:proposed,readings:original.actualKeys) else {return nil}
    let e=edges[i]
    guard original.segments.indices.contains(e.start),
      let node=original.segments[e.start][e.end-e.start],
      node.grams.contains(where:{$0.isUnigram && $0.keyArray==e.syllables && $0.current==e.text})
      else {return nil}
    let trial=original.copy
    trial.perceptor=nil
    do {
      try trial.overrideCandidate(.init(keyArray:e.syllables,value:e.text),at:e.start,
        type:.withSpecified,isExplicitlyOverridden:false)
    } catch {return nil}
    let updated=trial.assembledSentence
    guard updated.values==edges.map(\.text),updated.map(\.keyArray)==path.map(\.keyArray),
      trial.actualKeys==original.actualKeys,!updated.contains(where:\.isExplicit) else {return nil}
    trial.perceptor=original.perceptor
    trial.cursor=original.cursor;trial.marker=original.marker
    // Next editing event restores the unmodified grid, as with P1 recall.
    trial.limitExactRecallToCurrentReadings(original:original)
    return trial
  }

  static func schedule(_ session:InputSession,keyStart:UInt64,
    sharedCapture: SengenYukibaHomaCapture? = nil,homaFinished:UInt64?=nil) {
    // Cheap post-event shape gate. Do not move the expensive eligibility,
    // client range or dictionary checks onto the synchronous key path.
    guard enabled,let models,pending==nil,session.state.type == .ofInputting,
      let handler=session.inputHandler,handler.composer.isEmpty,
      (2...6).contains(handler.assembler.length),
      handler.assembler.cursor==handler.assembler.length,
      let ticket=gate.begin() else {return}
    let productMode=productEnabled,visibleAtStart=visibleEnabled
    let policy=YukibaS87ObservationPolicy(productMode:productMode,visibleAtStart:visibleAtStart)
    // Bind the queued research request to the composition at enqueue time,
    // not whatever composition happens to exist when MainActor resumes.
    let enqueuedAssembler=ObjectIdentifier(handler.assembler)
    let enqueuedHandler=ObjectIdentifier(handler)
    let enqueuedFacade=ObjectIdentifier(handler.currentLM)
    let enqueuedController=session.inputController.map { ObjectIdentifier($0) }
    let enqueuedKeys=productMode ? handler.assembler.actualKeys : []
    let enqueuedPath=productMode ? handler.assembler.assembledSentence : []
    let enqueuedRevision=handler.currentLM.sengenYukibaReadOnlyRevision
    let enqueuedMinute=Int(Date().timeIntervalSince1970/60)
    let enqueuedAt=DispatchTime.now().uptimeNanoseconds
    let homaTiming=homaFinished.flatMap {
      YukibaS87ObservationPolicy.timing(keyStart:keyStart,enqueued:$0,started:enqueuedAt)
    }
    // -1 denotes unavailable instrumentation, never a duration sample.
    let keyToHomaMs=homaTiming?.preEnqueue ?? -1
    let postHomaMs=homaTiming?.queue ?? -1
    pending=Task { @MainActor [weak session] in
      defer {gate.finish(ticket);pending=nil}
      // Enqueued MainActor work cannot run until this synchronous event
      // returns; a second Task.yield here only adds an unconditional hop.
      let started=DispatchTime.now().uptimeNanoseconds
      guard let timing=YukibaS87ObservationPolicy.timing(keyStart:keyStart,enqueued:enqueuedAt,started:started)
        else {return}
      // Historical queue_ms includes all pre-enqueue work. Preserve that
      // field for old receipts; new fields separate real scheduling delay.
      let queueMs = timing.preEnqueue+timing.queue
      guard !Task.isCancelled,gate.isCurrent(ticket),
        YukibaS87ObservationPolicy.inDeadline(keyStart:keyStart,now:started) else {
        logger.notice("s87_schedule_exit=queue_or_deadline applied=0 pre_enqueue_ms=\(timing.preEnqueue,privacy:.public) enqueue_delay_ms=\(timing.queue,privacy:.public)")
        return
      }
      guard let session, eligible(session), let handler = session.inputHandler,
            let controller = session.inputController,
            !productMode || (ObjectIdentifier(handler)==enqueuedHandler &&
              ObjectIdentifier(handler.assembler)==enqueuedAssembler &&
              ObjectIdentifier(handler.currentLM)==enqueuedFacade &&
              ObjectIdentifier(controller)==enqueuedController &&
              handler.assembler.actualKeys==enqueuedKeys &&
              handler.assembler.assembledSentence==enqueuedPath &&
              handler.currentLM.sengenYukibaReadOnlyRevision==enqueuedRevision &&
              Int(Date().timeIntervalSince1970/60)==enqueuedMinute) else {
        logger.notice("s87_schedule_exit=source_or_session_unavailable applied=0 pre_enqueue_ms=\(timing.preEnqueue,privacy:.public) enqueue_delay_ms=\(timing.queue,privacy:.public)")
        return
      }
      var outcome = "client_unavailable"
      var queryMs = 0.0, ipcMs = 0.0, snapshotMs = 0.0, workerWaitMs = 0.0, decodeMs = 0.0
      var workerDispatchMs = -1.0, workerResumeMs = -1.0
      var queried = 0, reused = 0, shared = 0, captureYields = 0, ipcChecks = 0
      var sharedPreflightRejected = false, workerStarted = false, currentResult = false
      var sharedPublic = 0
      var proposal = false, different = false, applied = false
      var observedResult=false,observedProposal=false
      defer {
        logger.notice("eligible=1 outcome=\(outcome, privacy:.public) proposal=\(proposal ? 1:0, privacy:.public) different=\(different ? 1:0, privacy:.public) applied=\(applied ? 1:0, privacy:.public) key_to_result_ms=\(elapsed(keyStart), privacy:.public) queue_ms=\(queueMs, privacy:.public) pre_enqueue_ms=\(timing.preEnqueue,privacy:.public) enqueue_delay_ms=\(timing.queue,privacy:.public) key_to_homa_ms=\(keyToHomaMs,privacy:.public) post_homa_pre_enqueue_ms=\(postHomaMs,privacy:.public) worker_dispatch_ms=\(workerDispatchMs,privacy:.public) worker_resume_ms=\(workerResumeMs,privacy:.public) observation_only=\(policy.observationOnly ? 1:0,privacy:.public) observation_result=\(observedResult ? 1:0,privacy:.public) observed_proposal=\(observedProposal ? 1:0,privacy:.public) query_ms=\(queryMs, privacy:.public) ipc_ms=\(ipcMs, privacy:.public) snapshot_ms=\(snapshotMs, privacy:.public) worker_wait_ms=\(workerWaitMs, privacy:.public) decode_ms=\(decodeMs, privacy:.public) queried=\(queried, privacy:.public) reused=\(reused, privacy:.public) shared=\(shared, privacy:.public) capture_yields=\(captureYields, privacy:.public) ipc_checks=\(ipcChecks, privacy:.public) shared_preflight_reject=\(sharedPreflightRejected ? 1:0, privacy:.public) shared_public=\(sharedPublic, privacy:.public) worker_started=\(workerStarted ? 1:0, privacy:.public) current_result=\(currentResult ? 1:0, privacy:.public)")
      }
      let a=handler.assembler,keys=a.actualKeys,path=a.assembledSentence
      let id=session.id,addr=session.inputControllerAssignedAddr
      let facade=handler.currentLM
      let revision=facade.sengenYukibaReadOnlyRevision
      let scope = SengenS8SpanCache.Scope(session: ObjectIdentifier(session), revision: revision,
        minute: Int(Date().timeIntervalSince1970 / 60))
      guard let input=YukibaReadingInput(generation:ticket,syllables:keys),
        keys.count==a.length else {return}
      // Unique spans in exactly the original traversal order.
      var readings=[[String]](),seen=Set<[String]>()
      for start in keys.indices {
        for end in (start+1)...keys.count {
          let reading=Array(keys[start..<end])
          if seen.insert(reading).inserted { readings.append(reading) }
        }
      }
      // Known protected batches do not need client IPC. Observation-only
      // requests retain local state checks but never request write permission.
      // Legacy and visible modes retain all client range checkpoints.
      for reading in readings {
        switch sharedCapture?.batch(for:reading,revision:revision,minute:scope.minute) {
        case .personal?: shared += 1; sharedPreflightRejected = true; outcome = "protected_personal"; return
        case .unresolved?: shared += 1; sharedPreflightRejected = true; outcome = "protected_unknown"; return
        default: break
        }
      }
      guard !Task.isCancelled,gate.isCurrent(ticket),elapsed(keyStart)<=12 else {
        outcome = "capture_deadline"; return
      }
      var clientRanges:(selected:NSRange,marked:NSRange)?
      if policy.requiresClientVerification {
        ipcChecks += 1
        let firstIPC = DispatchTime.now().uptimeNanoseconds
        guard controller.hasClient() else { ipcMs += elapsed(firstIPC); return }
        let selected=controller.clientSelectedRange(),marked=controller.clientMarkedRange()
        ipcMs += elapsed(firstIPC)
        guard selected.location != NSNotFound,selected.length==0,
          marked.location != NSNotFound,marked.length>0 else {return}
        clientRanges=(selected,marked)
      }
      @MainActor func current(checkClient:Bool=false)->Bool {
        guard !Task.isCancelled,gate.isCurrent(ticket),elapsed(keyStart)<=12,
          enabled,productEnabled==productMode,session.isActivated,session.isCurrentSession,InputSession.current?.id==id,
          !session.host.isSecureInputActive(),
          session.id==id,session.inputControllerAssignedAddr==addr,
          session.inputController===controller,session.inputHandler===handler,
          handler.currentLM===facade,
          session.inputMode == .imeModeCHT,!session.isASCIIMode,session.state.type == .ofInputting,
          !handler.suppressesCompositionMemory,handler.composer.isEmpty,
          (!productMode || (handler.pendingExactCorrection == nil && handler.pendingSengenCharacterSelections.isEmpty)),
          handler.currentTypingMethod == .vChewingFactory,
          !a.hasExactRecall,handler.assembler===a,a.actualKeys==keys,a.cursor==keys.count,
          a.assembledSentence==path,handler.currentLM.sengenYukibaAllowsLiveShadow,
          handler.currentLM.sengenYukibaReadOnlyRevision==revision,
          scope.minute == Int(Date().timeIntervalSince1970 / 60) else {return false}
        // Do not repeat the IMK client XPC range reads for every span.
        guard checkClient else { return elapsed(keyStart)<=12 }
        guard policy.requiresClientVerification,let clientRanges else {return false}
        ipcChecks += 1
        let start = DispatchTime.now().uptimeNanoseconds
        defer { ipcMs += elapsed(start) }
        return controller.hasClient() &&
          controller.clientSelectedRange()==clientRanges.selected &&
          controller.clientMarkedRange()==clientRanges.marked &&
          (productMode ? current() :
            (!Task.isCancelled && gate.isCurrent(ticket) && elapsed(keyStart)<=12))
      }
      var hits=[[String]:[YukibaLexicalHit]](),total=0
      let bridge=YukibaExistingLexiconBridge(facade:handler.currentLM)
      var slice=YukibaS86CaptureSlice(now:DispatchTime.now().uptimeNanoseconds)
      guard current() else { outcome = "capture_stale_or_deadline"; return }
      for reading in readings {
          guard !Task.isCancelled,gate.isCurrent(ticket),elapsed(keyStart)<=12 else {
            outcome = "capture_deadline"; return
          }
          let batch: [YukibaLexicalHit]
          if let captured = sharedCapture?.batch(for: reading, revision: revision, minute: scope.minute) {
            shared += 1
            switch captured {
            case .personal: outcome = "protected_personal"; return
            case .unresolved: outcome = "protected_unknown"; return
            case .publicGrams(let grams):
              guard let converted = bridge.convertS8SharedPublic(grams, readings: reading)
              else { outcome = "source_audit_unavailable"; return }
              batch = converted
              if !converted.isEmpty { sharedPublic += 1 }
            }
          } else if let cached = spanCache.batch(reading, in: scope) {
            batch = cached
            reused += 1
          } else {
            // Up to two short synchronous misses per cooperative slice.
            // Any suspension is followed by the full identity/epoch guard.
            if slice.needsYield(now:DispatchTime.now().uptimeNanoseconds) {
              captureYields += 1
              await Task.yield()
              guard current() else {
                outcome = elapsed(keyStart) > 12 ? "capture_deadline" : "capture_stale"
                return
              }
              slice.reset(now:DispatchTime.now().uptimeNanoseconds)
            }
            let queryStart = DispatchTime.now().uptimeNanoseconds
            let captured = bridge.captureS8LiveSpan(reading)
            slice.noteQuery()
            queryMs += elapsed(queryStart)
            queried += 1
            guard let captured else { outcome = "source_audit_unavailable"; return }
            guard captured.count <= 256 else { outcome = "span_budget"; return }
            guard captured.allSatisfy({$0.text.unicodeScalars.prefix(65).count<=64})
            else { outcome = "candidate_length_budget"; return }
            batch = captured
          }
          // Do not move personal or unknown candidate text to a worker.
          if batch.contains(where: { $0.origin == .userDictionary }) {
            outcome = "protected_personal"
            return
          }
          if batch.contains(where: { $0.origin == .legacyMerged }) {
            outcome = "protected_unknown"
            return
          }
          total+=batch.count
          guard total<=4096 else {outcome = "capture_budget"; return}
          hits[reading]=batch
      }
      guard current(checkClient:policy.requiresClientVerification) else {
        outcome = elapsed(keyStart) > 12 ? "capture_deadline" : "capture_stale"
        return
      }
      let snapshotStart = DispatchTime.now().uptimeNanoseconds
      guard let snapshot=YukibaS8RawSnapshot(input:input,hits:hits) else {
        outcome = "snapshot_rejected"
        return
      }
      guard current() else { outcome = "capture_stale_or_deadline"; return }
      spanCache.replace(with: hits, in: scope)
      snapshotMs = elapsed(snapshotStart)
      guard !Task.isCancelled,gate.isCurrent(ticket),elapsed(keyStart)<=12 else {
        outcome = "capture_deadline"; return
      }
      let homaText=path.map(\.value).joined()
      var offset=0
      let boundaries=path.map {gram in offset+=gram.segLength;return offset}
      let workerStart = DispatchTime.now().uptimeNanoseconds
      workerStarted = true
      let worker=Task.detached(priority:.utility) {
        let decodeStart = DispatchTime.now().uptimeNanoseconds
        let report = SengenS8WorkerReport.evaluate(snapshot:snapshot,models:models,
          homaText:homaText,homaBoundaries:boundaries,productMode:productMode) {
          let now=DispatchTime.now().uptimeNanoseconds
          return now>=keyStart && now-keyStart<=12_000_000
        }
        return (report,decodeStart,DispatchTime.now().uptimeNanoseconds)
      }
      let (result,decodeStart,decodeEnd)=await withTaskCancellationHandler {await worker.value} onCancel:{worker.cancel()}
      let resumed=DispatchTime.now().uptimeNanoseconds
      if workerStart<=decodeStart,decodeStart<=decodeEnd,decodeEnd<=resumed {
        workerWaitMs=Double(resumed-workerStart)/1_000_000
        workerDispatchMs=Double(decodeStart-workerStart)/1_000_000
        decodeMs=Double(decodeEnd-decodeStart)/1_000_000
        workerResumeMs=Double(resumed-decodeEnd)/1_000_000
      }
      guard current(checkClient:policy.requiresClientVerification) else {
        outcome=elapsed(keyStart)>12 ? "result_deadline" : "result_stale"
        return
      }
      outcome = result.outcome
      let scored = result.outcome != "unavailable" && result.outcome != "protected"
      if policy.observationOnly {
        // Deliberately not current_result or proposal: those retain their
        // client-verified meaning for the existing acceptance checker.
        observedResult=scored && result.outcome != "homa_baseline_mismatch"
        observedProposal=observedResult && result.proposal
        return
      }
      currentResult=scored
      proposal=result.proposal
      different=result.differentFromHoma
      // Shadow control remains no-write. The independently authorized
      // visible trial revalidates the real node and all original guards.
      if productMode,visibleAtStart,visibleEnabled,let edges=result.replacement,
        let staged=stagedReplacement(in:a,edges:edges),
        policy.permitsWrite(visibleNow:visibleEnabled,clientVerified:current(checkClient:true)),
        visibleEnabled {
        handler.assembler=staged
        session.switchState(handler.generateStateOfInputting())
        applied=true
      }
    }
  }
}
#endif
