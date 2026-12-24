// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import ChihaneLexicon
import Foundation
import SengenComposition
import SengenPersonalization
import Shared
import SwiftExtension
import TrieKit

extension LXAssembly {
  typealias ScoreAssigner = (CandidateInState?) -> Double

  /// 空白鍵插入內文組字區時所使用之虛擬索引鍵。
  ///
  /// 這兩把鍵不由辭典供給，而是由 `LXFacade` 就地合成對應的單元圖
  /// （見 `LXFacade.unigramsFor(keyArray:partiallyMatch:)`）。之所以不讓呼叫方
  /// 直接把空白字元塞進組字區，而另行取用虛擬鍵，是為了讓組字區內的空白字元
  /// 享有與其它節點完全相同的組字器語義：可被游標移動、可與前後文一同遞交、
  /// 且不會被誤認為「用於分隔讀音的實際空格」。
  ///
  /// - Remark: 這兩把鍵與 `_punctuation_list` 同屬「保留給輸入法內部使用的虛擬鍵」，
  ///   但在資料來源上不同：`_punctuation_list` 由原廠辭典實際持有，
  ///   而 `_SPACE_HW` / `_SPACE_FW` 純粹由程式就地合成、辭典內查無此鍵。
  public enum VirtualSpaceKey: String, CaseIterable, Sendable {
    /// 半形空白：由 `Space` 鍵插入。
    case halfWidth = "_SPACE_HW"
    /// 全形空白：由 `Shift` + `Space` 鍵插入。
    case fullWidth = "_SPACE_FW"

    // MARK: Public

    /// 該虛擬鍵所對應的實際空白字元。
    public var charValue: String {
      switch self {
      case .halfWidth: " "
      case .fullWidth: "　"
      }
    }
  }

  /// 語言模組副本化模組（LXFacade）自身統籌且整理來自
  /// 其它子模組的資料（包括使用者片語、繪文字模組、語彙濾除表、原廠語言模組等）。
  ///
  /// LXFacade 型別為與輸入法輸入調度模組直接溝通之唯一語言模組。當組字器開始根據給定的
  /// 讀音鏈構築語句時，LXFacade 會接收來自組字器的讀音、輪流檢查自身是否有可以匹配到的
  /// 單元圖結果，然後將結果整理為陣列、再回饋給組字器。
  ///
  /// LXFacade 還會在將單元圖結果整理成陣列時做出下述處理轉換步驟：
  ///
  /// 1. 獲取原始結果陣列。
  /// 2. 如果有原始結果也出現在濾除表當中的話，則自結果陣列丟棄這類結果。
  /// 3. 如果啟用了語彙置換的話，則對目前經過處理的結果陣列套用語彙置換。
  /// 4. 擁有相同讀音與詞語資料值的單元圖只會留下權重最大的那一筆，其餘重複值會被丟棄。
  ///
  /// LXFacade 會根據需要分別載入原廠語言模組和其他個別的子語言模組。LXFacade 本身不會記錄這些
  /// 語言模組的相關資料的存放位置，僅藉由參數來讀取相關訊息。
  public final class LXFacade {
    // MARK: Lifecycle

    // 這句需要留著，不然無法被 package 外界存取。
    public init(
      isCHS: Bool = false,
      pomDataURL: URL? = nil,
      locator: any UserDataLocator = LXAssembly.userDataLocator,
      prefs: (any PrefMgrProtocol)? = nil,
      factory: FactoryDictionary = .shared
    ) {
      self.isCHS = isCHS
      self.locator = locator
      self.injectedPrefs = prefs
      self.factory = factory
      self.lxPerceptor = LXPerceptor(dataURL: pomDataURL, locator: locator)
      self.pomStorageURL = pomDataURL
      // 五個使用者語言模組一律沿用本副本化模組之儲存後端：注入專屬後端即可整批脫離硬碟。
      lxUserPhrases.locator = locator
      lxFiltered.locator = locator
      lxUserSymbols.locator = locator
      lxAssociates.locator = locator
      lxReplacements.locator = locator
    }

    // MARK: Public

    public struct Config: Hashable {
      /// 如果設定為 nil 的話，則不產生任何詞頻資料。
      /// true = 全形，false = 半形。
      public var numPadFWHWStatus: Bool?

      public var isCassetteEnabled = false
      public var isPhraseReplacementEnabled = false
      public var isCNSEnabled = false
      /// 正常繁體注音額外顯示原廠 CNS 字，與唯音的 CNS+GBEX 模式區分。
      public var sengenStandardCNSCandidates = false
      public var isSymbolEnabled = false
      public var isSCPCEnabled = false

      /// 消歧義：
      /// - 「倚天中文系統 Unigrams」特指倚天中文系統的輸入法所能敲的漢字、以及其特有的候選字排序。
      /// 台澎金馬有固定的一兩代人對這些順序都有終生無法扭轉的肌肉記憶。這也就是為什麼唯音輸入法單獨提供了這種 lexicon 的支援。
      /// - 「倚天傳統注音鍵盤佈局」是電腦鍵盤上的按鍵與注音符號的映射。「倚天26」也是這種映射。這些都是與 Tekkon Composer 有關的內容。
      public var alwaysSupplyETenDOSUnigrams = true

      /// 是否讓漸退記憶（POM）向組字引擎提供 n-gram（bigram／trigram，可能含 unigram）
      /// 統計資料——鏡像 `kFetchSuggestionsFromPerceptionOverrideModel` 主開關（P182 起
      /// POM 對組句的所有影響皆由此把守）。
      public var fetchSuggestionsFromPerceptionOverrideModel = true

      public var partialMatchEnabled = false
      public var filterNonCNSReadings = false
      public var filterFactoryKanjisOfNonCurrentInputMode = false
      public var deltaOfCalendarYears: Int = -2_000
      public var allowRescoringSingleKanjiCandidates = false
      public var bypassUserPhrasesData = false
      public var suppressFactoryUnigramsOfKanaSyllables = false
      /// 是否抑制來自原廠辭典（TextMapTrie）的注音文（zhuyinwen）資料。
      ///
      /// 語意為「**狂打確實生效中**」——三個維度之合取（模式 ∧ 當前打字方式所屬那一側 ∧
      /// 該側之狂打開關）。模式維度即「磁帶與逐字選字（SCPC）下狂打不生效 ⇒ 不抑制」，
      /// 與 `typingMode` 之定義一致。唯一寫入端為 `syncPrefs()`；該判斷可續留本模組之
      /// 理由見該函式內之註。
      public var shouldSuppressFactoryZhuyinwenData = false
    }

    public enum SupplementalLookupStrategy {
      /// Route through the backend's current default lookup path.
      case configuredLookup
      /// Force exact-key lookup only.
      case exactMatch
      /// Force prefix-based partial lookup.
      case partialMatch
    }

    /// 將收斂後的 lookup facade 集中到單一掛點。
    /// 這讓下游呼叫端可比照 TrieHub 風格使用同一個 hub，而不是直接散落在 LXFacade 根型別上。
    public struct LXQuerier {
      // MARK: Lifecycle

      init(lxFacade: LXFacade) {
        self.lxFacade = lxFacade
      }

      // MARK: Public

      /// 目前已掛載的「額外」語言模組來源，依掛載順序。
      /// 原廠辭典與各使用者子模組不在此列——它們由 `LXFacade` 自身直接供給。
      public var mountedGramSuppliers: [any LexiconGramSupplierProtocol] {
        lxFacade.mountedGramSuppliers
      }

      public func associatedCandidates(forPairs pairs: [SengenComposition.CandidatePair]) -> [SengenComposition.CandidatePairRAW] {
        var inserted = Set<String>()
        var result: [SengenComposition.CandidatePairRAW] = []
        pairs.forEach { pair in
          lxFacade.associatedPhrasesFor(pair: pair).forEach { current in
            guard inserted.insert(current).inserted else { return }
            result.append((keyArray: [""], value: current))
          }
        }
        return result
      }

      public func associatedCandidates(forPair pair: SengenComposition.CandidatePair) -> [SengenComposition.CandidatePairRAW] {
        var pairs = [SengenComposition.CandidatePair]()
        var keyArray = pair.keyArray
        var value = pair.value
        while !keyArray.isEmpty {
          if keyArray.count == value.count { pairs.append(.init(keyArray: keyArray, value: value)) }
          pairs.append(.init(keyArray: [], value: value))
          keyArray = Array(keyArray.dropFirst())
          value = value.dropFirst().description
        }
        return associatedCandidates(forPairs: pairs)
      }

      public func supplementalValues(
        for reading: String,
        strategy: SupplementalLookupStrategy
      )
        -> [String] {
        let source = lxFacade.factory.plainBopomofo
        let isCHS = lxFacade.isCHS
        let values: [String]
        switch strategy {
        case .configuredLookup:
          values = lxFacade.config.partialMatchEnabled
            ? source.partiallyMatchedValuesFor(prefix: reading, isCHS: isCHS)
            : source.admittedValuesFor(key: reading, isCHS: isCHS)
        case .exactMatch:
          values = source.admittedValuesFor(key: reading, isCHS: isCHS)
        case .partialMatch:
          values = source.partiallyMatchedValuesFor(prefix: reading, isCHS: isCHS)
        }
        return values.filter(lxFacade.sengenCandidateSurfaceFilter())
      }

      public func grams(for keyArray: [SengenComposition.PossibleKey]) -> [SengenComposition.Gram] {
        lxFacade.unigramsFor(keyArray: keyArray, partiallyMatch: lxFacade.config.partialMatchEnabled,
          sengenAudit: nil, sengenHomaSupplier: true)
      }

      /// 給定讀音索引鍵陣列（相容舊版 `[String]` 介面），回傳經處理的單元圖陣列。
      ///
      /// 與 `grams(for: [SengenComposition.PossibleKey])` 的差異：本重載接受顯式的 `partiallyMatch` 參數，
      /// **不會**自動代入 `config.partialMatchEnabled`；預設 `false`（僅精確匹配）。
      public func grams(for keyArray: [String], partiallyMatch: Bool = false) -> [SengenComposition.Gram] {
        lxFacade.unigramsFor(keyArray: keyArray, partiallyMatch: partiallyMatch)
      }

      /// 狂拼整詞簡拼查詢（R2-α）：給定「每位置的 & 連接前綴候選」，回傳整詞候選。
      ///
      /// 原廠辭典走「&」連讀有界路徑（逐位置 byte 前綴比對，恆為 partial 語義、與偏好無關）；
      /// 使用者片語走多位置前綴交集掃描（有界、訪問鍵數與乘積無關）。
      /// 依分數降冪排序、依詞值去重（保留分數最高者）。
      public func abbreviatedWordCandidates(keysChopped: [String]) -> [SengenComposition.Gram] {
        lxFacade.abbreviatedWordCandidates(keysChopped: keysChopped)
      }

      /// 輕量版存在性檢查：跳過濾除表、語彙置換、InputToken 展開、DateTime、倚天排序等後處理。
      ///
      /// 語義關係：`hasGrams(for:) == false` ⇒ `hasUnigrams(for:) == false` 且 `grams(for:)` 必為空；
      /// 反之不必然（完整版可能在後處理階段把結果濾光）。
      public func hasGrams(for keyArray: [String]) -> Bool {
        lxFacade.hasUnigramsForFast(keyArray: keyArray)
      }

      /// 完整版存在性檢查：走完整查詢管線（含濾除表與語彙置換）。
      public func hasUnigrams(for keyArray: [String]) -> Bool {
        lxFacade.hasUnigramsFor(keyArray: keyArray)
      }

      /// 掛載額外的語言模組來源（多來源掛載）；其元圖會併入一般查詢結果。
      public func mountGramSupplier(_ supplier: any LexiconGramSupplierProtocol) {
        lxFacade.mountGramSupplier(supplier)
      }

      /// 卸載所有額外掛載的語言模組來源。
      public func unmountAllGramSuppliers() {
        lxFacade.unmountAllGramSuppliers()
      }

      // MARK: 使用者資料查詢

      /// 查詢語彙置換表對應的值。
      public func replacementValue(for key: String) -> String? {
        lxFacade.queryReplacementValue(key: key)
      }

      /// 該詞對是否落在使用者濾除表內。
      public func isPairFiltered(pair: SengenComposition.CandidatePair) -> Bool {
        lxFacade.isPairFiltered(pair: pair)
      }

      /// 確認某具體詞對是否在庫。
      public func hasKeyValuePairFor(
        keyArray: [String],
        value: String,
        factoryDictionaryOnly: Bool = false
      )
        -> Bool {
        lxFacade.hasKeyValuePairFor(
          keyArray: keyArray,
          value: value,
          factoryDictionaryOnly: factoryDictionaryOnly
        )
      }

      /// 統計某索引鍵在庫的詞對筆數。
      public func countKeyValuePairs(keyArray: [String], factoryDictionaryOnly: Bool = false) -> Int {
        lxFacade.countKeyValuePairs(keyArray: keyArray, factoryDictionaryOnly: factoryDictionaryOnly)
      }

      // MARK: Internal

      let lxFacade: LXFacade
    }

    /// 類別層之載入策略初值（生產執行緒恆為 true；單元測試可暫時關閉）。
    public static var asyncLoadingUserData: Bool = true
    // 與關聯詞語有關的惰性載入器，可由外部登記。
    public static var associatesLazyLoader: (() -> ())?

    public static var isFactoryDictionaryLoaded: Bool { FactoryDictionary.shared.isComplete }

    /// 本副本化模組之儲存後端。生產環境即行程級之 `LXAssembly.userDataLocator`（磁碟）；
    /// 測試可注入專屬之後端，使整個實例之使用者資料讀寫一概不落地。
    public let locator: any UserDataLocator

    /// 原廠辭典／磁帶／注音文三項資源之持有者（P316）。預設為行程級共享者；
    /// 注入專屬者即可令本實例之辭典狀態與他處無涉（測試即藉此並行）。
    public let factory: FactoryDictionary

