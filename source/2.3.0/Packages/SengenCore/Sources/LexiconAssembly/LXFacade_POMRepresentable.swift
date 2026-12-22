// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenComposition

extension LXAssembly.LXFacade {
  // Retired POM compatibility signatures. Only native Sengen keys and the
  // native split storage are accepted; old suggestion operations are inert.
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
    saveCallback: (() -> ())? = nil
  ) {
    // A failed reload must not accept learning that cannot be persisted.
    guard !sengenStorageUnavailable else { return }
    if Self.isSengenMemoryKey(perception.ngramKey) {
      memorizeSengenPerception(perception, timestamp: timestamp,
        shortLongSengen: shortLongSengen, saveCallback: saveCallback)
      return
    }
  }

  public func fetchPOMSuggestion(
    assembledResult: [SengenComposition.GramInPath],
    cursor: Int,
    timestamp: Double,
    matchMode: LXAssembly.POMQueryMode = .exact
  )
    -> LXAssembly.OverrideSuggestion {
    return .init()
  }

  /// 是否啟用急速遺忘模式（縮短 POM 壽命至 12 小時以內）。
  /// 由外部（如 `PrefMgr`）注入，轉發至底層 `lxPerceptor.reducedLifetime`。
  public var pomReducedLifetime: Bool {
    get { lxPerceptor.reducedLifetime }
    set {
      lxPerceptor.reducedLifetime = newValue
      separateSengenPerceptor?.reducedLifetime = newValue
    }
  }

  public func loadPOMData(
    fromURL fileURL: URL? = nil, separateSengenMemory: Bool = false, enableLegacyPOM: Bool = true
  ) {
    loadNativeSengenMemory(fromLegacyURL: fileURL)
  }

  @discardableResult
  public func savePOMData(toURL fileURL: URL? = nil) -> Bool {
    return saveNativeSengenMemory(toLegacyURL: fileURL)
  }

  public func clearPOMData(withURL fileURL: URL? = nil) {
    do { try clearNativeSengenMemory() }
    catch { vCLMLog("Native memory reset failed: \(error.localizedDescription)") }
  }

  /// 清除指定的 POM 建議（基於 context + candidate 對）
  public func bleachSpecifiedPOMSuggestions(
    targets: [(ngramKey: String, candidate: String)],
    saveCallback: (() -> ())? = nil
  ) {
  }

  /// 清除指定的 POM 建議（基於 candidate，移除所有上下文中的該候選詞）
  public func bleachSpecifiedPOMSuggestions(
    targets: [String], saveCallback: (() -> ())? = nil
  ) {
  }

  /// 清除指定讀音（head reading）底下的所有 POM 建議
  public func bleachSpecifiedPOMSuggestions(
    headReadings: [String],
    saveCallback: (() -> ())? = nil
  ) {
  }

  public func bleachPOMUnigrams(saveCallback: (() -> ())? = nil) {
  }
}
