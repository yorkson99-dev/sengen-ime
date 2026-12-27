// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenPersonalization
import SengenComposition
import Shared
import SwiftExtension

// MARK: - LXAssembly.OverrideSuggestion

extension LXAssembly {
  public struct OverrideSuggestion {
    public enum Scenario: String, Codable {
      case sameLenSwap
      case shortToLong
      case longToShort
    }

    public var candidates = [
      (keyArray: [String], value: String, probability: Double, previous: String?)
    ]()
    public var forceHighScoreOverride = false
    public var scenario: Scenario?
    public var overrideCursor: Int?

    public var isEmpty: Bool { candidates.isEmpty }

    public var suggestedOverrideType: SengenComposition.Node.OverrideType {
      forceHighScoreOverride ? .withSpecified : .withTopGramScore
    }
  }

  /// POM 查詢模式。
  ///
  /// - `.exact`：**逐字等值（含第一聲）**——注音第一聲讀音字串雖無聲調記號（生＝`ㄕㄥ`），
  ///   仍屬具體讀音；跨聲調記憶不得命中（「打『有』出『右』」／「打ㄕㄥ出聖」類故障的守衛）。
  ///   語彙層的 `getSuggestion` 另以 ngramKey 等值＋`alternateKeys` 等值/後綴比對為之。
  /// - `.toneInsensitivePrefix`：容錯查詢（聲調桶／partial 語境專用）——讀音「逐段去聲調等值」
  ///   比對（query 讀音恆為完整音節，故前綴語義退化成去聲調等值，避免 `ma`↔`mang` 跨音節誤配），
  ///   values 於上下文位置維持 exact、head 位置放寬（容許建議替換當前最佳猜測）。
  public enum POMQueryMode: String, Sendable {
    case exact
    case toneInsensitivePrefix
  }
}

// MARK: - LXAssembly.LXPerceptor

extension LXAssembly {
  /// 漸退記憶模組，用來學習使用者的打字行為偏好、且在之後的打字過程中給出建議。
  ///
  /// POM 使用野獸常數作為衰減曲線。
  /// 預設整個生存週期是八天，但可以藉由偏好設定銳減至 12 小時內。
  public final class LXPerceptor {
    // MARK: Lifecycle

    public init(
      capacity: Int = 500,
      thresholdProvider: (() -> Double)? = nil,
      dataURL: URL? = nil,
      locator: any UserDataLocator = LXAssembly.userDataLocator
    ) {
      self.mutCapacity = max(capacity, 1) // 該參數得始終大於 0.
      self.thresholdProvider = thresholdProvider
      self.persistor = .init(baseURL: dataURL, locator: locator)
    }

    // MARK: Public

    public func setCapacity(_ capacity: Int) {
      lock.withLock {
        mutCapacity = max(capacity, 1)
      }
    }

    // MARK: Internal

    /// 權重最低閾值。
    static let kDecayThreshold: Double = -13.0
    /// 權重計算乘數
    static let kWeightMultiplier: Double = .getBeastConstantUsingTadokoroFormula()

    var mutCapacity: Int
    var thresholdProvider: (() -> Double)?
    var mutLRUKeySeqList: [String] = []
    var mutLRUMap: [String: KeyPerceptionPair] = [:]

    /// 持久化層，負責 WAL 日誌與 JSON 快照。
    let persistor: LXAssembly.PerceptionPersistor

    /// 是否啟用急速遺忘模式（縮短 POM 壽命至 12 小時以內）。
    /// 由外部注入，取代 `calculateWeight` 內部直接讀取 `UserDefaults`。
    var reducedLifetime: Bool = false

    /// 僅供測試：注入的建議用於測試中以繞過內部評分邏輯。
    /// 設置後，`fetchSuggestion` 會立即返回此建議並將其清除。
    var testInjectedSuggestion: LXAssembly.OverrideSuggestion?

    var threshold: Double {
      let fallbackValue = Self.kDecayThreshold
      guard let thresholdCalculated = thresholdProvider?() else { return fallbackValue }
      guard thresholdCalculated < 0 else { return fallbackValue }
      return thresholdCalculated
    }

    // MARK: Private


    /// 用於保護所有可變狀態的鎖，確保執行緒安全。
    private let lock = NSLock()
  }
}

// MARK: - Private Structures

extension LXAssembly.LXPerceptor {
  public struct Override: Hashable, Encodable, Decodable, CustomStringConvertible {
    // MARK: Lifecycle

    fileprivate init(count: Int, timestamp: Double) {
      self.count = count
      self.timestamp = timestamp
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.count = try container.decode(Int.self, forKey: .count)
      self.timestamp = try container.decode(Double.self, forKey: .timestamp)
      learnedAt = try container.decodeIfPresent(Double.self, forKey: .learnedAt)
      firstCommitID = try container.decodeIfPresent(UUID.self, forKey: .firstCommitID)
      lastUsedAt = try container.decodeIfPresent(Double.self, forKey: .lastUsedAt)
      usageCount = try container.decodeIfPresent(Int.self, forKey: .usageCount) ?? 0
    }

    // MARK: Public

    public fileprivate(set) var count: Int = 0
    public fileprivate(set) var timestamp: Double = 0.0
    public fileprivate(set) var learnedAt: Double?
    public fileprivate(set) var firstCommitID: UUID?
    public fileprivate(set) var lastUsedAt: Double?
    public fileprivate(set) var usageCount = 0

    public func usage(inPeriodAt now: Double) -> Int {
      guard let learnedAt, let lastUsedAt,
            floor((now - learnedAt) / 259_200) == floor((lastUsedAt - learnedAt) / 259_200)
      else { return 0 }
      return usageCount
    }

    // MARK: - CustomStringConvertible

    public var description: String {
      let encoder = JSONEncoder()
      encoder.outputFormatting = []
      if let jsonData = try? encoder.encode(self), let json = String(data: jsonData, encoding: .utf8) {
        return json
      }
      return "Override(count: \(count), timestamp: \(timestamp))"
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.count == rhs.count && lhs.timestamp == rhs.timestamp
        && lhs.learnedAt == rhs.learnedAt && lhs.lastUsedAt == rhs.lastUsedAt
        && lhs.usageCount == rhs.usageCount && lhs.firstCommitID == rhs.firstCommitID
    }

