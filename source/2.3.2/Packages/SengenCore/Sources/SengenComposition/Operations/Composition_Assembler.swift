// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// MARK: - SengenComposition.Assembler

extension SengenComposition {
  /// 進階組字引擎的核心處理單元，專門負責將輸入索引鍵序列轉換為最佳的資料值組合。
  ///
  /// 在輸入法應用場景中，處理器接收注音符號序列並產生最適合的中文詞彙組合。
  /// 同時具備文本分析功能：將中文字符作為輸入，輸出經過語意最佳化的詞彙分段結果。
  public final class Assembler {
    // MARK: Lifecycle

    /// 建立組字引擎處理器副本。
    /// - Parameters:
    ///   - gramQuerier: 單元圖資料存取專用介面。
    ///   - config: 引擎配置參數。
    public init(
      gramQuerier: @escaping SengenComposition.GramQuerier,
      gramAvailabilityChecker: SengenComposition.GramAvailabilityChecker? = nil,
      perceptor: SengenComposition.BehaviorPerceptor? = nil,
      config: Config = Config()
    ) {
      self.gramQuerier = gramQuerier
      self.gramAvailabilityChecker = gramAvailabilityChecker
      self.config = config
      self.perceptor = perceptor
      self.gramQueryCache = [:]
      self.gramQueryCacheOrder = []
    }

    /// 複製指定的組字引擎處理器。
    /// - Remark: 節點以值語義深拷貝（識別碼全新），因此複製後的 Assembler 副本與
    /// 原始的 Assembler 之間的節點狀態互不干擾。
    public init(from target: Assembler) {
      self.config = target.config.hardCopy
      self.gramQuerier = target.gramQuerier
      self.gramAvailabilityChecker = target.gramAvailabilityChecker
      self.perceptor = target.perceptor
      self.gramQueryCache = target.gramQueryCache
      self.gramQueryCacheOrder = target.gramQueryCacheOrder
      self.mostRecentPathScore = target.mostRecentPathScore
      self.appendStabilityEnabled = target.appendStabilityEnabled
      self.sengenSemanticRankingEnabled = target.sengenSemanticRankingEnabled
      self.sengenPrecedingContext = target.sengenPrecedingContext
      self.yukibaManualEditSurface = target.yukibaManualEditSurface
      // A copy inherits the no-Homa policy, not the live memory/event lease.
    }

    // MARK: Public

    /// 基於文字書寫習慣的方向性定義。
    public enum TypingDirection { case front, rear }
    /// 軌格調整操作模式。
    public enum ResizeBehavior { case expand, shrink }
    /// 節點資料更新模式。
    public enum NodeUpdateBehavior {
      /// 僅為目前沒有節點的幅節位置建立新節點（敲字與刪字時的預設增量行為）。
      case fillVacancies
      /// 根據語言模型目前的資料狀態重新整理所有既有節點的元圖資料。
      /// 該模式可以用於「在選字窗內屏蔽了某個詞之後，立刻生效」這樣的軟體功能需求的實現。
      case refreshExisting
    }

    /// 單元圖資料存取專用介面。
    public var gramQuerier: SengenComposition.GramQuerier
    /// 輕量級的在庫檢查 API，供 insertKeys() 快速確認讀音是否存在，
    /// 而不觸發完整的 unigramsFor() 查詢。若為 nil 則 fallback 到 queryGrams()。
    public var gramAvailabilityChecker: SengenComposition.GramAvailabilityChecker?
    /// 用以洞察使用者字詞節點覆寫行為的 API。
    public var perceptor: BehaviorPerceptor?

