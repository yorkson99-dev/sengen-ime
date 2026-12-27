// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension SengenComposition.Assembler {
  /// 組句函式，會以 DAG (Directed Acyclic Graph) 動態規劃演算法更新當前組字器的 assembledSentence。
  ///
  /// 此演算法使用動態規劃在有向無環圖中尋找具有最優評分的路徑，從而確定最合適的詞彙組合。
  /// DAG 演算法相對於 Dijkstra 演算法更簡潔，記憶體使用量更少。
  ///
  /// - Returns: 組句結果（已選字詞陣列）。
  @discardableResult
  public func assemble() -> [SengenComposition.GramInPath] {
    // A provider is a pure, synchronous value-to-value function. Reject
    // recursive assembly without launching a second search or writing nodes.
    if resolvingPrimaryRoute {
      primaryRouteReentered = true
      return assembledSentence
    }
    totalAssemblyRequests &+= 1
    lastExclusiveOutcome = .notRequested
    lastYukibaFragmentEvidence.removeAll()
    pendingYukibaFragmentEvidence.removeAll()
    lastAssemblyHomaRuns = 0
    lastPrimaryRoute = .notRequested
    lastPrimaryRejection = .none
    lastPrimaryFilteredGrams=0
    activeYukibaFragments=[];activeYukibaShortChoices=[:];activeYukibaShortWeights=[:]
    activeYukibaExactSurface=nil
    activeYukibaRejections=[:]
    defer {pendingYukibaFragmentEvidence.removeAll();activeYukibaFragments=[];activeYukibaShortChoices=[:];activeYukibaShortWeights=[:];activeYukibaExactSurface=nil;activeYukibaRejections=[:]}
    if yukibaExclusiveEnabled {
      if yukibaManualEditSurface==nil,!yukibaSuppressExactMemory,(1...32).contains(config.keys.count),
        config.keys.allSatisfy({$0.count==1 && $0.isValid}),
        !config.segments.contains(where:{$0.values.contains(where:{$0.isOverridden || $0.isExplicitlyOverridden})}) {
        let readings=config.keys.map(\.first)
        activeYukibaRejections=yukibaRejections?(readings,sengenPrecedingContext) ?? [:]
        if activeYukibaRejections.count>31 {activeYukibaRejections=[:]}
        activeYukibaExactSurface=yukibaExclusiveMemory?(readings,sengenPrecedingContext)
        if let exact=activeYukibaExactSurface,
          SengenComposition.YukibaRejectionBias.conflicts(surface:exact,rejections:activeYukibaRejections) {
          activeYukibaExactSurface=nil
        }
        activeYukibaShortChoices=yukibaShortChoices?(readings) ?? [:]
      }
      if yukibaManualEditSurface==nil {prepareYukibaMemoryFragments()}

    }
    if let event = primaryEventRouteProvider {
      primaryEventAttempts += 1
      if adoptPrimaryRoute(using:event,eventMode:true) {
        primaryEventAdoptions += 1
        totalEventPrimaryAdoptions &+= 1
        if yukibaExclusiveEnabled {
          lastExclusiveOutcome = activeYukibaExactSurface != nil ? .exactMemory :
            (yukibaEventUsesLightContext ? .lightContext : .contextual)
          if yukibaEventUsesLightContext && activeYukibaExactSurface==nil {totalExclusiveLightAdoptions &+= 1}
          if !activeYukibaFragments.isEmpty {totalYukibaFragmentAdoptions &+= 1}
        }
        return assembledSentence
      }
      // A declined event proceeds only to the Yukiba base route.
    }
    if yukibaExclusiveEnabled {
      // There is deliberately no fallthrough to PathFinder, even on failure.
      totalExclusiveBaseRuns &+= 1
      if adoptYukibaBaseRoute() {
        publishYukibaFragmentEvidence()
        return assembledSentence
      }
      totalExclusiveFailures &+= 1
      lastExclusiveOutcome = .noRoute
      return []
    }
    // The compatibility getter is fixed true; no legacy route exists.
    preconditionFailure("Yukiba routing invariant violated")
  }
}