    public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(count, forKey: .count)
      try container.encode(timestamp, forKey: .timestamp)
      try container.encodeIfPresent(learnedAt, forKey: .learnedAt)
      try container.encodeIfPresent(firstCommitID, forKey: .firstCommitID)
      try container.encodeIfPresent(lastUsedAt, forKey: .lastUsedAt)
      if usageCount > 0 { try container.encode(usageCount, forKey: .usageCount) }
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(count)
      hasher.combine(timestamp)
      hasher.combine(learnedAt)
      hasher.combine(firstCommitID)
      hasher.combine(lastUsedAt)
      hasher.combine(usageCount)
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
      case count = "cnt"
      case timestamp = "ts"
      case learnedAt, lastUsedAt, usageCount, firstCommitID
    }
  }

  public final class Perception: Hashable, Encodable, Decodable, CustomStringConvertible {
    // MARK: Lifecycle

    fileprivate init() {}

    public required init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.overrides = try container.decode([String: Override].self, forKey: .overrides)
    }

    // MARK: Public

    public fileprivate(set) var overrides: [String: Override] = [:]

    // MARK: - CustomStringConvertible

    public var description: String {
      let encoder = JSONEncoder()
      if #available(macOS 10.13, *) {
        encoder.outputFormatting = .sortedKeys
      }
      if let jsonData = try? encoder.encode(self), let json = String(data: jsonData, encoding: .utf8) {
        return json
      }
      return "Perception(count: \(count), overrides: \(overrides.keys.sorted()))"
    }

    public static func == (lhs: Perception, rhs: Perception) -> Bool {
      lhs.count == rhs.count && lhs.overrides == rhs.overrides
    }

    public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(overrides, forKey: .overrides)
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(overrides)
    }

    // MARK: Internal

    var count: Int {
      overrides.values.map(\.count).reduce(0, +)
    }

    // MARK: Fileprivate

    fileprivate func update(candidate: String, timestamp: Double) {
      overrides[candidate, default: .init(count: 0, timestamp: timestamp)].count += 1
      overrides[candidate, default: .init(count: 0, timestamp: timestamp)].timestamp = timestamp
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
      case overrides = "ovr"
    }
  }

  public final class KeyPerceptionPair: Hashable, Encodable, Decodable, CustomStringConvertible {
    // MARK: Lifecycle

    fileprivate init(key: String, perception: Perception) {
      self.key = key
      self.perception = perception
    }

    public required init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.key = try container.decode(String.self, forKey: .key)
      self.perception = try container.decode(Perception.self, forKey: .perception)
    }

    // MARK: Public

    public fileprivate(set) var key: String
    public fileprivate(set) var perception: Perception

    public var latestTimeStamp: Double {
      perception.overrides.values.map(\.timestamp).max() ?? 0
    }

    // MARK: - CustomStringConvertible

    public var description: String {
      let encoder = JSONEncoder()
      if #available(macOS 10.13, *) {
        encoder.outputFormatting = .sortedKeys
      }
      if let jsonData = try? encoder.encode(self), let json = String(data: jsonData, encoding: .utf8) {
        return json
      }
      return "KeyPerceptionPair(key: \(key), perception: \(perception))"
    }

    public static func == (lhs: KeyPerceptionPair, rhs: KeyPerceptionPair) -> Bool {
      lhs.key == rhs.key && lhs.perception == rhs.perception
    }

    public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(key, forKey: .key)
      try container.encode(perception, forKey: .perception)
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(key)
      hasher.combine(perception)
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
      case key = "k"
      case perception = "p"
    }
  }
}

// MARK: - Internal Methods in LXAssembly.

extension Array where Element == SengenComposition.GramInPath {
  /// 在陣列內以給定游標位置找出對應的節點。
  /// - Parameters:
  ///   - cursor: 給定游標位置。
  ///   - outCursorPastNode: 找出的節點的前端位置。
  /// - Returns: 查找結果。
  public func findGramWithRange(at cursor: Int) -> (node: SengenComposition.GramInPath, range: Range<Int>)? {
    guard !isEmpty else { return nil }
    let cursor = Swift.max(0, Swift.min(cursor, totalKeyCount - 1)) // 防呆
    let range = contextRange(ofGivenCursor: cursor)
    guard let rearNodeID = cursorRegionMap[cursor] else { return nil }
    guard count - 1 >= rearNodeID else { return nil }
    return (self[rearNodeID], range)
  }
}

extension LXAssembly.LXPerceptor {
  public func fetchSuggestion(
    assembledResult: [SengenComposition.GramInPath],
    cursor: Int,
    timestamp: Double,
    matchMode: LXAssembly.POMQueryMode = .exact
  )
    -> LXAssembly.OverrideSuggestion {
    return .init()
  }

  /// 獲取由洞察過的記憶內容生成的選字建議。
  func confirmedUsage(readings: [String], timestamp: Double) -> [String: Int] {
    lock.withLock {
      let key = "sengen-usage-v1:" + readings.joined(separator: "-")
      let lifetime: Double = reducedLifetime ? 43_200 : 691_200
      let minimumCount = readings.count == 1 ? 1 : 3
      return mutLRUMap[key]?.perception.overrides.compactMapValues {
        $0.count >= minimumCount && timestamp - $0.timestamp <= lifetime ? min($0.count, 12) : nil
      } ?? [:]
    }
  }

  func recordLearnedUsage(key: String, timestamp: Double, expectedSurface:String?=nil) -> Bool {
    lock.withLock {
      guard timestamp.isFinite, !SengenShortLongMemoryPolicy.isShortChoiceKey(key),
            let perception = mutLRUMap[key]?.perception,
            let latest = perception.overrides.max(by: { $0.value.timestamp < $1.value.timestamp }),
            latest.value.count >= 2, latest.value.timestamp.isFinite,
            expectedSurface.map({latest.key.unicodeScalars.elementsEqual($0.unicodeScalars)}) ?? true,
            timestamp >= latest.value.timestamp else { return false }
      var entry = latest.value
      if let learned = entry.learnedAt {
        guard learned.isFinite, timestamp >= learned else { return false }
      }
      if let used = entry.lastUsedAt {
        guard used.isFinite, timestamp >= used else { return false }
      }
      if entry.learnedAt == nil { entry.learnedAt = timestamp }
      entry.usageCount = min(999_999, max(0, entry.usage(inPeriodAt: timestamp))) + 1
      entry.lastUsedAt = timestamp
      perception.overrides[latest.key] = entry
      persistor.markKeyForUpsert(key, bypassThrottle: true)
      return true
    }
  }

  /// Bounded, independent negative records in the existing native WAL.
  /// Exactly one rejected surface per contextual reading key. Never promotes.
  func recordSengenRejection(_ evidence:YukibaLocalMemoryScope.Rejection,
    commitID:UUID,timestamp:Double)->Bool {
    typealias R=YukibaLocalMemoryScope.Rejection
    guard timestamp.isFinite,let key=evidence.storageKey,
      R.validStored(key:key,surface:evidence.rejected),
      R.validStored(key:key,surface:evidence.selected),
      !evidence.rejected.unicodeScalars.elementsEqual(evidence.selected.unicodeScalars) else {return false}
    return lock.withLock {
      guard let paired=sengenPairedPositiveLocked(negativeKey:key,rejected:evidence.rejected,
        id:commitID,first:timestamp,timestamp:timestamp),paired.surface==evidence.selected else {return false}
      if let row=mutLRUMap[key] {
        guard row.perception.overrides.values.allSatisfy({
          $0.firstCommitID != commitID && $0.timestamp.isFinite && timestamp >= $0.timestamp
        }) else {return false}
      } else {
        // Do not partially mutate an already over-capacity store.
        guard mutLRUMap.count<=mutCapacity else {return false}
        let negative=mutLRUKeySeqList.filter { $0.hasPrefix(R.storagePrefix) && mutLRUMap[$0] != nil }
        if negative.count>=R.capacity || mutLRUMap.count>=mutCapacity {
          // A new negative row must never evict a positive row.
          guard let evicted=negative.last else {return false}
          mutLRUMap.removeValue(forKey:evicted)
          mutLRUKeySeqList.removeAll { $0==evicted }
          unregisterPerceptionIndex(forKey:evicted)
          persistor.markKeyForRemoval(evicted)
          guard mutLRUMap.count<mutCapacity else {return false}
        }
      }
      let perception=Perception()
      var entry=Override(count:1,timestamp:timestamp)
      entry.firstCommitID=commitID
      perception.overrides[evidence.rejected]=entry
      mutLRUMap[key]=KeyPerceptionPair(key:key,perception:perception)
      mutLRUKeySeqList.removeAll { $0==key }
      mutLRUKeySeqList.insert(key,at:0)
      persistor.markKeyForUpsert(key,bypassThrottle:true)
      return true
    }
  }

  /// Only direct-key lookups. Reads never renew or extend a rejection.
  func sengenRejections(keys:[String],timestamp:Double)->[String:(surface:String,weight:Double)] {
    typealias R=YukibaLocalMemoryScope.Rejection
    guard timestamp.isFinite,keys.count<=31 else {return [:]}
    return lock.withLock {
      var result=[String:(surface:String,weight:Double)]()
      for key in keys where key.hasPrefix(R.storagePrefix) {
        guard let entries=mutLRUMap[key]?.perception.overrides,entries.count==1,
          let entry=entries.first,entry.value.count==1,entry.value.firstCommitID != nil,
          entry.value.learnedAt==nil,entry.value.lastUsedAt==nil,
          R.validStored(key:key,surface:entry.key) else {continue}
        let weight=R.weight(first:entry.value.timestamp,now:timestamp)
        if weight>0,let id=entry.value.firstCommitID,
          sengenPairedPositiveLocked(negativeKey:key,rejected:entry.key,id:id,
            first:entry.value.timestamp,timestamp:timestamp) != nil {result[key]=(entry.key,weight)}
      }
      return result
    }
  }