    /// Historical research compatibility only. The current route uses
    /// primaryEventRouteProvider; these setters cannot restore legacy routing.
    public var primaryRouteProvider: SengenComposition.PrimaryRouteProvider? {
      get { nil }
      set {}
    }
    public var primaryExactMemoryProvider: SengenComposition.PrimaryRouteProvider? {
      get { nil }
      set {}
    }
    /// Yukiba is the sole decoder, irrespective of build or caller settings.
    public var yukibaExclusiveEnabled: Bool {
      get { true }
      set {}
    }
    internal var yukibaSuppressExactMemory=false
    public var yukibaExactMemorySuppressed:Bool {yukibaSuppressExactMemory}
    public static var yukibaExclusiveBuild: Bool { true }
    public internal(set) var totalExclusiveMemoryMisses:UInt64=0
    public internal(set) var totalExclusiveLightAdoptions:UInt64=0
    public var yukibaEventUsesLightContext=false
    public var yukibaExclusiveMemory: (([String],String?) -> String?)?
    public var yukibaShortChoices: (([String])->[Int:String])?
    internal var activeYukibaShortChoices=[Int:String]()
    internal var activeYukibaShortWeights=[Int:Double]()
    // Display surface after a verified manual edit. Composition-local only;
    // never a learning record, lexical mutation or explicit node override.
    internal var yukibaManualEditSurface:[Character]?
    public var yukibaRejections: (([String],String?) -> SengenComposition.YukibaRejectionBias.Snapshot)?
    internal var activeYukibaRejections=SengenComposition.YukibaRejectionBias.Snapshot()
    public internal(set) var totalYukibaRejectionStateFallbacks:UInt64=0
    // Event-local snapshot; never inherited by copies or kept after assembly.
    internal var activeYukibaExactSurface:String?
    public var yukibaMemoryFragments: (([String],String?) -> [SengenComposition.YukibaMemoryFragment])?
    internal var pendingYukibaFragmentEvidence: [SengenComposition.YukibaMemoryFragment] = []
    public internal(set) var lastYukibaFragmentEvidence: [SengenComposition.YukibaMemoryFragment] = []
    internal var activeYukibaFragments=[SengenComposition.YukibaMemoryFragment]()
    public internal(set) var totalYukibaFragmentAdoptions:UInt64=0
    public internal(set) var totalYukibaFragmentMisses:UInt64=0
    public internal(set) var lastExclusiveOutcome:SengenComposition.YukibaExclusiveOutcome = .notRequested
    public internal(set) var totalExclusiveBaseRuns:UInt64=0
    public internal(set) var totalExclusiveFailures:UInt64=0
    /// One event, one selection entry. No copy inherits the lease.
    public var primaryEventRouteProvider: SengenComposition.PrimaryRouteProvider? {
      didSet {
        if primaryEventRouteProvider != nil {
          primaryEventAttempts=0;primaryEventAdoptions=0;primaryEventHomaRuns=0
          nativeAppendPrefix=nil
          lastPrimaryRoute = .notRequested
        } else {yukibaEventUsesLightContext=false}
      }
    }
    internal var nativeAppendPrefix: String?
    public internal(set) var primaryEventAttempts=0
    public internal(set) var primaryEventAdoptions=0
    public internal(set) var primaryEventHomaRuns=0
    // Monotonic per-instance counters include unsupported/no-provider assembly.
    // No text or candidate identities are logged.
    public internal(set) var totalAssemblyRequests:UInt64=0
    public internal(set) var totalAssemblyHomaRuns:UInt64=0
    public internal(set) var totalEventPrimaryAdoptions:UInt64=0
    internal var supportsPrimaryExactMemory: Bool { beforeExactRecall == nil }
    public internal(set) var lastPrimaryRoute: SengenComposition.PrimaryRouteOutcome = .notRequested
    public internal(set) var lastPrimaryRejection:SengenComposition.PrimaryRouteRejection = .none
    public internal(set) var lastPrimaryFilteredGrams=0
    public internal(set) var lastAssemblyHomaRuns = 0
    internal var primaryRouteGeneration: UInt64 = 0
    internal var resolvingPrimaryRoute = false
    internal var primaryRouteReentered = false
    internal var supportsPrimaryPrototype: Bool {
      return beforeExactRecall == nil && !sengenSemanticRankingEnabled && sengenPrecedingContext == nil
    }
    /// 組態設定。
    /// - Remark: setter 為 `internal`：組字器在模組內部需要就地改寫節點狀態（節點為
    /// Struct、無法再靠引用穿透值拷貝），但對模組外部維持唯讀。
    public internal(set) var config = Config()

    /// 最近一次組句（assemble）所得到的最佳路徑總分。
    ///
    /// 尚未組句、或組句時圖不可達（無可用的節點）時為 `Double(Int32.min)`。
    /// 組字器的任何結構性變更（insertKey／dropKey 等）都會經由 assignNodes 觸發
    /// 組句，故此數值在讀取前已是最新狀態。
    /// - Remark: setter 為 `internal`：組句邏輯位於模組內的其它檔案，需要跨檔案寫入；
    ///   對模組外部維持唯讀。
    public internal(set) var mostRecentPathScore: Double = .init(Int32.min)

    /// Sengen: apply a small hysteresis penalty to previous text only when
    /// appending readings at the end. Opt-in: direct Homa clients keep the
    /// original score-only behavior unless explicitly enabled.
    public var appendStabilityEnabled = false

    /// Sengen: local rule-based scoring for ambiguous particles. Off by
    /// default for reusable Homa clients; the Sengen app opts in explicitly.
    public var sengenSemanticRankingEnabled = false

    /// A recognized grammatical suffix immediately before the new composition.
    public private(set) var sengenPrecedingContext: String?

    public func updateSengenPrecedingContext(_ text: String?) {
      sengenPrecedingContext = text.flatMap { preceding in
        SengenComposition.SengenContextRanker.priorContextValues
          .filter { preceding.hasSuffix($0) }
          .max { $0.count < $1.count }
          ?? {
            let suffix = preceding.suffix(4).reversed().prefix {
              $0.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
            }
            return suffix.isEmpty ? nil : String(suffix.reversed())
          }()
      }
    }

    /// 最近一次組句結果。
    public var assembledSentence: [GramInPath] {
      get { config.assembledSentence }
      set {
        lastExclusiveOutcome = .notRequested
        lastYukibaFragmentEvidence.removeAll()
        config.assembledSentence = newValue
      }
    }

    /// 該組字器已經插入的的索引鍵，以陣列的形式存放。
    public private(set) var keys: [PossibleKey] {
      get { config.keys }
      set { config.keys = newValue }
    }

    /// 回傳當前組句結果所對應的真實讀音索引鍵陣列。
    ///
    /// 護摩引擎支援對讀音鍵的部分比對，所以需要這個 API 以返回真實結果。
    public var actualKeys: [String] {
      config.assembledSentence.keyArrays.flatMap { $0 }
    }

    /// 該組字器的幅節單元陣列。
    /// - Remark: setter 為 `internal`：組字器在模組內部需要就地改寫節點狀態（節點為
    /// Struct、無法再靠引用穿透值拷貝），但對模組外部維持唯讀。
    public internal(set) var segments: [Segment] {
      get { config.segments }
      set { config.segments = newValue }
    }

    /// 該組字器的敲字游標位置。
    public var cursor: Int {
      get { config.cursor }
      set { config.cursor = newValue }
    }

    /// 該組字器的標記器（副游標）位置。
    public var marker: Int {
      get { config.marker }
      set { config.marker = newValue }
    }

    /// 該軌格內可以允許的最大幅節長度。
    public var maxSegLength: Int {
      get { config.maxSegLength }
      set { config.maxSegLength = newValue }
    }

