// SPDX-License-Identifier: LGPL-3.0-or-later

import Foundation
import ChihaneLexicon
import SengenPersonalization
import SengenComposition
import Shared

extension LXAssembly.LXFacade {
  private struct SengenMemorySourceBackup: Encodable {
    let snapshot: Data?
    let journal: Data?
  }

  package func sengenAllowsAutomaticLearning(readings:[String],surface:String)->Bool {
    if isCHS { return true }
    guard SengenReadingLearningAdmission.allows(readings:readings,surface:surface) else { return false }
    if readings.count==1,surface.count==1,let glyph=surface.first,let reading=readings.first,
      factory.readingSupport.evidence(glyph:glyph,reading:reading).unbacked { return false }
    return true
  }

  private func sengenSingleMemoryReading(key:String,surface:String)->String? {
    guard !isCHS,surface.count==1 else {return nil}
    if key.hasPrefix("sengen-usage-v1:") {
      let reading=String(key.dropFirst("sengen-usage-v1:".count))
      return reading.contains("-") ? nil : reading
    }
    if SengenShortLongMemoryPolicy.isShortChoiceKey(key) {
      return String(key.dropFirst("sengen-exact-v2:".count))
    }
    return nil
  }

  private func sengenAllowsAutomaticLearning(key:String,surface:String)->Bool {
    guard let reading=sengenSingleMemoryReading(key:key,surface:surface) else {return true}
    return sengenAllowsAutomaticLearning(readings:[reading],surface:surface)
  }

  // Admission of a remembered candidate is distinct from permission to
  // learn a manually supplied rare entry. Do not delete historical records.
  package func sengenAllowsMemoryRecall(readings:[String],surface:String)->Bool {
    sengenCandidateSurfaceIsAllowed(surface) &&
      sengenAllowsAutomaticLearning(readings:readings,surface:surface) &&
      (isCHS || !SengenReadingExclusions.excludes(readings:readings,surface:surface))
  }

  private func sengenAllowsMemoryRecall(key:String,surface:String)->Bool {
    guard let reading=sengenSingleMemoryReading(key:key,surface:surface) else {
      return sengenCandidateSurfaceIsAllowed(surface)
    }
    return sengenAllowsMemoryRecall(readings:[reading],surface:surface)
  }

  var sengenPerceptor: LXAssembly.LXPerceptor { separateSengenPerceptor ?? lxPerceptor }

  public static func sengenMemoryURL(forLegacyURL url: URL) -> URL {
    url.appendingPathExtension("sengen-memory-v1")
  }

  static func isSengenMemoryKey(_ key: String) -> Bool {
    ["sengen-exact-v1:", "sengen-exact-v2:", "sengen-exact-v3:", "sengen-usage-v1:"]
      .contains { key.hasPrefix($0) }
  }

  /// The atomically created snapshot doubles as the migration marker.
  /// The original files remain available for recovery.
  func loadSeparateSengenMemory(from legacyURL: URL) throws {
    let url = Self.sengenMemoryURL(forLegacyURL: legacyURL)
    let reader = LXAssembly.PerceptionPersistor(locator: locator)
    let entries: [LXAssembly.LXPerceptor.KeyPerceptionPair]
    if locator.exists(at: url) {
      entries = try reader.readSnapshotAndJournal(at: url)
    } else {
      guard !locator.exists(at: url.appendingPathExtension("journal")) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      entries = try reader.readSnapshotAndJournal(at: legacyURL).filter { Self.isSengenMemoryKey($0.key) }
      let journal = legacyURL.appendingPathExtension("journal")
      let backupURL = legacyURL.appendingPathExtension("before-sengen-memory-v1")
      if !locator.exists(at: backupURL), locator.exists(at: legacyURL) || locator.exists(at: journal) {
        let backup = SengenMemorySourceBackup(
          snapshot: locator.exists(at: legacyURL) ? try locator.read(at: legacyURL) : nil,
          journal: locator.exists(at: journal) ? try locator.read(at: journal) : nil
        )
        try locator.write(JSONEncoder().encode(backup), to: backupURL)
      }
      let encoded = try JSONEncoder().encode(entries)
      try locator.write(encoded, to: url)
      guard try locator.read(at: url) == encoded else { throw CocoaError(.fileReadCorruptFile) }
    }
    let store = LXAssembly.LXPerceptor(dataURL: url, locator: locator)
    store.reducedLifetime = lxPerceptor.reducedLifetime
    store.loadData(from: entries)
    separateSengenPerceptor = store
  }

  /// Product entry: open the existing native split store or migrate once
  /// from the historical source. The historical URL is an identity and
  /// migration source, never a live writer after retirement.
  @discardableResult
  public func loadNativeSengenMemory(fromLegacyURL fileURL: URL? = nil) -> Bool {
    // Do not invalidate an in-flight commit or flush its partial edits as
    // part of a reload/root switch. The existing capture owns the store
    // until its synchronous finish path returns.
    guard sengenActiveCommitID==nil else {return false}
    pomGeneration &+= 1
    guard let url = fileURL ?? pomStorageURL else {
      sengenStorageUnavailable = true
      return false
    }
    if pomStorageURL != url {
      // Flush pending native changes only to their original bound path
      // before dropping the old store. A failed flush must not rebind it.
      if let oldURL=pomStorageURL,let oldStore=separateSengenPerceptor {
        guard !sengenStorageUnavailable,
          oldStore.saveData(toURL:Self.sengenMemoryURL(forLegacyURL:oldURL),
            acceptNoPendingChanges:true) else {
          invalidateNativeSengenStorage()
          return false
        }
      }
      separateSengenPerceptor = nil
      sengenStorageUnavailable = false
    }
    pomStorageURL = url
    lxPerceptor.reducedLifetime = false
    if separateSengenPerceptor == nil {
      do {
        try loadSeparateSengenMemory(from: url)
        sengenStorageUnavailable = false
      } catch {
        sengenStorageUnavailable = true
        vCLMLog("Sengen memory: could not open separate storage: \(error.localizedDescription)")
        // Do not replay, compact or repair the original journal on failure.
        return false
      }
    }
    guard !sengenStorageUnavailable, let store = separateSengenPerceptor else { return false }
    store.reducedLifetime = false
    // Clear the obsolete in-memory view, without opening its on-disk store.
    lxPerceptor.loadData(from: [])
    if cleanUnusedRememberedWords(timestamp: Date().timeIntervalSince1970),
      !store.saveData(toURL:Self.sengenMemoryURL(forLegacyURL:url),
        acceptNoPendingChanges:true) {
      invalidateNativeSengenStorage()
      return false
    }
    return true
  }