  // Only an exact contextual key and a shared verified dispatch ID prove
  // association. Similar text or time alone is not evidence of a pair.
  // Caller holds lock. Only temporary entries can carry a rejection.
  private func sengenPairedPositiveLocked(negativeKey:String,rejected:String,
    id:UUID,first:Double,timestamp:Double)->(key:String,surface:String)? {
    typealias R=YukibaLocalMemoryScope.Rejection
    guard R.validStored(key:negativeKey,surface:rejected) else {return nil}
    let suffix=String(negativeKey.dropFirst(R.storagePrefix.count))
    // Empty context encodes both isolated characters and internal prefixes.
    let key=suffix.hasSuffix("\n") ? "sengen-exact-v2:"+String(suffix.dropLast()) : "sengen-exact-v3:"+suffix
    guard let entries=mutLRUMap[key]?.perception.overrides,entries.count==1,
      let item=entries.first,item.key != rejected,item.value.firstCommitID==id,
      item.value.timestamp==first,item.value.count==1,item.value.learnedAt==nil,
      item.key.count==rejected.count,
      SengenShortLongMemoryPolicy.temporaryWeight(first:first,now:timestamp)>0 else {return nil}
    return (key,item.key)
  }

  /// Management-only snapshot; never reads or refreshes on the typing hot path.
  func sengenRejectionRows(timestamp:Double)->[(key:String,surface:String,first:Double,id:UUID,
    positiveKey:String?,positiveSurface:String?)] {
    typealias R=YukibaLocalMemoryScope.Rejection
    guard timestamp.isFinite else {return []}
    return lock.withLock {
      mutLRUKeySeqList.filter{$0.hasPrefix(R.storagePrefix)}.prefix(R.capacity).compactMap { key in
        guard let entries=mutLRUMap[key]?.perception.overrides,entries.count==1,
          let item=entries.first,item.value.count==1,let id=item.value.firstCommitID,
          item.value.learnedAt==nil,item.value.lastUsedAt==nil,
          R.validStored(key:key,surface:item.key),
          R.weight(first:item.value.timestamp,now:timestamp)>0 else {return nil}
        guard let positive=sengenPairedPositiveLocked(negativeKey:key,rejected:item.key,id:id,
          first:item.value.timestamp,timestamp:timestamp) else {return nil}
        return (key,item.key,item.value.timestamp,id,positive.key,positive.surface)
      }
    }
  }

  /// Explicit management only. Validate the displayed pair and delete both
  /// under one store lock; never remove a different event or context.
  /// This is an in-memory operation, not a claim of disk ACID.
  func clearSengenPairedMemory(positiveKey:String,positiveSurface:String,
    negativeKey:String,negativeSurface:String,expectedCommitID:UUID,timestamp:Double)->Bool {
    guard timestamp.isFinite else {return false}
    return lock.withLock {
      guard let entries=mutLRUMap[negativeKey]?.perception.overrides,entries.count==1,
        let negative=entries[negativeSurface],negative.count==1,
        negative.firstCommitID==expectedCommitID,negative.learnedAt==nil,negative.lastUsedAt==nil,
        YukibaLocalMemoryScope.Rejection.weight(first:negative.timestamp,now:timestamp)>0,
        let positive=sengenPairedPositiveLocked(negativeKey:negativeKey,rejected:negativeSurface,
          id:expectedCommitID,first:negative.timestamp,timestamp:timestamp),
        positive.key==positiveKey,positive.surface==positiveSurface else {return false}
      for key in [positiveKey,negativeKey] {
        mutLRUMap.removeValue(forKey:key)
        mutLRUKeySeqList.removeAll{$0==key}
        unregisterPerceptionIndex(forKey:key)
        persistor.markKeyForRemoval(key)
      }
      return true
    }
  }

  // A stale management snapshot must not delete a newly paired positive
  // through the ordinary unpaired-long-memory action. No negative scan.
  func clearSengenUnpairedLearnedMemory(key:String,surface:String,timestamp:Double)->Bool {
    guard timestamp.isFinite,SengenShortLongMemoryPolicy.isConfirmationKey(key,surface:surface)
    else {return false}
    return lock.withLock {
      guard let entries=mutLRUMap[key]?.perception.overrides,entries.count==1,
        let entry=entries[surface],entry.count>=2,
        learnedExactAvailable(key:key,entry:entry,timestamp:timestamp) else {return false}
      mutLRUMap.removeValue(forKey:key)
      mutLRUKeySeqList.removeAll{$0==key}
      unregisterPerceptionIndex(forKey:key)
      persistor.markKeyForRemoval(key)
      return true
    }
  }

  /// An actual manual acceptance cancels it; management additionally compares
  /// the displayed row's event identity to prevent stale deletes.
  func clearSengenRejection(key:String,selected:String,timestamp:Double,
    expectedCommitID:UUID?=nil)->Bool {
    guard timestamp.isFinite,YukibaLocalMemoryScope.Rejection.validStored(key:key,surface:selected) else {return false}
    return lock.withLock {
      guard let row=mutLRUMap[key],row.perception.overrides.count==1,
        let entry=row.perception.overrides[selected],entry.timestamp.isFinite,
        timestamp>=entry.timestamp,
        expectedCommitID==nil || entry.firstCommitID==expectedCommitID else {return false}
      mutLRUMap.removeValue(forKey:key)
      mutLRUKeySeqList.removeAll { $0==key }
      unregisterPerceptionIndex(forKey:key)
      persistor.markKeyForRemoval(key)
      return true
    }
  }

  /// Short recall is never reported as learned memory or used as a unigram.
  func shortSengenCorrection(for key: String, timestamp: Double) -> String? {
    guard SengenShortLongMemoryPolicy.supports(key: key) else { return nil }
    return lock.withLock {
      guard let entries = mutLRUMap[key]?.perception.overrides,
        entries.count == 1, let entry = entries.first, entry.value.count == 1,
        entry.value.learnedAt == nil,
        SengenShortLongMemoryPolicy.isShort(first: entry.value.timestamp, now: timestamp)
      else { return nil }
      return entry.key
    }
  }

  /// Snapshot only; caller must bind this to a new composition before commit.
  func sengenConfirmationTicket(for key: String, timestamp: Double,
    manualWindow: Double = SengenShortLongMemoryPolicy.confirmationSeconds)
    -> SengenShortLongMemoryPolicy.ConfirmationTicket? {
    lock.withLock {
      guard let entries = mutLRUMap[key]?.perception.overrides,
        entries.count == 1, let entry = entries.first, entry.value.count == 1,
        entry.value.learnedAt == nil, let id = entry.value.firstCommitID,
        SengenShortLongMemoryPolicy.isConfirmationKey(key,surface:entry.key),
        SengenShortLongMemoryPolicy.canRetainTicket(first: entry.value.timestamp,
          now: timestamp, manualWindow: manualWindow)
      else { return nil }
      return .init(key:key,surface:entry.key,first:entry.value.timestamp,firstCommitID:id)
    }
  }