    /// 該組字器的長度，組字器內已經插入的單筆索引鍵的數量，也就是內建漢字讀音的數量（唯讀）。
    /// - Remark: 理論上而言，segments.count 也是這個數。
    /// 但是，為了防止萬一，就用了目前的方法來計算。
    public var length: Int { config.length }

    /// 組字器是否為空。
    public var isEmpty: Bool { segments.isEmpty && keys.isEmpty }

    /// 該組字器的硬拷貝。
    /// - Remark: 節點以值語義深拷貝（識別碼全新），因此拷貝與原組字器的節點狀態互不干擾。
    public var copy: Assembler { .init(from: self) }

    // R55: transfer only composition values, never the detached assembler,
    // supplier closures, memory confirmation tickets or event-provider lease.
    // A successful import does NOT prove live-provider or IMK equivalence.
    package struct RecoveryGraph {
      fileprivate let config: Config
      fileprivate let score: Double
      fileprivate let precedingContext: String?
      fileprivate let appendStability: Bool
      fileprivate let semanticRanking: Bool
      fileprivate let manualSurface: [Character]?
    }

    package func exportRecoveryGraph() -> RecoveryGraph? {
      guard beforeExactRecall == nil, primaryEventRouteProvider == nil,
            !resolvingPrimaryRoute, !yukibaSuppressExactMemory,
            !config.keys.isEmpty, config.keys.count == config.segments.count,
            !config.assembledSentence.isEmpty,
            config.assembledSentence.reduce(0, { $0 + $1.segLength }) == config.length,
            mostRecentPathScore.isFinite else { return nil }
      return RecoveryGraph(config:config.hardCopy,score:mostRecentPathScore,
        precedingContext:sengenPrecedingContext,appendStability:appendStabilityEnabled,
        semanticRanking:sengenSemanticRankingEnabled,manualSurface:yukibaManualEditSurface)
    }

    /// Only an empty, quiescent target with the same configuration may import.
    /// The caller owns source revision, provider parity and native postcondition.
    package func canImportRecoveryGraph(_ graph: RecoveryGraph) -> Bool {
      isEmpty && beforeExactRecall == nil && primaryEventRouteProvider == nil &&
        !resolvingPrimaryRoute && !yukibaSuppressExactMemory &&
        maxSegLength == graph.config.maxSegLength &&
        appendStabilityEnabled == graph.appendStability &&
        sengenSemanticRankingEnabled == graph.semanticRanking &&
        sengenPrecedingContext == graph.precedingContext
    }

    @discardableResult package func importRecoveryGraph(_ graph: RecoveryGraph) -> Bool {
      guard canImportRecoveryGraph(graph) else { return false }
      // Keep the target's actual gram/availability/perceptor and Yukiba callbacks.
      config = graph.config.hardCopy
      mostRecentPathScore = graph.score
      yukibaManualEditSurface = graph.manualSurface
      nativeAppendPrefix = nil
      lastPrimaryRoute = .notRequested
      lastExclusiveOutcome = .notRequested
      lastYukibaFragmentEvidence.removeAll()
      gramQueryCache.removeAll(keepingCapacity:true)
      gramQueryCacheOrder.removeAll(keepingCapacity:true)
      return true
    }

    /// 生成用以交給 GraphViz 診斷的資料檔案內容，純文字。
    public func dumpDOT(verticalGraph: Bool = false) -> String {
      let rankDirection = verticalGraph ? "TB" : "LR"
      var strOutput = "digraph {\ngraph [ rankdir=\(rankDirection) ];\nBOS;\n"
      segments.enumerated().forEach { p, segment in
        segment.keys.sorted().forEach { ni in
          guard let np = segment[ni], let npValue = np.value else { return }
          if p == 0 { strOutput.append("BOS -> \(npValue);\n") }
          strOutput.append("\(npValue);\n")
          if (p + ni) < segments.count {
            let destinationSegment = segments[p + ni]
            destinationSegment.keys.sorted().forEach { q in
              guard let dnValue = destinationSegment[q]?.value else { return }
              strOutput.append(npValue + " -> " + dnValue + ";\n")
            }
          }
          guard (p + ni) == segments.count else { return }
          strOutput.append(npValue + " -> EOS;\n")
        }
      }
      strOutput.append("EOS;\n}\n")
      return strOutput.description
    }

    /// 重置包括游標在內的各項參數，且清空各種由組字器生成的內部資料。
    ///
    /// 將已經被插入的索引鍵陣列與幅節單元陣列（包括其內的節點）全部清空。
    /// 最近一次的組句結果陣列也會被清空。游標跳轉換算表也會被清空。
    private var beforeExactRecall: Assembler?

    #if SENGEN_YUKIBA_RUNTIME
    public var hasExactRecall: Bool { beforeExactRecall != nil }
    #endif

    public func limitExactRecallToCurrentReadings(original: Assembler) {
      beforeExactRecall = original
    }

    public func discardExactRecall() {
      guard let original = beforeExactRecall else { return }
      let position = cursor
      let markerPosition = marker
      beforeExactRecall = nil
      lastExclusiveOutcome = .notRequested
      lastYukibaFragmentEvidence.removeAll()
      config = original.config
      yukibaManualEditSurface=original.yukibaManualEditSurface
      cursor = position
      marker = markerPosition
      mostRecentPathScore = original.mostRecentPathScore
    }

    public func clear() {
      yukibaManualEditSurface=nil
      nativeAppendPrefix=nil
      beforeExactRecall = nil
      lastPrimaryRoute = .notRequested
      lastAssemblyHomaRuns = 0
      lastExclusiveOutcome = .notRequested
      lastYukibaFragmentEvidence.removeAll()
      config.clear()
      sengenPrecedingContext = nil
      gramQueryCache.removeAll(keepingCapacity: true)
      gramQueryCacheOrder.removeAll(keepingCapacity: true)
      mostRecentPathScore = Double(Int32.min)
    }