  /// A transient token only for the synchronous, verified insertion
  /// transaction. No history, full-store copy, timer or user undo.
  package struct SengenCommitCapture {
    fileprivate let id:UUID
    fileprivate let url:URL
    fileprivate let identity:ObjectIdentifier
  }

  package func beginSengenCommit(id:UUID,timestamp:Double,legacyURL:URL)->SengenCommitCapture? {
    guard sengenActiveCommitID==nil,sengenConfirmationEnabled,timestamp.isFinite,
      pomStorageURL==legacyURL,let store=separateSengenPerceptor else {return nil}
    sengenActiveCommitID=id
    return .init(id:id,url:legacyURL,identity:ObjectIdentifier(store))
  }

  package func finishSengenCommit(_ capture:SengenCommitCapture,changed:Bool)->Bool {
    guard sengenActiveCommitID==capture.id else {return false}
    defer {
      if sengenActiveCommitID==capture.id {sengenActiveCommitID=nil}
    }
    guard sengenConfirmationEnabled,pomStorageURL==capture.url,
      let store=separateSengenPerceptor,ObjectIdentifier(store)==capture.identity,
      changed else {return false}
    // Only this path may flush while the capture is active. Keep the
    // identity bound through the synchronous I/O, including cleanup.
    let saved=flushSengenMemory(toURL:capture.url)
    guard sengenActiveCommitID==capture.id,pomStorageURL==capture.url,
      let current=separateSengenPerceptor,ObjectIdentifier(current)==capture.identity else {return false}
    guard saved else {
      invalidateNativeSengenStorage();return false
    }
    return true
  }

  /// Save only the verified native store at its bound identity. A deferred
  /// save for a different data folder must not write into either old store.
  @discardableResult
  public func saveNativeSengenMemory(toLegacyURL fileURL: URL? = nil) -> Bool {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable, !legacyPOMEnabled,
      let originalURL = pomStorageURL,
      let store = separateSengenPerceptor,
      fileURL == nil || fileURL == originalURL else { return false }
    _ = cleanUnusedRememberedWords(timestamp: Date().timeIntervalSince1970)
    return store.saveData(toURL: Self.sengenMemoryURL(forLegacyURL: originalURL),
      acceptNoPendingChanges:true)
  }

  /// Explicit management preflight: do not bind a different store or run
  /// cleanup before the caller has captured its recovery files.
  public func prepareNativeSengenManagement(atLegacyURL url:URL)->Bool {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable,!legacyPOMEnabled,
      pomStorageURL==url,let store=separateSengenPerceptor else {return false}
    guard store.saveData(toURL:Self.sengenMemoryURL(forLegacyURL:url),
      acceptNoPendingChanges:true) else {
      invalidateNativeSengenStorage();return false
    }
    return true
  }

  /// Clear only the native split store after explicit user confirmation.
  /// Never delete the retired source files; never fall back to legacy storage.
  public func clearNativeSengenMemory(atLegacyURL expectedURL:URL?=nil) throws {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable, !legacyPOMEnabled,
      let originalURL=pomStorageURL,expectedURL==nil || expectedURL==originalURL,
      let store=separateSengenPerceptor else {
      throw CocoaError(.fileWriteUnknown)
    }
    let url=Self.sengenMemoryURL(forLegacyURL:originalURL)
    let journal = url.appendingPathExtension("journal")
    let oldSnapshot = try locator.read(at: url)
    let oldJournal = locator.exists(at: journal) ? try locator.read(at: journal) : nil
    do {
      try store.persistor.clearNativeDataChecked(at:url)
      store.clearData()
      pomGeneration &+= 1
    } catch {
      // A failed disk operation leaves the state uncertain. Disable learning
      // until the restored/verified split snapshot is explicitly reloaded.
      invalidateNativeSengenStorage()
      do {
        if (try? locator.read(at: url)) != oldSnapshot {
          try locator.write(oldSnapshot, to: url)
        }
        if let oldJournal {
          if (try? locator.read(at:journal)) != oldJournal {
            try locator.write(oldJournal,to:journal)
          }
          guard try locator.read(at:journal)==oldJournal else {
            throw CocoaError(.fileWriteUnknown)
          }
        } else {
          if locator.exists(at:journal) {try locator.remove(at:journal)}
          guard !locator.exists(at:journal) else {throw CocoaError(.fileWriteUnknown)}
        }
        guard try locator.read(at:url)==oldSnapshot else {throw CocoaError(.fileWriteUnknown)}
      } catch let rollbackError {
        throw NSError(domain: "SengenNativeMemory", code: 1, userInfo: [
          NSLocalizedDescriptionKey: "Native memory clear and rollback failed",
          NSUnderlyingErrorKey: rollbackError,
        ])
      }
      throw error
    }
  }

  /// Invalidate cached storage after an explicit management rollback.
  /// The next load must verify the restored snapshot/journal from disk.
  public func invalidateNativeSengenStorage() {
    sengenActiveCommitID=nil
    separateSengenPerceptor=nil
    sengenStorageUnavailable=true
    pomGeneration &+= 1
  }