  /// Compare-and-promote, under the existing store lock. A stale/deleted/
  /// replaced ticket or an already learned entry cannot create or increment
  /// a record. Caller must prove actual successful independent commit,
  /// current scope, legal readings and no conflicting manual selection.
  @discardableResult
  func confirmSengenMemory(_ ticket: SengenShortLongMemoryPolicy.ConfirmationTicket,
    key: String, surface: String, commitID: UUID, timestamp: Double,
    kind: SengenShortLongMemoryPolicy.ConfirmationKind,
    manualWindow: Double = SengenShortLongMemoryPolicy.confirmationSeconds,
    saveCallback: (() -> ())? = nil) -> Bool {
    guard SengenShortLongMemoryPolicy.canConfirm(ticket,key:key,surface:surface,
      commitID:commitID,now:timestamp,kind:kind,manualWindow:manualWindow) else { return false }
    let promoted = lock.withLock {
      guard let row = mutLRUMap[key], row.perception.overrides.count == 1,
        var entry = row.perception.overrides[surface], entry.count == 1,
        entry.learnedAt == nil, entry.timestamp == ticket.first,
        entry.firstCommitID == ticket.firstCommitID else { return false }
      // Promotion ends the temporary pair. Never remove another dispatch.
      let contextual=key.hasPrefix("sengen-exact-v3:")
      let negative=YukibaLocalMemoryScope.Rejection.storagePrefix +
        String(key.dropFirst("sengen-exact-v2:".count)) + (contextual ? "" : "\n")
      if let rows=mutLRUMap[negative]?.perception.overrides,rows.count==1,
        let old=rows.first,old.value.firstCommitID==ticket.firstCommitID,
        old.value.timestamp==ticket.first,old.key != surface {
        mutLRUMap.removeValue(forKey:negative)
        mutLRUKeySeqList.removeAll { $0==negative }
        unregisterPerceptionIndex(forKey:negative)
        persistor.markKeyForRemoval(negative)
      }
      entry.count = 2
      entry.timestamp = timestamp
      entry.learnedAt = timestamp
      row.perception.overrides[surface] = entry
      if let index = mutLRUKeySeqList.firstIndex(of:key) { mutLRUKeySeqList.remove(at:index) }
      mutLRUKeySeqList.insert(key,at:0)
      persistor.markKeyForUpsert(key,bypassThrottle:true)
      return true
    }
    if promoted {
      if let saveCallback { saveCallback() } else { _ = saveData() }
    }
    return promoted
  }

  /// v1 is keyed by old surface as well as readings; do not guess that
  /// surface from a new engine's winner. Conservatively defer to migration
  /// compatibility when a live v1 entry for the same readings exists.
  func hasNativeLegacyExactMemory(readings: [String], timestamp: Double) -> Bool {
    let prefix="sengen-exact-v1:" + readings.joined(separator:"\t") + "\n"
    return lock.withLock {
      guard mutLRUMap.count<=4096 else {return true}
      let lifetime:Double=reducedLifetime ? 43_200 : 691_200
      return mutLRUMap.contains { key,row in
        guard key.hasPrefix(prefix),
          let latest=row.perception.overrides.max(by:{$0.value.timestamp<$1.value.timestamp})
        else {return false}
        let age=timestamp-max(latest.value.timestamp,latest.value.lastUsedAt ?? 0)
        return latest.value.count>=2 && age<=lifetime
      }
    }
  }

  /// Learned native exact memories remain effective while stored. Their
  /// deletion is controlled by the user's inactivity cleanup, explicit
  /// deletion and the existing bounded store, not the legacy POM lifetime.
  /// Old count-two rows without learning metadata retain legacy expiry.
  private func learnedExactAvailable(key:String, entry:Override,
    timestamp:Double) -> Bool {
    guard entry.count>=2, timestamp.isFinite, entry.timestamp.isFinite,
      timestamp>=entry.timestamp,
      !SengenShortLongMemoryPolicy.isShortChoiceKey(key) else {return false}
    if let used=entry.lastUsedAt {
      guard used.isFinite, timestamp>=used else {return false}
    }
    if SengenShortLongMemoryPolicy.supports(key:key), let learned=entry.learnedAt {
      guard learned.isFinite, timestamp>=learned else {return false}
      if let used=entry.lastUsedAt, used<learned {return false}
      return true
    }
    let lifetime:Double=reducedLifetime ? 43_200 : 691_200
    return timestamp-max(entry.timestamp,entry.lastUsedAt ?? entry.timestamp)<=lifetime
  }

  /// Bounded direct-key reads under one lock; never scan or update the store.
  func sengenFragmentCorrections(keys:[String],timestamp:Double,includeDecay:Bool=false)->[String:(surface:String,learned:Bool,weight:Double,shortEligible:Bool,verifiedManual:Bool,confirmedAt:Double?)] {
    guard timestamp.isFinite,keys.count<=320 else {return [:]}
    return lock.withLock {
      var result=[String:(surface:String,learned:Bool,weight:Double,shortEligible:Bool,verifiedManual:Bool,confirmedAt:Double?)]()
      for key in keys where SengenShortLongMemoryPolicy.supports(key:key) {
        guard let entries=mutLRUMap[key]?.perception.overrides,
          let latest=entries.max(by:{$0.value.timestamp<$1.value.timestamp}) else {continue}
        if learnedExactAvailable(key:key,entry:latest.value,timestamp:timestamp) {
          result[key]=(latest.key,true,1,false,
            latest.value.firstCommitID != nil && SengenShortLongMemoryPolicy.isConfirmationKey(key,surface:latest.key),latest.value.learnedAt)
        } else if entries.count==1,latest.value.count==1,latest.value.learnedAt==nil,
          latest.value.timestamp.isFinite {
          let weight=includeDecay
            ? SengenShortLongMemoryPolicy.temporaryWeight(first:latest.value.timestamp,now:timestamp)
            : (SengenShortLongMemoryPolicy.isShort(first:latest.value.timestamp,now:timestamp) ? 1.0 : 0.0)
          if weight>0 {
            result[key]=(latest.key,false,weight,SengenShortLongMemoryPolicy.isShort(first:latest.value.timestamp,now:timestamp),
              latest.value.firstCommitID != nil && SengenShortLongMemoryPolicy.isConfirmationKey(key,surface:latest.key),latest.value.timestamp)
          }
        }
      }
      return result
    }
  }

  func exactCorrection(for key: String, timestamp: Double) -> String? {
    guard !SengenShortLongMemoryPolicy.isShortChoiceKey(key) else {return nil}
    return lock.withLock {
      guard let entries = mutLRUMap[key]?.perception.overrides,
            let latest = entries.max(by: { $0.value.timestamp < $1.value.timestamp })
      else { return nil }
      guard learnedExactAvailable(key:key,entry:latest.value,timestamp:timestamp) else {
        return nil
      }
      return latest.key
    }
  }

  func getSuggestion(
    key: String,
    timestamp: Double
  )
    -> [(
      keyArray: [String],
      value: String,
      probability: Double,
      previous: String?
    )]? {
    return nil
  }

  /// 容錯查詢（`.toneInsensitivePrefix`）：在 LRU 全表內掃描「逐段去聲調等值」匹配的記憶。
  ///
  /// 與 `getSuggestion` 相同的權重／閾值邏輯，但比對規則放寬：
  /// - 讀音：stored 與 query 的「對應位置」讀音逐段去除聲調記號後**等值**（含段數一致；
  ///   query 讀音恆為完整音節，去聲調等值即為安全的 prefix 退化，避免 `ma`↔`mang` 跨音節誤配）。
  /// - 上下文（previous／anterior）：values 維持 exact；query 無該位置上下文時視為萬用
  ///   （與 `alternateKeys` 的 `compareContextPart` 同語義）。
  /// - head：values 放寬（容許建議替換當前最佳猜測——POM 修正的核心用途）。
  /// - 回傳候選的 keyArray 採用 query 的 head 讀音段（套用至當前位置）。
  func getToneInsensitiveSuggestion(
    key: String,
    timestamp: Double
  )
    -> [(
      keyArray: [String],
      value: String,
      probability: Double,
      previous: String?
    )]? {
    return nil
  }