    // 簡體中文模型？
    public let isCHS: Bool

    // 在函式內部用以記錄狀態的開關。
    public private(set) var config = Config()

    /// Detached R4 research cache epoch: does not affect existing P1 or Homa.
    private var sengenYukibaMutationEpoch: UInt64 = 0

    #if SENGEN_YUKIBA_RUNTIME
    // Track actual outstanding asynchronous candidate-source loads, not the
    // policy bit which remains true after a successful load. Trial only.
    private var sengenYukibaHomaCapture: SengenYukibaHomaCapture?
    public func sengenYukibaBeginHomaCapture() {
      sengenYukibaHomaCapture = nil
      guard sengenYukibaAllowsLiveShadow else { return }
      sengenYukibaHomaCapture = .init(revision: sengenYukibaReadOnlyRevision,
        minute: Int(Date().timeIntervalSince1970 / 60))
    }
    /// A P1 recall in the same event may reuse a proven public batch.
    /// Missing is not empty; the caller still must audit or abstain.
    public func sengenYukibaSharedBatch(readings:[String])->SengenYukibaHomaCapture.Batch? {
      guard sengenYukibaAllowsLiveShadow else {return nil}
      return sengenYukibaHomaCapture?.batch(for:readings,
        revision:sengenYukibaReadOnlyRevision,minute:Int(Date().timeIntervalSince1970/60))
    }
    public func sengenYukibaEndHomaCapture() -> SengenYukibaHomaCapture? {
      let capture = sengenYukibaHomaCapture
      sengenYukibaHomaCapture = nil
      guard let capture, sengenYukibaAllowsLiveShadow,
        capture.revision == sengenYukibaReadOnlyRevision,
        capture.minute == Int(Date().timeIntervalSince1970 / 60) else { return nil }
      return capture
    }
    private var sengenYukibaPendingReads = 0
    private var sengenYukibaReadTrackingFailed = false
    // Internal test-only observation; never exposes file contents or paths.
    var sengenYukibaPendingReadCountForTesting: Int { sengenYukibaPendingReads }
    var sengenYukibaReadTrackingFailedForTesting: Bool { sengenYukibaReadTrackingFailed }
    private func sengenYukibaBeginRead() {
      sengenYukibaPendingReads += 1
      sengenYukibaMarkLexiconMutation()
    }
    private func sengenYukibaFinishRead() {
      guard sengenYukibaPendingReads > 0 else {
        sengenYukibaReadTrackingFailed = true
        return
      }
      sengenYukibaPendingReads -= 1
      sengenYukibaMarkLexiconMutation()
    }
    public var sengenYukibaAllowsLiveShadow: Bool {
      // Keep P1 available. A live audit may use only the already-warm
      // minute/revision index when legacy POM is retired, never refresh it.
      let stableMemory = !config.fetchSuggestionsFromPerceptionOverrideModel ||
        (!legacyPOMEnabled && !sengenStorageUnavailable &&
          (config.bypassUserPhrasesData ||
            (rememberedGramGeneration == pomGeneration &&
             rememberedGramMinute == Int(Date().timeIntervalSince1970 / 60))))
      guard !sengenYukibaReadTrackingFailed, sengenYukibaPendingReads == 0,
        factory.trie != nil, !isCHS, !config.isCassetteEnabled, !config.isSCPCEnabled,
        stableMemory,
        !config.isPhraseReplacementEnabled, !config.partialMatchEnabled,
        lxQuerier.mountedGramSuppliers.isEmpty else { return false }
      return true
    }
    #endif


    private func sengenYukibaMarkLexiconMutation() {
      sengenYukibaMutationEpoch &+= 1
      #if SENGEN_YUKIBA_RUNTIME
      sengenYukibaHomaCapture = nil
      #endif
    }


    public internal(set) var inputTokenHashesArray: Set<Int> = []

    /// 本實例是否以非同步方式載入使用者資料。預設取類別層之策略（見 `asyncLoadingUserData`）。
    /// 未經個別指定時，恆反映類別層之策略（`asyncLoadingUserData`）。
    /// 個別指定後即固定於該值：`ensureAssociatesLoaded()` 之暫時關閉亦然。
    public var asyncLoadingUserData: Bool {
      get { asyncLoadingOverride ?? Self.asyncLoadingUserData }
      set { asyncLoadingOverride = newValue }
    }

    public var lxQuerier: LXQuerier { .init(lxFacade: self) }

    public var isCassetteDataLoaded: Bool { factory.cassette.isLoaded }

    public static func setCassetCandidateKeyValidator(_ validator: @Sendable @escaping (String) -> Bool) {
      FactoryDictionary.shared.cassette.candidateKeysValidator = validator
      // R6 source-audit follow-up: static edits affect every facade holding
      // the shared factory, just like the instance setter fixed in R5.
      FactoryDictionary.shared.bumpCassetteGeneration()
    }

    /// 載入磁帶資料至行程級共享之辭典物件（歷史入口）。
    public static func loadCassetteData(path: String) {
      loadCassetteData(
        path: path,
        into: FactoryDictionary.shared,
        useAsyncStrategy: asyncLoadingUserData,
        locator: LXAssembly.userDataLocator
      )
    }

    public static func resetSharedResources(restoreAsyncLoadingStrategy: Bool = true) {
      disconnectFactoryDictionary()
      FactoryDictionary.shared.cassette = LXCassette()
      FactoryDictionary.shared.plainBopomofo = LXPlainBopomofo()
      guard restoreAsyncLoadingStrategy else { return }
      asyncLoadingUserData = !OSUtils.isRunningUnitTests
    }

    /// 清除原廠辭典的所有 QueryBuffer 快取。
    /// 應在適當的時機呼叫，避免舊查詢結果污染新的查詢。
    public static func flushTrieCaches() {
      for trie in FactoryDictionary.shared.allTries { trie.flushCaches() }
    }

    /// 釋放原廠辭典反查索引佔用的記憶體。
    /// 關閉獨立 RevLookup 視窗後可呼叫；下次反查會自動重新建立。
    public static func flushFactoryReverseLookupIndex() {
      for trie in FactoryDictionary.shared.allTries { trie.flushReverseLookupIndex() }
    }

    /// 預先建立原廠辭典反查索引。
    /// 在 RevLookup 視窗顯示時呼叫，使首次查詢無需等待 lazy build。
    public static func preloadFactoryReverseLookupIndex() {
      for trie in FactoryDictionary.shared.allTries { trie.ensureReverseLookupIndex() }
    }

    public func setCassetCandidateKeyValidator(_ validator: @Sendable @escaping (String) -> Bool) {
      factory.cassette.candidateKeysValidator = validator
      // R5: multiple facades can share one FactoryDictionary; bump the
      // SHARED generation, not merely this instance's detached research epoch.
      factory.bumpCassetteGeneration()
    }

    /// 載入磁帶資料至**本實例**所持之辭典物件。
    public func loadCassetteData(path: String) {
      Self.loadCassetteData(
        path: path,
        into: factory,
        useAsyncStrategy: asyncLoadingUserData,
        locator: locator
      )
    }

    // MARK: Shared Resource Lifecycle

    /// 重置**本實例**所持之辭典資源。
    public func resetResources() {
      sengenYukibaMarkLexiconMutation()
      disconnectFactoryDictionary()
      factory.cassette = LXCassette()
      factory.plainBopomofo = LXPlainBopomofo()
    }

    @discardableResult
    public func setOptions(handler: (inout Config) -> ()) -> LXFacade {
      handler(&config)
      return self
    }

    public func syncPrefs() {
      config.isPhraseReplacementEnabled = prefs.phraseReplacementEnabled
      config.isCNSEnabled = prefs.cns11643Enabled
      // Expanded CNS/GBEX is opt-in via the visible rare-character preference.
      // Do not bypass the disabled preference through the old standard-CNS path.
      config.sengenStandardCNSCandidates = false
      config.isSymbolEnabled = prefs.symbolInputEnabled
      config.isSCPCEnabled = prefs.useSCPCTypingMode
      config.isCassetteEnabled = prefs.cassetteEnabled
      config.filterNonCNSReadings = prefs.filterNonCNSReadingsForCHTInput
      config.filterFactoryKanjisOfNonCurrentInputMode = prefs.filterFactoryKanjisOfNonCurrentInputMode
      config.deltaOfCalendarYears = prefs.deltaOfCalendarYears
      config.allowRescoringSingleKanjiCandidates = prefs.allowRescoringSingleKanjiCandidates
      config.alwaysSupplyETenDOSUnigrams = prefs.enforceETenDOSCandidateSequence || prefs.useSCPCTypingMode
      config.fetchSuggestionsFromPerceptionOverrideModel = prefs.fetchSuggestionsFromPerceptionOverrideModel
      config.bypassUserPhrasesData = prefs.userPhrasesDatabaseBypassed
      config.suppressFactoryUnigramsOfKanaSyllables = prefs.suppressFactoryUnigramsOfKanaSyllables
      // 注音文抑制：語意為「**狂打確實生效中**」。四個維度：
      // ① 模式——磁帶與逐字選字（SCPC）下狂打**不生效**（`typingMode` 之定義即如此：
      //    磁帶優先於一切、SCPC 使狂打退回 keyblock 模式）⇒ 該二模式下不得抑制。
      //    （本函式所見之「打字方法」僅及於 vChewingFactory 系；內碼／羅馬數字等
      //    打字方法不看讀音鍵、與本旗標無涉，故無須在此設閘。）
      // ② 當前打字方式所屬那一側——以 `pinyinTypingEnabled` 為依據、而非
      //    `typingMode`／`composer.isPinyinMode`，理由有三：
      //    (a) 打字方式之熱鍵動作即 `pinyinTypingEnabled.toggle()` 後接
      //        `ensureKeyboardParser()`（`IMEMenuSputnik` 之選單項）⇒ 本偏好即
      //        「使用者所宣告之打字方式」之真源，而注拼槽之鍵盤家族係由其**導出**；
      //    (b) 兩顆鍵盤排列槽（`keyboardParser4Pinyin`／`4Zhuyin`）不受該熱鍵影響；
      //    (c) 本函式於**每一次分診之頂端**被呼叫（`InputHandler_TriageInput.swift`）
      //        ⇒ 熱鍵之效果必然在下一拍按鍵被處理之前反映進來。
      // ③ 該側之狂打開關。兩側各自獨立判斷 ⇒ 非狂打側之開關不影響此處。
      // ④ **注音側之中英混合輸入回退**（P265 立、P273 撤）：P265–P272 期間回退啟用即令
      //    注音狂打不生效（`typingMode` 之注音臂如此判定）⇒ 本旗標同步為假。**P273 起該
      //    否決撤除**：兩者並存時混打緩衝區即狂打之讀音素材（copilot 候選窗據以顯示），
      //    故「狂打確實生效中」為真 ⇒ 注音文照常抑制（否則 copilot 窗會被注音文條目灌滿）。
      //    **本維度必須與 `typingMode` 逐字同步**：本判斷即「狂打確實生效中」之就地複製品
      //    （§8.8），漏一維即出現「模式非狂打、抑制卻仍開」之第五態——違反 P257 之四態裁定。
      // 故本判斷無須改由 Handler 以 `typingMode` 推入（§8.8；模式閘已在此就地補齊）。
      let furiousModeInEffect = !prefs.cassetteEnabled && !prefs.useSCPCTypingMode
      let furiousSideEnabled = prefs.pinyinTypingEnabled
        ? prefs.furiousTypingEnabled4Pinyin
        : prefs.furiousTypingEnabled4Zhuyin
      config.shouldSuppressFactoryZhuyinwenData = furiousModeInEffect && furiousSideEnabled
    }

    /// Checks the loaded personal lexicon without consulting factory or imported words.
    public func containsSengenUserPhrase(_ pair: (keyArray: [String], value: String)) -> Bool {
      guard !pair.value.isEmpty, !pair.keyArray.isEmpty else { return false }
      guard !config.bypassUserPhrasesData else { return false }
      let userGrams = lxUserPhrases.unigramsFor(
        key: pair.keyArray.joined(separator: "-"),
        keyArray: pair.keyArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: false
      )
      return userGrams.contains { $0.current == pair.value }
    }

    /// 判斷該「詞值＋讀音」配對是否為**控頻覆寫**之對象（使用辭典與原廠辭典同值同音）。
    ///
    /// 供狂拼 α 之自動套用把關：控頻係使用者為「候選陳列排序」所設之權重偏好，不足以作為
    /// 「輸入明確」之證據——否則一經控頻之詞即會在鍵入其簡拼時被靜默套用、連候選窗都不出現
    /// （實錄見 P266）。使用者**專有**之詞（原廠無此配對）不受此限，其自動套用語義照舊。
    public func isFrequencyControlledPair(_ pair: (keyArray: [String], value: String)) -> Bool {
      guard containsSengenUserPhrase(pair) else { return false }
      let entryType: VanguardTrie.Trie.EntryType = isCHS ? .chs : .cht
      let factoryGrams = factoryChoppedUnigramsFor(
        keyArray: pair.keyArray, entryType: entryType, partiallyMatch: false
      )
      return factoryGrams.contains(where: { $0.current == pair.value })
    }

    /// 清除 InputToken HashMap。
    /// 注意：此 HashMap 僅記錄由 InputToken（以 "MACRO@" 開頭的特殊標記）生成的 Unigram。
    public func purgeInputTokenHashMap() {
      inputTokenHashesArray.removeAll()
    }

    /// 清除所有使用者來源的資料（片語、濾除表、符號、關聯詞、置換表、LRU 快取、InputToken 雜湊）。
    /// 不影響原廠辭典（factoryTrie）與漸退記憶模組（lxPerceptor）。
    /// 在切換使用者片語辭典目錄時必須呼叫此方法，以確保舊目錄的資料不會殘留。
    public func purgeUserData() {
      lxUserPhrases.clear()
      lxFiltered.clear()
      lxUserSymbols.clear()
      associatesReadGeneration &+= 1
      lxAssociates.clear()
      lxReplacements.clear()
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()
      inputTokenHashesArray.removeAll(keepingCapacity: true)
    }