    /// 在游標位置插入給定的索引鍵（單一讀音，無聲調替代）。
    /// - Parameter key: 要插入的索引鍵。
    public func insertKey(_ key: String) throws {
      try insertKeys([.singleKey(key)])
    }

    /// 在游標位置插入給定的索引鍵（含聲調替代）。
    /// - Parameter key: 要插入的索引鍵（一個位置的所有可能讀音）。
    public func insertKey(_ key: [String]) throws {
      let possibleKey: PossibleKey = key.count == 1 ? .singleKey(key[0]) : .multipleKeys(key)
      try insertKeys([possibleKey])
    }

    /// 在游標位置插入給定的多個索引鍵。
    /// - Parameter keys: 要插入的多個索引鍵。
    public func insertKeys(_ givenKeys: [PossibleKey]) throws {
      guard !givenKeys.isEmpty, givenKeys.allSatisfy(\.isValid) else {
        throw SengenComposition.Exception.givenKeyIsEmpty
      }
      discardExactRecall()
      try yukibaStructuralEdit(at:cursor,removed:0,inserted:givenKeys.count) {
        try insertKeysCore(givenKeys)
      }
    }

    private func insertKeysCore(_ givenKeys:[PossibleKey]) throws {
      nativeAppendPrefix=nil
      if (primaryEventRouteProvider != nil || yukibaExclusiveEnabled),appendStabilityEnabled,cursor==keys.count,
        !assembledSentence.contains(where: { $0.isExplicit || $0.isReadingMismatched }),
        assembledSentence.allSatisfy({$0.value.count==$0.segLength}),
        assembledSentence.flatMap(\.keyArray)==keys.map(\.first) {
        nativeAppendPrefix=assembledSentence.map(\.value).joined()
      }
      let gridBackup = segments
      let exclusiveBackup = yukibaExclusiveEnabled ? config : nil
      let exclusiveScore = mostRecentPathScore
      var insertedSuccessfully=false
      defer {
        if !insertedSuccessfully,let exclusiveBackup {
          config=exclusiveBackup;mostRecentPathScore=exclusiveScore;nativeAppendPrefix=nil
        }
      }
      var keyExistenceChecked = [GramQueryCacheKey: Bool]()
      for (cursorAdvancedPosition, possibleKey) in givenKeys.enumerated() {
        let altValues = possibleKey.allValues
        let cacheKey = GramQueryCacheKey(altValues.map { PossibleKey.singleKey($0) })
        if !(keyExistenceChecked[cacheKey] ?? false) {
          let hasAnyResult: Bool
          if let checker = gramAvailabilityChecker {
            hasAnyResult = altValues.contains { checker([$0]) }
          } else {
            hasAnyResult = altValues.contains { alt in
              !queryGrams(using: [PossibleKey.singleKey(alt)]).isEmpty
            }
          }
          guard hasAnyResult else {
            throw SengenComposition.Exception.givenKeyHasNoResults
          }
          keyExistenceChecked[cacheKey] = true
        }
        keys.insert(possibleKey, at: cursor + cursorAdvancedPosition)
        resizeGrid(at: cursor + cursorAdvancedPosition, do: .expand)
      }
      do {
        try assignNodes(updateBehavior: .fillVacancies, insertedCount: givenKeys.count)
      } catch {
        // 防呆：若 assignNodes() 失敗，恢復被搞壞的 segments。
        segments = gridBackup
        throw error
      }
      cursor += givenKeys.count // 游標必須得在執行 assignNodes() 之後才可以變動。
      insertedSuccessfully=true
    }

    /// 在游標位置插入給定的多個索引鍵（由外部傳入的 [[String]] 陣列）。
    /// - Parameter keys: 要插入的多個索引鍵。
    public func insertKeys(_ givenKeys: [[String]]) throws {
      let possibleKeys = givenKeys.map { key -> PossibleKey in
        key.count == 1 ? .singleKey(key[0]) : .multipleKeys(key)
      }
      try insertKeys(possibleKeys)
    }

    /// 在游標位置插入給定的多個索引鍵（相容舊版 [String] 介面）。
    /// - Parameter keys: 要插入的多個索引鍵。
    @available(*, deprecated, message: "Use insertKeys(_: [PossibleKey]) instead")
    public func insertKeys(_ givenKeys: [String]) throws {
      try insertKeys(givenKeys.map { .singleKey($0) })
    }

    /// 朝著指定方向砍掉一個與游標相鄰的讀音。
    ///
    /// 在護摩引擎所遵循的術語體系當中，「與文字輸入方向相反的方向」為向後（Rear），反之則為向前（Front）。
    /// 如果是朝著與文字輸入方向相反的方向砍的話，游標位置會自動遞減。
    /// - Parameter direction: 指定方向（相對於文字輸入方向而言）。
    public func dropKey(direction: TypingDirection) throws {
      guard !keys.isEmpty else { throw SengenComposition.Exception.assemblerIsEmpty }
      guard !isCursorAtAssemblerEdge(direction: direction) else {
        throw SengenComposition.Exception.deleteKeyAgainstBorder
      }
      discardExactRecall()
      let position=cursor-(direction == .rear ? 1 : 0)
      try yukibaStructuralEdit(at:position,removed:1,inserted:0) {
        try dropKeyCore(direction:direction)
      }
    }