  private func toneStrippedReading(_ reading: String) -> String {
    let toneScalars: Set<Unicode.Scalar> = ["1", "2", "3", "4", "5", "ˊ", "ˇ", "ˋ", "˙"]
    var scalars = Array(reading.unicodeScalars)
    while let last = scalars.last, toneScalars.contains(last) {
      scalars.removeLast()
    }
    return String(String.UnicodeScalarView(scalars))
  }

  /// 判斷一組 head 讀音段是否為「注音字形」讀音（Bopomofo 或注音聲調記號）。
  /// 用以限定 P192 錯位記憶守衛只作用於真實注音讀音——合成測試常用 ASCII 讀音
  /// （如 "target"）配多字候選，字數與段數本就不等、不屬資料錯位。
  private func isZhuyinReading(_ segments: [String]) -> Bool {
    guard !segments.isEmpty else { return false }
    let toneMarks: Set<Unicode.Scalar> = ["ˊ", "ˇ", "ˋ", "˙"]
    func isZhuyinScalar(_ scalar: Unicode.Scalar) -> Bool {
      (0x3100 ... 0x312F).contains(scalar.value) || toneMarks.contains(scalar)
    }
    return segments.allSatisfy { $0.unicodeScalars.contains(where: { isZhuyinScalar($0) }) }
  }

  /// 以 head 讀音取回所有高於閾值的 perception 記憶（供 n-gram 餵入，Phase 160 / S2）。
  ///
  /// 讀音比對**預設 `.exact`＝逐段逐字等值（含第一聲）**——帶調的具體讀音不允許跨聲調注入
  /// （錯調 gram keyArray 與節點鍵不符仍可能被 DP 以 reading-mismatch 選中，
  /// 造成「打『有』出『右』」／「打ㄕㄥ出聖」類故障）。**不得**以「query 段無聲調記號」判斷
  /// 容錯：注音第一聲讀音在字串上本就不帶聲調記號（生＝`ㄕㄥ`），卻屬真實聲調；
  /// 真正的聲調桶／partial 容錯由呼叫端**顯式**以 `.toneInsensitivePrefix` 要求
  /// （引擎 alternatives 路徑、狂拼 LibVanguard 建議查詢）。
  /// 回傳每筆記憶的 previous 值（若有）與候選、權重。不做「只留最高分」篩選——n-gram 餵入
  /// 需要全量記憶，各記憶的前後文（previous）即是 bigram 的條件鍵。
  func perceptionsFor(
    headReading: String,
    timestamp: Double,
    matchMode: LXAssembly.POMQueryMode = .exact
  )
    -> [(headReading: String, previous: String?, anterior: String?, candidate: String, probability: Double)] {
    return []
  }

  // Preserve the existing public signature and trailing-closure call sites.
  public func memorizePerception(
    _ perception: (ngramKey: String, candidate: String),
    timestamp: Double,
    saveCallback: (() -> ())? = nil
  ) {
    memorizePerception(perception, timestamp: timestamp,
      shortLongSengen: false, saveCallback: saveCallback)
  }

  public func memorizePerception(
    _ perception: (ngramKey: String, candidate: String),
    timestamp: Double,
    shortLongSengen: Bool,
    verifiedManualCommitID: UUID? = nil,
    saveCallback: (() -> ())? = nil
  ) {
    let key = perception.ngramKey
    let candidate = perception.candidate
    // 檢查 key 是否有效
    guard !key.isEmpty,!key.hasPrefix(YukibaLocalMemoryScope.Rejection.storagePrefix) else { return }
    guard !shouldIgnoreKey(key) else { return }
    let useShortLong = shortLongSengen && SengenShortLongMemoryPolicy.supports(key: key)
    guard !useShortLong || timestamp.isFinite else { return }
    let tracksVerifiedEvent = SengenShortLongMemoryPolicy.isConfirmationKey(key,surface:candidate) ||
      (SengenShortLongMemoryPolicy.isShortChoiceKey(key) && candidate.count==1)
    let firstID = useShortLong && tracksVerifiedEvent ? verifiedManualCommitID : nil

    lock.withLock {
      // 更新現有的洞察
      if let theNeta = mutLRUMap[key] {
        if let firstID {
          // T1：已核實送出事件不得用倒退時間重啟或覆蓋現存記憶。
          // 保留舊相容入口的行為；此處只限制正式 UUID 確認路徑。
          guard theNeta.perception.overrides.values.allSatisfy({ entry in
            entry.firstCommitID != firstID &&
              entry.timestamp.isFinite && timestamp >= entry.timestamp &&
              (entry.learnedAt.map { $0.isFinite && timestamp >= $0 } ?? true) &&
              (entry.lastUsedAt.map { $0.isFinite && timestamp >= $0 } ?? true)
          }) else { return }
        }
        if useShortLong,SengenShortLongMemoryPolicy.isShortChoiceKey(key) {
          if firstID == nil,let entry=theNeta.perception.overrides[candidate],
            theNeta.perception.overrides.count==1,entry.count==1,
            SengenShortLongMemoryPolicy.isShort(first:entry.timestamp,now:timestamp) {return}
          // A singleton is never promoted to context-free long-term memory.
          theNeta.perception.overrides.removeAll()
        } else if useShortLong, let latest = theNeta.perception.overrides.max(by: {
          $0.value.timestamp < $1.value.timestamp
        }) {
          if latest.value.count < 2 {
            let action = SengenShortLongMemoryPolicy.onManualCommit(
              first: latest.value.timestamp, now: timestamp,
              sameCandidate: latest.key == candidate && latest.value.count == 1 &&
                latest.value.learnedAt == nil && theNeta.perception.overrides.count == 1)
            switch action {
            case .hold:
              // A legacy pending row has no verifiable first event.
              // A new explicit commit starts a fresh verified window.
              if firstID != nil, latest.value.firstCommitID == nil {
                theNeta.perception.overrides.removeAll()
              } else { return }
            case .restart: theNeta.perception.overrides.removeAll()
            case .promote:
              // A verified native event must promote only via its checked
              // ticket, never via the compatibility fallback after rejection.
              if firstID != nil { theNeta.perception.overrides.removeAll() }
            }
          } else if latest.key != candidate ||
            !learnedExactAvailable(key:key,entry:latest.value,timestamp:timestamp) {
            // Opposite manual selection restarts the confirmation window.
            // Native learned entries do not inherit legacy POM expiration.
            theNeta.perception.overrides.removeAll()
          }
        } else if key.hasPrefix("sengen-exact-v"),
           let latest = theNeta.perception.overrides.max(by: { $0.value.timestamp < $1.value.timestamp }),
           latest.key != candidate || (latest.value.count < 2
             ? timestamp - latest.value.timestamp > 1_800
             : !learnedExactAvailable(key:key,entry:latest.value,timestamp:timestamp)) {
          theNeta.perception.overrides.removeAll()
        }
        theNeta.perception.update(candidate: candidate, timestamp: timestamp)
        if var entry = theNeta.perception.overrides[candidate], entry.count == 1 {
          entry.firstCommitID = firstID
          theNeta.perception.overrides[candidate] = entry
        }
        if key.hasPrefix("sengen-exact-v"),
           var entry = theNeta.perception.overrides[candidate], entry.count >= 2, entry.learnedAt == nil {
          entry.learnedAt = timestamp
          theNeta.perception.overrides[candidate] = entry
        }

        // 移除舊的項目引用
        if let index = mutLRUKeySeqList.firstIndex(where: { $0 == key }) {
          mutLRUKeySeqList.remove(at: index)
        }

        // 更新 Map 和 List
        mutLRUMap[key] = theNeta
        mutLRUKeySeqList.insert(key, at: 0)
        persistor.markKeyForUpsert(key, bypassThrottle: key.hasPrefix("sengen-exact-v") || key.hasPrefix("sengen-usage-v1:"))
      } else {
        // 建立新的 perception
        let perception: Perception = .init()
        perception.update(
          candidate: candidate,
          timestamp: timestamp
        )

        if var entry = perception.overrides[candidate], entry.count == 1 {
          entry.firstCommitID = firstID
          perception.overrides[candidate] = entry
        }
        let koPair = KeyPerceptionPair(key: key, perception: perception)

        // 先將 key 添加到 map 和 list 的開頭
        mutLRUMap[key] = koPair
        mutLRUKeySeqList.insert(key, at: 0)
        registerPerceptionIndex(forKey: key)

        // 超過容量時收斂（含「映射因歷史資料而脫鉤膨脹」的情形）。
        // Capacity 始終大於 0，所以不用擔心逐出會吃到空值而出錯。
        enforceCapacity()
        persistor.markKeyForUpsert(key, bypassThrottle: key.hasPrefix("sengen-exact-v") || key.hasPrefix("sengen-usage-v1:"))
      }
    }

    if let saveCallback { saveCallback() } else { saveData() }
  }