  /// Produce a legacy-format snapshot at an unused path. Contextual entries
  /// stay in the separate store because legacy clients cannot replay them safely.
  public func exportLegacyMemoryForRollback(to url: URL) throws {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable else { throw CocoaError(.fileReadCorruptFile) }
    guard !locator.exists(at: url), !locator.exists(at: url.appendingPathExtension("journal")) else {
      throw CocoaError(.fileWriteFileExists)
    }
    let legacyRows: [LXAssembly.LXPerceptor.KeyPerceptionPair]
    if !legacyPOMEnabled, let originalURL=pomStorageURL {
      legacyRows=try LXAssembly.PerceptionPersistor(locator:locator)
        .readSnapshotAndJournal(at:originalURL)
    } else {
      legacyRows=lxPerceptor.getSavableData()
    }
    let legacy = legacyRows.filter { !Self.isSengenMemoryKey($0.key) }
    let compatible = sengenPerceptor.getSavableData().filter {
      Self.isSengenMemoryKey($0.key) && !$0.key.hasPrefix("sengen-exact-v3:")
    }
    try locator.write(JSONEncoder().encode(legacy + compatible), to: url)
  }

  // The compatibility facade may forward native keys here, but native
  // recording no longer depends on the historical POM entry point.
  func memorizeSengenPerception(
    _ perception: (ngramKey: String, candidate: String), timestamp: Double,
    shortLongSengen: Bool, saveCallback: (() -> ())? = nil
  ) {
    guard !sengenStorageUnavailable, Self.isSengenMemoryKey(perception.ngramKey),
      sengenAllowsAutomaticLearning(key:perception.ngramKey,surface:perception.candidate) else { return }
    pomGeneration &+= 1
    sengenPerceptor.memorizePerception(perception, timestamp: timestamp,
      shortLongSengen: shortLongSengen, saveCallback: saveCallback)
  }

  private func recordSengenMemory(key: String, value: String, timestamp: Double) {
    memorizeSengenPerception((key, value), timestamp: timestamp,
      shortLongSengen: false, saveCallback: {})
  }

  public func recordSengenConfirmedUsage(
    readings: [String], text: String, timestamp: Double
  ) {
    recordSengenMemory(key: "sengen-usage-v1:" + readings.joined(separator: "-"), value: text, timestamp: timestamp)
  }

  public func recordSengenCorrection(
    key: String, payload: String, timestamp: Double, shortLong: Bool = false
  ) {
    guard sengenAllowsAutomaticLearning(key:key,surface:payload) else {return}
    memorizePerception((key, payload), timestamp: timestamp, shortLongSengen: shortLong,
      saveCallback: {})
  }

  // S8.8-M integration boundary. Caller MUST prove a successful independent
  // commit in a non-secure composition and validate the actual reading span.
  // No ordinary preview, query, or legacy write calls these entry points.
  private var sengenConfirmationEnabled: Bool {
    !sengenStorageUnavailable && !legacyPOMEnabled && !config.isCassetteEnabled &&
      config.fetchSuggestionsFromPerceptionOverrideModel && !config.bypassUserPhrasesData
  }

  package func recordSengenVerifiedRejection(_ evidence:YukibaLocalMemoryScope.Rejection,
    commitID:UUID,timestamp:Double)->Bool {
    guard sengenConfirmationEnabled,let store=separateSengenPerceptor else {return false}
    let changed=store.recordSengenRejection(evidence,commitID:commitID,timestamp:timestamp)
    if changed {pomGeneration &+= 1}
    return changed
  }

  package func clearSengenAcceptedRejection(readings:[String],context:String?,selected:String,timestamp:Double)->Bool {
    guard sengenConfirmationEnabled,let store=separateSengenPerceptor,
      let key=YukibaLocalMemoryScope.Rejection.storageKey(readings:readings,context:context) else {return false}
    let changed=store.clearSengenRejection(key:key,selected:selected,timestamp:timestamp)
    if changed {pomGeneration &+= 1}
    return changed
  }

  /// Snapshot prefix rejections, without a scan of user data or a timestamp refresh.
  package func sengenNativeRejections(readings:[String],precedingContext:String?,
    timestamp:Double)->[Int:(surface:String,weight:Double)] {
    guard sengenConfirmationEnabled,let store=separateSengenPerceptor,
      (1...32).contains(readings.count) else {return [:]}
    let context=readings.count==1 ? "" : YukibaLocalMemoryScope.Rejection.lookupContext(precedingContext)
    let first=readings.count==1 ? 1 : (context.isEmpty && readings.count>2 ? 3 : 2)
    guard readings.count>=first else {return [:]}
    let requests=(first...readings.count).compactMap { end in
      YukibaLocalMemoryScope.Rejection.storageKey(readings:Array(readings[..<end]),
        context:context).map { (end,$0) }
    }
    let hits=store.sengenRejections(keys:requests.map { $0.1 },timestamp:timestamp)
    var result=[Int:(surface:String,weight:Double)]()
    for (end,key) in requests {
      if let hit=hits[key],hit.surface.count==end {result[end]=hit}
    }
    return result
  }

  public func recordSengenVerifiedManualCorrection(key: String, payload: String,
    commitID: UUID, timestamp: Double) {
    guard sengenConfirmationEnabled, timestamp.isFinite,
      SengenShortLongMemoryPolicy.isConfirmationKey(key,surface:payload),
      sengenAllowsAutomaticLearning(key:key,surface:payload) else { return }
    pomGeneration &+= 1
    sengenPerceptor.memorizePerception((key,payload),timestamp:timestamp,
      shortLongSengen:true,verifiedManualCommitID:commitID,saveCallback:{})
  }