    private func dropKeyCore(direction:TypingDirection) throws {
      nativeAppendPrefix=nil
      let exclusiveBackup = yukibaExclusiveEnabled ? config : nil
      let exclusiveScore=mostRecentPathScore
      let isBackSpace: Bool = direction == .rear ? true : false
      keys.remove(at: cursor - (isBackSpace ? 1 : 0))
      cursor -= isBackSpace ? 1 : 0 // 在縮節之前。
      resizeGrid(at: cursor, do: .shrink)
      do {
        try assignNodes()
      } catch {
        // 此處拋出的異常已無利用之意義，放行即可。
        // 然而，assignNodes 可能因範圍內已有現成節點而拋出 noNodesAssigned，此時仍須重新組句。
        assemble()
      }
      if lastExclusiveOutcome == .noRoute,let exclusiveBackup {
        config=exclusiveBackup;mostRecentPathScore=exclusiveScore
        throw SengenComposition.Exception.yukibaNoCompleteRoute
      }
    }

    /// Structural edit transaction for the bounded native manual-lock lane.
    /// Only a deliberately split manual word is decomposed. Existing
    /// single-reading nodes survive grid resize and carry their provenance.
    private func yukibaStructuralEdit(at position:Int,removed:Int,inserted:Int,
      body:() throws -> Void) throws {
      let priorSurface=yukibaManualEditSurface
      var structuralSuccess=false
      defer {if !structuralSuccess {yukibaManualEditSurface=priorSurface}}
      yukibaManualEditSurface=nil
      guard yukibaExclusiveEnabled,(1...32).contains(length),
        assembledSentence.contains(where: { $0.isExplicit }) else {
        try body();structuralSuccess=true;return
      }
      guard !resolvingPrimaryRoute,segments.count==length,
        (0...length).contains(position),(0...1).contains(removed),
        removed<=length-position,inserted>=0,inserted<=Int.max-length
      else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
      let original=config,score=mostRecentPathScore
      let append=nativeAppendPrefix,evidence=lastYukibaFragmentEvidence
      let outcome=lastExclusiveOutcome,route=lastPrimaryRoute,rejection=lastPrimaryRejection
      let filtered=lastPrimaryFilteredGrams,homa=lastAssemblyHomaRuns
      let suppression=yukibaSuppressExactMemory
      var success=false
      defer {
        yukibaSuppressExactMemory=suppression
        if !success {
          config=original;mostRecentPathScore=score;nativeAppendPrefix=append
          lastYukibaFragmentEvidence=evidence;lastExclusiveOutcome=outcome
          lastPrimaryRoute=route;lastPrimaryRejection=rejection
          lastPrimaryFilteredGrams=filtered;lastAssemblyHomaRuns=homa
        }
      }
      let deletion=position..<position+removed
      func shifted(_ anchor:Int)->Int {
        anchor<position ? anchor : anchor-removed+inserted
      }
      var expected=[(anchor:Int,pair:SengenComposition.CandidatePair)]()
      var occupied=Set<Int>()
      var staged=original
      for start in original.segments.indices {
        guard original.segments[start].keys.count<=32 else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
        for span in original.segments[start].keys.sorted() {
          guard span>0,span<=length-start else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
          guard var node=original.segments[start][span],node.isExplicitlyOverridden else {continue}
          let range=start..<start+span
          guard range.allSatisfy({occupied.insert($0).inserted}),
            let gram=node.currentGram,gram.keyArray.count==span else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
          let split=range.overlaps(deletion) || (inserted>0 && start<position && position<range.upperBound)
          if !split {
            expected.append((shifted(start),.init(keyArray:gram.keyArray,value:gram.current)))
            continue
          }
          // Deleting a complete single-reading lock intentionally removes it.
          if span==1 && deletion.contains(start) {continue}
          guard gram.isUnigram,!gram.isReadingMismatched,gram.current.count==span,
            gram.current.unicodeScalars.allSatisfy({$0.properties.isIdeographic})
          else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
          let glyphs=Array(gram.current)
          node.reset();staged.segments[start][span]=node
          for offset in 0..<span where !deletion.contains(start+offset) {
            let anchor=start+offset
            let pair=SengenComposition.CandidatePair(keyArray:[gram.keyArray[offset]],value:String(glyphs[offset]))
            guard let index=yukibaManualGlyphIndex(pair,at:anchor),
              var single=staged.segments[anchor][1] else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
            single.overrideStatus = .init(overridingScore:114_514,currentOverrideType:.withSpecified,
              isExplicitlyOverridden:true,currentUnigramIndex:index)
            staged.segments[anchor][1]=single
            expected.append((shifted(anchor),pair))
          }
        }
      }
      config=staged;yukibaSuppressExactMemory=true
      try body()
      guard length==original.keys.count-removed+inserted,lastExclusiveOutcome != .noRoute,
        assembledSentence.totalKeyCount==length else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
      // Verify both surviving provenance and the actual output at its reading
      // coordinates. A merged display word alone is not proof of a lock.
      for entry in expected {
        let anchor=entry.anchor,pair=entry.pair
        guard yukibaHasExplicitSelection(pair,at:anchor),
          let hit=assembledSentence.findGram(at:anchor),
          hit.range.contains(anchor) else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
        if pair.keyArray.count==1,hit.range.count>1 {
          let offset=anchor-hit.range.lowerBound
          guard !hit.gram.isReadingMismatched,hit.gram.value.count==hit.range.count,
            hit.gram.keyArray.count==hit.range.count,
            hit.gram.keyArray[offset]==pair.keyArray[0],
            String(Array(hit.gram.value)[offset]).unicodeScalars.elementsEqual(pair.value.unicodeScalars)
          else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
        } else {
          guard hit.range.lowerBound==anchor,hit.gram.keyArray==pair.keyArray,
            hit.gram.value.unicodeScalars.elementsEqual(pair.value.unicodeScalars)
          else {throw SengenComposition.Exception.yukibaNoCompleteRoute}
        }
      }
      success=true;structuralSuccess=true
    }