  /// 清除指定的建議（基於 context + candidate 對）
  func bleachSpecifiedSuggestions(
    targets: [(ngramKey: String, candidate: String)],
    saveCallback: (() -> ())? = nil
  ) {
    if targets.isEmpty { return }

    let hasChanges: Bool = lock.withLock {
      var hasChanges = false
      var keysToRemoveCompletely: [String] = []
      var keysNeedingUpsert: Set<String> = []

      // 遍歷目標列表，針對每個 (ngramKey, candidate) 對進行移除
      for target in targets {
        guard let pair = mutLRUMap[target.ngramKey] else { continue }
        let perception = pair.perception

        // 移除指定的 candidate override
        if perception.overrides.removeValue(forKey: target.candidate) != nil {
          hasChanges = true

          // 如果 perception 已經沒有任何 overrides，則標記整個 key 需要移除
          if perception.overrides.isEmpty {
            keysToRemoveCompletely.append(target.ngramKey)
          }
          keysNeedingUpsert.insert(target.ngramKey)
        }
      }

      // 移除已經沒有任何 overrides 的 keys
      if !keysToRemoveCompletely.isEmpty {
        keysToRemoveCompletely.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
      }

      if hasChanges {
        resetLRUList()
        keysNeedingUpsert.subtract(keysToRemoveCompletely)
        keysNeedingUpsert.forEach { persistor.markKeyForUpsert($0) }
        keysToRemoveCompletely.forEach { persistor.markKeyForRemoval($0) }
      }

      return hasChanges
    }

    if hasChanges {
      if let saveCallback { saveCallback() } else { saveData() }
    }
  }

  /// 清除指定的建議（基於 candidate，移除所有上下文中的該候選詞）
  func bleachSpecifiedSuggestions(candidateTargets: [String], saveCallback: (() -> ())? = nil) {
    if candidateTargets.isEmpty { return }

    let hasChanges: Bool = lock.withLock {
      var hasChanges = false
      var keysToRemoveCompletely: [String] = []
      var keysNeedingUpsert: Set<String> = []

      // 遍歷所有 keys，檢查其 perception 中是否有需要清除的 overrides
      for key in mutLRUMap.keys {
        guard let pair = mutLRUMap[key] else { continue }
        let perception = pair.perception

        // 找出需要移除的 override keys
        let overridesToRemove = perception.overrides.keys.filter { candidateTargets.contains($0) }

        if !overridesToRemove.isEmpty {
          hasChanges = true

          // 移除指定的 overrides
          overridesToRemove.forEach { perception.overrides.removeValue(forKey: $0) }
          keysNeedingUpsert.insert(key)

          // 如果 perception 已經沒有任何 overrides，則標記整個 key 需要移除
          if perception.overrides.isEmpty {
            keysToRemoveCompletely.append(key)
          }
        }
      }

      // 移除已經沒有任何 overrides 的 keys
      if !keysToRemoveCompletely.isEmpty {
        keysToRemoveCompletely.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
      }

      if hasChanges {
        resetLRUList()
        keysNeedingUpsert.subtract(keysToRemoveCompletely)
        keysNeedingUpsert.forEach { persistor.markKeyForUpsert($0) }
        keysToRemoveCompletely.forEach { persistor.markKeyForRemoval($0) }
      }

      return hasChanges
    }

    if hasChanges {
      if let saveCallback { saveCallback() } else { saveData() }
    }
  }

  /// 清除指定讀音（head reading）底下的所有建議。
  func bleachSpecifiedSuggestions(headReadingTargets: [String], saveCallback: (() -> ())? = nil) {
    let targets = Set(headReadingTargets.filter { !$0.isEmpty })
    guard !targets.isEmpty else { return }

    let hasChanges: Bool = lock.withLock {
      var hasChanges = false
      var keysToRemove: [String] = []

      for key in mutLRUMap.keys {
        guard let parts = parsePerceptionKey(key) else { continue }
        if targets.contains(parts.headReading) {
          hasChanges = true
          keysToRemove.append(key)
        }
      }

      if !keysToRemove.isEmpty {
        keysToRemove.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
      }

      if hasChanges {
        keysToRemove.forEach { persistor.markKeyForRemoval($0) }
        resetLRUList()
      }

      return hasChanges
    }

    if hasChanges {
      if let saveCallback { saveCallback() } else { saveData() }
    }
  }

  /// 自 LRU 辭典內移除所有的單元圖。
  func bleachUnigrams(saveCallback: (() -> ())? = nil) {
    let hasChanges: Bool = lock.withLock {
      var keysToRemove: [String] = []
      for key in mutLRUMap.keys {
        guard let parts = parsePerceptionKey(key) else { continue }
        if parts.previous == nil, parts.anterior == nil {
          keysToRemove.append(key)
        }
      }
      if !keysToRemove.isEmpty {
        keysToRemove.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
        resetLRUList()
        keysToRemove.forEach { persistor.markKeyForRemoval($0) }
        return true
      }
      return false
    }

    if hasChanges {
      if let saveCallback { saveCallback() } else { saveData() }
    }
  }

  public func resetLRUList() {
    purgeUnderscorePrefixedKeys()
    mutLRUKeySeqList.removeAll()
    let mapLRUSorted = mutLRUMap.sorted {
      $0.value.latestTimeStamp > $1.value.latestTimeStamp
    }
    for neta in mapLRUSorted {
      mutLRUKeySeqList.append(neta.key)
    }
    rebuildPerceptionIndex()
  }

  /// 將記憶中的覆寫資料清空，並重置日誌追蹤狀態。
  public func clearData() {
    lock.withLock {
      mutLRUMap = [:]
      mutLRUKeySeqList = []
    }
    persistor.resetPendingState()
  }

  /// 同時清除記憶體與磁碟上的快照與日誌。
  /// - Parameter fileURL: 可選的覆寫儲存位置 URL。
  func clearData(withURL fileURL: URL? = nil) {
    clearData()
    persistor.clearDataOnDisk(fileURL: fileURL, dataProvider: { [] })
  }

  /// R56: copy the actual native memory values to a detached no-disk store.
  /// KeyPerceptionPair and Perception are reference types: never share them.
  /// Override values are structs; their dictionary uses value semantics.
  func recoveryReadOnlyCopy(locator: any UserDataLocator) -> LXAssembly.LXPerceptor? {
    lock.withLock {
      guard !locator.isBackedByFileSystem, thresholdProvider == nil,
            testInjectedSuggestion == nil, mutLRUMap.count <= 512 else { return nil }
      var total = 0
      var copied = [String: KeyPerceptionPair]()
      copied.reserveCapacity(mutLRUMap.count)
      for (key, pair) in mutLRUMap {
        guard key == pair.key, pair.perception.overrides.count <= 2048 - total else { return nil }
        total += pair.perception.overrides.count
        let perception = Perception()
        perception.overrides = pair.perception.overrides
        copied[key] = KeyPerceptionPair(key:key, perception:perception)
      }
      let target = LXAssembly.LXPerceptor(capacity:mutCapacity,locator:locator)
      target.reducedLifetime = reducedLifetime
      target.mutLRUMap = copied
      target.mutLRUKeySeqList = mutLRUKeySeqList
      return target
    }
  }