  // A verified single-character pair needs the same dispatch ID for management.
  // This does not qualify a single-character preference for promotion.
  package func recordSengenVerifiedShortChoice(key:String,payload:String,commitID:UUID,timestamp:Double) {
    guard sengenConfirmationEnabled,timestamp.isFinite,payload.count==1,
      SengenShortLongMemoryPolicy.isShortChoiceKey(key),
      sengenAllowsAutomaticLearning(key:key,surface:payload) else {return}
    pomGeneration &+= 1
    sengenPerceptor.memorizePerception((key,payload),timestamp:timestamp,
      shortLongSengen:true,verifiedManualCommitID:commitID,saveCallback:{})
  }

  public func sengenConfirmationTicket(key: String, timestamp: Double)
    -> SengenShortLongMemoryPolicy.ConfirmationTicket? {
    guard sengenConfirmationEnabled else { return nil }
    guard let ticket=sengenPerceptor.sengenConfirmationTicket(for:key,timestamp:timestamp,
      manualWindow:SengenRememberedWordSettings.manualConfirmationSeconds()),
      sengenAllowsMemoryRecall(key:key,surface:ticket.surface) else {return nil}
    return ticket
  }

  @discardableResult
  public func confirmSengenVerifiedCommit(_ ticket: SengenShortLongMemoryPolicy.ConfirmationTicket,
    key: String, surface: String, commitID: UUID, timestamp: Double,
    kind: SengenShortLongMemoryPolicy.ConfirmationKind) -> Bool {
    guard sengenConfirmationEnabled else { return false }
    guard sengenAllowsMemoryRecall(key:key,surface:surface) else {return false}
    let result = sengenPerceptor.confirmSengenMemory(ticket,key:key,surface:surface,
      commitID:commitID,timestamp:timestamp,kind:kind,
      manualWindow:SengenRememberedWordSettings.manualConfirmationSeconds(),saveCallback:{})
    if result { pomGeneration &+= 1 }
    return result
  }

  public enum NativeExactMemoryDecision: Equatable, Sendable {
    case unavailable, none, learned(String), temporary(String)
  }