    /// 獲取當前標記得範圍。這個函式只能是函式、而非只讀變數。
    /// - Returns: 當前標記範圍。
    public func currentMarkedRange() -> Range<Int> {
      // 這必須得是 `[A,B)` 型區間，因為這是用來從 assembledSentence 拿取 KeySequenceSlice 時所使用的。
      min(cursor, marker) ..< max(cursor, marker)
    }

    /// 偵測是否出現游標切斷組字區內字元的情況。
    public func isCursorCuttingChar(isMarker: Bool = false) -> Bool {
      let index = isMarker ? marker : cursor
      return assembledSentence.isCursorCuttingChar(cursor: index)
    }

    /// 判斷游標是否可以繼續沿著給定方向移動。
    /// - Parameters:
    ///   - direction: 指定方向（相對於文字輸入方向而言）。
    ///   - isMarker: 是否為標記游標。
    public func isCursorAtAssemblerEdge(
      direction: TypingDirection,
      isMarker: Bool = false
    )
      -> Bool {
      let pos = isMarker ? marker : cursor
      switch direction {
      case .front: return pos == length
      case .rear: return pos == 0
      }
    }

    /// 按步移動游標。如果遇到游標切斷組字區內字元的情況，則繼續移動行為、直至該情況消失為止。
    /// - Parameters:
    ///   - direction: 指定方向（相對於文字輸入方向而言）。
    ///   - isMarker: 是否為標記游標。
    public func moveCursorStepwise(
      to direction: TypingDirection,
      isMarker: Bool = false
    ) throws {
      let delta: Int = switch direction {
      case .front: 1
      case .rear: -1
      }
      var pos: Int {
        get { isMarker ? marker : cursor }
        set { isMarker ? { marker = newValue }() : { cursor = newValue }() }
      }
      guard !isCursorAtAssemblerEdge(direction: direction, isMarker: isMarker) else {
        throw Exception.cursorAlreadyAtBorder
      }
      pos += delta
      if isCursorCuttingChar(isMarker: isMarker) {
        try jumpCursorBySegment(to: direction, isMarker: isMarker)
      }
    }

    /// 按幅節來前後移動游標。
    ///
    /// 在護摩引擎所遵循的術語體系當中，「與文字輸入方向相反的方向」為向後（Rear），反之則為向前（Front）。
    /// - Parameters:
    ///   - direction: 指定移動方向（相對於文字輸入方向而言）。
    ///   - isMarker: 要移動的是否為作為選擇標記的副游標（而非敲字用的主游標）。
    /// 具體用法可以是這樣：你在標記模式下，
    /// 如果出現了「副游標切了某個字音數量不相等的節點」的情況的話，
    /// 則直接用這個函式將副游標往前推到接下來的正常的位置上。
    public func jumpCursorBySegment(
      to direction: TypingDirection,
      isMarker: Bool = false
    ) throws {
      var target = isMarker ? marker : cursor
      switch (direction, target) {
      case (.front, length), (.rear, 0):
        throw SengenComposition.Exception.cursorAlreadyAtBorder
      default: break
      }
      guard let currentRegion = assembledSentence.cursorRegionMap[target] else {
        throw SengenComposition.Exception.cursorRegionMapMatchingFailure
      }
      let guardedCurrentRegion = min(assembledSentence.count - 1, currentRegion)
      let aRegionForward = max(currentRegion - 1, 0)
      let currentRegionBorderRear: Int = assembledSentence[
        0 ..< currentRegion
      ].map(\.segLength).reduce(0, +)
      switch target {
      case currentRegionBorderRear:
        switch direction {
        case .front:
          target = (currentRegion > assembledSentence.count)
            ? keys.count
            : assembledSentence[0 ... guardedCurrentRegion].map(\.segLength).reduce(0, +)
        case .rear:
          target = assembledSentence[0 ..< aRegionForward].map(\.segLength).reduce(0, +)
        }
      default:
        switch direction {
        case .front:
          target = currentRegionBorderRear + assembledSentence[guardedCurrentRegion].segLength
        case .rear:
          target = currentRegionBorderRear
        }
      }
      switch isMarker {
      case false: cursor = target
      case true: marker = target
      }
    }

    /// 根據當前狀況更新整個組字器的節點文脈。
    /// - Parameter updateBehavior: 節點資料更新模式，預設僅為空缺幅節建立新節點。
    public func assignNodes(updateBehavior: NodeUpdateBehavior = .fillVacancies) throws {
      try assignNodes(updateBehavior: updateBehavior, insertedCount: 1)
    }