  public func getSavableData() -> [KeyPerceptionPair] {
    lock.withLock {
      mutLRUMap.values.sorted {
        $0.latestTimeStamp > $1.latestTimeStamp
      }
    }
  }

  public func loadData(from data: [KeyPerceptionPair]) {
    lock.withLock {
      var newMap = [String: KeyPerceptionPair]()
      data.forEach { currentPair in
        guard !shouldIgnoreKey(currentPair.key) else { return }
        newMap[currentPair.key] = currentPair
      }
      mutLRUMap = newMap
      resetLRUList()
      // 快照可能來自舊版（或容量上限調降前的）資料，載入後一律收斂回容量上限。
      enforceCapacity()
    }
  }

  /// 透過追加式日誌或完整快照將變更後的覆寫資料寫回磁碟。
  /// - Parameters:
  ///   - fileURL: 可選的儲存路徑，覆寫預設位置。
  ///   - skipDebounce: 為了 API 相容性而保留，實際的防抖處理由外部負責。
  @discardableResult
  func saveData(
    toURL fileURL: URL? = nil, skipDebounce _: Bool = false, acceptNoPendingChanges: Bool = false
  ) -> Bool {
    persistor.saveData(
      dataProvider: { [self] in getSavableData() },
      mapProvider: { [self] in lock.withLock { mutLRUMap } },
      keyValidator: { [self] in !shouldIgnoreKey($0) },
      toURL: fileURL,
      acceptNoPendingChanges: acceptNoPendingChanges
    )
  }

  /// 從磁碟載入覆寫資料並重播未處理的日誌。
  /// - Parameter fileURL: 可選的載入路徑，覆寫預設位置。
  func loadData(fromURL fileURL: URL? = nil) {
    persistor.loadData(
      loadCallback: { [self] in loadData(from: $0) },
      replayApplicator: { [self] changes in
        guard !changes.isEmpty else { return }
        lock.withLock {
          for change in changes {
            switch change {
            case .clear:
              mutLRUMap.removeAll()
            case let .upsert(pair):
              mutLRUMap[pair.key] = pair
            case let .remove(key):
              mutLRUMap.removeValue(forKey: key)
            }
          }
          // 日誌重播會增刪鍵值；重播後必須重建 LRU 序並收斂容量，
          // 否則重播鍵不會進入 LRU 清單、因而永遠不會被淘汰（記憶無界膨脹）。
          resetLRUList()
          enforceCapacity()
        }
      },
      keyValidator: { [self] in !shouldIgnoreKey($0) },
      fromURL: fileURL
    )
  }
}

// MARK: - Other Non-Public Internal Methods

extension LXAssembly.LXPerceptor {
  /// 判斷一個鍵是否為單漢字 (SegLength == 1)
  private func isSegLengthOne(key: String) -> Bool {
    !key.contains("-")
  }

  // 解析 Perception Key 的健壯 parser（不用正則）。
  // 現行格式示例：(anteReading,anteValue)&(prevReading,prevValue)&(headReading,headValue)
  struct PerceptionKeyParts {
    let headReading: String
    let headValue: String
    let previous: (reading: String, value: String)?
    let anterior: (reading: String, value: String)?
  }

  func parsePerceptionKey(_ key: String) -> PerceptionKeyParts? {
    parseDelimitedPerceptionKey(key)
  }

  private func parseDelimitedPerceptionKey(_ key: String) -> PerceptionKeyParts? {
    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.contains("&") else { return nil }

    var components: [String] = []
    var buffer = ""
    var depth = 0
    for ch in trimmed {
      if ch == "&", depth == 0 {
        let token = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { components.append(token) }
        buffer.removeAll(keepingCapacity: true)
        continue
      }
      if ch == "(" { depth += 1 }
      if ch == ")" { depth -= 1 }
      buffer.append(ch)
      if depth < 0 { return nil }
    }

    let lastToken = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
    if !lastToken.isEmpty { components.append(lastToken) }
    guard let headComponent = components.last else { return nil }

    func parseComponent(_ component: String) -> (reading: String, value: String)? {
      let trimmedComponent = component.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmedComponent == "()" { return nil }
      guard trimmedComponent.first == "(", trimmedComponent.last == ")" else { return nil }
      let inner = trimmedComponent.dropFirst().dropLast()
      let segments = inner.split(separator: ",", maxSplits: 1).map(String.init)
      guard segments.count == 2 else { return nil }
      let reading = segments[0].trimmingCharacters(in: .whitespacesAndNewlines)
      let value = segments[1].trimmingCharacters(in: .whitespacesAndNewlines)
      guard !reading.isEmpty, !value.isEmpty else { return nil }
      return (reading, value)
    }

    guard let headPair = parseComponent(headComponent) else { return nil }
    let previous = components.count >= 2 ? parseComponent(components[components.count - 2]) : nil
    let anterior = components.count >= 3 ? parseComponent(components[components.count - 3]) : nil

    return .init(
      headReading: headPair.reading,
      headValue: headPair.value,
      previous: previous,
      anterior: anterior
    )
  }

  // MARK: - 檢索索引與容量收斂

  /// 將 head 讀音正規化為「去除空段後、以組字分隔符串接」的形式（索引鍵）。
  func normalizedHeadReading(_ headReading: String) -> String {
    let separatorString = SengenComposition.Assembler.theSeparator
    guard !separatorString.isEmpty else { return headReading }
    let segments = headReading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    return segments.joined(separator: separatorString)
  }

  /// 逐段去除聲調後的索引鍵；段數資訊由分隔符保留，故索引鍵等值等價於「逐段去聲調等值」。
  func toneStrippedIndexKey(forHeadReading headReading: String) -> String {
    let separatorString = SengenComposition.Assembler.theSeparator
    return readingSegments(of: headReading)
      .map { toneStrippedReading($0) }
      .joined(separator: separatorString)
  }

  private func readingSegments(of reading: String) -> [String] {
    let separatorString = SengenComposition.Assembler.theSeparator
    guard !separatorString.isEmpty else { return reading.isEmpty ? [] : [reading] }
    return reading.components(separatedBy: separatorString).filter { !$0.isEmpty }
  }


  /// 取得某記憶鍵的解析結果；僅舊研究索引維護解析快取。
  func cachedKeyParts(forKey key: String) -> PerceptionKeyParts? {
    return parsePerceptionKey(key)
  }

  /// 將一筆記憶鍵登錄進三組索引。同一鍵重複登錄僅會把該鍵移到所屬桶的前端。
  func registerPerceptionIndex(forKey key: String) {
    return
  }

  /// 自三組索引內除名一筆記憶鍵。
  func unregisterPerceptionIndex(forKey key: String) {
    return
  }

  /// 依現行 `mutLRUKeySeqList`（時間戳降冪）整個重建索引。
  func rebuildPerceptionIndex() {
    return
  }