  /// Read the existing P1 store without counting use or changing timestamps.
  /// The caller must revalidate the revision and this decision before adoption.
  public func sengenNativeExactMemory(readings: [String], precedingContext: String?,
    timestamp: Double) -> NativeExactMemoryDecision {
    guard timestamp.isFinite,!config.isCassetteEnabled else {return .unavailable}
    if !config.fetchSuggestionsFromPerceptionOverrideModel || config.bypassUserPhrasesData {return .none}
    guard !sengenStorageUnavailable,!legacyPOMEnabled else {return .unavailable}
    guard let key = SengenShortLongMemoryPolicy.exactKey(readings:readings,
      precedingContext:precedingContext) else { return .none }
    // T1：同一讀音範圍先查語境專屬記憶，再查通用詞組。
    // 衰退中的專屬記憶只交給軟評分，不讓通用長效硬約束掩蓋它。
    let fallback = SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:nil)
    let keys = [key] + [fallback].compactMap { $0 }.filter { $0 != key }
    let hits = sengenPerceptor.sengenFragmentCorrections(keys:keys,timestamp:timestamp,includeDecay:true)
    let rejections = !hits.isEmpty
      ? sengenNativeRejections(readings:readings,precedingContext:precedingContext,timestamp:timestamp) : [:]
    for candidateKey in keys {
      guard let hit=hits[candidateKey],hit.surface.count==readings.count,
        sengenAllowsMemoryRecall(readings:readings,surface:hit.surface),
        hit.surface.unicodeScalars.count<=64,
        !SengenComposition.YukibaRejectionBias.conflicts(surface:hit.surface,rejections:rejections) else {continue}
      // A general whole-composition lease must not bypass a matching,
      // shorter contextual prefix. Let the bounded fragment route prove
      // reachability and retain the whole general memory as its fallback.
      if candidateKey.hasPrefix("sengen-exact-v2:"), (hit.learned || hit.shortEligible),
        let precedingContext, readings.count>2 {
        let prefixes=(2..<readings.count).compactMap { end in
          SengenShortLongMemoryPolicy.exactKey(readings:Array(readings[..<end]),
            precedingContext:precedingContext).map { ($0,end) }
        }
        let prefixHits=sengenPerceptor.sengenFragmentCorrections(
          keys:prefixes.map { $0.0 },timestamp:timestamp,includeDecay:true)
        if prefixes.contains(where: { key,end in
          guard let prefix=prefixHits[key] else {return false}
          return prefix.surface.count==end && prefix.surface.unicodeScalars.count<=64
        }) {return .none}
      }
      // A confirmed full-scope hit needs no exhaustive partial lookup.
      // The contextual prefix override above, rejection and reachability
      // checks remain; unrelated contained records cannot veto this lease.
      if hit.learned {return .learned(hit.surface)}
      if hit.shortEligible {return .temporary(hit.surface)}
      // 仍有效但已進衰退期：保留競爭空間，不升為完整詞組硬約束。
      // 通用衰退仍保留既有 v1 相容檢查。
      if candidateKey.hasPrefix("sengen-exact-v3:") {return .none}
      break
    }
    if precedingContext==nil && sengenPerceptor.hasNativeLegacyExactMemory(readings:readings,timestamp:timestamp) {return .unavailable}
    return .none
  }

  /// V2 context-free entries may match inside a longer composition.
  /// V3 entries retain their exact committed-context constraint and can
  /// extend only from position zero. No hypothetical left context is guessed.
  public func sengenNativeMemoryFragments(readings:[String],precedingContext:String?,
    timestamp:Double)->[SengenComposition.YukibaMemoryFragment] {
    guard timestamp.isFinite,(1...32).contains(readings.count),
      !config.isCassetteEnabled,config.fetchSuggestionsFromPerceptionOverrideModel,
      !config.bypassUserPhrasesData,!sengenStorageUnavailable,!legacyPOMEnabled else {return []}
    var requests=[(key:String,start:Int,end:Int)]()
    for start in readings.indices where start+2<=readings.count {
      for end in (start+2)...min(readings.count,start+10) {
        // Whole composition uses the established exact-key policy.
        if start==0,end==readings.count {continue}
        let span=Array(readings[start..<end])
        if let key=SengenShortLongMemoryPolicy.exactKey(readings:span,precedingContext:nil) {
          requests.append((key,start,end))
        }
        if start==0,let precedingContext,
          let key=SengenShortLongMemoryPolicy.exactKey(readings:span,precedingContext:precedingContext) {
          requests.append((key,start,end))
        }
      }
    }
    // Prefix memories may be longer than the maximum single-node span.
    if readings.count>11 {
      for end in 11..<readings.count {
        if let key=SengenShortLongMemoryPolicy.exactKey(readings:Array(readings[..<end]),
          precedingContext:precedingContext) {requests.append((key,0,end))}
      }
    }
    // Whole-composition and one-character entries use their existing full
    // strength routes for the first ten minutes. Only the decaying tail is
    // supplied here as soft evidence; it cannot acquire a hard constraint.
    let wholeKeys=[SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:precedingContext),
      SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:nil)].compactMap{$0}
    for key in wholeKeys where !requests.contains(where:{$0.key==key && $0.start==0 && $0.end==readings.count}) {
      requests.append((key,0,readings.count))
    }
    // A context-free single-glyph preference is only valid for isolated
    // input; never broadcast it into every occurrence of that reading.
    if readings.count==1,let reading=readings.first,
      let key=SengenShortLongMemoryPolicy.shortChoiceKey(reading:reading) {
      requests.append((key,0,1))
    }
    let hits=sengenPerceptor.sengenFragmentCorrections(keys:Array(Set(requests.map(\.key))),timestamp:timestamp,includeDecay:true)
    // 保留局部同跨度通用備援；語境專屬是否可達必須由實際候選格判定。
    // prepareYukibaMemoryFragments 已先試專屬、採用後排除重疊，
    // 不必增加查詢或重複評分。全句精確租約仍依原契約處理。
    let rejections = !hits.isEmpty
      ? sengenNativeRejections(readings:readings,precedingContext:precedingContext,timestamp:timestamp) : [:]
    let validRequests = requests.filter { request in
      guard let hit=hits[request.key] else {return false}
      return hit.surface.count==request.end-request.start && hit.surface.unicodeScalars.count<=64 &&
        sengenAllowsMemoryRecall(readings:Array(readings[request.start..<request.end]),surface:hit.surface) &&
        (request.start != 0 || !SengenComposition.YukibaRejectionBias.conflicts(surface:hit.surface,rejections:rejections)) &&
        (!hit.learned || !SengenComposition.YukibaRejectionBias.overlapsRejected(start:request.start,end:request.end,
          surface:hit.surface,rejections:rejections))
    }
    let contextualSpans = Set(validRequests.compactMap { request -> Range<Int>? in
      guard request.key.hasPrefix("sengen-exact-v3:") else {return nil}
      return request.start..<request.end
    })
    let fragments:[SengenComposition.YukibaMemoryFragment] = validRequests.compactMap { request in
      guard let hit=hits[request.key] else {return nil}
      if request.start==0,request.end==readings.count,readings.count>=2 {
        // Full exact leases remain the fast path. On an exact miss the
        // base lane calls this same bounded fragment lookup once. Preserve
        // the general fallback even when the context covers the full span.
        let deferredGeneral = request.key.hasPrefix("sengen-exact-v2:") &&
          contextualSpans.contains(where: { $0.lowerBound==0 && $0.upperBound<=readings.count })
        // Retain generic whole learned provisionally, then filter below.
        guard deferredGeneral || (hit.learned && request.key.hasPrefix("sengen-exact-v2:")) ||
          (!hit.learned && !hit.shortEligible) else {return nil}
      }
      if request.end-request.start==1 {
        guard !hit.learned,!hit.shortEligible else {return nil}
      }
      return .init(start:request.start,end:request.end,surface:hit.surface,learned:hit.learned,weight:hit.weight,
        confirmationKey: !hit.learned && hit.shortEligible && request.end - request.start >= 2 ? request.key : nil,
        contextual: request.key.hasPrefix("sengen-exact-v3:"),verifiedManual:hit.verifiedManual,confirmedAt:hit.confirmedAt)
    }
    return fragments.filter { whole in
      guard whole.start==0,whole.end==readings.count,whole.learned,!whole.contextual else {return true}
      return !contextualSpans.isEmpty
    }
  }

  public func sengenNativeShortChoices(readings:[String],timestamp:Double)->[Int:String] {
    guard readings.count==1,timestamp.isFinite,
      !config.isCassetteEnabled,config.fetchSuggestionsFromPerceptionOverrideModel,
      !config.bypassUserPhrasesData,!sengenStorageUnavailable,!legacyPOMEnabled else {return [:]}
    let keys=readings.map{SengenShortLongMemoryPolicy.shortChoiceKey(reading:$0)}
    let hits=sengenPerceptor.sengenFragmentCorrections(keys:Array(Set(keys.compactMap{$0})),timestamp:timestamp)
    var result=[Int:String]()
    for (position,key) in keys.enumerated() {
      if let key,let hit=hits[key],!hit.learned,hit.surface.count==1,
        sengenAllowsMemoryRecall(readings:[readings[position]],surface:hit.surface) {result[position]=hit.surface}
    }
    return result
  }

  public func shortSengenCorrection(for key: String, timestamp: Double) -> String? {
    guard !sengenStorageUnavailable, config.fetchSuggestionsFromPerceptionOverrideModel,
      !config.bypassUserPhrasesData, !config.isCassetteEnabled else { return nil }
    guard let value=sengenPerceptor.shortSengenCorrection(for:key,timestamp:timestamp),
      sengenAllowsMemoryRecall(key:key,surface:value) else {return nil}
    return value
  }

  @discardableResult
  public func saveSengenMemory(toURL url: URL) -> Bool {
    guard sengenActiveCommitID==nil else {return false}
    return flushSengenMemory(toURL:url)
  }

  private func flushSengenMemory(toURL url:URL)->Bool {
    guard !sengenStorageUnavailable,
      separateSengenPerceptor==nil || pomStorageURL==url else { return false }
    _ = cleanUnusedRememberedWords(timestamp: Date().timeIntervalSince1970)
    let target = separateSengenPerceptor == nil ? url : Self.sengenMemoryURL(forLegacyURL: url)
    return sengenPerceptor.saveData(toURL: target, acceptNoPendingChanges: separateSengenPerceptor != nil)
  }

  public func confirmedUsage(readings: [String], timestamp: Double) -> [String: Int] {
    guard !sengenStorageUnavailable else { return [:] }
    let usage=sengenPerceptor.confirmedUsage(readings:readings,timestamp:timestamp)
    guard !isCHS,readings.count==1 else {return usage}
    return usage.filter { sengenAllowsMemoryRecall(readings:readings,surface:$0.key) }
  }

  public func exactCorrection(for key: String, timestamp: Double) -> String? {
    guard !sengenStorageUnavailable else { return nil }
    guard let value=sengenPerceptor.exactCorrection(for:key,timestamp:timestamp),
      sengenAllowsMemoryRecall(key:key,surface:value) else {return nil}
    return value
  }

  /// Local management record. Only the existing native store may supply it.
  public struct SengenRejectionRecord: Sendable, Equatable {
    public let key:String
    public let text:String
    public let readings:String
    public let context:String
    public let expiresAt:Double
    public let relatedPositiveKey:String?
    public let relatedPositiveText:String?
    fileprivate let commitID:UUID
    fileprivate let storageRevision:Int
    fileprivate let storeIdentity:ObjectIdentifier
  }

  public enum SengenRejectionDeletion: Sendable, Equatable {
    case deleted, stale, unavailable
  }

  /// Management remains available with learning disabled. No candidate supply,
  /// export to a user dictionary, or timestamp refresh.
  public func activeSengenRejectionRecords(timestamp:Double=Date().timeIntervalSince1970)->[SengenRejectionRecord] {
    guard !sengenStorageUnavailable,!legacyPOMEnabled,let store=separateSengenPerceptor else {return []}
    return store.sengenRejectionRows(timestamp:timestamp).compactMap { row in
      let parts=row.key.dropFirst(YukibaLocalMemoryScope.Rejection.storagePrefix.count)
        .split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
      guard parts.count==2 else {return nil}
      return .init(key:row.key,text:row.surface,readings:parts[0].replacingOccurrences(of:"\t",with:"-"),
        context:parts[1].isEmpty ? (row.surface.count==1 ? "單字改選" : "組字區內前文（含於字詞）") : String(parts[1]),
        expiresAt:row.first+SengenShortLongMemoryPolicy.confirmationSeconds,
        relatedPositiveKey:row.positiveKey,relatedPositiveText:row.positiveSurface,
        commitID:row.id,storageRevision:pomGeneration,storeIdentity:ObjectIdentifier(store))
    }
  }

  /// Compare against the original displayed event, save only to the bound
  /// native identity, then verify the persisted key is actually gone.
  public func forgetSengenRejection(_ record:SengenRejectionRecord,
    timestamp:Double=Date().timeIntervalSince1970)->SengenRejectionDeletion {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable,!legacyPOMEnabled,let store=separateSengenPerceptor,
      let originalURL=pomStorageURL else {return .unavailable}
    guard timestamp.isFinite,record.storageRevision==pomGeneration,
      record.storeIdentity==ObjectIdentifier(store),
      store.clearSengenRejection(key:record.key,selected:record.text,timestamp:timestamp,
        expectedCommitID:record.commitID) else {return .stale}
    return persistSengenManagementRemoval(keys:[record.key],store:store,legacyURL:originalURL)
  }

  /// Removing the displayed positive memory and its verified auxiliary
  /// rejection is one user operation. Both must still be the same event.
  public func forgetSengenPairedMemory(_ record:SengenRejectionRecord,
    timestamp:Double=Date().timeIntervalSince1970)->SengenRejectionDeletion {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable,!legacyPOMEnabled,
      let store=separateSengenPerceptor,let originalURL=pomStorageURL else {return .unavailable}
    guard timestamp.isFinite,record.storageRevision==pomGeneration,
      record.storeIdentity==ObjectIdentifier(store),
      let key=record.relatedPositiveKey,let text=record.relatedPositiveText,
      store.clearSengenPairedMemory(positiveKey:key,positiveSurface:text,
        negativeKey:record.key,negativeSurface:record.text,expectedCommitID:record.commitID,
        timestamp:timestamp) else {return .stale}
    return persistSengenManagementRemoval(keys:[key,record.key],store:store,legacyURL:originalURL)
  }

  public func forgetSengenUnpairedLearnedMemory(key:String,text:String,
    timestamp:Double=Date().timeIntervalSince1970)->SengenRejectionDeletion {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable,!legacyPOMEnabled,
      let store=separateSengenPerceptor,let originalURL=pomStorageURL else {return .unavailable}
    guard store.clearSengenUnpairedLearnedMemory(key:key,surface:text,timestamp:timestamp)
    else {return .stale}
    return persistSengenManagementRemoval(keys:[key],store:store,legacyURL:originalURL)
  }

  private func persistSengenManagementRemoval(keys:Set<String>,store:LXAssembly.LXPerceptor,
    legacyURL:URL)->SengenRejectionDeletion {
    pomGeneration &+= 1
    let url=Self.sengenMemoryURL(forLegacyURL:legacyURL)
    guard store.saveData(toURL:url,acceptNoPendingChanges:true),locator.exists(at:url),
      let persisted=try? LXAssembly.PerceptionPersistor(locator:locator).readSnapshotAndJournal(at:url),
      !persisted.contains(where:{keys.contains($0.key)}) else {
      // Disk state is uncertain: fail closed until explicit verified reload.
      invalidateNativeSengenStorage()
      return .unavailable
    }
    return .deleted
  }

  /// UI-only snapshot of currently effective short memories; never used
  /// for candidate supply or long-term usage accounting.
  public func activeSengenShortMemories(timestamp:Double = Date().timeIntervalSince1970)
    -> [(key:String,text:String,readings:String,expiresAt:Double)] {
    guard timestamp.isFinite,!sengenStorageUnavailable,config.fetchSuggestionsFromPerceptionOverrideModel,
      !config.bypassUserPhrasesData,!config.isCassetteEnabled else {return []}
    return sengenPerceptor.getSavableData().compactMap { entry in
      guard SengenShortLongMemoryPolicy.supports(key:entry.key),
        entry.perception.overrides.count==1,let item=entry.perception.overrides.first,
        item.value.count==1,item.value.learnedAt==nil,
        SengenShortLongMemoryPolicy.temporaryWeight(first:item.value.timestamp,now:timestamp)>0 else {return nil}
      let encoded=entry.key.dropFirst("sengen-exact-v2:".count).prefix{!$0.isNewline}
      guard encoded.split(separator:"\t").count==item.key.count else {return nil}
      return (entry.key,item.key,encoded.replacingOccurrences(of:"\t",with:"-"),
        item.value.timestamp+SengenShortLongMemoryPolicy.confirmationSeconds)
    }
  }

  public func rememberedCorrections() -> [(key: String, text: String, readings: String, frequency: Int)] {
    guard !sengenStorageUnavailable else { return [] }
    let now = Date().timeIntervalSince1970
    return sengenPerceptor.getSavableData().compactMap { entry in
      guard entry.key.hasPrefix("sengen-exact-v"),
            !SengenShortLongMemoryPolicy.isShortChoiceKey(entry.key),
            let payload = sengenPerceptor.exactCorrection(for: entry.key, timestamp: now)
      else { return nil }
      let frequency = entry.perception.overrides[payload]?.usage(inPeriodAt: now) ?? 0
      if entry.key.hasPrefix("sengen-exact-v2:") || entry.key.hasPrefix("sengen-exact-v3:") {
        let encoded = entry.key.dropFirst("sengen-exact-v2:".count)
        let readings = encoded.prefix { !$0.isNewline }
        guard readings.split(separator: "\t").count == payload.count else { return nil }
        return (entry.key, payload, readings.replacingOccurrences(of: "\t", with: "-"), frequency)
      }
      guard entry.key.hasPrefix("sengen-exact-v1:"), let separator = entry.key.firstIndex(of: "\n") else { return nil }
      let readings = entry.key.dropFirst("sengen-exact-v1:".count)[..<separator]
      var text = Array(entry.key[entry.key.index(after: separator)...])
      for edit in payload.split(separator: "\n") {
        let fields = edit.split(separator: "\t", maxSplits: 2)
        guard fields.count == 3, let start = Int(fields[0]), let length = Int(fields[1]),
              start >= 0, start < text.count, length > 0, length <= text.count - start,
              fields[2].count == length
        else { return nil }
        text.replaceSubrange(start ..< start + length, with: fields[2])
      }
      return (entry.key, String(text), readings.replacingOccurrences(of: "\t", with: "-"),
        entry.perception.overrides[payload]?.usage(inPeriodAt: now) ?? 0)
    }
  }

  /// Snapshot committed-surface matches without writing or scanning storage.
  /// Prefer the exact context key at a span; count each key once per commit.
  /// This is usage evidence, not evidence of implicit promotion/adoption.
  public func sengenCommittedLearnedUses(text:String,readings:[String],
    precedingContext:String?,timestamp:Double)->[String:String] {
    guard sengenConfirmationEnabled,timestamp.isFinite,
      (2...32).contains(readings.count),text.count==readings.count else {return [:]}
    let chars=Array(text)
    var spans=[(start:Int,end:Int,keys:[String])]()
    for start in readings.indices where start+2<=readings.count {
      let limit=start==0 ? readings.count : min(readings.count,start+10)
      for end in (start+2)...limit {
        let span=Array(readings[start..<end])
        var keys=[String]()
        if start==0,let precedingContext,
          let key=SengenShortLongMemoryPolicy.exactKey(readings:span,precedingContext:precedingContext) {
          keys.append(key)
        }
        if (end-start<=10 || start==0),
          let key=SengenShortLongMemoryPolicy.exactKey(readings:span,precedingContext:nil) {
          keys.append(key)
        }
        spans.append((start,end,keys))
      }
    }
    let keys=Array(Set(spans.flatMap(\.keys)))
    guard keys.count<=320 else {return [:]}
    let hits=sengenPerceptor.sengenFragmentCorrections(keys:keys,timestamp:timestamp)
    var result=[String:String]()
    for span in spans {
      let surface=String(chars[span.start..<span.end])
      for key in span.keys {
        guard let hit=hits[key],hit.learned,
          hit.surface.unicodeScalars.elementsEqual(surface.unicodeScalars) else {continue}
        result[key]=hit.surface
        break
      }
    }
    return result
  }

  @discardableResult
  public func recordSengenCommittedLearnedUses(_ uses:[String:String],timestamp:Double)->Bool {
    guard sengenConfirmationEnabled,timestamp.isFinite,uses.count<=320 else {return false}
    var changed=false
    for key in uses.keys.sorted() {
      guard let surface=uses[key],
        SengenShortLongMemoryPolicy.isConfirmationKey(key,surface:surface),
        sengenPerceptor.recordLearnedUsage(key:key,timestamp:timestamp,expectedSurface:surface)
      else {continue}
      changed=true
    }
    return changed
  }

  public func updateRememberedWordUsage(
    text: String, readings: [String], context: String? = nil, timestamp: Double, saveCallback: (() -> Void)?
  ) {
    let reading = readings.joined(separator: "-")
    let matches = rememberedCorrections().filter { entry in
      guard entry.text == text, entry.readings == reading else { return false }
      if let context {
        return entry.key.hasPrefix("sengen-exact-v3:") && entry.key.hasSuffix("\n" + context)
      }
      return !entry.key.hasPrefix("sengen-exact-v3:")
    }
    var changed = false
    for match in matches {
      if sengenPerceptor.recordLearnedUsage(key: match.key, timestamp: timestamp) { changed = true }
    }
    if changed { saveCallback?() }
  }

  func cleanUnusedRememberedWords(
    timestamp: Double, defaults: UserDefaults = .standard
  ) -> Bool {
    guard !sengenStorageUnavailable, config.fetchSuggestionsFromPerceptionOverrideModel,
          timestamp.isFinite else { return false }
    let cleansLearned = defaults.bool(forKey: SengenRememberedWordSettings.cleanupEnabledKey)
      && timestamp - lastRememberedCleanup >= 3_600
    let cleansPending = !legacyPOMEnabled && timestamp - lastPendingMemoryCleanup >= 3_600
    guard cleansLearned || cleansPending else { return false }
    if cleansLearned { lastRememberedCleanup = timestamp }
    if cleansPending { lastPendingMemoryCleanup = timestamp }
    let days = SengenRememberedWordSettings.cleanupDays(defaults: defaults)
    let manualWindow = SengenRememberedWordSettings.manualConfirmationSeconds(defaults: defaults)
    // Reuse the existing throttled load/save sweep; no timer or scan per key.
    let targets = sengenPerceptor.getSavableData().flatMap { entry -> [(String, String)] in
      if entry.key.hasPrefix(YukibaLocalMemoryScope.Rejection.storagePrefix) {
        guard cleansPending else {return []}
        return entry.perception.overrides.compactMap { candidate,value in
          guard value.timestamp.isFinite,timestamp>=value.timestamp,
            timestamp-value.timestamp>=SengenShortLongMemoryPolicy.confirmationSeconds else {return nil}
          return (entry.key,candidate)
        }
      }
      guard entry.key.hasPrefix("sengen-exact-v") else { return [] }
      return entry.perception.overrides.compactMap { candidate, value in
        if cleansPending, value.count == 1, value.learnedAt == nil,
          SengenShortLongMemoryPolicy.pendingExpired(key: entry.key, surface: candidate,
            verified: value.firstCommitID != nil, first: value.timestamp, now: timestamp,
            manualWindow: manualWindow) {
          return (entry.key, candidate)
        }
        guard cleansLearned, value.count >= 2,
          !SengenShortLongMemoryPolicy.isShortChoiceKey(entry.key),
          SengenRememberedWordSettings.isInactive(learnedAt: value.learnedAt,
            lastUsedAt: value.lastUsedAt, now: timestamp, days: days)
        else { return nil }
        return (entry.key, candidate)
      }
    }
    guard !targets.isEmpty else { return false }
    pomGeneration &+= 1
    sengenPerceptor.bleachSpecifiedSuggestions(targets: targets)
    return true
  }

  public func forgetRememberedCorrection(key: String, saveCallback: (() -> Void)? = nil) {
    guard sengenActiveCommitID==nil,!sengenStorageUnavailable, key.hasPrefix("sengen-exact-v"),
          let entry = sengenPerceptor.getSavableData().first(where: { $0.key == key })
    else { return }
    pomGeneration &+= 1
    sengenPerceptor.bleachSpecifiedSuggestions(
      targets: entry.perception.overrides.keys.map { (key, $0) }, saveCallback: saveCallback
    )
  }

  // Shared by ordinary supply and a bounded, already detached recovery copy.
  // Never invoke this on the live source solely to authorize a preview.
  func refreshRememberedGramIndexIfNeeded() {
    guard config.fetchSuggestionsFromPerceptionOverrideModel,
          !config.bypassUserPhrasesData, !config.isCassetteEnabled else { return }
    let nowMinute = Int(Date().timeIntervalSince1970 / 60)
    if rememberedGramGeneration != pomGeneration || rememberedGramMinute != nowMinute {
      rememberedGramGeneration = pomGeneration
      rememberedGramMinute = nowMinute
      rememberedGramIndex = Dictionary(grouping: rememberedCorrections().filter { !$0.key.hasPrefix("sengen-exact-v3:") }, by: \.readings)
        .mapValues { entries in
          let readings = entries[0].readings.components(separatedBy: "-")
          return Set(entries.map(\.text).filter { sengenAllowsMemoryRecall(readings:readings,surface:$0) }).sorted().map {
            SengenComposition.Gram(keyArray: readings, current: $0, probability: -20)
          }
        }
    }
  }

  func rememberedCandidateGrams(readings: [String]) -> [SengenComposition.Gram] {
    guard config.fetchSuggestionsFromPerceptionOverrideModel,
          !config.bypassUserPhrasesData, !config.isCassetteEnabled else { return [] }
    refreshRememberedGramIndexIfNeeded()
    return rememberedGramIndex[readings.joined(separator: "-")] ?? []
  }
}