    private func assignNodes(updateBehavior: NodeUpdateBehavior, insertedCount: Int) throws {
      let exclusiveBackup = yukibaExclusiveEnabled ? config : nil
      let exclusiveScore=mostRecentPathScore
      var completed=false
      defer {
        if !completed,let exclusiveBackup {
          config=exclusiveBackup;mostRecentPathScore=exclusiveScore
        }
      }
      let refreshingExisting = updateBehavior == .refreshExisting
      if refreshingExisting { nativeAppendPrefix=nil }
      if refreshingExisting {
        gramQueryCache.removeAll(keepingCapacity: true)
        gramQueryCacheOrder.removeAll(keepingCapacity: true)
      }
      var maxSegLength = maxSegLength
      let rangeOfPositions: Range<Int>
      if refreshingExisting {
        rangeOfPositions = segments.indices
      } else {
        let lowerbound = Swift.max(0, cursor - maxSegLength)
        // Bulk insertion must fill the entire inserted range and the
        // adjacent spans affected by it, even while the cursor stays put.
        let upperbound = Swift.min(cursor + insertedCount - 1 + maxSegLength, keys.count)
        rangeOfPositions = lowerbound ..< upperbound
      }
      // 若掃描半徑 > 4 且窗內各鍵讀音數的乘積超過預算，動態縮減 maxSegLength 以避免笛卡爾積爆炸。
      // 以「乘積」取代過往的「見桶即縮」：只針對真實超標的場合縮減，
      // 讓全拼長詞（含免聲調的 5 音節以下組合）得以正常組句。
      // 此預算與 LexiconAssembly 的笛卡爾積防禦閾值一致（625，P167 依末代
      // Intel 硬體實測再校準：4,000 仍卡、625（=5⁴）順暢——維持免聲調 4 音節
      // 可組、砍掉 5 音節以上）。
      if maxSegLength > 4 {
        let kCartesianBudgetLimit = 625
        var product = 1
        var budgetExceeded = false
        for position in rangeOfPositions {
          guard keys.indices.contains(position) else { continue }
          let count = keys[position].count
          guard count > 1 else { continue }
          // 飽和乘法：一旦超過預算即早停，避免乘積溢出。
          if product > kCartesianBudgetLimit / count {
            budgetExceeded = true
            break
          }
          product *= count
        }
        if budgetExceeded {
          maxSegLength = 4
        }
      }
      var nodesChangedCounter = 0
      rangeOfPositions.forEach { position in
        let rangeOfLengths = 1 ... min(maxSegLength, rangeOfPositions.upperBound - position)
        rangeOfLengths.forEach { theLength in
          guard position + theLength <= keys.count, position >= 0 else { return }
          // Existing spans are left untouched in fillVacancies. Do not even
          // materialize/query their readings; refreshExisting still reaudits.
          if !refreshingExisting, segments.indices.contains(position),
             segments[position][theLength] != nil { return }
          let alternativesSlice = keys[position ..< (position + theLength)]
          let queriedGrams = queryGramsForAlternatives(alternativesSlice)
          if (0 ..< segments.count).contains(position),
             let theNode = segments[position][theLength] {
            if !refreshingExisting { return }
            // 自動銷毀無效的節點。
            if queriedGrams.isEmpty {
              if theNode.keyArray.count == 1 { return }
              segments[position][theLength] = nil
            } else {
              segments[position][theLength]?.syncingGrams(
                from: queriedGrams.map { $0.withNewIdentity() }
              )
            }
            nodesChangedCounter += 1
            return
          }
          guard !queriedGrams.isEmpty else { return }
          // 這裡原本用 SegmentUnit.addNode 來完成的，但直接當作字典來互動的話也沒差。
          // 快取命中的查詢結果會被不同節點共享，收治時須重新賦予元圖識別碼以確保位置唯一性。
          let representativeKeyArray = alternativesSlice.map(\.first)
          segments[position][theLength] = .init(
            keyArray: representativeKeyArray,
            grams: queriedGrams.map { $0.withNewIdentity() }
          )
          nodesChangedCounter += 1
        }
      }
      guard nodesChangedCounter != 0 else { throw SengenComposition.Exception.noNodesAssigned }
      assemble()
      if yukibaExclusiveEnabled,lastExclusiveOutcome == .noRoute {throw SengenComposition.Exception.yukibaNoCompleteRoute}
      completed=true
    }

    /// 生成所有節點的覆寫狀態鏡照。
    /// - Returns: 節點 ID 與覆寫狀態的對應字典。
    public func createNodeOverrideStatusMirror() -> [FIUUID: SengenComposition.NodeOverrideStatus] {
      config.createNodeOverrideStatusMirror()
    }

    /// 從鏡照資料恢復所有節點的覆寫狀態。
    /// - Parameter mirror: 節點 ID 與覆寫狀態的對應字典。
    public func restoreFromNodeOverrideStatusMirror(_ mirror: [FIUUID: SengenComposition.NodeOverrideStatus]) {
      config.restoreFromNodeOverrideStatusMirror(mirror)
    }

    // MARK: Private

    private struct GramQueryCacheKey: Hashable {
      // MARK: Lifecycle

      init(_ keyArray: ArraySlice<PossibleKey>) {
        self.keyArray = keyArray
      }

      init(_ keyArray: [PossibleKey]) {
        self.keyArray = keyArray[...]
      }

      // MARK: Internal

      // 直接存放切片（內容比對），避免每次查詢都配置一次性 Array。
      let keyArray: ArraySlice<PossibleKey>
    }

    private static let maxCachedGramQueries = 512

    // 針對連續 insertKey() 的 query 結果快取，避免完整 lexicon partial match 重複查詢。
    // 保留預先計算的雜湊值，但仍以完整 keyArray 判等，避免 Int 雜湊碰撞誤命中。
    private var gramQueryCache: [GramQueryCacheKey: [SengenComposition.Gram]]
    // 記錄插入順序，供淘汰使用（最舊的鍵在最前面）。
    private var gramQueryCacheOrder: [GramQueryCacheKey]

    private static func sortGram(_ lhs: SengenComposition.Gram, _ rhs: SengenComposition.Gram) -> Bool {
      if lhs.keyArray.count != rhs.keyArray.count {
        return lhs.keyArray.count > rhs.keyArray.count
      }
      if lhs.probability != rhs.probability {
        return lhs.probability > rhs.probability
      }
      if lhs.keyArray != rhs.keyArray {
        return lhs.keyArray.lexicographicallyPrecedes(rhs.keyArray)
      }
      if (lhs.previous ?? "") != (rhs.previous ?? "") {
        return (lhs.previous ?? "") < (rhs.previous ?? "")
      }
      return (lhs.anterior ?? "") < (rhs.anterior ?? "")
    }