  /// 將記憶收斂回容量上限，並使 `mutLRUMap` 與 `mutLRUKeySeqList` 恆保持同構。
  ///
  /// 逐出鍵一律標記給持久化層；完整快照係由現行映射寫出，故經此標記後，
  /// 下一次快照即不再含有該鍵。
  func enforceCapacity() {
    // Prefer removing negative rows to evicting positive learned memory.
    // Also cap legacy/reopened negative rows even if the total capacity permits more.
    let negative=mutLRUKeySeqList.filter { $0.hasPrefix(YukibaLocalMemoryScope.Rejection.storagePrefix) }
    for key in negative.dropFirst(YukibaLocalMemoryScope.Rejection.capacity) {
      mutLRUMap.removeValue(forKey:key)
      mutLRUKeySeqList.removeAll { $0==key }
      unregisterPerceptionIndex(forKey:key)
      persistor.markKeyForRemoval(key)
    }
    guard mutLRUMap.count > mutCapacity else { return }
    while mutLRUMap.count > mutCapacity, !mutLRUKeySeqList.isEmpty {
      let evictedKey: String
      if let index=mutLRUKeySeqList.lastIndex(where:{$0.hasPrefix(YukibaLocalMemoryScope.Rejection.storagePrefix)}) {
        evictedKey=mutLRUKeySeqList.remove(at:index)
      } else {evictedKey=mutLRUKeySeqList.removeLast()}
      guard mutLRUMap.removeValue(forKey: evictedKey) != nil else { continue }
      unregisterPerceptionIndex(forKey: evictedKey)
      persistor.markKeyForRemoval(evictedKey)
    }
    // 兜底：清單已空但映射仍超量（歷史資料造成兩者脫鉤）時，改以時間戳最舊者逐出。
    guard mutLRUMap.count > mutCapacity else { return }
    let surplus = mutLRUMap.count - mutCapacity
    let oldestKeys = mutLRUMap
      .sorted { $0.value.latestTimeStamp < $1.value.latestTimeStamp }
      .prefix(surplus)
      .map(\.key)
    for evictedKey in oldestKeys {
      guard mutLRUMap.removeValue(forKey: evictedKey) != nil else { continue }
      unregisterPerceptionIndex(forKey: evictedKey)
      persistor.markKeyForRemoval(evictedKey)
    }
  }


  // 僅供單元測試使用：用於專門曝露替代 Key 的 API。
  internal func alternateKeysForTesting(_ originalKey: String) -> [String] {
    return []
  }


  /// 計算使用新曲線的權重
  /// - Parameters:
  ///   - eventCount: 事件計數
  ///   - totalCount: 總計數
  ///   - eventTimestamp: 事件時間戳
  ///   - timestamp: 當前時間戳
  ///   - isUnigram: 是否為 Unigram
  ///   - isSingleCharUnigram: 是否為單讀音單漢字的 Unigram
  /// - Returns: 權重分數
  internal func calculateWeight(
    eventCount: Int,
    totalCount: Int,
    eventTimestamp: Double,
    timestamp: Double,
    isUnigram: Bool = false,
    isSingleCharUnigram: Bool = false
  )
    -> Double {
    return -.infinity
  }

  static func isPunctuation(_ node: SengenComposition.GramInPath) -> Bool {
    for key in node.keyArray {
      guard let firstChar = key.first else { continue }
      return String(firstChar) == "_"
    }
    return false
  }

  private func shouldIgnorePerception(_ parts: PerceptionKeyParts) -> Bool {
    if containsUnderscorePrefixedReading(parts.headReading) { return true }
    if let previous = parts.previous, containsUnderscorePrefixedReading(previous.reading) { return true }
    if let anterior = parts.anterior, containsUnderscorePrefixedReading(anterior.reading) { return true }
    return false
  }

  private func shouldIgnoreKey(_ key: String) -> Bool {
    guard let parts = parsePerceptionKey(key) else { return false }
    return shouldIgnorePerception(parts)
  }

  private func containsUnderscorePrefixedReading(_ reading: String) -> Bool {
    // 絕大多數讀音不含底線字元。先以無配置的字元掃描快速否決，避免為每一筆
    // 記憶鍵做逐段切分與字串修剪（該路徑位於檢索熱路徑上）。
    guard reading.contains("_") else { return false }
    return readingSegments(from: reading).contains { $0.hasPrefix("_") }
  }

  private func readingSegments(from reading: String) -> [String] {
    let trimmed = reading.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let separator = SengenComposition.Assembler.theSeparator
    if separator.isEmpty { return [trimmed] }
    return trimmed
      .components(separatedBy: separator)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  private func purgeUnderscorePrefixedKeys() {
    let invalidKeys = mutLRUMap.keys.filter { shouldIgnoreKey($0) }
    guard !invalidKeys.isEmpty else { return }
    invalidKeys.forEach {
      mutLRUMap.removeValue(forKey: $0)
      unregisterPerceptionIndex(forKey: $0)
    }
  }
}

// MARK: - POMError

struct POMError: LocalizedError {
  var rawValue: String

  var errorDescription: String? {
    rawValue.i18n
  }
}

// MARK: - Math Constants

extension Double {
  /// ```
  /// ((114514+114514)*((114514+114514)*((114514+114514)*(-11+4-5+14)
  /// +(114*514+(1*-(1-4)*514-11+45-1-4)))
  /// +(114514+(114*514+(11*4*(5+14)+1*14+5-1+4))))
  /// +114*5*14+1+14+514+11-4+5-1-4)/(-11/4+51/4)**(11-4-5+14)
  /// ```
  fileprivate static let naturalE: Double = {
    let a = 114_514.0 + 114_514.0
    let b = 114.0 * 514.0
    let c = 1.0 * -(1.0 - 4.0) * 514.0
    let sub1 = (-11.0 + 4.0 - 5.0 + 14.0)
    let sub2 = b + (c - 11.0 + 45.0 - 1.0 - 4.0)
    let sub3 = 11.0 * 4.0 * (5.0 + 14.0) + 1.0 * 14.0 + 5.0 - 1.0 + 4.0
    let top = a * (a * (a * sub1 + sub2) + (114_514.0 + (b + sub3))) + 114.0 * 5.0 * 14.0 + 1.0 + 14.0 + 514.0 + 11.0 -
      4.0 + 5.0 - 1.0 - 4.0
    let denomBase = -11.0 / 4.0 + 51.0 / 4.0
    let denomExp = 11.0 - 4.0 - 5.0 + 14.0
    return top / pow(denomBase, denomExp)
  }()

  /// ```
  /// ((114514+114514)*((114514+114514)*((114514+114514)*(-11+4-5+14)
  /// +114514+114*51*4+11*4*5*14+1+1+4*5+1-4)
  /// +(114*514+(114*51*4+(11*4*5*14+(-(114-5)*(1-4)+(11/(45-1)*4))))))
  /// +(114514+(114*514+(114*51*4+(1145*14+(11*4*(5+1)*4))))))/(-11/4+51/4)**(11-4-5+14)
  /// ```
  fileprivate static let naturalPi: Double = {
    let a = 114_514.0 + 114_514.0
    let p1 = -11.0 + 4.0 - 5.0 + 14.0
    let p2 = 114_514.0 + 114.0 * 51.0 * 4.0 + 11.0 * 4.0 * 5.0 * 14.0 + 1.0 + 1.0 + 4.0 * 5.0 + 1.0 - 4.0
    let p3 = 114.0 * 514.0
    let p4 = 114.0 * 51.0 * 4.0
    let p5 = 11.0 * 4.0 * 5.0 * 14.0 + (-(114.0 - 5.0) * (1.0 - 4.0) + (11.0 / (45.0 - 1.0) * 4.0))
    let p6 = 114.0 * 514.0 + (114.0 * 51.0 * 4.0 + (1_145.0 * 14.0 + (11.0 * 4.0 * (5.0 + 1.0) * 4.0)))
    let top = a * (a * (a * p1 + p2) + (p3 + (p4 + p5))) + (114_514.0 + p6)
    let denomBase = -11.0 / 4.0 + 51.0 / 4.0
    let denomExp = 11.0 - 4.0 - 5.0 + 14.0
    return top / pow(denomBase, denomExp)
  }()

  /// `e * (((e + π) * (e + e + π))^e) + ( (e / (π^e - e)) / (e + e^π - π^e) )`
  fileprivate static func getBeastConstantUsingTadokoroFormula() -> Double {
    let e = naturalE
    let pi = naturalPi

    let part1 = e * pow((e + pi) * (e + e + pi), e)
    let part2 = (e / (pow(pi, e) - e)) / (e + pow(e, pi) - pow(pi, e))

    let result = part1 + part2
    return (result * pow(10, 7)).rounded(.up) / pow(10, 13)
  }
}