    public func loadUserPhrasesData(path: String, filterPath: String?, async: Bool? = nil) {
      let shouldAsync = async ?? asyncLoadingUserData

      // 舊資料的清除時機：同步載入者逕行清除；非同步載入者延後——成功時由 `replaceData` 全量取代
      // （臨時資料亦於該處一併清除），失敗時由失敗回呼清除。
      // 之所以不在非同步路徑的此處逕行清除：那會造出「舊資料已清空、新資料尚未讀入」的空窗期，
      // 而就地加詞的組字器熱重載（見 `InputHandler.updateUnigramData()`）若落入該空窗期，
      // 就會把組字器重建成既沒有使用者詞語、也沒有臨時資料的狀態——就地加詞於是無從立即生效。
      // 另：只清除「本次將重新載入」的資料來源：`filterPath` 為 nil 時不得動 `lxFiltered`。
      if !shouldAsync {
        lxUserPhrases.clear()
        if filterPath != nil { lxFiltered.clear() }
      }
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()

      func loadMain() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxUserPhrases.open(path)
          vCLMLog("lxUserPhrases: \(lxUserPhrases.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxUserPhrases: File access failure: \(path)")
        }
      }
      if !shouldAsync {
        loadMain()
      } else {
        #if SENGEN_YUKIBA_RUNTIME
        sengenYukibaBeginRead()
        #endif
        LXAssembly.readFileContentAsync(
          path: path,
          shouldConsolidate: lxUserPhrases.allowConsolidation,
          completion: { [weak self] content in
            guard let self else { return }
            #if SENGEN_YUKIBA_RUNTIME
            defer { self.sengenYukibaFinishRead() }
            #endif
            LXAssembly.withFileHandleQueueSync {
              self.lxUserPhrases.replaceData(textData: content)
            }
            self.lxUserPhrases.filePath = path
            // 新資料已就位：即時令查詢快取失效，避免空窗期內產生的條目殘留。
            self.unigramLRUCache.removeAll(keepingCapacity: true)
            self.sengenYukibaMarkLexiconMutation()
            vCLMLog("lxUserPhrases: \(self.lxUserPhrases.count) entries of data loaded from: \(path)")
          },
          onFailure: { [weak self] in
            #if SENGEN_YUKIBA_RUNTIME
            defer { self?.sengenYukibaFinishRead() }
            #endif
            // 與同步路徑同語義：新檔案不可讀時，不保留舊資料。
            self?.lxUserPhrases.clear()
            self?.unigramLRUCache.removeAll(keepingCapacity: true)
            self?.sengenYukibaMarkLexiconMutation()
          }
        )
      }
      guard let filterPath = filterPath else { return }
      func loadFilter() {
        if locator.exists(at: URL(fileURLWithPath: filterPath)) {
          lxFiltered.open(filterPath)
          vCLMLog("lxFiltered: \(lxFiltered.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxFiltered: File access failure: \(path)")
        }
      }
      if !shouldAsync {
        loadFilter()
      } else {
        #if SENGEN_YUKIBA_RUNTIME
        sengenYukibaBeginRead()
        #endif
        LXAssembly.readFileContentAsync(
          path: filterPath,
          shouldConsolidate: lxFiltered.allowConsolidation,
          completion: { [weak self] content in
            guard let self else { return }
            #if SENGEN_YUKIBA_RUNTIME
            defer { self.sengenYukibaFinishRead() }
            #endif
            LXAssembly.withFileHandleQueueSync {
              self.lxFiltered.replaceData(textData: content)
            }
            self.lxFiltered.filePath = filterPath
            // 新資料已就位：即時令查詢快取失效，避免空窗期內產生的條目殘留。
            self.unigramLRUCache.removeAll(keepingCapacity: true)
            self.sengenYukibaMarkLexiconMutation()
            vCLMLog("lxFiltered: \(self.lxFiltered.count) entries of data loaded from: \(filterPath)")
          },
          onFailure: { [weak self] in
            #if SENGEN_YUKIBA_RUNTIME
            defer { self?.sengenYukibaFinishRead() }
            #endif
            self?.lxFiltered.clear()
            self?.unigramLRUCache.removeAll(keepingCapacity: true)
            self?.sengenYukibaMarkLexiconMutation()
          }
        )
      }
    }

    /// 這個函式不用 GCD。
    public func reloadUserFilterDirectly(path: String) {
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxFiltered.clear()
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()

      if locator.exists(at: URL(fileURLWithPath: path)) {
        lxFiltered.open(path)
        vCLMLog("lxFiltered: \(lxFiltered.count) entries of data loaded from: \(path)")
      } else {
        vCLMLog("lxFiltered: File access failure: \(path)")
      }
    }

    public func loadUserSymbolData(path: String) {
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxUserSymbols.clear()
      // LRU cache 必須在符號資料變更時失效，否則後續查詢會返回過時結果。
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()

      func load() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxUserSymbols.open(path)
          vCLMLog("lxUserSymbol: \(lxUserSymbols.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxUserSymbol: File access failure: \(path)")
        }
      }
      if !asyncLoadingUserData {
        load()
      } else {
        #if SENGEN_YUKIBA_RUNTIME
        sengenYukibaBeginRead()
        #endif
        LXAssembly.readFileContentAsync(
          path: path, shouldConsolidate: lxUserSymbols.allowConsolidation,
          completion: { [weak self] content in
          guard let self else { return }
          #if SENGEN_YUKIBA_RUNTIME
          defer { self.sengenYukibaFinishRead() }
          #endif
          LXAssembly.withFileHandleQueueSync {
            self.lxUserSymbols.replaceData(textData: content)
          }
          self.unigramLRUCache.removeAll(keepingCapacity: true)
          self.sengenYukibaMarkLexiconMutation()
          self.lxUserSymbols.filePath = path
          vCLMLog("lxUserSymbol: \(self.lxUserSymbols.count) entries of data loaded from: \(path)")
          },
          onFailure: { [weak self] in
            #if SENGEN_YUKIBA_RUNTIME
            self?.sengenYukibaFinishRead()
            #endif
          }
        )
      }
    }

    public func loadUserAssociatesData(path: String) {
      sengenYukibaMarkLexiconMutation()
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxAssociates.clear()

      func load() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxAssociates.open(path)
          vCLMLog("lxAssociates: \(lxAssociates.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxAssociates: File access failure: \(path)")
        }
      }
      if !asyncLoadingUserData {
        associatesReadGeneration &+= 1
        load()
      } else {
        loadUserAssociatesDataAsync(path: path)
      }
    }

    /// 非同步讀取關聯詞語資料（懶載入路徑）。
    public func loadUserAssociatesDataAsync(path: String) {
      associatesReadGeneration &+= 1
      let generation = associatesReadGeneration
      sengenYukibaMarkLexiconMutation()
      // LXAssociates.open() 一律 consolidate。
      #if SENGEN_YUKIBA_RUNTIME
      sengenYukibaBeginRead()
      #endif
      LXAssembly.readFileContentAsync(
        path: path, shouldConsolidate: true,
        completion: { [weak self] content in
        guard let self else { return }
        #if SENGEN_YUKIBA_RUNTIME
        defer { self.sengenYukibaFinishRead() }
        #endif
        // Finish tracking even if a newer load, purge, or edit superseded this callback.
        guard self.associatesReadGeneration == generation else { return }
        LXAssembly.withFileHandleQueueSync {
          self.lxAssociates.replaceData(textData: content)
        }
        self.lxAssociates.filePath = path
        self.sengenYukibaMarkLexiconMutation()
        vCLMLog("lxAssociates: \(self.lxAssociates.count) entries of data loaded from: \(path)")
        },
        onFailure: { [weak self] in
          #if SENGEN_YUKIBA_RUNTIME
          self?.sengenYukibaFinishRead()
          #endif
        }
      )
    }

    public func loadReplacementsData(path: String) {
      sengenYukibaMarkLexiconMutation()
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxReplacements.clear()

      func load() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxReplacements.open(path)
          vCLMLog("lxReplacements: \(lxReplacements.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxReplacements: File access failure: \(path)")
        }
      }
      if !asyncLoadingUserData {
        load()
      } else {
        // LXReplacements.open() 一律 consolidate，故 shouldConsolidate: true。
        #if SENGEN_YUKIBA_RUNTIME
        sengenYukibaBeginRead()
        #endif
        LXAssembly.readFileContentAsync(
          path: path, shouldConsolidate: true,
          completion: { [weak self] content in
          guard let self else { return }
          #if SENGEN_YUKIBA_RUNTIME
          defer { self.sengenYukibaFinishRead() }
          #endif
          LXAssembly.withFileHandleQueueSync {
            self.lxReplacements.replaceData(textData: content)
          }
          self.lxReplacements.filePath = path
          self.sengenYukibaMarkLexiconMutation()
          vCLMLog("lxReplacements: \(self.lxReplacements.count) entries of data loaded from: \(path)")
          },
          onFailure: { [weak self] in
            #if SENGEN_YUKIBA_RUNTIME
            self?.sengenYukibaFinishRead()
            #endif
          }
        )
      }
    }

    /// 插入臨時資料。
    /// - Parameters:
    ///   - key: 索引鍵陣列。
    ///   - unigram: 要插入的單元圖。
    ///   - isFiltering: 是否有在過濾內容。
    public func insertTemporaryData(
      unigram: SengenComposition.Gram,
      isFiltering: Bool
    ) {
      let keyChain = unigram.keyArray.joined(separator: "-")
      _ =
        isFiltering
          ? lxFiltered.temporaryMap[keyChain, default: []].append(unigram)
          : lxUserPhrases.temporaryMap[keyChain, default: []].append(unigram)
      // LRU cache 必須在暫時資料變更時失效，否則後續查詢會返回過時結果。
      // 逕行全量失效：查詢快取除 `keyChain\tPM0`／`PM1` 兩種變體之外，
      // 替代讀音路徑另有以完整鍵陣列雜湊值定址的條目（`ALT\t…`），無法以 keyChain 枚舉；
      // 臨時資料變更屬人肉操作頻率，全面作廢的代價可忽略。
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()
    }

    /// 該函式主要供單元測試所用。
    public func clearTemporaryData(isFiltering: Bool) {
      _ = isFiltering ? lxFiltered.clear() : lxUserPhrases.clear()
      // LRU cache 必須在暫時資料變更時失效，否則後續查詢會返回過時結果。
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()
    }

    /// 自當前記憶體取得指定使用者子語言模組內的原始資料體。
    /// - Parameters:
    ///   - targetType: 操作對象。
    public func retrieveData(from targetType: ReplaceableUserDataType) -> String {
      switch targetType {
      case .thePhrases: return lxUserPhrases.strData
      case .theFilter: return lxFiltered.strData
      case .theReplacements: return lxReplacements.strData
      case .theAssociates: return lxAssociates.strData
      case .theSymbols: return lxUserSymbols.strData
      }
    }

    /// 熱置換指定使用者子語言模組內的資料，且會在熱置換之後存檔。
    /// - Parameters:
    ///   - rawStrData: 新的資料。
    ///   - targetType: 操作對象。
    public func replaceData(
      textData rawStrData: String,
      for targetType: ReplaceableUserDataType,
      save: Bool = true
    ) {
      var rawText = rawStrData
      LXConsolidator.consolidate(text: &rawText, pragma: true)
      switch targetType {
      case .theAssociates:
        associatesReadGeneration &+= 1
        lxAssociates.replaceData(textData: rawText)
        if save { lxAssociates.saveData() }
      case .theFilter:
        lxFiltered.replaceData(textData: rawText)
        if save { lxFiltered.saveData() }
      case .theReplacements:
        lxReplacements.replaceData(textData: rawText)
        if save { lxReplacements.saveData() }
      case .thePhrases:
        lxUserPhrases.replaceData(textData: rawText)
        if save { lxUserPhrases.saveData() }
      case .theSymbols:
        lxUserSymbols.replaceData(textData: rawText)
        if save { lxUserSymbols.saveData() }
      }
      // LRU cache 必須在熱置換之後失效，否則後續查詢會返回置換前的結果。
      // 逕行全量失效：五個目標之中僅 `.thePhrases` 與 `.theSymbols` 會餵入 `unigramsFor`，
      // 但逐項列舉一旦日後新增目標即會漏掉，且熱置換屬人肉操作頻率、全量作廢的代價可忽略。
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()
    }

    // MARK: Internal

    /// 介紹一下幾個通用的語言模組型別：
    /// ----------------------
    /// LXCoreEX 是全功能通用型的模組，每一筆辭典記錄以 key 為注音、以 [Unigram] 陣列作為記錄內容。
    /// 比較適合那種每筆記錄都有不同的權重數值的語言模組，雖然也可以強制施加權重數值就是了。
    /// LXCoreEX 的辭典陣列不承載 Unigram 本體、而是承載索引範圍，這樣可以節約記憶體。
    /// 一個 LXCoreEX 就可以滿足唯音幾乎所有語言模組副本的需求，當然也有這兩個例外：
    /// LXReplacements 與 LXAssociates 分別擔當語彙置換表資料與使用者關聯詞語的資料承載工作。
    /// 但是，LXCoreEX 對 2010-2013 年等舊 mac 機種而言，讀取速度異常緩慢。
    /// 於是 LXCoreJSON 就出場了，專門用來讀取原廠的 JSON 格式的辭典。

    // MARK: 舊制靜態入口（轉發至 `FactoryDictionary.shared`）

    /// 歷史遺留之靜態入口：一律落在 `FactoryDictionary.shared`。
    /// 新碼請改走逐實例之 `factory`，否則「換一份辭典」仍會波及所有實例。
    static var lxCassette: LXCassette {
      get { FactoryDictionary.shared.cassette }
      set { FactoryDictionary.shared.cassette = newValue }
    }

    static var lxPlainBopomofo: LXPlainBopomofo {
      get { FactoryDictionary.shared.plainBopomofo }
      set { FactoryDictionary.shared.plainBopomofo = newValue }
    }

    static var factoryGeneration: Int { FactoryDictionary.shared.dictionaryGeneration }

    static var cassetteGeneration: Int { FactoryDictionary.shared.cassetteGeneration }

    static var factoryTrie: VanguardTrie.TextMapTrie? {
      get { FactoryDictionary.shared.trie }
      set { FactoryDictionary.shared.trie = newValue }
    }

    /// 漸退記憶（POM）之世代計數器：影響 `unigramsFor` 快取之有效性。
    /// POM 係逐實例之資源，故計數器亦逐實例（舊制為全域，任何一份實例動了記憶，
    /// 其他實例之快取亦一併作廢——無害、但屬無謂）。
    var pomGeneration: Int = 0
    var sengenActiveCommitID:UUID?
    var lastRememberedCleanup: Double = 0
    var lastPendingMemoryCleanup: Double = 0
    var rememberedGramGeneration = -1
    var rememberedGramMinute = -1
    var rememberedGramIndex: [String: [SengenComposition.Gram]] = [:]

    // 聲明使用者語言模組。
    // 使用者語言模組使用多執行緒的話，可能會導致一些問題。有時間再仔細排查看看。
    var lxUserPhrases = LXCoreEX(
      reverse: true,
      consolidate: true,
      defaultScore: { _ in
        0
      },
      forceDefaultScore: false
    )
    var lxFiltered = LXCoreEX(
      reverse: true,
      consolidate: true,
      defaultScore: { _ in 0 },
      forceDefaultScore: true
    )
    var lxUserSymbols = LXCoreEX(
      reverse: true,
      consolidate: true,
      defaultScore: { _ in -12.0 },
      forceDefaultScore: true
    )
    var lxReplacements = LXReplacements()
    var lxAssociates = LXAssociates()
    // Scoped to this facade and this store, not every lexicon mutation.
    private var associatesReadGeneration: UInt64 = 0

    /// 額外掛載的語言模組來源中樞（多來源掛載）。
    /// 預設為空，故對既有行為零影響；宿主可經由 `mountGramSupplier(_:)` 追加來源。
    let gramSupplyHub = LXGramSupplyHub()

    /// 漸退記憶模組。全體已回歸 MainActor，故直接以 stored property 承載。
    var lxPerceptor: LXPerceptor
    var separateSengenPerceptor: LXPerceptor?
    var sengenStorageUnavailable = false
    public let legacyPOMEnabled = false
    var pomStorageURL: URL?

    /// 針對虛擬空白鍵就地合成單元圖；給定的索引鍵陣列不是虛擬空白鍵時回傳 `nil`。
    ///
    /// 合成的單元圖不進入 LRU 快取、亦不走濾除表等後處理步驟：它與
    /// `flatKeyArray == [" "]` 的既有特例同屬「由程式直接指定輸出值」的情形。
    static func virtualSpaceGram(forKeyArray keyArray: [String]) -> SengenComposition.Gram? {
      guard keyArray.count == 1, let theKey = keyArray.first,
            let virtualSpaceKey = LXAssembly.VirtualSpaceKey(rawValue: theKey)
      else { return nil }
      return .init(keyArray: keyArray, value: virtualSpaceKey.charValue)
    }

    // Only accept one literal from the shortcut alphabet, never arbitrary readings.
    private static func shortcutLiteral(_ key: String) -> String? {
      let prefix = "_sengen_literal_"
      guard key.hasPrefix(prefix), let last = key.last,
            "abcdefghijklmnopqrstuvwxyz0123456789０１２３４５６７８９│".contains(last),
            key == prefix + String(last) else { return nil }
      return String(last)
    }

    // MARK: - 核心函式（對外）

    func hasAssociatedPhrasesFor(pair: SengenComposition.CandidatePair) -> Bool {
      !associatedPhrasesFor(pair: pair).isEmpty
    }

    func associatedPhrasesFor(pair: SengenComposition.CandidatePair) -> [String] {
      lxAssociates.valuesFor(pair: pair).filter(sengenCandidateSurfaceFilter())
    }

    func queryReplacementValue(key: String) -> String? {
      let result = lxReplacements.valuesFor(key: key)
      return result.isEmpty ? nil : result
    }

    func isPairFiltered(pair: SengenComposition.CandidatePair) -> Bool {
      lxFiltered
        .unigramsFor(key: pair.joinedKey(), keyArray: pair.keyArray)
        .map(\.current)
        .contains(pair.value)
    }

    /// 根據給定的索引鍵來確認各個資料庫陣列內是否存在對應的資料。
    /// - Parameter key: 索引鍵陣列。
    /// - Returns: 是否在庫。
    func hasUnigramsFor(keyArray: [String]) -> Bool {
      let keyChain = keyArray.joined(separator: "-")
      // 因為涉及到對濾除清單的檢查，所以這裡必須走一遍 .unigramsFor()。
      // 以 2010 年的電腦效能作為基準參考來看的話，這方面的效能壓力可以忽略不計。
      return keyChain == " " || (!unigramsFor(keyArray: keyArray).isEmpty && !keyChain.isEmpty)
    }

    /// 輕量版 `hasUnigramsFor`，專供 SengenComposition.Assembler 與 LibVanguard 層快速判定讀音是否存在。
    ///
    /// 與完整版 `hasUnigramsFor` 的差異：
    /// - 跳過濾除表、語彙置換、InputToken 展開、DateTime、倚天排序等「後處理」步驟。
    /// - user phrases / symbols / cassette 僅做 `hasUnigramsFor(key:)` hash lookup。
    ///
    /// 語義保證：若 `hasUnigramsForFast` 回傳 `false`，則 `hasUnigramsFor` / `unigramsFor` 必定也回傳空陣列；
    /// 若回傳 `true`，則 `unigramsFor` 至少會有一筆結果（可能在後處理階段被濾除，但 availability 意義上「存在」）。
    // One shared score policy for ordinary built-in singleton candidates.
    // Apply before provenance snapshots, never to personal/symbolic/multiword
    // or explicit user-dictionary entries. Query keys must be exact readings.
    private func sengenReadingRankEnabled(partiallyMatch: Bool) -> Bool {
      #if SENGEN_T1_R6_ASSETS
      return !isCHS && !config.isCassetteEnabled && !config.isSCPCEnabled && !partiallyMatch
      #else
      return false
      #endif
    }

    private func sengenReadingBaselines(_ grams: [SengenComposition.Gram],
      partiallyMatch: Bool) -> [String: Double] {
      guard sengenReadingRankEnabled(partiallyMatch: partiallyMatch) else { return [:] }
      var result = [String: Double]()
      for gram in grams where gram.isUnigram && gram.keyArray.count == 1 && gram.current.count == 1 && gram.probability.isFinite {
        guard let glyph = gram.current.first, let reading = gram.keyArray.first, !reading.hasPrefix("_") else { continue }
        let evidence = factory.readingSupport.evidence(glyph: glyph, reading: reading)
        guard evidence.attested else { continue }
        result[reading] = max(result[reading] ?? -.infinity, gram.probability + evidence.adjustment)
      }
      return result
    }

    private func sengenRankBuiltIn(_ gram: SengenComposition.Gram,
      baselines: [String: Double], partiallyMatch: Bool) -> SengenComposition.Gram {
      guard sengenReadingRankEnabled(partiallyMatch: partiallyMatch), gram.isUnigram,
        gram.keyArray.count == 1, gram.current.count == 1, gram.probability.isFinite,
        let glyph = gram.current.first, let reading = gram.keyArray.first, !reading.hasPrefix("_") else { return gram }
      let evidence = factory.readingSupport.evidence(glyph: glyph, reading: reading)
      var score = gram.probability + evidence.adjustment
      if evidence.unbacked, let baseline = baselines[reading] {
        // A high overall glyph frequency cannot make its unsupported reading
        // the first ordinary candidate when a supported reading exists.
        score = min(score, baseline - 4)
      }
      score = Self.sengenHanSingletonScore(readings: gram.keyArray, surface: gram.current,
        score: score, baseline: baselines[reading])
      guard score != gram.probability else { return gram }
      return .init(keyArray: gram.keyArray, current: gram.current, previous: gram.previous,
        anterior: gram.anterior, probability: score, backoff: gram.backoff, id: gram.id)
    }

    // Exact singleton policy, before personal sources. Multi-glyph grams are unchanged.
    static func sengenHanSingletonScore(readings: [String], surface: String,
      score: Double, baseline: Double?) -> Double {
      guard readings == ["ㄏㄢˋ"], score.isFinite else { return score }
      let anchor = baseline ?? -5
      switch surface {
      case "和": return max(score + 4, anchor + 2)
      case "漢": return min(score - 4, anchor - 4)
      case "汗": return min(score, anchor - 2)
      default: return score
      }
    }

    private func sengenExcludedBuiltIn(_ gram: SengenComposition.Gram) -> Bool {
      !isCHS && ChihaneBuiltInSupply.excludes(gram)
    }

    // Native candidates formerly appended only in the window by the ETen
    // compatibility path must exist in the same exact-reading lattice.
    // Admit only absent legal Han entries, after existing lexical scores.
    private func r6ETenFallback(readings: [String], existing: [SengenComposition.Gram]) -> [SengenComposition.Gram] {
      #if SENGEN_T1_R6_ASSETS
      guard !isCHS, !config.isCassetteEnabled, !config.isSCPCEnabled,
            !config.alwaysSupplyETenDOSUnigrams, readings.count == 1,
            let reading = readings.first, !reading.isEmpty, !reading.hasPrefix("_") else { return [] }
      return ChihaneBuiltInSupply.nativeETenFallback(readings: readings,
        values: factory.plainBopomofo.valuesFor(key: reading, isCHS: false), existing: existing)
      #else
      return []
      #endif
    }

    func hasUnigramsForFast(keyArray: [String]) -> Bool {
      let keyChain = keyArray.joined(separator: "-")
      guard keyChain != " ", !keyChain.isEmpty else { return keyChain == " " }
      let noEmptyKey = !keyArray.isEmpty && keyArray.allSatisfy { !$0.isEmpty }
      guard noEmptyKey else { return false }

      // 虛擬空白鍵（`_SPACE_HW` / `_SPACE_FW`）的單元圖由本層就地合成，辭典內查無此鍵，
      // 故在此直接承認其存在——否則 SengenComposition.Assembler.insertKey() 會以 givenKeyHasNoResults 落空。
      if LXAssembly.VirtualSpaceKey(rawValue: keyChain) != nil { return true }

      if !isCHS, keyArray.count == 1,
         keyChain == "_sengen_ellipsis" || Self.shortcutLiteral(keyChain) != nil { return true }

      if !isCHS && !config.isCassetteEnabled,
         ChihaneBuiltInSupply.hasEntry(readings: keyArray) { return true }
      if !isCHS && !config.isCassetteEnabled && !config.bypassUserPhrasesData,
         SengenProfileLexicon.hasEntry(readings: keyArray) { return true }

      if !rememberedCandidateGrams(readings: keyArray).isEmpty { return true }

      // MARK: 原廠辭典快速檢查

      if !config.isCassetteEnabled
        || (config.isCassetteEnabled && (keyArray.first?.hasPrefix("_") ?? false)) {
        // lxPlainBopomofo 包含所有合法 BPMF 讀音，此檢查與 alwaysSupplyETenDOSUnigrams 無關：
        // 該旗標控制的是候選字排序，而非讀音有效性。
        if keyArray.count == 1,
           let firstKey = keyArray.first,
           factory.plainBopomofo.hasValuesFor(key: firstKey) {
          return true
        }

        if hasFactoryCoreUnigramsFor(keyArray: keyArray) { return true }

        // nonKanji: 若啟用假名抑制，須走完整查詢以正確過濾
        if config.suppressFactoryUnigramsOfKanaSyllables {
          if !factoryUnigramsFor(key: keyChain, keyArray: keyArray, entryType: .nonKanji).isEmpty {
            return true
          }
        } else if hasFactoryUnigramsFor(keyArray: keyArray, entryType: .nonKanji) {
          return true
        }

        if keyChain.hasPrefix("_"), keyChain.count > 1,
           hasFactoryChoppedUnigramsFor(keyArray: keyArray, entryType: .letterPunctuations) {
          return true
        }

        if admittedRareFactoryTypes(readingCount: keyArray.count).contains(where: {
          hasFactoryChoppedUnigramsFor(keyArray: keyArray, entryType: $0)
        }) { return true }

        if !config.bypassUserPhrasesData, config.isSymbolEnabled,
           !config.isCassetteEnabled,
           hasFactoryChoppedUnigramsFor(keyArray: keyArray, entryType: .symbolPhrases) {
          return true
        }

        // 額外掛載的語言模組來源（多來源掛載）：預設為空，故對既有行為零影響。
        if mountedSuppliersHasGrams(keyArray: keyArray, partiallyMatch: config.partialMatchEnabled) {
          return true
        }
      }

      // MARK: User data / cassette 檢查

      if !config.bypassUserPhrasesData {
        if lxUserPhrases.hasUnigramsFor(key: keyChain) { return true }
        if config.isSymbolEnabled, lxUserSymbols.hasUnigramsFor(key: keyChain) { return true }
      }
      if config.isCassetteEnabled, factory.cassette.hasUnigramsFor(key: keyChain) { return true }

      // NumPad keys are dynamically generated by supplyNumPadUnigrams.
      if keyChain.hasPrefix("_NumPad_"), config.numPadFWHWStatus != nil { return true }

      return false
    }

    /// 根據給定的索引鍵和資料值，確認是否有該具體的資料值在庫。
    /// - Parameters:
    ///   - keyArray: 索引鍵陣列。
    ///   - value: 資料值。
    ///   - factoryDictionaryOnly: 是否僅自原廠辭典確認在庫。
    /// - Returns: 是否在庫。
    func hasKeyValuePairFor(
      keyArray: [String],
      value: String,
      factoryDictionaryOnly: Bool = false
    )
      -> Bool {
      factoryDictionaryOnly
        ? factoryCoreUnigramsFor(
          key: keyArray.joined(separator: "-"),
          keyArray: keyArray
        )
        .map(\.current)
        .contains(value)
        : unigramsFor(keyArray: keyArray).map(\.current).contains(value)
    }

    /// 根據給定的索引鍵，確認有多少筆資料值在庫。
    /// - Parameters:
    ///   - keyArray: 索引鍵陣列。
    ///   - factoryDictionaryOnly: 是否僅統計原廠辭典。
    /// - Returns: 是否在庫。
    func countKeyValuePairs(keyArray: [String], factoryDictionaryOnly: Bool = false) -> Int {
      factoryDictionaryOnly
        ? factoryCoreUnigramsFor(key: keyArray.joined(separator: "-"), keyArray: keyArray).count
        : unigramsFor(keyArray: keyArray).count
    }

    /// 給定讀音索引鍵陣列，讓 LXFacade 給出對應的經過處理的單元圖陣列。
    /// - Parameter keyArray: 給定的讀音索引鍵陣列（相容舊版 [String] 介面）。
    /// - Returns: 對應的經過處理的單元圖陣列。
    func unigramsFor(keyArray: [String], partiallyMatch: Bool = false) -> [SengenComposition.Gram] {
      unigramsFor(keyArray: keyArray.map { SengenComposition.PossibleKey.singleKey($0) }, partiallyMatch: partiallyMatch)
    }

    /// 給定讀音索引鍵陣列，讓 LXFacade 給出對應的經過處理的單元圖陣列。
    /// - Parameters:
    ///   - keyArray: 給定的讀音索引鍵陣列。
    ///   - partiallyMatch: 是否對使用者片語啟用前綴部分匹配。
    /// - Returns: 對應的經過處理的單元圖陣列。
    func unigramsFor(keyArray: [SengenComposition.PossibleKey], partiallyMatch: Bool) -> [SengenComposition.Gram] {
      unigramsFor(keyArray: keyArray, partiallyMatch: partiallyMatch, sengenAudit: nil)
    }

    func unigramsFor(keyArray: [SengenComposition.PossibleKey], partiallyMatch: Bool,
                     sengenAudit: ((SengenYukibaSourceTrace) -> Void)?,
                     sengenLiveAudit: Bool = false,
                     sengenHomaSupplier: Bool = false) -> [SengenComposition.Gram] {
      let hasAlternatives = keyArray.contains { $0.count > 1 }

      if hasAlternatives {
        return unigramsForWithAlternatives(keyArray: keyArray, partiallyMatch: partiallyMatch)
      }

      // Fast path: single key per position — use existing logic unchanged
      let flatKeyArray = keyArray.map(\.first)
      let keyChain = flatKeyArray.joined(separator: "-")
      if !isCHS, flatKeyArray.count == 1, let literal = Self.shortcutLiteral(keyChain) {
        return [.init(keyArray: flatKeyArray, value: literal)]
      }
      if !isCHS && flatKeyArray == ["_sengen_ellipsis"] {
        return ["⋯⋯", "……", "…"].enumerated().map { index, value in
          .init(keyArray: flatKeyArray, value: value, score: -Double(index))
        }
      }
      let cacheKey = UnigramCacheKey.single(readings: flatKeyArray, partiallyMatch: partiallyMatch)
      let noEmptyKey = !flatKeyArray.isEmpty && flatKeyArray.allSatisfy { !$0.isEmpty }
      guard noEmptyKey else { return [] }
      /// 給空白鍵指定輸出值。
      let asciiSpace = " "
      if flatKeyArray == [asciiSpace] { return [.init(keyArray: flatKeyArray, value: asciiSpace)] }
      /// 給虛擬空白鍵指定輸出值：`_SPACE_HW` ⇒ 半形空白、`_SPACE_FW` ⇒ 全形空白。
      if let virtualSpaceGram = Self.virtualSpaceGram(forKeyArray: flatKeyArray) {
        return [virtualSpaceGram]
      }
      // 檢查 LRU 快取
      let fingerprint = currentGramCacheFingerprint
      if sengenAudit == nil, fingerprint != unigramCacheFingerprint {
        unigramLRUCache.removeAll(keepingCapacity: true)
        unigramCacheFingerprint = fingerprint
      }
      if sengenAudit == nil, let cached = unigramLRUCache[cacheKey] {
        return cached
      }
      // The ordinary LRU fast path and special/alternative keys allocate no
      // research trace. Only an actual eligible miss can add provenance work.
      #if SENGEN_YUKIBA_RUNTIME
      let capture = sengenHomaSupplier && sengenAudit == nil && !partiallyMatch &&
        (1...6).contains(flatKeyArray.count) && sengenYukibaHomaCapture?.canCaptureMore == true
      #else
      let capture = false
      #endif
      var audit = sengenAudit != nil || capture ? SengenYukibaSourceTrace() : nil
      // `config.bypassUserPhrasesData` 啟用時，除了 Associated Phrases 以外的資料全部忽略。
      /// 準備不同的語言模組容器，開始逐漸往容器陣列內塞入資料。
      var rawAllUnigrams: [SengenComposition.Gram] = []
      rawAllUnigrams.reserveCapacity(Swift.max(16, flatKeyArray.count * 8))
      var factoryCoreUnigramsResult: [SengenComposition.Gram] = []
      var readingRankBaselines = [String: Double]()

      if !config.isCassetteEnabled
        || config.isCassetteEnabled && (flatKeyArray.first?.hasPrefix("_") ?? false) {
        // 先給出 NumPad 的結果。
        rawAllUnigrams += supplyNumPadUnigrams(key: keyChain, keyArray: flatKeyArray)
        // 注音文資料等雜項資料。LXMisc 與 LXCore 的 score 在 (-10.0, 0.0) 這個區間內。
        rawAllUnigrams += factoryUnigramsFor(
          key: keyChain,
          keyArray: flatKeyArray,
          entryType: .zhuyinwen
        )
        // nonKanji 內容（假名、鴨蛋零等）對應普通讀音。
        rawAllUnigrams += factoryUnigramsFor(
          key: keyChain,
          keyArray: flatKeyArray,
          entryType: .nonKanji
        )
        // `_` 開頭的特殊 key（標點、半形標點、特殊符號）存放在 MISC 欄位。
        if keyChain.hasPrefix("_"), keyChain.count > 1 {
          rawAllUnigrams += factoryUnigramsFor(
            key: keyChain,
            keyArray: flatKeyArray,
            entryType: .letterPunctuations
          )
        }
        // 原廠核心辭典內容。
        factoryCoreUnigramsResult = factoryCoreUnigramsFor(
          key: keyChain,
          keyArray: flatKeyArray
        )
        if config.filterNonCNSReadings, !isCHS {
          // 對單個漢字（flatKeyArray.count == 1）的不合規 Unigram 僅 demote score 至 -9.5，而非濾除。
          if flatKeyArray.count == 1 {
            factoryCoreUnigramsResult = factoryCoreUnigramsResult.map { thisUnigram in
              guard !checkCNSConformation(for: thisUnigram, keyArray: flatKeyArray) else { return thisUnigram }
              return .init(keyArray: thisUnigram.keyArray, value: thisUnigram.current, score: -9.5)
            }
          } else {
            factoryCoreUnigramsResult.removeAll { thisUnigram in
              !checkCNSConformation(for: thisUnigram, keyArray: flatKeyArray)
            }
          }
        }
        if isCHS, config.filterFactoryKanjisOfNonCurrentInputMode, flatKeyArray.count == 1 {
          factoryCoreUnigramsResult.removeAll { thisUnigram in
            guard let firstChar = thisUnigram.current.first else { return false }
            // 查 contradictory mode（與當前模式相反）的特有字：
            //   CHT 模式 (isCHS=false) → 查簡體特有 (isCHS: true)
            //   CHS 模式 (isCHS=true)  → 查繁體特有 (isCHS: false)
            return factory.plainBopomofo.isExclusive(
              isCHS: !isCHS,
              reading: keyChain,
              target: firstChar
            ) == true
          }
        }
        // 正式追加原廠核心辭典檢索結果。
        rawAllUnigrams += factoryCoreUnigramsResult

        for type in admittedRareFactoryTypes(readingCount: flatKeyArray.count) {
          rawAllUnigrams += factoryUnigramsFor(key: keyChain, keyArray: flatKeyArray, entryType: type)
        }

        // 千羽共同補充供詞，保持罕字先於臺灣詞及原核心權重。
        if !isCHS && !config.isCassetteEnabled {
          ChihaneBuiltInSupply.appendEarly(readingSets: [flatKeyArray], to: &rawAllUnigrams)
        }
        // 額外掛載的語言模組來源（多來源掛載）：預設為空，故對既有行為零影響。
        if !isCHS {
          rawAllUnigrams.removeAll { isSimplifiedOnlyFactoryGram($0) || sengenExcludedBuiltIn($0) }
        }
        readingRankBaselines = sengenReadingBaselines(rawAllUnigrams, partiallyMatch: partiallyMatch)
        rawAllUnigrams = rawAllUnigrams.map { sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch) }
        if audit != nil {
          audit?.factory = factoryCoreUnigramsResult.filter { !sengenExcludedBuiltIn($0) }.map {
            sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
          }
          audit?.publicSupplement = rawAllUnigrams
        }
        let mounted = mountedSupplierGrams(keyArray: flatKeyArray, partiallyMatch: partiallyMatch)
        audit?.obscure(mounted)
        rawAllUnigrams += mounted.filter { !sengenExcludedBuiltIn($0) }
      }

      if !config.bypassUserPhrasesData, config.isSymbolEnabled {
        let userSymbols = lxUserSymbols.unigramsFor(key: keyChain, keyArray: flatKeyArray)
        audit?.protect(userSymbols)
        rawAllUnigrams += userSymbols
        if !config.isCassetteEnabled {
          let publicSymbols = factoryUnigramsFor(
            key: keyChain,
            keyArray: flatKeyArray,
            entryType: .symbolPhrases
          )
          let admittedSymbols = publicSymbols.filter { !sengenExcludedBuiltIn($0) }.map {
            sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
          }
          audit?.publicSupplement.append(contentsOf: admittedSymbols)
          rawAllUnigrams += admittedSymbols
        }
      }

      if !isCHS && !config.isCassetteEnabled {
        let personal = config.bypassUserPhrasesData ? [] : SengenProfileLexicon.unigrams(readings: flatKeyArray)
        let bundled = ChihaneBuiltInSupply.lateBatch(readings: flatKeyArray)
        let places = bundled.places.map { sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch) }
        let moe = bundled.moe.map { sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch) }
        audit?.protect(personal)
        let merged = prependSengenCorpusGrams(personal + places + moe, to: rawAllUnigrams)
        if audit != nil {
          // Only candidates actually inserted by the existing merge count as
          // source evidence. A suppressed equal-score public entry is not proof.
          let inserted = merged.prefix(merged.count - rawAllUnigrams.count)
          func insertedGram(_ gram: SengenComposition.Gram) -> Bool {
            inserted.contains {
              $0.keyArray == gram.keyArray && $0.current == gram.current
                && $0.probability == gram.probability && $0.isUnigram == gram.isUnigram
            }
          }
          audit?.publicSupplement.append(contentsOf: places.filter(insertedGram))
          audit?.moe = moe.filter(insertedGram)
        }
        rawAllUnigrams = merged
      }

      if !config.bypassUserPhrasesData {
        let allowBoostingSingleKanji = config.allowRescoringSingleKanjiCandidates
        let factorySingleReadingValueHashes: Set<Int> = factoryCoreUnigramsResult.reduce(into: []) {
          if $1.keyArray.count == 1 { $0.insert($1.hashValue) }
        }
        var allUserPhraseUnigrams: [SengenComposition.Gram] = []
        var userPhraseUnigrams: [SengenComposition.Gram]
        if partiallyMatch {
          userPhraseUnigrams = Array(
            lxUserPhrases.unigramsFor(
              keyPrefix: keyChain,
              omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
              factorySingleReadingValueHashes: factorySingleReadingValueHashes
            ).reversed()
          )
        } else {
          userPhraseUnigrams = Array(
            lxUserPhrases.unigramsFor(
              key: keyChain,
              keyArray: flatKeyArray,
              omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
              factorySingleReadingValueHashes: factorySingleReadingValueHashes
            ).reversed()
          )
        }
        if flatKeyArray.count == 1, let topScore = rawAllUnigrams.lazy.map(\.probability).max() {
          userPhraseUnigrams = userPhraseUnigrams.map { currentUnigram in
            guard currentUnigram.keyArray.count == 1 else { return currentUnigram }
            return SengenComposition.Gram(
              keyArray: currentUnigram.keyArray,
              value: currentUnigram.current,
              score: Swift.min(topScore + 0.000114514, currentUnigram.probability)
            )
          }
        }
        audit?.protectUserPhrases(userPhraseUnigrams)
        allUserPhraseUnigrams = userPhraseUnigrams
        rawAllUnigrams = allUserPhraseUnigrams + rawAllUnigrams
      }

      // 定期清理 InputToken HashMap 以防止記憶體洩漏
      if sengenAudit == nil { cleanupInputTokenHashMapIfNeeded() }

      // 分析且處理可能存在的 InputToken（in-place 展開，避免双重陣列）。
      var expandedUnigrams: [SengenComposition.Gram] = []
      expandedUnigrams.reserveCapacity(rawAllUnigrams.count)
      for unigram in rawAllUnigrams {
        let convertedValues = unigram.current.parseAsInputToken(isCHS: isCHS)
        if convertedValues.isEmpty {
          expandedUnigrams.append(unigram)
        } else {
          for (absDelta, value) in convertedValues.enumerated() {
            // Only actual transformed outputs are unresolved; preserve personal precedence.
            if audit?.personal.contains(unigram.current) == true {
              audit?.personal.insert(value)
            } else {
              audit?.transformed.insert(value)
            }
            let newScore: Double = -80 - Double(absDelta) * 0.01
            expandedUnigrams.append(.init(keyArray: flatKeyArray, value: value, score: newScore))
            let hashKey = "\(keyChain)\t\(value)".hashValue
            if sengenAudit == nil { inputTokenHashesArray.insert(hashKey) }
          }
        }
      }
      rawAllUnigrams = expandedUnigrams

      if config.isCassetteEnabled {
        rawAllUnigrams.insert(
          contentsOf: factory.cassette.unigramsFor(key: keyChain, keyArray: flatKeyArray),
          at: 0
        )
      } else if config.isSCPCEnabled || config.alwaysSupplyETenDOSUnigrams {
        let plain = factory.plainBopomofo.admittedValuesFor(key: keyChain, isCHS: isCHS).map {
          SengenComposition.Gram(
            keyArray: flatKeyArray,
            value: $0,
            score: config.isSCPCEnabled ? 0 : -9.5
          )
        }
        let rankedPlain = plain.map { sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch) }
        audit?.publicSupplement.append(contentsOf: rankedPlain)
        rawAllUnigrams += rankedPlain
      } else if rawAllUnigrams.isEmpty,
                keyArray.count == 1,
                factory.plainBopomofo.hasValuesFor(key: keyChain) {
        // 原廠辭典查無此讀音、但 lxPlainBopomofo 確認為合法 BPMF 讀音時，
        // 附加低權重候選以履行 hasUnigramsForFast 的語義保證。
        let plain = factory.plainBopomofo.admittedValuesFor(key: keyChain, isCHS: isCHS).map {
          SengenComposition.Gram(keyArray: flatKeyArray, value: $0, score: -9.5)
        }
        let rankedPlain = plain.map { sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch) }
        audit?.publicSupplement.append(contentsOf: rankedPlain)
        rawAllUnigrams += rankedPlain
      }

      if !partiallyMatch {
        let supplements = r6ETenFallback(readings: flatKeyArray, existing: rawAllUnigrams).map {
          sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
        }
        audit?.publicSupplement.append(contentsOf: supplements)
        rawAllUnigrams += supplements
      }

      let dateTime = queryDateTimeUnigrams(with: keyChain, keyArray: flatKeyArray)
      audit?.obscure(dateTime)
      rawAllUnigrams.append(contentsOf: dateTime)

      if keyChain == "_punctuation_list" {
        let symbols = getHaninSymbolMenuUnigrams()
        audit?.obscure(symbols)
        rawAllUnigrams.append(contentsOf: symbols)
      }

      // 提前處理語彙置換。
      if !config.bypassUserPhrasesData, config.isPhraseReplacementEnabled {
        for i in 0 ..< rawAllUnigrams.count {
          let oldUnigram = rawAllUnigrams[i]
          let newValue = lxReplacements.valuesFor(key: oldUnigram.current)
          guard !newValue.isEmpty else { continue }
          // User replacement is personal even when its output equals a factory entry.
          audit?.personal.insert(newValue)
          // 語彙置換不改動前驗詞鏈：multigram 條目的前文語境仍屬有效。
          let newUnigram = SengenComposition.Gram(
            keyArray: oldUnigram.keyArray,
            value: newValue,
            score: oldUnigram.probability,
            previous: oldUnigram.previous,
            anterior: oldUnigram.anterior
          )
          rawAllUnigrams[i] = newUnigram
        }
      }

      let rememberedGrams: [SengenComposition.Gram]
      if sengenLiveAudit && config.fetchSuggestionsFromPerceptionOverrideModel &&
        !config.bypassUserPhrasesData && !config.isCassetteEnabled {
        // If the minute rolled over, do not rebuild P1's index from shadow.
        // No audit callback means the capture is rejected in its entirety.
        guard !legacyPOMEnabled, rememberedGramGeneration == pomGeneration,
          rememberedGramMinute == Int(Date().timeIntervalSince1970 / 60) else {return []}
        rememberedGrams = rememberedGramIndex[keyChain] ?? []
      } else {
        rememberedGrams = rememberedCandidateGrams(readings: flatKeyArray)
      }
      audit?.protect(rememberedGrams)
      rawAllUnigrams = prependSengenCorpusGrams(rememberedGrams, to: rawAllUnigrams)
      let geography = sengenGeographyFallback(readingSets: [flatKeyArray], existing: rawAllUnigrams, audit: &audit,
        baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
      rawAllUnigrams += geography
      let dataAsFilter: Set<String> = config.bypassUserPhrasesData
        ? []
        : .init(
          lxFiltered.unigramsFor(key: keyChain, keyArray: flatKeyArray).lazy.map(\.current)
        )
      rawAllUnigrams.consolidate(filter: dataAsFilter)
      rawAllUnigrams.sort { $0.probability > $1.probability }
      if !isCHS && !config.isCassetteEnabled && !config.bypassUserPhrasesData {
        let contextual = SengenProfileLexicon.contextualGrams(readings: flatKeyArray)
        audit?.protect(contextual)
        rawAllUnigrams += contextual
      }
      let surfaceIsAllowed = sengenCandidateSurfaceFilter()
      rawAllUnigrams.removeAll { !surfaceIsAllowed($0.current) }
      // Extend only the existing dash menu, after ranking and before caching.
      if !isCHS, keyChain == "_punctuation__", rawAllUnigrams.contains(where: { $0.current == "—" }) {
        var tail = rawAllUnigrams.map(\.probability).min() ?? 0
        for value in ["／", "＼"] where !rawAllUnigrams.contains(where: { $0.current == value }) && surfaceIsAllowed(value) {
          tail -= 1
          rawAllUnigrams.append(.init(keyArray: flatKeyArray, value: value, score: tail))
        }
      }
      // Explicit S8 audit never consumes or publishes an unaudited cache entry.
      if let audit, let sengenAudit {
        sengenAudit(audit)
        return rawAllUnigrams
      }
      #if SENGEN_YUKIBA_RUNTIME
      if capture, let audit, sengenYukibaAllowsLiveShadow,
        sengenYukibaHomaCapture?.revision == sengenYukibaReadOnlyRevision,
        sengenYukibaHomaCapture?.minute == Int(Date().timeIntervalSince1970 / 60) {
        sengenYukibaHomaCapture?.record(readings: flatKeyArray, grams: rawAllUnigrams, trace: audit)
      }
      #endif
      // Store in LRU cache with size limit
      unigramLRUCache[cacheKey] = rawAllUnigrams
      if unigramLRUCache.count > 1_024 {
        let half = unigramLRUCache.count / 2
        let keysToRemove = Array(unigramLRUCache.keys.prefix(half))
        keysToRemove.forEach { unigramLRUCache.removeValue(forKey: $0) }
      }
      return rawAllUnigrams
    }

    // 確保關聯詞語資料在首次剛需時得以即時載入。
    internal func ensureAssociatesLoaded() {
      // A successful read can produce zero entries. The path is assigned only
      // on success and cleared on explicit reload or purge, so missing files can retry.
      if !lxAssociates.isLoaded, lxAssociates.filePath == nil {
        let wasAsync = asyncLoadingUserData
        asyncLoadingUserData = false
        Self.associatesLazyLoader?()
        asyncLoadingUserData = wasAsync
      }
    }

    /// Allows unit tests to mutate individual sub-language models without exposing them publicly.
    /// The provided closures receive mutable references to the backing instances; pass `nil` to leave a store untouched.
    ///
    /// Dev notes: Switching that guard to `#if canImport(Testing) || canImport(XCTest)`
    /// would actually compile the block out in this target: the LexiconAssembly
    /// product doesn’t link either framework, so canImport evaluates to false and
    /// the helper disappears—tests wouldn’t see injectTestData at all.
    /// Keeping `#if DEBUG` (or introducing a dedicated -D flag you enable for tests)
    /// is safer: it remains available when you build in the debug/test configuration,
    /// but it still drops out of release binaries.
    /// - Parameters:
    ///   - userPhrases: Mutator for the user phrases store.
    ///   - userFilter: Mutator for the exclusion list store.
    ///   - userSymbols: Mutator for the symbol menu store.
    ///   - replacements: Mutator for the user replacements store.
    ///   - associates: Mutator for the associates store.
    ///   - lxPerceptor: Mutator for the LXPerceptor memory.
    func injectTestData(
      userPhrases: ((inout LXCoreEX) -> ())? = nil,
      userFilter: ((inout LXCoreEX) -> ())? = nil,
      userSymbols: ((inout LXCoreEX) -> ())? = nil,
      replacements: ((inout LXReplacements) -> ())? = nil,
      associates: ((inout LXAssociates) -> ())? = nil,
      lxPerceptor: ((inout LXPerceptor) -> ())? = nil
    ) {
      if let mutator = userPhrases {
        mutator(&lxUserPhrases)
      }
      if let mutator = userFilter {
        mutator(&lxFiltered)
      }
      if let mutator = userSymbols {
        mutator(&lxUserSymbols)
      }
      if let mutator = replacements {
        mutator(&lxReplacements)
      }
      if let mutator = associates {
        mutator(&lxAssociates)
      }
      if let mutator = lxPerceptor {
        mutator(&self.lxPerceptor)
      }
      // injectTestData 直接修改 sub-LM，必須使 LRU cache 及研究快取失效。
      unigramLRUCache.removeAll(keepingCapacity: true)
      sengenYukibaMarkLexiconMutation()
    }

    /// 狂拼整詞簡拼查詢（R2-α）。
    ///
    /// 給定「每位置的 & 連接前綴候選」（如 `["ㄧ&ㄩ","ㄕ&ㄙ","ㄒ","ㄅ"]`），
    /// 回傳可能的整詞候選——**候選段數不得多於格數**（見下）。
    /// 候選來源有二：factory「&」命中詞（逐位置 byte 前綴、恆為 partial 語義、與
    /// `partialMatchEnabled` 偏好無關）與 user-phrase 命中詞（多位置前綴交集掃描、有界）。
    /// 兩者依詞值去重（保留先出現者＝factory 側之讀音優先）、長於格數者一律剔除，
    /// 末了**一律按分數降冪**（同分者維持 factory 側在前）——即回傳序即名次序，
    /// **不得**再現「原廠區塊先、使用者片語區塊後」之分區陳列（見下）。
    /// **雷同之詞音配對（同值同讀音）者，其權重以使用者辭典者為最優先**（見下）。
    ///
    /// - Important: **「不得長於格數」即本查詢之上界**。原廠側本即等段
    ///   （`getEntryGroups(keysChopped:…)` 內定 `longerSegment: false` ⇒ 節點讀音段數
    ///   須與查詢格數相等）；使用者片語側所走的多位置前綴掃描則是通用前綴 API、**刻意
    ///   忽略多出的段**（`lxCoreEX.keyMatchesCells`；其兄弟 `keys(matchingPrefix:)`
    ///   同此語義）。故若不在此收斂，「兩格」之查詢會撈回三音節之詞（實錄：使用者片語
    ///   「科技獎」ㄎㄜ-ㄐㄧˋ-ㄐㄧㄤˇ 會被「ㄎㄐ」／`kj` 撈出），而消費者（狂打 copilot 窗
    ///   之簡拼整詞候選）會把使用者從未敲下之音節一併寫進組字器。
    ///   收斂為**上界**而非等段：短於格數者不在本查詢之拒絕範圍內（今日之兩分區掃描皆要求
    ///   覆蓋全部格，故實際輸出恆等段；「不短於格數」之要求由需要整詞完全匹配之消費端
    ///   自行把守，見 `autoApplyFuriousAbbreviationIfClearWinner`）。
    ///
    /// - Note: **控頻**：通用查詢路徑以「使用者片語置前 ＋ `consolidate` 先插入者勝」令使用者
    ///   辭典之權重優先；本查詢不搬「置前」之形式（那會連**讀音**一併改由使用者側決定），
    ///   改以使用者側之條目**就地取代**同配對之原廠條目——權重與讀音皆取使用者側，而
    ///   非雷同者（同值而異讀音）不在覆寫之列。因末了按分數排序，權重之升降**直接反映於
    ///   名次**：被降頻之原廠配對會沉到分數更高之使用者片語命中之後。
    func abbreviatedWordCandidates(keysChopped: [String]) -> [SengenComposition.Gram] {
      guard !keysChopped.isEmpty, keysChopped.allSatisfy({ !$0.isEmpty }) else { return [] }
      var factoryGrams: [SengenComposition.Gram] = []
      var userGrams: [SengenComposition.Gram] = []
      let entryType: VanguardTrie.Trie.EntryType = isCHS ? .chs : .cht
      // 原廠辭典：「&」連讀、逐位置 byte 前綴（恆為 partial 語義）。
      factoryGrams = factoryChoppedUnigramsFor(
        keyArray: keysChopped, entryType: entryType, partiallyMatch: true
      )
      // 使用者片語：多位置前綴交集掃描（有界、訪問鍵數與乘積無關）。
      if !config.bypassUserPhrasesData {
        let prefixCells = keysChopped.map { cell in cell.split(separator: "&").map(String.init) }
        if prefixCells.allSatisfy({ !$0.isEmpty }) {
          let factorySingleReadingValueHashes: Set<Int> = factoryGrams.reduce(into: []) {
            if $1.keyArray.count == 1 { $0.insert($1.hashValue) }
          }
          userGrams = lxUserPhrases.unigramsFor(
            keyPrefixesByPosition: prefixCells,
            omitNonTemporarySingleCharNonSymbolUnigrams: !config.allowRescoringSingleKanjiCandidates,
            factorySingleReadingValueHashes: factorySingleReadingValueHashes
          )
        }
      }
      // 控頻：雷同之詞音配對（同值同讀音）者，其權重以使用者辭典者為最優先——見本函式之
      // `- Note:`。同一配對在使用者辭典內出現多筆時取其中最高分者。
      if !userGrams.isEmpty {
        var userGramByPair: [SengenComposition.CandidatePair: SengenComposition.Gram] = [:]
        for gram in userGrams {
          let pair = SengenComposition.CandidatePair(keyArray: gram.keyArray, value: gram.current)
          if let existing = userGramByPair[pair], existing.probability >= gram.probability { continue }
          userGramByPair[pair] = gram
        }
        factoryGrams = factoryGrams.map { gram in
          userGramByPair[SengenComposition.CandidatePair(keyArray: gram.keyArray, value: gram.current)] ?? gram
        }
      }
      // 依詞值去重（保留先出現者＝factory 側之讀音優先；長於格數者剔除——多出的段即使用者
      // 從未敲下之音節），末了按分數降冪穩定排序：回傳序即名次序，令控頻之升降得以跨來源生效。
      var seenValues = Set<String>()
      var result: [SengenComposition.Gram] = []
      let surfaceIsAllowed = sengenCandidateSurfaceFilter()
      for gram in factoryGrams + userGrams {
        guard gram.keyArray.count <= keysChopped.count else { continue }
        guard !gram.current.isEmpty, surfaceIsAllowed(gram.current) else { continue }
        guard seenValues.insert(gram.current).inserted else { continue }
        result.append(gram)
      }
      return result.stableSort { $0.probability > $1.probability }
    }

    // MARK: Private

    /// 笛卡爾積爆炸防禦預算上限。
    ///
    /// 當一個查詢的展開組合數量超過此值時，放棄逐組合展開、只保留原廠辭典的
    /// "&" 連讀查詢路徑，以避免在查詢過程中被笛卡爾積卡死（例如狂拼模式下的
    /// 不完全拼寫）。此閾值與 Homa 組字器的防禦閾值一致（625，P167 依末代
    /// Intel 硬體實測再校準：4,000 仍卡、625（=5⁴）順暢——維持免聲調 4 音節查詢）。
    private static let kCartesianProductBudgetLimit = 625

    private var asyncLoadingOverride: Bool?

    // LRU cache for unigramsFor
    private var unigramCacheFingerprint: Int = 0
    // Keep the full ordered input and matching mode. Hash collisions are
    // resolved by equality, rather than becoming aliases for another query.
    private enum UnigramCacheKey: Hashable {
      case single(readings: [String], partiallyMatch: Bool)
      case alternatives(readings: [SengenComposition.PossibleKey], partiallyMatch: Bool)
    }
    private var unigramLRUCache: [UnigramCacheKey: [SengenComposition.Gram]] = [:]

    // MARK: - 工具函式

    /// 本實例所使用之偏好來源。未注入時，逐次向 `PrefMgr.sharedSansDidSetOps` 索取
    /// （其本身即依當前 `OSUtils.defaultsStore` 解析）；注入之後則固定使用注入者。
    private let injectedPrefs: (any PrefMgrProtocol)?

    private var prefs: any PrefMgrProtocol { injectedPrefs ?? PrefMgr.sharedSansDidSetOps }

    /// 檢索快取（`unigramLRUCache`；其內容為 gram——含 POM 供應之 bigram／trigram——
    /// 故不以 unigram 名之）的世代指紋。**此為「哪些資料異動會令快取失效」的單一真源**：
    /// 任何會改變 `unigramsFor` 結果的狀態都必須併入此算式，否則舊查詢結果會殘留。
    /// 之所以收斂為單一處：本算式原先在 `unigramsFor` 與 `unigramsForWithAlternatives`
    /// 各抄一份，兩份一旦漂移即會出現「同一份資料、兩條查詢路徑對快取是否有效看法不一」。
    func isSimplifiedOnlyFactoryGram(_ gram: SengenComposition.Gram) -> Bool {
      let value = gram.current
      guard value.count == gram.keyArray.count else { return false }
      return zip(value, gram.keyArray).contains { character, reading in
        character != "后" && !factory.plainBopomofo.traditionalCharacters.contains(character)
          && factory.plainBopomofo.isExclusive(
          isCHS: true, reading: reading, target: character
        ) == true
      }
    }

    // Add low-priority new surfaces after all ordinary and remembered unigrams.
    // Apply the existing personal replacement policy before final exclusion/sort.
    private func sengenGeographyFallback(readingSets: [[String]], existing: [SengenComposition.Gram],
      audit: inout SengenYukibaSourceTrace?, baselines: [String: Double] = [:], partiallyMatch: Bool = false) -> [SengenComposition.Gram] {
      guard !isCHS && !config.isCassetteEnabled else { return [] }
      let candidates = ChihaneBuiltInSupply.missingGeography(readingSets: readingSets, existing: existing)
      guard !candidates.isEmpty else { return [] }
      var seen = Set(existing.lazy.filter(\.isUnigram).map(\.current))
      return candidates.compactMap { candidate in
        let gram = sengenRankBuiltIn(candidate, baselines: baselines, partiallyMatch: partiallyMatch)
        let replacement = !config.bypassUserPhrasesData && config.isPhraseReplacementEnabled
          ? lxReplacements.valuesFor(key: gram.current) : ""
        let value = replacement.isEmpty ? gram.current : replacement
        guard seen.insert(value).inserted else { return nil }
        if !replacement.isEmpty {
          audit?.personal.insert(value)
          return .init(keyArray: gram.keyArray, value: value, score: gram.probability,
            previous: gram.previous, anterior: gram.anterior)
        }
        audit?.publicSupplement.append(gram)
        return gram
      }
    }

    private func prependSengenCorpusGrams(_ imported: [SengenComposition.Gram], to existing: [SengenComposition.Gram]) -> [SengenComposition.Gram] {
      guard !imported.isEmpty else { return existing }
      let strongest = Dictionary(existing.filter(\.isUnigram).map { ($0.current, $0.probability) }, uniquingKeysWith: max)
      let eligible = imported.filter { gram in
        guard let old = strongest[gram.current] else { return true }
        return gram.probability > old
      }
      return eligible + existing
    }

    /// In-process R4 revision; shares the authoritative Homa/LXFacade
    /// fingerprint and accounts for explicit local user-data refreshes.
    /// Never persist or compare across processes (Hasher uses a random seed).
    public var sengenYukibaReadOnlyRevision: UInt64 {
      var hasher = Hasher()
      // R5: a shared R3 session must never reuse another facade's user data.
      hasher.combine(ObjectIdentifier(self))
      hasher.combine(currentGramCacheFingerprint)
      hasher.combine(sengenYukibaMutationEpoch)
      return UInt64(bitPattern: Int64(hasher.finalize()))
    }

    #if SENGEN_YUKIBA_RUNTIME
    /// A synchronous detached provider from the already-loaded source, not
    /// a second disk load or factory-only approximation. Value storage uses
    /// COW; all storage locators and file paths are severed. Mutable memory
    /// rows are copied, not shared. Unsupported sources fail without truncation.
    // Unlike a live audit, the recovery source need not already have a warm
    // minute index. All actual data/stability gates still apply. Only the
    // detached bounded copy may build that index, after memory is deep-copied.
    private func recoverySnapshotRefusal() -> String? {
      if sengenYukibaReadTrackingFailed || sengenYukibaPendingReads != 0 { return "sourceReadsPending" }
      if factory.trie == nil { return "factoryUnavailable" }
      if isCHS || config.isCassetteEnabled || config.isSCPCEnabled ||
         config.isPhraseReplacementEnabled || config.partialMatchEnabled { return "sourceModeUnsupported" }
      if !mountedGramSuppliers.isEmpty || !lxQuerier.mountedGramSuppliers.isEmpty { return "externalSupplier" }
      if sengenActiveCommitID != nil { return "activeCommit" }
      if config.fetchSuggestionsFromPerceptionOverrideModel &&
         (legacyPOMEnabled || sengenStorageUnavailable) { return "memoryUnavailable" }
      return nil
    }

    package func recoveryReadOnlySnapshot(prefs: any PrefMgrProtocol,
      report: (String) -> Void = { _ in }) -> LXFacade? {
      if let reason = recoverySnapshotRefusal() { report(reason); return nil }
      let revision = sengenYukibaReadOnlyRevision
      let minute = Int(Date().timeIntervalSince1970 / 60)
      let disabled = DisabledUserDataLocator()
      let copy = LXFacade(isCHS:false,locator:disabled,prefs:prefs,factory:factory)
      copy.asyncLoadingUserData = false
      copy.config = config
      copy.syncPrefs()
      guard copy.config == config else { report("configurationMismatch"); return nil }
      copy.lxUserPhrases = lxUserPhrases
      copy.lxUserPhrases.locator = disabled
      copy.lxUserPhrases.filePath = nil
      copy.lxFiltered = lxFiltered
      copy.lxFiltered.locator = disabled
      copy.lxFiltered.filePath = nil
      copy.lxUserSymbols = lxUserSymbols
      copy.lxUserSymbols.locator = disabled
      copy.lxUserSymbols.filePath = nil
      // No lazy associates or replacement load is needed for the supported
      // ordinary composing lane. Candidate/commit side effects are refused.
      copy.pomGeneration = pomGeneration
      let needsMemory = config.fetchSuggestionsFromPerceptionOverrideModel && !config.bypassUserPhrasesData
      var rebuilt = false
      if needsMemory {
        guard !sengenStorageUnavailable, let source = separateSengenPerceptor else {
          report("memoryNotLoaded"); return nil
        }
        // The original 512-row / 2048-override bounded deep copy remains.
        guard let memory = source.recoveryReadOnlyCopy(locator:disabled) else {
          report("memoryCopyRefused"); return nil
        }
        copy.separateSengenPerceptor = memory
        if rememberedGramGeneration == pomGeneration && rememberedGramMinute == minute {
          copy.rememberedGramGeneration = rememberedGramGeneration
          copy.rememberedGramMinute = rememberedGramMinute
          copy.rememberedGramIndex = rememberedGramIndex
        } else {
          copy.refreshRememberedGramIndexIfNeeded()
          rebuilt = true
        }
      }
      guard revision == sengenYukibaReadOnlyRevision,
            recoverySnapshotRefusal() == nil,
            minute == Int(Date().timeIntervalSince1970 / 60) else {
        report("sourceChanged"); return nil
      }
      guard copy.sengenYukibaAllowsLiveShadow else { report("copyNotReady"); return nil }
      report(rebuilt ? "readyRebuiltIndex" : "ready")
      return copy
    }
    #endif

    /// R4 caching is disabled when asynchronous user-data loads or the
    /// mutable P4 trial context could change candidate supply unexpectedly.
    public var sengenYukibaAllowsIncrementalResearch: Bool {
      return !asyncLoadingUserData
    }

    #if os(macOS)
    private var sengenCandidateStyle: SengenCandidateTextPolicy.Style? {
      guard !isCHS, !config.isCassetteEnabled, prefs.kanjiConversionPreferences == 0 else { return nil }
      return .init(fontName: prefs.candidateTextFontName, size: prefs.candidateListTextSize, locale: "zh-Hant")
    }
    #endif

    /// Apply after the final provider/phrase replacement/contextual merge,
    /// not just to factory rows or when the user happens to open the list.
    public func sengenCandidateSurfaceIsAllowed(_ surface: String) -> Bool {
      sengenCandidateSurfaceFilter()(surface)
    }

    private func sengenCandidateSurfaceFilter() -> (String) -> Bool {
      let simplified = isCHS ? Set<Character>() : factory.plainBopomofo.simplifiedOnlyCharacters
      #if os(macOS)
      let style = sengenCandidateStyle
      #endif
      return { surface in
        guard SengenCandidateTextPolicy.hasValidScalars(surface),
              !surface.contains(where: simplified.contains) else { return false }
        #if os(macOS)
        if let style {
          return SengenCandidateTextPolicy.isDisplayable(surface, style: style)
        }
        #endif
        return true
      }
    }

    private var currentGramCacheFingerprint: Int {
      var hasher = Hasher()
      hasher.combine(config)
      hasher.combine(factory.dictionaryGeneration)
      hasher.combine(pomGeneration)
      hasher.combine(factory.cassetteGeneration)
      hasher.combine(gramSupplyHub.generation)
      hasher.combine(SengenProfileLexicon.generation)
      hasher.combine(ChihaneBuiltInSupply.generation)
      #if os(macOS)
      hasher.combine(sengenCandidateStyle)
      hasher.combine(SengenCandidateTextPolicy.fontCoverageRevision)
      #endif
      return hasher.finalize()
    }

    private static func loadCassetteData(
      path: String,
      into factory: FactoryDictionary,
      useAsyncStrategy: Bool,
      locator: any UserDataLocator
    ) {
      func load() {
        if FileManager.default.isReadableFile(atPath: path) {
          factory.cassette.clear()
          factory.cassette.locator = locator
          factory.cassette.open(path)
          factory.bumpCassetteGeneration()
          vCLMLog("lxCassette: \(factory.cassette.count) entries of data loaded from: \(path)")
        } else {
          // 載入失敗時磁帶內容未變，故不動世代計數器（非同步路徑亦同此語義）。
          vCLMLog("lxCassette: File access failure: \(path)")
        }
      }
      if !useAsyncStrategy {
        load()
      } else {
        // CIN 解析經背景佇列調度、實際仍在 MainActor 上完成。
        let validator = factory.cassette.candidateKeysValidator
        LXAssembly.fileHandleQueue.async {
          mainSync {
            guard FileManager.default.isReadableFile(atPath: path) else {
              vCLMLog("lxCassette: File access failure: \(path)")
              return
            }
            var newCassette = LXCassette()
            newCassette.candidateKeysValidator = validator
            newCassette.locator = locator
            newCassette.open(path)
            let count = newCassette.count
            asyncOnMain {
              factory.cassette = newCassette
              vCLMLog("lxCassette: \(count) entries of data loaded from: \(path)")
            }
          }
        }
      }
    }

    /// 計算給定 PossibleKey 陣列的笛卡爾積展開總數（飽和計算、超過預算即早停）。
    private static func cartesianProductBudget(_ keyArray: [SengenComposition.PossibleKey]) -> Int {
      var product = 1
      for pk in keyArray {
        let count = pk.count
        guard count > 1 else { continue }
        if product > Self.kCartesianProductBudgetLimit / count {
          return Self.kCartesianProductBudgetLimit + 1
        }
        product *= count
      }
      return product
    }

    /// 展開含有替代讀音的 PossibleKey 陣列為個別鍵陣列組合。
    /// 例如 [.multipleKeys(["ㄕ","ㄙ"]), .singleKey("ㄨ")] → [["ㄕ","ㄨ"], ["ㄙ","ㄨ"]]
    private static func expandPossibleKeyArrays(_ keyArray: [SengenComposition.PossibleKey]) -> [[String]] {
      var result: [[String]] = [[]]
      for pk in keyArray {
        let alts = pk.allValues
        var newResult: [[String]] = []
        newResult.reserveCapacity(result.count * alts.count)
        for prefix in result {
          for alt in alts {
            newResult.append(prefix + [alt])
          }
        }
        result = newResult
      }
      return result
    }

    /// 處理含替代讀音的鍵陣列查詢。
    /// 對原廠辭典 trie 使用 chopped（"&" 連接）路徑，對使用者資料使用展開路徑。
    private func unigramsForWithAlternatives(keyArray: [SengenComposition.PossibleKey], partiallyMatch: Bool) -> [SengenComposition.Gram] {
      let flatKeyArray = keyArray.map(\.first)
      let keyChain = flatKeyArray.joined(separator: "-")
      let cacheKey = UnigramCacheKey.alternatives(readings: keyArray, partiallyMatch: partiallyMatch)
      let noEmptyKey = !flatKeyArray.isEmpty && flatKeyArray.allSatisfy { !$0.isEmpty }
      guard noEmptyKey else { return [] }
      // 檢查 LRU 快取
      let fingerprint = currentGramCacheFingerprint
      if fingerprint != unigramCacheFingerprint {
        unigramLRUCache.removeAll(keepingCapacity: true)
        unigramCacheFingerprint = fingerprint
      }
      if let cached = unigramLRUCache[cacheKey] {
        return cached
      }
      // 展開替代讀音陣列（供非原廠辭典查詢使用）。
      // 若笛卡爾積展開總量超過預算，則放棄展開、只保留原廠辭典的 "&" 連讀查詢路徑，
      // 以免在查詢過程中被笛卡爾積卡死（例如狂拼模式下的不完全拼寫）。
      let cartesianBudgetExceeded = Self.cartesianProductBudget(keyArray) > Self.kCartesianProductBudgetLimit
      let expandedKeyArrays = cartesianBudgetExceeded ? [] : Self.expandPossibleKeyArrays(keyArray)
      // 原廠辭典使用 chopped 路徑（"&" 連接，發生在這裡，一次查詢）
      let choppedKeyArray = keyArray.map { $0.allValues.joined(separator: "&") }

      var rawAllUnigrams: [SengenComposition.Gram] = []
      var factoryCoreUnigramsResult: [SengenComposition.Gram] = []
      var readingRankBaselines = [String: Double]()

      if !config.isCassetteEnabled
        || config.isCassetteEnabled && (flatKeyArray.first?.hasPrefix("_") ?? false) {
        rawAllUnigrams += supplyNumPadUnigrams(key: keyChain, keyArray: flatKeyArray)
        rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .zhuyinwen)
        rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .nonKanji)
        if keyChain.hasPrefix("_"), keyChain.count > 1 {
          rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .letterPunctuations)
        }
        factoryCoreUnigramsResult = factoryChoppedCoreUnigramsFor(
          keyArray: choppedKeyArray,
          strategy: .configuredLookup
        )
        // 笛卡爾預算超閾時，展開組合不可用，無法做 CNS 讀音比對，跳過此過濾。
        if config.filterNonCNSReadings, !isCHS, !cartesianBudgetExceeded {
          if flatKeyArray.count == 1 {
            factoryCoreUnigramsResult = factoryCoreUnigramsResult.map { unigram in
              guard expandedKeyArrays.contains(where: { checkCNSConformation(for: unigram, keyArray: $0) }) else {
                return .init(keyArray: unigram.keyArray, value: unigram.current, score: -9.5)
              }
              return unigram
            }
          } else {
            factoryCoreUnigramsResult.removeAll { unigram in
              !expandedKeyArrays.contains(where: { checkCNSConformation(for: unigram, keyArray: $0) })
            }
          }
        }
        if isCHS, config.filterFactoryKanjisOfNonCurrentInputMode, flatKeyArray.count == 1 {
          factoryCoreUnigramsResult.removeAll { thisUnigram in
            guard let firstChar = thisUnigram.current.first else { return false }
            return expandedKeyArrays.allSatisfy { subKeyArray in
              factory.plainBopomofo.isExclusive(
                isCHS: !isCHS,
                reading: subKeyArray.joined(separator: "-"),
                target: firstChar
              ) == true
            }
          }
        }
        rawAllUnigrams += factoryCoreUnigramsResult
        for type in admittedRareFactoryTypes(readingCount: flatKeyArray.count) {
          rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: type)
        }
        // Use the same authority after the existing Cartesian budget check.
        if !isCHS && !config.isCassetteEnabled {
          ChihaneBuiltInSupply.appendEarly(readingSets: expandedKeyArrays, to: &rawAllUnigrams)
        }
        // 額外掛載的語言模組來源（多來源掛載）：預設為空，故對既有行為零影響。
        // 替代讀音路徑以 "&" 連讀鍵詢問，與原廠辭典的 chopped 路徑一致。
        if !isCHS {
          rawAllUnigrams.removeAll { isSimplifiedOnlyFactoryGram($0) || sengenExcludedBuiltIn($0) }
        }
        readingRankBaselines = sengenReadingBaselines(rawAllUnigrams, partiallyMatch: partiallyMatch)
        rawAllUnigrams = rawAllUnigrams.map { sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch) }
        rawAllUnigrams += mountedSupplierGrams(keyArray: choppedKeyArray, partiallyMatch: partiallyMatch).filter { !sengenExcludedBuiltIn($0) }
      }

      if !config.bypassUserPhrasesData, config.isSymbolEnabled {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          rawAllUnigrams += lxUserSymbols.unigramsFor(key: subKeyChain, keyArray: subKeyArray)
        }
        if !config.isCassetteEnabled {
          rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .symbolPhrases).filter { !sengenExcludedBuiltIn($0) }.map {
            sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
          }
        }
      }

      if !isCHS && !config.isCassetteEnabled {
        let bundledPlaces = expandedKeyArrays.flatMap { ChihaneBuiltInSupply.lateBatch(readings: $0).ordered }.map {
          sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
        }
        let personal = config.bypassUserPhrasesData ? [] : expandedKeyArrays.flatMap { SengenProfileLexicon.unigrams(readings: $0) }
        rawAllUnigrams = prependSengenCorpusGrams(personal + bundledPlaces, to: rawAllUnigrams)
      }

      if !config.bypassUserPhrasesData {
        let allowBoostingSingleKanji = config.allowRescoringSingleKanjiCandidates
        let factorySingleReadingValueHashes: Set<Int> = factoryCoreUnigramsResult.reduce(into: []) {
          if $1.keyArray.count == 1 { $0.insert($1.hashValue) }
        }
        var allUserPhraseUnigrams: [SengenComposition.Gram] = []
        if partiallyMatch {
          // 多位置前綴交集掃描：一次掃描取代「逐 combo 各做一次前綴查詢」。
          // 訪問鍵數與笛卡爾乘積無關，避免 `ysxb` 類查詢把詞庫查詢展開成天文數字。
          allUserPhraseUnigrams = Array(
            lxUserPhrases.unigramsFor(
              keyPrefixesByPosition: keyArray.map(\.allValues),
              omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
              factorySingleReadingValueHashes: factorySingleReadingValueHashes
            ).reversed()
          )
        } else {
          for subKeyArray in expandedKeyArrays {
            let subKeyChain = subKeyArray.joined(separator: "-")
            allUserPhraseUnigrams += Array(
              lxUserPhrases.unigramsFor(
                key: subKeyChain,
                keyArray: subKeyArray,
                omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
                factorySingleReadingValueHashes: factorySingleReadingValueHashes
              ).reversed()
            )
          }
        }
        if flatKeyArray.count == 1, let topScore = rawAllUnigrams.lazy.map(\.probability).max() {
          allUserPhraseUnigrams = allUserPhraseUnigrams.map { currentUnigram in
            guard currentUnigram.keyArray.count == 1 else { return currentUnigram }
            return SengenComposition.Gram(
              keyArray: currentUnigram.keyArray,
              value: currentUnigram.current,
              score: Swift.min(topScore + 0.000114514, currentUnigram.probability)
            )
          }
        }
        rawAllUnigrams = allUserPhraseUnigrams + rawAllUnigrams
      }

      cleanupInputTokenHashMapIfNeeded()

      var expandedUnigrams: [SengenComposition.Gram] = []
      expandedUnigrams.reserveCapacity(rawAllUnigrams.count)
      for unigram in rawAllUnigrams {
        let convertedValues = unigram.current.parseAsInputToken(isCHS: isCHS)
        if convertedValues.isEmpty {
          expandedUnigrams.append(unigram)
        } else {
          for (absDelta, value) in convertedValues.enumerated() {
            let newScore: Double = -80 - Double(absDelta) * 0.01
            expandedUnigrams.append(.init(keyArray: flatKeyArray, value: value, score: newScore))
            let hashKey = "\(keyChain)\t\(value)".hashValue
            inputTokenHashesArray.insert(hashKey)
          }
        }
      }
      rawAllUnigrams = expandedUnigrams

      if config.isCassetteEnabled {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          rawAllUnigrams.insert(
            contentsOf: factory.cassette.unigramsFor(key: subKeyChain, keyArray: subKeyArray),
            at: 0
          )
        }
      } else if config.isSCPCEnabled || config.alwaysSupplyETenDOSUnigrams {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          rawAllUnigrams += factory.plainBopomofo.admittedValuesFor(key: subKeyChain, isCHS: isCHS).map {
            sengenRankBuiltIn(.init(keyArray: subKeyArray, value: $0,
              score: config.isSCPCEnabled ? 0 : -9.5),
              baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
          }
        }
      } else if rawAllUnigrams.isEmpty {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          if factory.plainBopomofo.hasValuesFor(key: subKeyChain) {
            rawAllUnigrams += factory.plainBopomofo.admittedValuesFor(key: subKeyChain, isCHS: isCHS).map {
              sengenRankBuiltIn(.init(keyArray: subKeyArray, value: $0, score: -9.5),
                baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
            }
          }
        }
      }

      if !partiallyMatch {
        for subKeyArray in expandedKeyArrays {
          rawAllUnigrams += r6ETenFallback(readings: subKeyArray, existing: rawAllUnigrams).map {
            sengenRankBuiltIn($0, baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
          }
        }
      }

      for subKeyArray in expandedKeyArrays {
        let subKeyChain = subKeyArray.joined(separator: "-")
        rawAllUnigrams.append(contentsOf: queryDateTimeUnigrams(with: subKeyChain, keyArray: subKeyArray))
      }

      if keyChain == "_punctuation_list" {
        rawAllUnigrams.append(contentsOf: getHaninSymbolMenuUnigrams())
      }

      if !config.bypassUserPhrasesData, config.isPhraseReplacementEnabled {
        for i in 0 ..< rawAllUnigrams.count {
          let oldUnigram = rawAllUnigrams[i]
          let newValue = lxReplacements.valuesFor(key: oldUnigram.current)
          guard !newValue.isEmpty else { continue }
          // 語彙置換不改動前驗詞鏈：multigram 條目的前文語境仍屬有效。
          let newUnigram = SengenComposition.Gram(
            keyArray: oldUnigram.keyArray,
            value: newValue,
            score: oldUnigram.probability,
            previous: oldUnigram.previous,
            anterior: oldUnigram.anterior
          )
          rawAllUnigrams[i] = newUnigram
        }
      }

      rawAllUnigrams = prependSengenCorpusGrams(expandedKeyArrays.flatMap { rememberedCandidateGrams(readings: $0) }, to: rawAllUnigrams)
      var geographyAudit: SengenYukibaSourceTrace?
      let geography = sengenGeographyFallback(readingSets: expandedKeyArrays, existing: rawAllUnigrams, audit: &geographyAudit,
        baselines: readingRankBaselines, partiallyMatch: partiallyMatch)
      rawAllUnigrams += geography
      let dataAsFilter: Set<String> = config.bypassUserPhrasesData
        ? []
        : Set(
          expandedKeyArrays.flatMap { subKeyArray in
            lxFiltered.unigramsFor(key: subKeyArray.joined(separator: "-"), keyArray: subKeyArray)
          }.map(\.current)
        )
      rawAllUnigrams.consolidate(filter: dataAsFilter)
      rawAllUnigrams.sort { $0.probability > $1.probability }
      if !isCHS && !config.isCassetteEnabled && !config.bypassUserPhrasesData {
        for readings in expandedKeyArrays {
          rawAllUnigrams += SengenProfileLexicon.contextualGrams(readings: readings)
        }
      }
      let surfaceIsAllowed = sengenCandidateSurfaceFilter()
      rawAllUnigrams.removeAll { !surfaceIsAllowed($0.current) }
      unigramLRUCache[cacheKey] = rawAllUnigrams
      if unigramLRUCache.count > 1_024 {
        let half = unigramLRUCache.count / 2
        let keysToRemove = Array(unigramLRUCache.keys.prefix(half))
        keysToRemove.forEach { unigramLRUCache.removeValue(forKey: $0) }
      }
      return rawAllUnigrams
    }

    /// 當 HashMap 過大時自動清理
    private func cleanupInputTokenHashMapIfNeeded() {
      // 超過 3000 條目就直接清空（Set 無法保留插入順序，故不做部分截斷）。
      if inputTokenHashesArray.count > 3_000 {
        inputTokenHashesArray.removeAll(keepingCapacity: true)
      }
    }
  }
}