    private static func makeGramIdentityHash(_ gram: SengenComposition.Gram) -> Int {
      var hasher = Hasher()
      hasher.combine(gram.keyArray)
      hasher.combine(gram.current)
      hasher.combine(gram.previous)
      hasher.combine(gram.anterior)
      return hasher.finalize()
    }

    /// 對給定替代讀音陣列查詢並合併結果。
    private func queryGramsForAlternatives(
      _ alternativesSlice: ArraySlice<PossibleKey>
    )
      -> [SengenComposition.Gram] {
      queryGrams(using: alternativesSlice)
    }

    /// 從元圖存取專用 API 將獲取的結果轉為元圖、以供 Nodes 使用。
    ///
    /// 查詢結果以讀音陣列為索引鍵快取，相同內容的後續查詢直接重用、不再重複查詢。
    /// 節點收治查詢結果時會重新賦予元圖識別碼，以確保其在組句結果當中的位置唯一性。
    /// - Parameter keyArray: 讀音陣列。
    /// - Returns: 元圖陣列。
    private func queryGrams(
      using keyArray: [PossibleKey]
    )
      -> [SengenComposition.Gram] {
      queryGrams(using: keyArray[...])
    }

    /// 以讀音陣列切片查詢：快取命中時零配置，未命中時才為 gramQuerier 具體化 Array。
    private func queryGrams(
      using keyArraySlice: ArraySlice<PossibleKey>
    )
      -> [SengenComposition.Gram] {
      let cacheKey = GramQueryCacheKey(keyArraySlice)
      if let cached = gramQueryCache[cacheKey] {
        return cached
      }
      var newResult = gramQuerier(Array(keyArraySlice))
      newResult.sort(by: Self.sortGram)
      // 就地去重（依身份雜湊），與舊版「sorted + compactMap」的語義完全一致：
      // 依排序後的順序保留每個身份的第一個出現，且不額外建立一次性陣列。
      var insertedIntel = Set<Int>()
      newResult.removeAll { gram in
        !insertedIntel.insert(Self.makeGramIdentityHash(gram)).inserted
      }
      if gramQueryCache.count >= Self.maxCachedGramQueries {
        // 淘汰最舊的一半，而非全量清空，以保留最近常用的快取項目。
        let halfCount = gramQueryCacheOrder.count / 2
        gramQueryCacheOrder.prefix(halfCount).forEach { gramQueryCache.removeValue(forKey: $0) }
        gramQueryCacheOrder.removeFirst(halfCount)
      }
      gramQueryCache[cacheKey] = newResult
      gramQueryCacheOrder.append(cacheKey)
      return newResult
    }
  }
}

// MARK: - Internal Methods (Maybe Public)

extension SengenComposition.Assembler {
  /// 在該軌格的指定幅節座標擴增或減少一個幅節單元。
  /// - Parameters:
  ///   - location: 給定的幅節座標。
  ///   - action: 指定是擴張還是縮減一個幅節。
  private func resizeGrid(at location: Int, do action: ResizeBehavior) {
    let location = max(min(location, segments.count), 0) // 防呆
    switch action {
    case .expand:
      segments.insert(.init(), at: location)
      if [0, segments.count].contains(location) { return }
    case .shrink:
      if segments.count == location { return }
      segments.remove(at: location)
    }
    dropWreckedNodes(at: location)
  }

  /// 對指定座標的節點執行原地修改（內部與測試輔助用）。
  ///
  /// 節點為 Struct，對外取得的節點值都是拷貝；需要改動節點狀態時，
  /// 一律透過此函式以「讀取 → 修改 → 寫回」的方式經由座標定址修改。
  /// - Parameters:
  ///   - location: 幅節座標（起始位置）。
  ///   - segLength: 節點幅節長度。
  ///   - body: 對節點進行的原地修改閉包。
  internal func withNode(
    at location: Int,
    segLength: Int,
    _ body: (inout SengenComposition.Node) -> ()
  ) {
    guard segments.indices.contains(location),
          var node = segments[location][segLength]
    else { return }
    body(&node)
    segments[location][segLength] = node
  }

  /// 扔掉所有被 resizeGrid() 損毀的節點。
  ///
  /// 拿新增幅節來打比方的話，在擴增幅節之前：
  /// ```
  /// Segment Index 0   1   2   3
  ///                (---)
  ///                (-------)
  ///            (-----------)
  /// ```
  /// 在幅節座標 2 (SegmentIndex = 2) 的位置擴增一個幅節之後:
  /// ```
  /// Segment Index 0   1   2   3   4
  ///                (---)
  ///                (XXX?   ?XXX) <-被扯爛的節點
  ///            (XXXXXXX?   ?XXX) <-被扯爛的節點
  /// ```
  /// 拿縮減幅節來打比方的話，在縮減幅節之前：
  /// ```
  /// Segment Index 0   1   2   3
  ///                (---)
  ///                (-------)
  ///            (-----------)
  /// ```
  /// 在幅節座標 2 的位置就地砍掉一個幅節之後:
  /// ```
  /// Segment Index 0   1   2   3   4
  ///                (---)
  ///                (XXX? <-被砍爛的節點
  ///            (XXXXXXX? <-被砍爛的節點
  /// ```
  /// - Parameter location: 給定的幅節座標。
  internal func dropWreckedNodes(at location: Int) {
    let location = max(min(location, segments.count), 0) // 防呆
    guard !segments.isEmpty else { return }
    let affectedLength = maxSegLength - 1
    let begin = max(0, location - affectedLength)
    guard location >= begin else { return }
    (begin ..< location).forEach { delta in
      ((location - delta + 1) ... maxSegLength).forEach { theLength in
        segments[delta][theLength] = nil
      }
    }
  }
}
