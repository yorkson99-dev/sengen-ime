// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenPersonalization
#if canImport(os)
import os
#endif

public enum SengenInputFlowDiagnostics {
  public static func record(_ event: String) {
    #if canImport(os)
    Logger(subsystem: "dev.yorkson99.inputmethod.Sengen", category: "InputFlow").notice("\(event, privacy: .public)")
    #endif
  }
}

// MARK: - InputHandlerProtocol

/// 該檔案乃輸入調度模組的核心部分，主要承接型別初期化內容、協定內容、以及
/// 被封裝的「與 Homa 組字引擎和 Tekkon 注拼引擎對接的」各種工具函式。
/// 注意：不要把 composer 注拼槽與 compositor 組字器這兩個概念搞混。
public protocol InputHandlerProtocol: AnyObject {
  associatedtype Session: SessionCoreProtocol & CtlCandidateDelegate
    where Session.Handler == Self
  typealias State = IMEState
  typealias Composer = Tekkon.Composer
  typealias Assembler = SengenComposition.Assembler
  typealias KeyValuePaired = SengenComposition.CandidatePair
  typealias Phonabet = Tekkon.Phonabet

  // MARK: - Type Properties

  static var keySeparator: String { get }

  // MARK: - Properties

  /// 委任物件 (InputSession)，以便呼叫其中的函式。
  var session: Session? { get set }

  var prefs: PrefMgrProtocol { get set }
  var errorCallback: ((String) -> ())? { get set }
  var notificationCallback: ((String) -> ())? { get set }
  var pomSaveCallback: (() -> ())? { get set }
  var filterabilityChecker: ((_ state: IMEStateData) -> Bool)? { get set }
  var markingTooltipGenerator: ((_ state: State) -> (tooltip: String, colorState: TooltipColorState))? { get set }
  var isJISKeyboard: (() -> Bool)? { get set }
  var narrator: (any SpeechNarratorProtocol)? { get set }

  var currentLM: LXAssembly.LXFacade { get set }

  /// 用來記錄「叫出選字窗前」的游標位置的變數。
  var backupCursor: Int? { get set }

  /// 當前的打字模式。
  var currentTypingMethod: TypingMethod { get set }

  var strCodePointBuffer: String { get set } // 內碼輸入專用組碼區
  var calligrapher: String { get set } // 磁帶專用組筆區
  var mixedAlnumConfig: MixedAlnumConfig { get set } // 中英混打模式之執行期狀態
  var furiousConfig: FuriousTypingConfig { get set } // 狂拼模式之執行期狀態
  var dualpinConfig: DualpinConfig? { get set } // 雙拼模式之執行期狀態（方案快取＋鍵序翻譯器）
  var composer: Tekkon.Composer { get set } // 注拼槽
  var suppressesCompositionMemory: Bool { get set }
  var pendingSengenCharacterSelections: [Int: SengenComposition.CandidatePair] { get set }
  var pendingExactCorrection: (key: String, payload: String, text: String, readings: [String])? { get set }
  var pendingYukibaLocalSelections:[Int:SengenComposition.CandidatePair] {get set}
  var assembler: SengenComposition.Assembler { get set } // 組字器
}

// MARK: - InputHandlerProtocol 便利存取器

extension InputHandlerProtocol {
  /// 混輸暫存 ASCII 緩衝區（`mixedAlnumConfig` 之薄存取器；維持既有呼叫端不變）。
  public var mixedAlphanumericalBuffer: String {
    get { mixedAlnumConfig.buffer }
    set { mixedAlnumConfig.buffer = newValue }
  }

  /// 狂拼 trail（`furiousConfig` 之薄存取器；維持既有呼叫端不變）。
  public var furiousTrail: [String] {
    get { furiousConfig.trail }
    set { furiousConfig.trail = newValue }
  }

  /// 狂拼 copilot 窗高亮候選（`furiousConfig` 之薄存取器；當拍消費）。
  public var furiousHighlightOverride: CandidateInState? {
    get { furiousConfig.highlightOverride }
    set { furiousConfig.highlightOverride = newValue }
  }

  /// 狂拼 copilot 窗聯合重切 offers（`furiousConfig` 之薄存取器；生成時刷新）。
  public var furiousCoSegmentedOffers: [FuriousCoSegmentedOffer] {
    get { furiousConfig.coSegmentedOffers }
    set { furiousConfig.coSegmentedOffers = newValue }
  }
}

// MARK: - KeyDropContext

/// KeyDropContext：負責封裝在使用者手動覆寫節點時，於執行刪除鍵（dropKey）前所需
/// 的上下文資訊與重覆寫行為。
///
/// 說明：當使用者在候選節點上做手動覆寫（例如在選字窗內選字），之後若使用刪除
/// 鍵以刪除該節點內的一個子鍵（子讀音），有可能造成剩餘的子鍵被 Homa 重新
/// 分詞或依 LM 權重改選，導致原本手動覆寫不再保有。此結構會在 `dropKey` 被呼叫
/// 時嘗試捕捉目前節點資訊，提供兩種回補策略：
/// 1) `reapplyCombined`：嘗試將刪除後的新鍵陣列（整合後）以整節覆寫套用回組字引擎，
///    使其依然為使用者手動選定的候選。 此方式優先採用，若成功則可保證結果的
///    原子性與一致性。
/// 2) `reapplyPerKey`：當整節覆寫失敗時，退而求其次對刪除後的每個子鍵（remainingKeys）
///    逐一套用單鍵覆寫（single-key override）以重建使用者意圖，避免整節重新分詞
///    造成優先候選不同。
///
/// 注意：這個結構為 `InputHandlerProtocol` 的輔助型別，對 Homa 與 LM 的互動有
/// 明確依賴；在產生 context 時若無法取得需要的上下文（如被覆寫節點、節點長度
/// 與讀音對齊等），則會回傳 `nil` 表示不進行回補處理。
struct KeyDropContext {
  /// 節點起始位置（相對於組字鍵陣列的索引）。
  let nodeStart: Int
  /// 節點內部的鍵序陣列（通常為注音或拼音鍵序）。
  let keys: [String]
  /// 節點對應的字串資料值陣列（分割成 char 的原始字元陣列）。
  let values: [String]
  /// 在節點內被移除（刪除）的子鍵索引。
  let removedIndex: Int

  /// 刪除指定子鍵後，節點剩下的鍵序陣列（不含被刪除的鍵）。
  var remainingKeys: [String] {
    keys.enumerated().compactMap { $0.offset == removedIndex ? nil : $0.element }
  }

  /// 刪除指定子鍵後，剩下的字串資料值（結合為一個字串）。
  var remainingValue: String {
    values.enumerated().compactMap { $0.offset == removedIndex ? nil : $0.element }.joined()
  }

  /// 生成手動覆寫 DropKey 的上下文。
  /// - Parameters:
  ///   - direction: DropKey 的方向（前方/後方）。
  ///   - inputHandler: 呼叫者（通常為 InputHandler 的實作）。
  /// - Returns: 當可在目前游標位置判定為「手動覆寫」且該節點可安全回補的情況下，
  ///   回傳 `KeyDropContext`；否則回傳 nil。
  static func getManualOverrideKeyDropContext<T: InputHandlerProtocol>(
    for direction: T.Assembler.TypingDirection,
    from inputHandler: T
  )
    -> Self? {
    guard inputHandler.assembler.keys.count > 1 else { return nil }
    guard !inputHandler.assembler.isCursorAtAssemblerEdge(direction: direction) else { return nil }
    let currentAssembly = inputHandler.assembler.assembledSentence
    let cursorAfterTask = switch direction {
    case .front: inputHandler.assembler.cursor + 1
    case .rear: inputHandler.assembler.cursor - 1
    }
    guard currentAssembly.isCursorCuttingRegion(
      cursor: cursorAfterTask
    ) else { return nil }
    let affectedRegionID = currentAssembly.cursorRegionMap[cursorAfterTask]
    guard let affectedRegionID else { return nil }
    let affectedRegion = currentAssembly[affectedRegionID]
    guard affectedRegion.isExplicit else { return nil }
    guard !affectedRegion.isReadingMismatched else { return nil }
    let nodeRange = currentAssembly.contextRange(ofGivenCursor: cursorAfterTask)
    let nodeStart = nodeRange.lowerBound
    let nodeLength = nodeRange.count
    guard nodeLength > 0 else { return nil }
    // A displayed rejoined word can be marked explicit because it covers
    // a single pinned glyph. It is NOT a manually chosen whole word.
    // Grid shrink retains surviving original single-reading nodes; do not
    // manufacture locks for the unselected neighbours during repair.
    if inputHandler.assembler.yukibaExclusiveEnabled,
      !inputHandler.assembler.yukibaHasExplicitSelection(affectedRegion.asCandidatePair,at:nodeStart) {
      return nil
    }
    let values = affectedRegion.asCandidatePair.value.map { String($0) }
    guard values.count == nodeLength else { return nil }
    let removedIndex = switch direction {
    case .front: inputHandler.assembler.cursor - nodeStart
    case .rear: inputHandler.assembler.cursor - 1 - nodeStart
    }
    guard (0 ..< nodeLength).contains(removedIndex) else { return nil }
    return .init(
      nodeStart: nodeStart,
      keys: affectedRegion.keyArray,
      values: values,
      removedIndex: removedIndex
    )
  }

  /// 試圖以「整節」覆寫的方式回補刪除後的節點（若節點已被分割或不存在則失敗）。
  /// - Parameters:
  ///   - target: InputHandler 實例目標。
  /// - Returns: 覆寫成功與否的布林值。
  func reapplyCombined<T: InputHandlerProtocol>(to target: T) -> Bool {
    let startPosition = min(max(nodeStart, 0), target.assembler.length)
    return target.assembler.overrideCandidate(
      .init(keyArray: remainingKeys, value: remainingValue),
      at: startPosition,
      overrideType: .withSpecified,
      isExplicitlyOverridden: true, // <- 此處標記為顯式覆寫存有疑義。
      enforceRetokenization: true
    )
  }

  /// 逐鍵覆寫：當整節回補失敗時，對每個剩餘子鍵試圖進行單鍵覆寫，以恢復原先的節點
  /// 中所選定的字面值。該方法不會變動游標或 marker。
  /// - Parameters:
  ///   - target: InputHandler 實例目標。
  func reapplyPerKey<T: InputHandlerProtocol>(to target: T) {
    for (index, key) in keys.enumerated() where index != removedIndex {
      let value = values[index]
      let newPosition = nodeStart + (index > removedIndex ? index - 1 : index)
      _ = target.assembler.overrideCandidate(
        .init(keyArray: [key], value: value),
        at: min(max(newPosition, 0), target.assembler.length),
        overrideType: .withSpecified,
        isExplicitlyOverridden: true, // <- 此處標記為顯式覆寫存有疑義。
        enforceRetokenization: true
      )
    }
  }
}

extension InputHandlerProtocol {
  // MARK: - Functions dealing with Homa.

  public var isCompositorEmpty: Bool { assembler.isEmpty }

  public var isComposerUsingPinyin: Bool { composer.isPinyinMode }

  /// 鍵盤佈局翻譯守衛：當前打字模式是否為「拼音系」（拼音鍵盤或狂拼）。
  ///
  /// 拼音系（含狂拼）直接接收 ASCII 字母鍵，不需要將鍵盤佈局翻譯為美規鍵盤。
  ///
  /// - Important: **本旗子之語意恆為「注拼槽是否為拼音」，與狂打開關無關。** 原實作為
  ///   `isComposerUsingPinyin || isFuriousTypingModeEffective`；該析取之所以多餘，是因
  ///   `.pinyinFuriousTyping` 之成立本身即蘊含 `composer.isPinyinMode`。惟自狂打兩分起
  ///   （P254），`isFuriousTypingModeEffective` 亦可能於**注音**注拼槽上成立
  ///   （`.zhuyinFuriousTyping`）——若沿用原析取，注音狂打一開即令本旗子為真，鍵盤佈局
  ///   翻譯被跳過、**注音完全打不出字**。故收緊為單一條件：此為**等價**變換（非放寬），
  ///   且自此對新值免疫。
  public var isPinyinFamilyTypingMode: Bool {
    isComposerUsingPinyin
  }

  public var moveCursorAfterSelectingCandidate: Bool {
    /// prefs.cursorPlacementAfterSelectingCandidate 的參數說明：
    /// 此設定用來指定候選字在選字窗內被確認後，游標應該位於何處。
    /// 請注意，「呼出選字窗之前的游標位置」指的是選字窗出現前所記錄的游標位置。
    /// 如果選擇向前推進一格，實際推進的距離會因您偏好的選字游標操作樣式而有所不同。
    /// 有效值只有 0, 1, 2 這三個值。
    /// 0: 什麼也不做；1: 向前推進一格；2: 復原呼出選字窗之前的游標位置。
    prefs.cursorPlacementAfterSelectingCandidate == 1
  }

  public var restoreCursorAfterSelectingCandidate: Bool {
    prefs.cursorPlacementAfterSelectingCandidate == 2
  }

  // MARK: - Extracted methods and functions (Homa).

  public var keySeparator: String { assembler.separator }

  public func clear() {
    if let active=session as? InputSession {active.corpusPilotEdits.removeAll();active.corpusPilotEpoch=nil;active.corpusPilotCorrectionsReliable=true}
    suppressesCompositionMemory = false
    pendingSengenCharacterSelections.removeAll()
    pendingYukibaLocalSelections.removeAll()
    (self as? InputHandler)?.pendingYukibaRejection = nil
    pendingExactCorrection = nil
    clearComposerAndCalligrapher()
    // 閂滯旗標不隨 `clear()` 清除：`switchState(.ofCommitting)` 亦會呼叫本函式，
    // 而閂滯於英打時每一顆 ASCII 按鍵都即刻遞交、也就都會走一次 `clear()`。
    // 閂滯之解除一律走 `releaseLatchedAlnumState(announce:)`。
    assembler.clear()
    currentLM.purgeInputTokenHashMap()
    currentTypingMethod = .vChewingFactory
    backupCursor = nil
    furiousConfig.resetAll() // 狀態重置：狂拼之整批執行期狀態（trail＋當拍狀態）一併失效。
    dualpinConfig?.resetAll() // 狀態重置：雙拼之待配首鍵一併失效（方案快取不動）。
  }

  /// 解除中英混打之「閂滯於英打」狀態。
  ///
  /// - Parameter announce: 是否以 StatusUI 提示告知使用者。
  ///   靜默解除（會話邊界、`resetInputHandler()`、`isASCIIMode` 之切換）不提示；
  ///   使用者之明確解除鍵（Enter／BkSp／Delete／Esc／Option+BkSp）則提示。
  public func releaseLatchedAlnumState(announce: Bool) {
    guard mixedAlnumConfig.isLatchedToAlnum else { return }
    // 以 `resetAll()` 收斂：本函式即「閂滯之解除」之唯一出口，故「解除」＝「連緩衝一併重設」。
    // 閂滯態下緩衝區恆空（每顆可列印 ASCII 皆即刻遞交、不進緩衝），故此處無行為變化。
    mixedAlnumConfig.resetAll()
    guard announce, let session else { return }
    // 提示改由 StatusUI 承載（`SessionCoreProtocol.showStatusHint`），不走 state：
    // ① `.ofCommitting` 之 tooltip 錨定不可靠（其錨點為組字區最前方之矩形，而遞交後無以量得）；
    // ② `generateStateOfInputting(guarded:)` 於空內容時會塞入一顆空白字元、且狀態恆為
    //    `.ofInputting`——如此則 inline preedit 非空（殘留一顆空白），且隨後的 BkSp／Delete／Esc
    //    會落進各函式之 `.ofInputting` 護欄而被攔截（因閂滯已解除、不再走閂滯分支）；
    // ③ `.ofEmpty` 之 tooltip 雖無上述二問題，但會被緊接的按鍵事件之 `switchState` 一併換掉，
    //    連續打字時提示遂不可見。
    // StatusUI 與 state 脫鉤：本函式不觸碰 state，故解除後之狀態型別與攔截語意皆不受影響。
    session.showStatusHint(
      "i18n:StateOfInputting.Tooltip.MixedAlnumLatchedStateReleased".i18n,
      duration: 1.5
    )
  }

  public func removeBackupCursor() {
    backupCursor = nil
  }

  public func dodgeInvalidEdgeCursorForCandidateState() {
    guard !prefs.useSCPCTypingMode else { return }
    guard prefs.dodgeInvalidEdgeCandidateCursorPosition else { return }
    guard isInvalidEdgeCursorSituation() else { return }
    backupCursor = assembler.cursor
    switch prefs.useRearCursorMode {
    case false where !assembler.isCursorAtAssemblerEdge(direction: .front):
      try? assembler.moveCursorStepwise(to: .front)
    case true where !assembler.isCursorAtAssemblerEdge(direction: .rear):
      try? assembler.moveCursorStepwise(to: .rear)
    default: break
    }
  }

  public func restoreBackupCursor() {
    guard let theBackupCursor = backupCursor else { return }
    assembler.cursor = Swift.max(Swift.min(theBackupCursor, assembler.length), 0)
    backupCursor = nil
  }

  /// 在組字器內，以給定之候選字（詞音配對）、來試圖在給定游標位置所在之處指定選字處理過程。
  /// 然後再將對應的節錨內的節點標記為「已經手動選字過」。我們稱之為「固化節點」。
  /// - Parameters:
  ///   - value: 給定之候選字（詞音配對）。
  ///   - respectCursorPushing: 若該選項為 true，則會在選字之後始終將游標推送至選字後的節錨的前方。
  ///   - preConsolidate: 在固化節點之前，先鞏固上下文。該選項可能會破壞在內文組字區內就地輪替候選字詞時的體驗。
  ///   - skipObservation: 不要讓漸退記憶模組對此做出觀察。
  public func consolidateNode(
    candidate: CandidateInState,
    respectCursorPushing: Bool = true,
    preConsolidate: Bool = false,
    skipObservation: Bool = false,
    explicitlyChosen: Bool = false
  ) {
    invalidateFuriousTrail() // 選字為使用者顯式干涉：狂拼 trail 失效。
    if explicitlyChosen { assembler.discardExactRecall() }
    let theCandidate: SengenComposition.CandidatePair = .init(candidate)
    let preservedSentenceBeforeConsolidation = assembler.assembledSentence
    var preservedCursorPosition = actualNodeCursorPosition

    // The native decoder already enforces an audited single glyph across
    // word boundaries. Legacy preconsolidation hardens unrelated automatic
    // neighbours, which can prevent the corrected glyph joining a word.
    let nativeManualEdit = explicitlyChosen && currentTypingMethod == .vChewingFactory &&
      !prefs.useSCPCTypingMode && !prefs.cassetteEnabled && !isFuriousTypingModeEffective &&
      assembler.yukibaUsesManualSurfaceEdit(theCandidate)
    if preConsolidate && !nativeManualEdit { consolidateCursorContext(with: theCandidate) }

    var overrideTaskResult = false
    if nativeManualEdit {
      // One transactional edit of an existing legal node. Do not fall back
      // to speculative neighbour consolidation if the native route declines.
      guard let anchor=assembler.yukibaApplyManualCandidate(theCandidate,at:preservedCursorPosition) else {return}
      preservedCursorPosition=anchor
      overrideTaskResult=true
    }
    #if !SENGEN_YUKIBA_EXCLUSIVE_BUILD
    // 先嘗試用 POM 建議覆寫（如果有完全匹配的記憶）。
    let pomSuggestion = retrievePOMSuggestions(apply: false)
      .first(where: {
        $0.0 == theCandidate.keyArray.joined(separator: assembler.separator)
          && $0.1.current == theCandidate.value
      })
    if !overrideTaskResult,pomSuggestion != nil {
      // 強制 retokenization 並用 withSpecified 覆寫
      overrideTaskResult = assembler.overrideCandidate(
        .init(keyArray: theCandidate.keyArray, value: theCandidate.value),
        at: actualNodeCursorPosition,
        overrideType: .withSpecified,
        isExplicitlyOverridden: explicitlyChosen,
        enforceRetokenization: true
      )
    }
    #endif
    // Use the ordinary explicit override and native retokenization.
    if !overrideTaskResult {
      var attempt = 0
      while attempt < 4, !overrideTaskResult {
        attempt += 1
        let enforce = attempt % 2 == 0 // 偶數次強制 retokenization
        overrideTaskResult = assembler.overrideCandidate(
          theCandidate, at: actualNodeCursorPosition,
          overrideType: .withSpecified,
          isExplicitlyOverridden: explicitlyChosen,
          enforceRetokenization: enforce
        )
        // 若首輪覆寫失敗且尚未鞏固上下文（preConsolidate==false），
        // 可能是因為多段詞節點不含單段詞 keyArray（例：「多期」多段詞
        // 無法直接匹配「奇」的單段詞 keyArray）。此時先鞏固上下文以拆分多段詞，
        // 後續重試才能成功匹配 keyArray 並觸發 POM 記憶。
        if !overrideTaskResult, attempt == 1, !preConsolidate {
          consolidateCursorContext(with: theCandidate)
        }
      }
      if !overrideTaskResult { return }
    }

    if explicitlyChosen,let active=session as? InputSession {
      active.stageCorpusPilotEdit(candidate:theCandidate,original:preservedSentenceBeforeConsolidation,position:preservedCursorPosition)
    }
    if explicitlyChosen, !skipObservation {
      stageSengenSelection(
        theCandidate, from: preservedSentenceBeforeConsolidation, at: preservedCursorPosition
      )
    }

    guard respectCursorPushing else { return }
    if nativeManualEdit,assembler.yukibaHasExplicitSelection(theCandidate,at:preservedCursorPosition) {
      // A rejoined word is displayed as one span, but the user's selected
      // anchor is still one reading. Advance from that anchor, not its word.
      removeBackupCursor()
      assembler.cursor=min(assembler.length,preservedCursorPosition+theCandidate.keyArray.count+(prefs.useRearCursorMode ? 0 : 1))
    } else if explicitlyChosen, currentTypingMethod == .vChewingFactory,
       !prefs.useSCPCTypingMode, !prefs.cassetteEnabled, !isFuriousTypingModeEffective,
       let selected = assembler.assembledSentence.findGram(at: preservedCursorPosition),
       selected.gram.isExplicit, selected.gram.asCandidatePair == theCandidate {
      // Keep the next candidate target even if opening the window saved the old cursor.
      removeBackupCursor()
      let next = selected.range.upperBound
      assembler.cursor = min(assembler.length, next + (prefs.useRearCursorMode ? 0 : 1))
    } else if moveCursorAfterSelectingCandidate {
      try? assembler.jumpCursorBySegment(to: .front)
    }
  }

  public func previewCurrentCandidateAtCompositionBuffer() {
    guard let session = session, session.state.type == .ofCandidates,
          let highlightedPair = session.state.currentCandidate
    else {
      return
    }
    var theState = session.state
    func capturePreview() {
      theState.data.displayTextSegments = compositionBufferDisplayTextSegments()
      theState.data.rawDisplayTextSegments = rawDisplayTextSegmentsIfNeeded
      theState.data.cursor = convertCursorForDisplay(assembler.cursor)
      let markerBackup = assembler.marker
      if assembler.isCursorAtAssemblerEdge(direction: .front) {
        try? assembler.jumpCursorBySegment(to: .rear, isMarker: true)
      } else if assembler.isCursorAtAssemblerEdge(direction: .rear) {
        try? assembler.jumpCursorBySegment(to: .front, isMarker: true)
      } else {
        try? assembler.jumpCursorBySegment(to: prefs.useRearCursorMode ? .front : .rear, isMarker: true)
      }
      theState.data.marker = assembler.marker
      assembler.marker = markerBackup
    }
    let pair=SengenComposition.CandidatePair(highlightedPair)
    if currentTypingMethod == .vChewingFactory,!prefs.useSCPCTypingMode,!prefs.cassetteEnabled,
      !isFuriousTypingModeEffective,assembler.yukibaUsesManualSurfaceEdit(pair) {
      // Preview only; no selection observation or committed surface change.
      guard assembler.withYukibaManualPreview(pair,at:actualNodeCursorPosition,body:capturePreview) else {return}
    } else {
      let gridOverrideStatusMirror = assembler.createNodeOverrideStatusMirror()
      let currentAssembledSentence = assembler.assembledSentence
      let (currentCursor, currentMarker) = (assembler.cursor, assembler.marker)
      defer {
        assembler.restoreFromNodeOverrideStatusMirror(gridOverrideStatusMirror)
        assembler.assembledSentence = currentAssembledSentence
        assembler.cursor = currentCursor
        assembler.marker = currentMarker
      }
      consolidateNode(
        candidate: highlightedPair,
        respectCursorPushing: false,
        preConsolidate: prefs.consolidateContextOnCandidateSelection,
        skipObservation: true
      )
      capturePreview()
    }
    session.state = theState
    session.updateCompositionBufferDisplay()
  }

  /// 給注拼槽指定注音排列或拼音輸入種類之後，將注拼槽內容清空。
  public func ensureKeyboardParser() {
    switch currentKeyboardParserType {
    case .ofStandard: composer.ensureParser(arrange: .ofDachen)
    case .ofDachen26: composer.ensureParser(arrange: .ofDachen26)
    case .ofETen: composer.ensureParser(arrange: .ofETen)
    case .ofHsu: composer.ensureParser(arrange: .ofHsu)
    case .ofETen26: composer.ensureParser(arrange: .ofETen26)
    case .ofIBM: composer.ensureParser(arrange: .ofIBM)
    case .ofMiTAC: composer.ensureParser(arrange: .ofMiTAC)
    case .ofFakeSeigyou: composer.ensureParser(arrange: .ofFakeSeigyou)
    case .ofSeigyou: composer.ensureParser(arrange: .ofSeigyou)
    case .ofStarlight: composer.ensureParser(arrange: .ofStarlight)
    case .ofAlvinLiu: composer.ensureParser(arrange: .ofAlvinLiu)
    case .ofHanyuPinyin: composer.ensureParser(arrange: .ofHanyuPinyin)
    case .ofSecondaryPinyin: composer.ensureParser(arrange: .ofSecondaryPinyin)
    case .ofYalePinyin: composer.ensureParser(arrange: .ofYalePinyin)
    case .ofHualuoPinyin: composer.ensureParser(arrange: .ofHualuoPinyin)
    case .ofUniversalPinyin: composer.ensureParser(arrange: .ofUniversalPinyin)
    case .ofWadeGilesPinyin: composer.ensureParser(arrange: .ofWadeGilesPinyin)
    // 雙拼之組音區恆為漢語拼音：雙拼方案之選擇另由 `prefs.keyboardParser4Dualpin` 與
    // `prefs.dualpinSchemaJSON` 承載（見 `currentKeyboardParserType`）。
    case .ofDualpinCustom, .ofDualpinGBT17, .ofDualpinMSPY:
      composer.ensureParser(arrange: .ofHanyuPinyin)
    }
    composer.clear()
    composer.phonabetCombinationCorrectionEnabled = prefs.autoCorrectReadingCombination
      && !prefs.mixedAlphanumericalEnabled
  }

  public func clearComposerAndCalligrapher() {
    calligrapher.removeAll()
    composer.clear()
    // 僅重設內容：閂滯旗標之生命週期與緩衝區不同（見 `MixedAlnumConfig` 之註解）。
    mixedAlnumConfig.resetContent()
    strCodePointBuffer.removeAll()
  }

  func syncComposerWithMixedAlphanumericalBuffer() {
    var rebuiltComposer = composer
    rebuiltComposer.clear()
    guard !mixedAlphanumericalBuffer.isEmpty else {
      composer = rebuiltComposer
      return
    }
    let isFullyParserCovered = mixedAlphanumericalBuffer.allSatisfy {
      rebuiltComposer.inputValidityCheck(charStr: $0.description)
    }
    guard isFullyParserCovered else {
      composer = rebuiltComposer
      return
    }
    // 逐鍵消化時是否強制聲介韻調之輸入順序，**隨「依槽序鍵入判定讀音」之偏好啟停**（P274）：
    // 啟用時（預設）凡槽序倒退之鍵即應被拒（`receiveSequence` 於拒絕處 `break`，故槽內只留
    // 最長之合法前段）——不設此閘則「以別鍵補滿槽位」之殘段會被就地吸納而看似合法（實測：
    // `us` 之投影成 ㄋㄧ、與 `su` 無從分辨），下游遂把非讀音之緩衝當成讀音素材。停用者
    // 回到舊制，該投影照舊以計數式消化、亂序之鍵就地吸納（聲韻並擊）。
    rebuiltComposer.enforceCSVTOrdering = prefs.mixedAlnumJudgeReadingsBySequentialRawKeyOrder
    rebuiltComposer.receiveSequence(mixedAlphanumericalBuffer, isRomaji: false)
    if !rebuiltComposer.isPronounceable {
      rebuiltComposer.clear()
    }
    composer = rebuiltComposer
  }

  /// 就地增刪詞之後，需要就地更新游標上下文單元圖資料。
  public func updateUnigramData() -> Bool {
    (try? assembler.assignNodes(updateBehavior: .refreshExisting)) != nil
  }

  /// 警告：該參數僅代指組音區/組筆區域與組字區在目前狀態下被視為「空」。
  public var isConsideredEmptyForNow: Bool {
    switch currentTypingMethod {
    case .haninKeyboardSymbol:
      true
    case .codePoint, .romanNumerals:
      strCodePointBuffer.isEmpty
    case .vChewingFactory:
      assembler.isEmpty
        && isComposerOrCalligrapherEmpty
    }
  }

  /// 要拿給 Homa 使用的特殊游標位址，用於各種與節點判定有關的操作。
  /// - Remark: 該參數僅用於節點判定與 POM 查詢，不得直接替代候選字詞清單 API 所需的原始 cursor 資料。
  public var actualNodeCursorPosition: Int {
    // 防止指向虛位；`assembler.length` 表示最前端的虛位（cursor 可達）。
    // `actualNodeCursorPosition` 應回傳對應 `assembler.keys.indices` 的真實索引。
    let validIndices = assembler.keys.indices
    let atFrontEdge = assembler.isCursorAtAssemblerEdge(direction: .front)
    let atRearEdge = assembler.isCursorAtAssemblerEdge(direction: .rear)
    let delta = ((atFrontEdge || !prefs.useRearCursorMode) && !atRearEdge ? 1 : 0)
    let pos = Swift.min(
      assembler.cursor - delta,
      validIndices.last ?? validIndices.upperBound
    )
    return Swift.max(pos, 0)
  }

  public var homaCandidateCursorType: SengenComposition.Assembler.CandidateCursor {
    switch prefs.useRearCursorMode {
    case false where assembler.isCursorAtAssemblerEdge(direction: .rear): .placedRear
    case true where assembler.isCursorAtAssemblerEdge(direction: .front): .placedFront
    case false: .placedFront
    case true: .placedRear
    }
  }

  public func activePOMCandidateValues() -> [String] {
    retrievePOMSuggestions(apply: false).map { $0.1.current }
  }

  // MARK: - Extracted methods and functions (Tekkon).

  var isComposerOrCalligrapherEmpty: Bool {
    if !strCodePointBuffer.isEmpty { return false }
    if !mixedAlphanumericalBuffer.isEmpty { return false }
    // 雙拼之待配首鍵雖不住注拼槽，仍是已經顯示於組字區的組字素材（同混打緩衝之理）。
    if dualpinPendingDisplayText != nil { return false }
    return prefs.cassetteEnabled ? calligrapher.isEmpty : composer.isEmpty
  }

  /// 獲取與當前注音排列或拼音輸入種類有關的標點索引鍵，以英數下畫線「_」結尾。
  var currentKeyboardParser: String { currentKeyboardParserType.name + "_" }
  /// 標點／符號查表所用之方案名前綴（通常與 `currentKeyboardParser` 同值）。
  ///
  /// ★ P309：雙拼雖有自己的方案槽，**其標點資料仍住漢語拼音方案之下**
  /// （`_punctuation_HanyuPinyin_,`）：語言模型內既無 `_punctuation_DualpinMSPY_,`、
  /// 亦無裸前綴之 `_punctuation_,` 可退（實測兩者 `hasUnigrams` 皆為 false，遂令雙拼狂打之
  /// 標點鍵一律落於 `A9BFF20E` 之 error 退回、且素材不被消費）。事主 2026-10-14 裁定
  /// 「雙拼的標點走漢語拼音標點處理方法」，故**雙拼狂打生效時**改報拼音槽之方案名。
  ///
  /// 非狂打之雙拼**不在**此列：彼時標點之查表本即落空，其後之 error 退回亦不觸發
  /// （素材已於退位時消費），故本鍵逕交使用者端插入——正是 P302 之語意，不可奪之。
  var punctuationQueryParser: String {
    guard currentKeyboardParserType.isDualpin, isFuriousTypingModeEffective else {
      return currentKeyboardParser
    }
    let parser = KeyboardParser(rawValue: prefs.keyboardParser) ?? .ofHanyuPinyin
    return parser.name + "_"
  }

  /// 當前實際採用之注拼槽排列。
  ///
  /// 雙拼係**拼音打字之加掛模式**，不自成一種打字中樞：拼音側方案（`parser.isPinyin`）成立、
  /// 且 `prefs.dualpinEnabledForPinyinTyping` 開啟時，實際佈局改由 `keyboardParser4Dualpin`
  /// 承載；否則一概沿用 `prefs.keyboardParser`。如此一來，「拼音方案之選擇」與「雙拼方案之
  /// 選擇」各自獨立、互不覆寫（詳見 `UserDef.kKeyboardParser4Dualpin`）。
  var currentKeyboardParserType: KeyboardParser {
    let parser = KeyboardParser(rawValue: prefs.keyboardParser) ?? .ofStandard
    guard parser.isPinyin, prefs.dualpinEnabledForPinyinTyping else { return parser }
    guard let dualpin = KeyboardParser(rawValue: prefs.keyboardParser4Dualpin),
          dualpin.isDualpin
    else { return .ofDualpinMSPY }
    return dualpin
  }

  /// 返回前一個游標位置的可解析的漢字筆畫。
  /// 返回的內容分別是：「完整讀音」「去掉聲調的讀音」「是否有聲調」。
  var previousParsableCalligraph: String? {
    if assembler.cursor == 0 { return nil }
    let cursorPrevious = max(assembler.cursor - 1, 0)
    return assembler.actualKeys[cursorPrevious]
  }

  /// 返回前一個游標位置的可解析的漢字讀音。
  /// 返回的內容分別是：「完整讀音」「去掉聲調的讀音」「是否有聲調」。
  var previousParsableReading: (String, String, Bool)? {
    if assembler.cursor == 0 { return nil }
    let cursorPrevious = max(assembler.cursor - 1, 0)
    let rawData = assembler.actualKeys[cursorPrevious]
    let components = rawData.map(\.description)
    var hasIntonation = false
    for neta in components {
      let char = neta.unicodeScalars.first
      guard let char else { return nil }
      if !Tekkon.allowedPhonabets.contains(char) || neta == " " { return nil }
      if Tekkon.allowedIntonations.contains(char) { hasIntonation = true }
    }
    if hasIntonation, components.count == 1 { return nil } // 剔除純聲調之情形
    let rawDataSansIntonation = hasIntonation ? components.dropLast(1).joined() : rawData
    return (rawData, rawDataSansIntonation, hasIntonation)
  }

  var readingForDisplay: String {
    let currentReading = inlineReadingForCompositionBuffer
    guard !prefs.cassetteEnabled else { return currentReading }
    return currentReading.isEmpty ? mixedAlphanumericalBuffer : currentReading
  }

  /// 游標最前方正在組裝的注音讀音預覽。供中英混打模式的 Tooltip 使用。
  ///
  /// 呈現規則沿用 Tooltip 既有之讀音呈現：注音以教科書式呈現（輕聲前置）；
  /// 僅當「以漢語拼音顯示組字區讀音」偏好啟用、且該 Tooltip 以橫排呈現時，才改以漢語拼音
  /// 呈現——而該式即**組字區讀音欄那一式**（數字標調附於尾端、`ü` 作 `v`）。
  ///
  /// - Important: **讀音之來源優先取混打緩衝之量測**（`mixedAlnumBufferPendingReading`）——
  ///   混打側之素材住 ASCII 緩衝區，而注拼槽只是其投影，且該投影於「整段未被詞庫採納」時
  ///   即被打字機清空（實測 `su;`＝ㄋㄧㄤ 之投影已空、緩衝仍在）⇒ 只讀注拼槽者，凡多鍵之
  ///   混打緩衝皆無讀音可示、Tooltip 遂整窗收起（P277 起「Tooltip 只承載讀音」即顯此病）。
  ///   緩衝非讀音（殘段）時才退回注拼槽之內容（單鍵起頭者兩者同值）。
  /// - Important: 轉換取「**未完成讀音**」專用之版本（`convertReadingForHanyuPinyinDisplay`，
  ///   不補陰平記號、**不**轉教材式標調）：該讀音可能只是單聲母之前綴，補記會得 `m1`
  ///   這類無母音可附調號之殘形。該選擇與選字窗頂端之「未完成讀音」pane 同源，兩處不得
  ///   各養一份判準；標記狀態之完整讀音則另走 `IMEStateParsed.convertReadingForTooltip(_:)`。
  /// 與 `readingForDisplay` 之差別：本值不做「注拼槽為空時回退為混輸 ASCII 緩衝**原文**」
  /// 的處置——回退者僅及該緩衝之**讀音**量測。
  var inlineReadingPreview: String {
    // 磁帶模式之讀音鍵不是注音、拼音模式之顯示來自羅馬字緩衝：兩者皆沿用組字區呈現。
    guard !prefs.cassetteEnabled, !composer.isPinyinMode else {
      return inlineReadingForCompositionBuffer
    }
    let prefersHanyuPinyin = prefs.showHanyuPinyinInCompositionBuffer
      && (prefs.alwaysShowTooltipTextsHorizontally || !InputSession.isVerticalTyping)
    if let pending = mixedAlnumBufferPendingReading {
      return IMEStateParsed.convertReadingForHanyuPinyinDisplay(
        pending,
        isHanyuPinyin: prefersHanyuPinyin
      )
    }
    return IMEStateParsed.convertReadingForHanyuPinyinDisplay(
      composer.getComposition(isHanyuPinyin: false),
      isHanyuPinyin: prefersHanyuPinyin
    )
  }

  /// 注拼槽（磁帶模式下為組筆區）當前內容之原始讀音，供組字區顯示使用。
  /// 不含 Tooltip 之教科書式標調轉換。
  private var inlineReadingForCompositionBuffer: String {
    if !prefs.cassetteEnabled {
      return composer.getInlineCompositionForDisplay(
        isHanyuPinyin: prefs.showHanyuPinyinInCompositionBuffer
      )
    }
    if !prefs.showTranslatedStrokesInCompositionBuffer { return calligrapher }
    return calligrapher.map(\.description).map {
      currentLM.convertCassetteKeyToDisplay(char: $0)
    }.joined()
  }

  func isInvalidEdgeCursorSituation(givenCursor: Int? = nil) -> Bool {
    let cursorToCheck = givenCursor ?? assembler.cursor
    // prefs.useRearCursorMode 為 0 (false) 時（macOS 注音選字），最後方的游標位置不合邏輯。
    // prefs.useRearCursorMode 為 1 (true) 時（微軟新注音選字），最前方的游標位置不合邏輯。
    // 註（沿文字書寫方向）：cursor == 0 為最後方（後端）、cursor == length 為最前方（前端）；行文有歧義時可改稱「後方盡頭」「前方盡頭」。
    // 方法遵循 `assembler.isCursorAtAssemblerEdge(` 的實作（`.front` ⇔ `cursor == length`、`.rear` ⇔ `cursor == 0`）。
    switch prefs.useRearCursorMode {
    case false where cursorToCheck == 0: return true
    case true where cursorToCheck == assembler.length: return true
    default: return false
    }
  }

  /// 獲取當前標記得範圍。這個函式只能是函式、而非只讀變數。
  /// - Returns: 當前標記範圍。
  func currentMarkedRange() -> Range<Int> {
    assembler.currentMarkedRange()
  }

  /// 偵測是否出現游標切斷組字區內字符的情況
  func isCursorCuttingChar(isMarker: Bool = false) -> Bool {
    assembler.isCursorCuttingChar(isMarker: isMarker)
  }

  /// 用以組建關聯詞語陣列的函式，生成的內容不包含重複的結果。
  /// - Parameter pairs: 給定的詞音配對陣列。
  /// - Returns: 抓取到的關聯詞語陣列。
  /// 不會是 nil，但那些負責接收結果的函式會對空白陣列結果做出正確的處理。
  func generateArrayOfAssociates(withPairs pairs: [SengenComposition.CandidatePair]) -> [(
    keyArray: [String],
    value: String
  )] {
    currentLM.lxQuerier.associatedCandidates(forPairs: pairs)
  }

  /// 用以組建關聯詞語陣列的函式，生成的內容不包含重複的結果。
  /// - Parameter pair: 給定的詞音配對。
  /// - Returns: 抓取到的關聯詞語陣列。
  /// 不會是 nil，但那些負責接收結果的函式會對空白陣列結果做出正確的處理。
  func generateArrayOfAssociates(withPair pair: SengenComposition.CandidatePair) -> [(
    keyArray: [String],
    value: String
  )] {
    currentLM.lxQuerier.associatedCandidates(forPair: pair)
  }

  /// 用來計算離當前游標最近的一個節點邊界的距離的函式。
  /// - Parameter direction: 文字輸入方向意義上的方向。
  /// - Returns: 邊界距離。
  func getStepsToNearbyNodeBorder(direction: SengenComposition.Assembler.TypingDirection) -> Int {
    let (currentCursor, currentMarker) = (assembler.cursor, assembler.marker)
    try? assembler.jumpCursorBySegment(to: direction)
    let newCursor = assembler.cursor
    let result = abs(newCursor - currentCursor)
    // 還原游標位置。
    assembler.cursor = currentCursor
    assembler.marker = currentMarker
    return result
  }

  /// 獲取候選字詞（包含讀音）陣列資料內容。
  func generateArrayOfCandidates(fixOrder: Bool = true) -> [CandidateInState] {
    /// 警告：不要對游標前置風格使用 nodesCrossing，否則會導致游標行為與 macOS 內建注音輸入法不一致。
    /// 微軟新注音輸入法的游標後置風格也是不允許 nodeCrossing 的。
    let rawCandidates = fetchRawQueriedCandidatesFromAssembler()
    var arrCandidates = rawCandidates.map(\.pair)
    // 注音狂打之簡拼整詞候選：由 copilot 窗交棒至標準選字窗之後，組字器內只剩單注音格鍵，
    // 該窗之候選係由既成節點推得（full match 之檢索）⇒ 整詞候選會消失。此處以與 copilot 窗
    // 同源之簡拼查詢（逐位置前綴）補上並置前；其後之去重與段數降冪排序沿用既有管線。
    let furiousFrontCandidates = furiousZhuyinAbbreviationCandidatesForStandardWindow
    if !furiousFrontCandidates.isEmpty {
      arrCandidates = furiousFrontCandidates + arrCandidates
    }

    /// 原理：nodes 這個回饋結果包含一堆子陣列，分別對應不同詞長的候選字。
    /// 這裡先對陣列排序、讓最長候選字的子陣列的優先權最高。
    /// 這個過程不會傷到子陣列內部的排序。
    if arrCandidates.isEmpty { return .init() }
    // 決定是否根據漸退記憶模組的建議來調整候選字詞的順序。
    let skipPOMHandling: Bool = fixOrder
      || !prefs.fetchSuggestionsFromPerceptionOverrideModel
      || prefs.useSCPCTypingMode
      || currentTypingMethod != .vChewingFactory
    #if !SENGEN_YUKIBA_EXCLUSIVE_BUILD
    switch skipPOMHandling {
    case false:
      let arrSuggestedUnigrams: [(String, SengenComposition.Gram)] = retrievePOMSuggestions(
        apply: false,
        rawCandidates: rawCandidates
      )
      let arrSuggestedCandidates: [SengenComposition.CandidatePair] = arrSuggestedUnigrams.map {
        SengenComposition.CandidatePair(
          keyArray: $0.1.keyArray,
          value: $0.1.current
        )
      }

      let rawCandidateSignatures: Set<SengenComposition.CandidatePair> = Set(
        arrCandidates.map(makeCanonicalPair(from:))
      )
      let filteredSuggestedCandidates = arrSuggestedCandidates.filter {
        rawCandidateSignatures.contains(makeCanonicalPair(from: $0))
      }
      arrCandidates = filteredSuggestedCandidates + arrCandidates
      arrCandidates = deduplicateCandidatesPreservingOrder(arrCandidates)
      arrCandidates = arrCandidates.stableSort { $0.keyArray.count > $1.keyArray.count }
    case true: break
    }

    #endif
    // The normal native lane may reorder actual candidates, but cannot
    // manufacture window-only Han entries absent from the composition grid.
    #if SENGEN_T1_R6_ASSETS
    let requiresNativeCandidate = assembler.yukibaExclusiveEnabled && !prefs.useSCPCTypingMode
      && !prefs.cassetteEnabled && !isFuriousTypingModeEffective
    #else
    let requiresNativeCandidate = false
    #endif
    if currentTypingMethod == .vChewingFactory,
       let eTenCandidates = segregateCandidatesForETenDOS(from: arrCandidates) {
      eTenSequenceEnforcement: if prefs.enforceETenDOSCandidateSequence || prefs.useSCPCTypingMode {
        let seq4ETen = currentLM.lxQuerier.supplementalValues(
          for: eTenCandidates.reading,
          strategy: .configuredLookup
        )
        guard !seq4ETen.isEmpty else { break eTenSequenceEnforcement }
        let arrSeq4ETen: [SengenComposition.CandidatePair] = seq4ETen.compactMap { value in
          if requiresNativeCandidate {
            // Preserve the actual node's glyph bytes (including compatibility
            // forms), and respect the user's existing filters and vocabulary.
            return eTenCandidates.singleSegments.first {
              $0.value.unicodeScalars.elementsEqual(value.unicodeScalars)
            }
          }
          return .init(key: eTenCandidates.reading, value: value)
        }
        arrCandidates = eTenCandidates.longerSegments + deduplicateCandidatesPreservingOrder(
          arrSeq4ETen + eTenCandidates.singleSegments
        )
      } else if !requiresNativeCandidate {
        let supplementalCandidates = supplementalETenSingleKanjiCandidates(
          reading: eTenCandidates.reading,
          existingSingleSegments: eTenCandidates.singleSegments
        )
        // 關閉強制排序時，保留既有候選順序，只把倚天獨有的單漢字候選補到尾端。
        if !supplementalCandidates.isEmpty {
          arrCandidates.append(contentsOf: supplementalCandidates)
        }
      }
    }

    if !skipPOMHandling, !prefs.enforceETenDOSCandidateSequence {
      let timestamp = Date().timeIntervalSince1970
      let groups = Dictionary(grouping: arrCandidates.indices, by: { arrCandidates[$0].keyArray })
      for (readings, indices) in groups where indices.count > 1 {
        let usage = currentLM.confirmedUsage(readings: readings, timestamp: timestamp)
        guard !usage.isEmpty else { continue }
        var candidates = indices.map { arrCandidates[$0] }
        for index in candidates.indices.dropFirst() {
          var position = index
          while position > max(0, index - 2),
                usage[candidates[position].value, default: 0]
                  > usage[candidates[position - 1].value, default: 0],
                !SengenComposition.SengenMemoryPolicy.bypassesAutomaticPersonalization(
                  value: candidates[position - 1].value, readingCount: readings.count
                ) {
            candidates.swapAt(position, position - 1)
            position -= 1
          }
        }
        for (index, candidate) in zip(indices, candidates) { arrCandidates[index] = candidate }
      }
    }

    #if SENGEN_YUKIBA_RUNTIME
    // Only reorder the SAME reading group, preserving the user's fixed order
    // and Eten preference. Require a currently applicable exact memory that
    // is already reflected in the assembled text; never inject a new candidate.
    if !fixOrder,!prefs.enforceETenDOSCandidateSequence,!skipPOMHandling,
      UserDefaults.standard.bool(forKey:"SengenYukibaNativePrimaryTrialEnabled"),
      !assembler.assembledSentence.contains(where: \.isExplicit),
      canRecordCompositionMemory {
      let readings=assembler.keys.map(\.first)
      if assembler.keys.allSatisfy({$0.count==1}) {
        let decision=currentLM.sengenNativeExactMemory(readings:readings,
          precedingContext:assembler.sengenPrecedingContext,timestamp:Date().timeIntervalSince1970)
        let surface:String?
        switch decision {
        case .learned(let value),.temporary(let value):surface=value
        case .none,.unavailable:surface=nil
        }
        if let surface,assembler.assembledSentence.values.joined()==surface {
          let pair=SengenComposition.CandidatePair(keyArray:readings,value:surface)
          let selected=arrCandidates.contains(pair) ? pair :
            assembler.assembledSentence.findGram(at:actualNodeCursorPosition)?.gram.asCandidatePair
          if let selected,let from=arrCandidates.firstIndex(of:selected),
            let to=arrCandidates.firstIndex(where:{$0.keyArray==selected.keyArray}),from>to {
            // Rotate group positions only; do not reorder other reading groups.
            let group=arrCandidates.indices.filter{arrCandidates[$0].keyArray==selected.keyArray && $0<=from}
            for i in group.indices.dropFirst().reversed() {arrCandidates[group[i]]=arrCandidates[group[i-1]]}
            arrCandidates[to]=selected
          }
        }
      }
    }
    #endif
    return arrCandidates.map { ($0.keyArray, $0.value) }
  }

  /// 移除重複候選字詞（以讀音 + 詞值做鍵），維持原順序。
  func deduplicateCandidatesPreservingOrder(
    _ candidates: [SengenComposition.CandidatePair]
  )
    -> [SengenComposition.CandidatePair] {
    var seen = Set<SengenComposition.CandidatePair>()
    return candidates.filter { candidate in
      let signature = makeCanonicalPair(from: candidate)
      if seen.contains(signature) { return false }
      seen.insert(signature)
      return true
    }
  }

  private func segregateCandidatesForETenDOS(
    from candidates: [SengenComposition.CandidatePair]
  )
    -> (singleSegments: [SengenComposition.CandidatePair], longerSegments: [SengenComposition.CandidatePair], reading: String)? {
    var (singleSegments, longerSegments): ([SengenComposition.CandidatePair], [SengenComposition.CandidatePair]) = ([], [])
    var singleReadings = Set<String>()
    candidates.forEach { currentPair in
      switch currentPair.keyArray.count {
      case 1:
        if let currentReading = currentPair.keyArray.first {
          singleReadings.insert(currentReading)
          singleSegments.append(currentPair)
        }
      case 2...: longerSegments.append(currentPair)
      default: break // 空 keyArray 候選不合規，直接跳過。
      }
    }
    guard singleReadings.count == 1, let reading = singleReadings.first else { return nil }
    return (singleSegments, longerSegments, reading)
  }

  private func supplementalETenSingleKanjiCandidates(
    reading: String,
    existingSingleSegments: [SengenComposition.CandidatePair]
  )
    -> [SengenComposition.CandidatePair] {
    let existingValues = Set(existingSingleSegments.map(\.value))
    var insertedValues = Set<String>()
    return currentLM.lxQuerier.supplementalValues(
      for: reading,
      strategy: .configuredLookup
    ).compactMap { currentValue in
      guard currentValue.count == 1 else { return nil }
      guard currentValue.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }) else {
        return nil
      }
      guard !existingValues.contains(currentValue), !insertedValues.contains(currentValue) else {
        return nil
      }
      insertedValues.insert(currentValue)
      return .init(key: reading, value: currentValue)
    }
  }

  /// 將 POM 建議過濾成適合覆寫的單元圖，會剔除分數低於當前原始候選的項目。
  func filterPOMAppendables(
    from suggestion: LXAssembly.OverrideSuggestion,
    rawCandidates: [SengenComposition.CandidatePairWeighted]
  )
    -> [(String, SengenComposition.Gram)] {
    guard !suggestion.isEmpty else { return [] }

    let separator = assembler.separator
    let rawLookup = rawCandidates.reduce(into: [SengenComposition.CandidatePair: Double]()) { partialResult, item in
      let signature = makeCanonicalPair(from: item.pair)
      let currentScore = item.weight
      if let existingScore = partialResult[signature] {
        partialResult[signature] = max(existingScore, currentScore)
      } else {
        partialResult[signature] = currentScore
      }
    }

    return suggestion.candidates.compactMap { candidate in
      let keyString = candidate.keyArray.joined(separator: separator)
      let suggestedUnigram = SengenComposition.Gram(
        keyArray: candidate.keyArray,
        value: candidate.value,
        score: candidate.probability
      )
      let signature = makeCanonicalPair(keyArray: candidate.keyArray, value: suggestedUnigram.current)
      if let rawScore = rawLookup[signature], suggestedUnigram.probability < rawScore {
        return nil
      }
      return (keyString, suggestedUnigram)
    }
  }

  // Preview may recall only from a revision-checked detached snapshot.
  // Existing write/learning checks are unchanged.
  var canRecallCompositionMemory: Bool {
    if let preview = session as? InputSession, preview.isRecoveryPreview {
      return preview.hasVerifiedRecoverySourceSnapshot
    }
    return canRecordCompositionMemory
  }

  var canRecordCompositionMemory: Bool {
    if (session as? InputSession)?.isRecoveryPreview == true { return false }
    if (session as? InputSession)?.host.isSecureInputActive() == true {
      suppressesCompositionMemory = true
      pendingSengenCharacterSelections.removeAll()
      pendingYukibaLocalSelections.removeAll()
      (self as? InputHandler)?.pendingYukibaRejection = nil
      pendingExactCorrection = nil
    }
    return !suppressesCompositionMemory
  }

  func stageSengenSelection(
    _ candidate: SengenComposition.CandidatePair, from original: [SengenComposition.GramInPath], at position: Int
  ) {
    guard canRecordCompositionMemory else { return }
    // A subsequent selection invalidates the previous uncommitted rejection.
    (self as? InputHandler)?.pendingYukibaRejection = nil
    SengenInputFlowDiagnostics.record("memory.selection.received")
    let corrected = assembler.assembledSentence
    let readings = corrected.flatMap(\.keyArray)
    let text = corrected.map(\.value).joined()
    guard prefs.fetchSuggestionsFromPerceptionOverrideModel,
          let hit = corrected.findGram(at: position), hit.gram.isExplicit,
          readings == original.flatMap(\.keyArray)
    else {
      SengenInputFlowDiagnostics.record("memory.selection.ineligible")
      return
    }
    let learningAllowed=currentLM.sengenAllowsAutomaticLearning(readings:candidate.keyArray,surface:candidate.value)
    if learningAllowed,candidate.keyArray.count == 1, candidate.value.count == 1,
       let reading = candidate.keyArray.first, !reading.isEmpty, !reading.hasPrefix("_"),
       !hit.gram.isReadingMismatched, hit.gram.asCandidatePair == candidate,
       !SengenComposition.SengenMemoryPolicy.bypassesAutomaticPersonalization(value: candidate.value, readingCount: 1) {
      pendingSengenCharacterSelections[hit.range.lowerBound] = candidate
    }
    if assembler.yukibaExclusiveEnabled && SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey) {
      let anchor = candidate.keyArray.count == 1 ? min(position, readings.count - 1) : hit.range.lowerBound
      guard assembler.yukibaHasExplicitSelection(candidate, at: anchor), !hit.gram.isReadingMismatched,
        candidate.value.count==candidate.keyArray.count,
        !candidate.keyArray.contains(where:{$0.hasPrefix("_")}) else {return}
      if let handler=self as? InputHandler {
        // Reconcile old anchors by exact identity before adding the new
        // selection; a moved duplicate must not inherit someone else's slot.
        var surviving=assembler.yukibaResolveManualEvidence(handler.pendingYukibaSelectionEvidence)
        guard let evidence=assembler.yukibaManualSelectionEvidence(candidate,at:anchor) else {return}
        surviving[anchor]=evidence
        handler.pendingYukibaSelectionEvidence=surviving.sorted(by:{$0.key<$1.key}).map(\.value)
        pendingYukibaLocalSelections=surviving.mapValues(\.candidate)
      } else {
        pendingYukibaLocalSelections[anchor]=candidate
      }
      // Keep the verified manual anchor for composition and scope exclusion,
      // but do not create positive or negative learning from this rare reading.
      if !learningAllowed {
        pendingExactCorrection=nil
        return
      }
      if let handler=self as? InputHandler,(1...32).contains(readings.count),
        let originalHit=original.findGram(at:anchor),
        !originalHit.gram.isReadingMismatched,!originalHit.gram.isExplicit {
        typealias R=YukibaLocalMemoryScope.Rejection
        let span=originalHit.range.count
        let wordReadings=originalHit.gram.keyArray
        // The positive scope resolver is authoritative for newly paired
        // contextual prefixes. Retain legacy safe prefix cases until the
        // bounded store can express all remaining local scopes.
        var explicitPositions=Set<Int>(),offset=0
        for gram in original {
          if gram.isExplicit {explicitPositions.formUnion(offset..<offset+gram.segLength)}
          offset+=gram.segLength
        }
        var rejection:R?
        if readings.count == 1, anchor == 0, span == 1, wordReadings == candidate.keyArray {
          rejection=R.captureIsolated(readings:readings,rejected:originalHit.gram.value,
            selected:candidate.value,wasExplicit:false)
        }
        if rejection == nil, original.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}),
          corrected.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}),
          R.lookupContext(assembler.sengenPrecedingContext) != "" {
          rejection=R.capturePairedPrefix(readings:readings,original:original.values.joined(),corrected:text,
            manualStart:anchor,manualLength:candidate.keyArray.count,manualSurface:candidate.value,
            precedingContext:assembler.sengenPrecedingContext,
            lexicalSpans:assembler.yukibaVerifiedWordSpans(surface:text,readings:readings),
            explicitPositions:explicitPositions)
        }
        if rejection == nil,originalHit.range.lowerBound>0,
          original.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}),
          corrected.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}),
          originalHit.range.upperBound<=readings.count,
          Array(readings[originalHit.range])==wordReadings,
          candidate.keyArray.count<=readings.count-anchor,
          Array(readings[anchor..<anchor+candidate.keyArray.count])==candidate.keyArray {
          let verified=candidate.keyArray.count==1 &&
            assembler.yukibaVerifiedWordSpans(surface:text,readings:readings).contains(originalHit.range)
          rejection=R.captureWithinComposition(readings:readings,original:original.values.joined(),
            corrected:text,wordStart:originalHit.range.lowerBound,wordLength:span,
            manualStart:anchor,manualLength:candidate.keyArray.count,manualSurface:candidate.value,
            precedingContext:assembler.sengenPrecedingContext,verifiedWordSpan:verified,wasExplicit:false)
        } else if rejection == nil,originalHit.range.lowerBound==0,anchor==0,span==candidate.keyArray.count,wordReadings==candidate.keyArray {
          rejection=R.capture(readings:candidate.keyArray,rejected:originalHit.gram.value,
            selected:candidate.value,precedingContext:assembler.sengenPrecedingContext,
            start:0,wasExplicit:false)
        } else if rejection == nil,originalHit.range.lowerBound==0,candidate.keyArray.count==1,(2...4).contains(span),span<=readings.count,
          wordReadings==Array(readings.prefix(span)),text.count==readings.count,
          (0..<span).contains(anchor),wordReadings[anchor]==candidate.keyArray[0],
          assembler.sengenPrecedingContext != nil {
          let verified=assembler.yukibaVerifiedWordSpans(surface:text,readings:readings).contains(0..<span)
          rejection=R.captureSingleInPrefix(readings:wordReadings,rejected:originalHit.gram.value,
            selected:String(text.prefix(span)),selectedOffset:anchor,manualGlyph:candidate.value,
            precedingContext:assembler.sengenPrecedingContext,verifiedWordSpan:verified,wasExplicit:false)
        }
        if explicitPositions.isEmpty,
          original.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}),
          corrected.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}),
          candidate.keyArray.count<=readings.count-anchor,
          Array(readings[anchor..<anchor+candidate.keyArray.count])==candidate.keyArray {
          let context=assembler.sengenPrecedingContext
          let prior=original.values.joined()
          if (context == nil || !R.lookupContext(context).isEmpty),
            currentLM.sengenNativeExactMemory(readings:readings,precedingContext:context,
              timestamp:handler.sengenMemoryNow ?? Date().timeIntervalSince1970) == .learned(prior),
            let wholeEdit=R.captureWholeLearnedEdit(readings:readings,original:prior,corrected:text,
              manualStart:anchor,manualSurface:candidate.value,precedingContext:context) {
            // The witnessed whole winner, not an unrelated local prefix, caused this correction.
            rejection=wholeEdit
          }
        }
        // For a short whole composition, pair only the explicit edit. No
        // context-free singleton is learned from inside a longer sentence.
        if rejection?.isWholeLearnedEdit != true,readings.count>=2,readings.count<=8,explicitPositions.isEmpty,
          assembler.sengenPrecedingContext==nil,
          let whole=R.captureWholeLearnedEdit(readings:readings,original:original.values.joined(),
            corrected:text,manualStart:anchor,manualSurface:candidate.value,precedingContext:nil,learnedWinner:false) {
          rejection=whole
        }
        if let rejection {
          handler.pendingYukibaRejection=(rejection,anchor,assembler.totalAssemblyRequests,readings,
            ObjectIdentifier(currentLM),currentLM.sengenYukibaReadOnlyRevision)
        }
      }
      pendingExactCorrection=nil
      SengenInputFlowDiagnostics.record("memory.local.selection.staged")
      return
    }
    guard learningAllowed, corrected.allSatisfy({
      currentLM.sengenAllowsAutomaticLearning(readings:$0.keyArray,surface:$0.value)
    }) else {pendingExactCorrection=nil;return}
    guard let key = exactReadingKey(for: corrected) else {
      SengenInputFlowDiagnostics.record("memory.selection.ineligible")
      return
    }
    pendingExactCorrection = (key, text, text, readings)
    SengenInputFlowDiagnostics.record("memory.selection.staged")
  }

  func rememberConfirmedUsage(_ text: String) {
    guard canRecordCompositionMemory, prefs.fetchSuggestionsFromPerceptionOverrideModel, !text.isEmpty else { return }
    let path = assembler.assembledSentence
    guard path.totalKeyCount <= 32, path.map(\.value).joined() == text else { return }
    let timestamp = Date().timeIntervalSince1970
    if text.count >= 2 {
      currentLM.updateRememberedWordUsage(
        text: text, readings: path.flatMap(\.keyArray), context: assembler.sengenPrecedingContext,
        timestamp: timestamp, saveCallback: pomSaveCallback
      )
    }
    var seen = Set<SengenComposition.CandidatePair>()
    let characterSelections = pendingSengenCharacterSelections
    pendingSengenCharacterSelections.removeAll()
    for (position, candidate) in characterSelections {
      guard let hit = path.findGram(at: position), hit.range.lowerBound == position,
            hit.gram.isExplicit, !hit.gram.isReadingMismatched, hit.gram.asCandidatePair == candidate,
            seen.insert(candidate).inserted
      else { continue }
      currentLM.recordSengenConfirmedUsage(
        readings: candidate.keyArray, text: candidate.value, timestamp: timestamp
      )
    }
    for gram in path where gram.value.count >= 2 && !gram.isReadingMismatched
      && gram.value.count == gram.keyArray.count
      && !gram.keyArray.contains(where: { $0.hasPrefix("_") })
      && !SengenComposition.SengenMemoryPolicy.bypassesAutomaticPersonalization(
        value: gram.value, readingCount: gram.keyArray.count
      ) {
      guard seen.insert(gram.asCandidatePair).inserted else { continue }
      currentLM.recordSengenConfirmedUsage(
        readings: gram.keyArray, text: gram.value, timestamp: timestamp
      )
    }
    if !seen.isEmpty { pomSaveCallback?() }
  }

  @discardableResult
  func rememberCommittedExactCorrection(_ text: String) -> Bool {
    guard canRecordCompositionMemory else { return false }
    // Concrete session delivery uses a one-shot post-insertion confirmation.
    // Preserve existing usage accounting; do not consume manual selections
    // until the actual commit call captures the verified scope.
    if session is InputSession, assembler.yukibaExclusiveEnabled &&
      SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey) {
      // Native usage accounting is captured with the final path and
      // performed only after the verified client insertion dispatch.
      return false
    }
    let local=pendingYukibaLocalSelections
    pendingYukibaLocalSelections.removeAll()
    rememberConfirmedUsage(text)
    if assembler.yukibaExclusiveEnabled && SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey) {
      return commitYukibaLocalSelections(local,text:text)
    }
    guard let pending = pendingExactCorrection else { return false }
    guard text.count >= 2, pending.text == text,
          assembler.assembledSentence.allSatisfy({currentLM.sengenAllowsAutomaticLearning(readings:$0.keyArray,surface:$0.value)}),
          exactReadingKey(for: assembler.assembledSentence) == pending.key,
          assembler.assembledSentence.flatMap(\.keyArray) == pending.readings
    else {
      SengenInputFlowDiagnostics.record("memory.commit.mismatch")
      return false
    }
    pendingExactCorrection = nil
    guard prefs.fetchSuggestionsFromPerceptionOverrideModel else { return false }
    let timestamp = Date().timeIntervalSince1970
    let readings = pending.readings.joined(separator: "-")
    let previouslyRemembered = currentLM.rememberedCorrections().contains {
      $0.text == text && $0.readings == readings
    }
    if currentLM.exactCorrection(for: pending.key, timestamp: timestamp) == pending.payload { return false }
    let shortLong = SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey)
    if shortLong, currentLM.shortSengenCorrection(for: pending.key, timestamp: timestamp) == pending.payload {
      // Do not refresh the first confirmation timestamp or promote early.
      return false
    }
    prefs.failureFlagForPOMObservation = true
    defer { prefs.failureFlagForPOMObservation = false }
    currentLM.recordSengenCorrection(key: pending.key, payload: pending.payload, timestamp: timestamp,
      shortLong: shortLong)
    if let active = session as? InputSession {
      guard let url = active.host.pomDataURL(active.inputMode),
            currentLM.saveSengenMemory(toURL: url) else {
        SengenInputFlowDiagnostics.record("memory.commit.saveFailed")
        return false
      }
    } else {
      pomSaveCallback?()
    }
    SengenInputFlowDiagnostics.record("memory.commit.recorded")
    guard !previouslyRemembered,
          currentLM.rememberedCorrections().contains(where: { $0.key == pending.key && $0.text == text })
    else { return false }
    if shortLong { return true } // A committed multi-node correction need not be a whole-word gram.
    return currentLM.lxQuerier.grams(for: pending.readings.map { .singleKey($0) }).contains { $0.current == text }
  }

  /// Only explicit, still-present manual selections qualify; append may
  /// supply the right neighbor before commit. Never infer a learned event
  /// from automatic output, nor use unrelated characters as confirmation.
  private func yukibaLocalSelectionCandidates(_ selections:[Int:SengenComposition.CandidatePair],text:String,
    precedingContext:String?=nil,contextVerified:Bool=false,reuseConfirmationAt:Double?=nil)
    ->(candidates:[String:String],crossBoundaryKeys:Set<String>) {
    guard !selections.isEmpty,canRecordCompositionMemory,
      prefs.fetchSuggestionsFromPerceptionOverrideModel else {return ([:],[])}
    let path=assembler.assembledSentence
    guard path.values.joined()==text,
      path.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}) else {return ([:],[])}
    let readings=path.flatMap(\.keyArray)
    let chars = Array(text)
    guard chars.count == readings.count else { return ([:],[]) }
    let spans=assembler.yukibaVerifiedWordSpans(surface:text,readings:readings)
    SengenInputFlowDiagnostics.record("memory.local.segmentation syllables=\(readings.count) words=\(spans.count) available=\(!spans.isEmpty ? 1 : 0)")
    var restrictedManualPositions=Set<Int>()
    for (position,candidate) in selections where !currentLM.sengenAllowsAutomaticLearning(readings:candidate.keyArray,surface:candidate.value) {
      guard position>=0,position<=readings.count,candidate.keyArray.count<=readings.count-position else {continue}
      restrictedManualPositions.formUnion(position..<position+candidate.keyArray.count)
    }
    var offset=0
    for gram in path {
      if !currentLM.sengenAllowsAutomaticLearning(readings:gram.keyArray,surface:gram.value) {
        restrictedManualPositions.formUnion(offset..<offset+gram.segLength)
      }
      offset += gram.segLength
    }
    var pending=[String:String]()
    var conflicts=Set<String>()
    var crossBoundaryKeys=Set<String>()
    for (position,candidate) in selections.sorted(by:{$0.key<$1.key}) {
      let end = position + candidate.keyArray.count
      guard position >= 0, end <= readings.count,
        currentLM.sengenAllowsAutomaticLearning(readings:candidate.keyArray,surface:candidate.value),
        assembler.yukibaHasExplicitSelection(candidate, at: position),
        Array(readings[position..<end]) == candidate.keyArray,
        String(chars[position..<end]).unicodeScalars.elementsEqual(candidate.value.unicodeScalars)
      else { continue }
      func stage(_ key:String,_ surface:String) {
        if let old=pending[key],old != surface {conflicts.insert(key)}
        pending[key]=surface
      }
      var scope=YukibaLocalMemoryScope.resolve(text:text,readings:readings,
        start:position,length:candidate.keyArray.count,lexicalSpans:spans).flatMap { scope in
          restrictedManualPositions.contains(where:{ (scope.start..<scope.start+scope.readings.count).contains($0) }) ? nil : scope
        }
      // Only one explicit single-glyph choice: ambiguous multi-selection
      // commits keep the original policy. Reuse an existing ticket only;
      // do not turn the alternative window into a new learning record.
      if selections.count==1,candidate.keyArray.count==1,let now=reuseConfirmationAt,
        let primary=scope,let primaryKey=primary.commitKey(precedingContext:precedingContext,verified:contextVerified),
        currentLM.exactCorrection(for:primaryKey,timestamp:now) != primary.surface,
        currentLM.sengenConfirmationTicket(key:primaryKey,timestamp:now)==nil,
        let alternative=YukibaLocalMemoryScope.reusableConfirmationScope(text:text,readings:readings,
          anchor:position,primary:primary,precedingContext:precedingContext,contextVerified:contextVerified,
          hasTicket:{ possible,key in
            !restrictedManualPositions.contains(where:{(possible.start..<possible.start+possible.readings.count).contains($0)}) &&
              currentLM.sengenAllowsAutomaticLearning(readings:possible.readings,surface:possible.surface) &&
              currentLM.sengenAllowsMemoryRecall(readings:possible.readings,surface:possible.surface) &&
              currentLM.sengenConfirmationTicket(key:key,timestamp:now)?.surface.unicodeScalars.elementsEqual(possible.surface.unicodeScalars)==true
          },sameObservation:{ localKey,wholeKey in
            // Both candidates already passed the exact surface, scope and
            // admission checks above. Correlate only their first verified event.
            guard let local=currentLM.sengenConfirmationTicket(key:localKey,timestamp:now),
              let whole=currentLM.sengenConfirmationTicket(key:wholeKey,timestamp:now) else {return false}
            return local.firstCommitID==whole.firstCommitID && local.first==whole.first
          }),
        let key=alternative.commitKey(precedingContext:precedingContext,verified:contextVerified) {
        scope=alternative
        crossBoundaryKeys.insert(key)
      }
      let contextualPrefix = scope?.start==0 && precedingContext != nil
      if readings.count==1,!contextualPrefix,candidate.keyArray.count==1,candidate.value.count==1,
        let reading=candidate.keyArray.first,
        let key=SengenShortLongMemoryPolicy.shortChoiceKey(reading:reading),
        YukibaLocalMemoryScope.isHan(candidate.value) {
        // The old permanent-personalization particle exclusion does NOT
        // apply to explicitly selected, expiring soft preferences.
        stage(key,candidate.value)
      }
      if let scope,
        let key=scope.commitKey(precedingContext:precedingContext,verified:contextVerified) {
        stage(key,scope.surface)
      }
    }
    // A compact composition explicitly corrected and then submitted is a
    // separate remembered phrase. Do not reduce it to the last homophone.
    // The whole span is also a prefix: it must obey the same verified
    // preceding-context contract as a manually selected prefix. Never
    // create a context-free whole record from a contextual correction.
    if (2...8).contains(readings.count),!pending.isEmpty,conflicts.isEmpty,
      restrictedManualPositions.isEmpty, chars.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}),
      currentLM.sengenAllowsAutomaticLearning(readings:readings,surface:text),
      let whole=YukibaLocalMemoryScope.resolve(text:text,readings:readings,start:0,length:readings.count),
      let key=whole.commitKey(precedingContext:precedingContext,verified:contextVerified) {
      if let old=pending[key],old != text {conflicts.insert(key)}
      else {pending[key]=text}
    }
    return (pending.filter { !conflicts.contains($0.key) },crossBoundaryKeys.subtracting(conflicts))
  }

  private func commitYukibaLocalSelections(_ selections:[Int:SengenComposition.CandidatePair],text:String)->Bool {
    let pending=yukibaLocalSelectionCandidates(selections,text:text).candidates
    let now=(self as? InputHandler)?.sengenMemoryNow ?? Date().timeIntervalSince1970
    var changed=false, promoted=false
    prefs.failureFlagForPOMObservation=true
    defer {prefs.failureFlagForPOMObservation=false}
    for key in pending.keys.sorted() {
      guard let value=pending[key],
        currentLM.exactCorrection(for:key,timestamp:now) != value,
        currentLM.shortSengenCorrection(for:key,timestamp:now) != value else {continue}
      currentLM.recordSengenCorrection(key:key,payload:value,timestamp:now,shortLong:true)
      changed=true
      if !SengenShortLongMemoryPolicy.isShortChoiceKey(key),currentLM.exactCorrection(for:key,timestamp:now)==value {promoted=true}
    }
    guard changed else {return false}
    SengenInputFlowDiagnostics.record("memory.local.commit.recorded")
    if let active=session as? InputSession {
      guard let url=active.host.pomDataURL(active.inputMode),
        currentLM.saveSengenMemory(toURL:url) else {return false}
    } else {pomSaveCallback?()}
    return promoted
  }

  /// Capture before the assembler is cleared. The returned closure is
  /// consumed once, after the same client insertion call returns. IMK has
  /// no success acknowledgement; this is dispatch evidence, not readback.
  func prepareYukibaCommitConfirmation(_ text:String) -> (() -> Bool)? {
    guard let active=session as? InputSession,active.isCurrentSession,
      active.inputMode == .imeModeCHT,!active.isASCIIMode,!active.isServingIMEItself,
      assembler.yukibaExclusiveEnabled,
      SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey),
      canRecordCompositionMemory,prefs.fetchSuggestionsFromPerceptionOverrideModel,
      !prefs.cassetteEnabled,!isFuriousTypingModeEffective else { return nil }
    let path=assembler.assembledSentence
    let readings=path.flatMap(\.keyArray)
    guard (1...32).contains(readings.count),path.values.joined()==text,
      text.count==readings.count,assembler.actualKeys==readings,
      path.allSatisfy({!$0.isReadingMismatched && $0.value.count==$0.segLength}),
      readings.allSatisfy({!$0.isEmpty && !$0.hasPrefix("_")}),
      text.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}) else {return nil}
    // Production commits require original selection identity, not a
    // coincidentally matching glyph at a stale numeric position.
    let manual: [Int:SengenComposition.CandidatePair]
    if let handler=self as? InputHandler {
      manual=assembler.yukibaResolveManualEvidence(handler.pendingYukibaSelectionEvidence).mapValues(\.candidate)
    } else {manual=pendingYukibaLocalSelections}
    let pendingRejection=(self as? InputHandler)?.pendingYukibaRejection
    (self as? InputHandler)?.pendingYukibaRejection = nil
    let context=assembler.sengenPrecedingContext
    // Re-read once, before insertion; no cached fallback or context guess authorizes v3.
    let contextVerified = context.map { expected in
      active.sengenVerifiedPrecedingTextProvider?()?.hasSuffix(expected)==true
    } == true
    let now=(self as? InputHandler)?.sengenMemoryNow ?? Date().timeIntervalSince1970
    // Do not alter a paired rejection's positive key at commit time.
    let plan=yukibaLocalSelectionCandidates(manual,text:text,
      precedingContext:context,contextVerified:contextVerified,
      reuseConfirmationAt:pendingRejection?.evidence.usesPairedPositiveScope==true ? nil : now)
    var verifiedCandidates=plan.candidates
    pendingYukibaLocalSelections.removeAll()
    let lm=currentLM
    var confirmedRejection:YukibaLocalMemoryScope.Rejection?
    if let pending=pendingRejection,let chosen=manual[pending.anchor],
      lm.sengenAllowsAutomaticLearning(readings:chosen.keyArray,surface:chosen.value),
      pending.assembly==assembler.totalAssemblyRequests,pending.readings==readings,
      pending.lexicon==ObjectIdentifier(lm),pending.revision==lm.sengenYukibaReadOnlyRevision,
      (!pending.evidence.usesPairedPositiveScope || verifiedCandidates[pending.evidence.key]==pending.evidence.selected),
      pending.anchor>=0,pending.anchor+chosen.keyArray.count<=pending.evidence.readings.count,
      pending.evidence.readings.count<=readings.count,
      (pending.evidence.readings.count != 1 || readings.count == 1),
      assembler.yukibaHasExplicitSelection(chosen,at:pending.anchor),
      Array(readings[pending.anchor..<pending.anchor+chosen.keyArray.count])==chosen.keyArray,
      String(Array(text)[pending.anchor..<pending.anchor+chosen.keyArray.count])
        .unicodeScalars.elementsEqual(chosen.value.unicodeScalars),
      pending.evidence.matches(readings:Array(readings.prefix(pending.evidence.readings.count)),
        surface:String(text.prefix(pending.evidence.readings.count)),
        context:readings.count==1 ? "" : YukibaLocalMemoryScope.Rejection.lookupContext(context),
        verified:pending.evidence.context.isEmpty || contextVerified) {
      confirmedRejection=pending.evidence
      // Promote the corrected whole through the existing manual-confirmation policy,
      // not through a globally competing unrelated fragment.
      if pending.evidence.isWholeLearnedEdit, pending.evidence.readings==readings,
        let positiveKey=SengenShortLongMemoryPolicy.exactKey(readings:readings,
          precedingContext:pending.evidence.context.isEmpty ? nil : pending.evidence.context),
        lm.sengenAllowsAutomaticLearning(readings:readings,surface:text),
        verifiedCandidates[positiveKey]==nil {
        verifiedCandidates[positiveKey]=text
      }
    }
    let candidates=verifiedCandidates
    // Only a genuinely accepted final manual span can clear a matching
    // internal prefix rejection. Do not clear on an automatic path.
    let rejectionContext=YukibaLocalMemoryScope.Rejection.lookupContext(context)
    var acceptedPrefixes=[(readings:[String],surface:String)]()
    if rejectionContext.isEmpty || contextVerified {
      let chars=Array(text)
      for (anchor,chosen) in manual.sorted(by:{$0.key<$1.key}) {
        guard anchor>0,anchor<readings.count,
          lm.sengenAllowsAutomaticLearning(readings:chosen.keyArray,surface:chosen.value),
          !rejectionContext.isEmpty || anchor>=2,
          !chosen.keyArray.isEmpty,chosen.keyArray.count<=readings.count-anchor,
          assembler.yukibaHasExplicitSelection(chosen,at:anchor) else {continue}
        let end=anchor+chosen.keyArray.count
        guard Array(readings[anchor..<end])==chosen.keyArray,
          String(chars[anchor..<end]).unicodeScalars.elementsEqual(chosen.value.unicodeScalars)
        else {continue}
        acceptedPrefixes.append((Array(readings[..<end]),String(chars[..<end])))
      }
    }
    // A verified manual positive scope can also reverse the identical
    // contextual prefix rejection, including the neighbor-expanded case.
    if contextVerified,!rejectionContext.isEmpty,readings.count>=2 {
      for end in 2...readings.count {
        let prefix=Array(readings.prefix(end)),surface=String(text.prefix(end))
        guard let key=SengenShortLongMemoryPolicy.exactKey(readings:prefix,precedingContext:rejectionContext),
          candidates[key]==surface else {continue}
        if !acceptedPrefixes.contains(where:{$0.readings==prefix && $0.surface==surface}) {
          acceptedPrefixes.append((prefix,surface))
        }
      }
    }
    let id=UUID()
    var tickets=[String:SengenShortLongMemoryPolicy.ConfirmationTicket]()
    for (key,value) in candidates {
      if let ticket=lm.sengenConfirmationTicket(key:key,timestamp:now),ticket.surface==value {
        tickets[key]=ticket
      }
    }
    // Only a temporary memory used by the final exact route can confirm.
    // A regular route may independently produce the same text.
    var implicitTicket: SengenShortLongMemoryPolicy.ConfirmationTicket?
    if manual.isEmpty, !path.contains(where: \.isExplicit),
      assembler.lastExclusiveOutcome == .exactMemory,
      let request = (self as? InputHandler)?.yukibaTemporaryMemoryRequest,
      request.assembly == assembler.totalAssemblyRequests,
      request.lexicon == ObjectIdentifier(lm),
      request.revision == lm.sengenYukibaReadOnlyRevision,
      request.context == context,
      (!request.ticket.key.hasPrefix("sengen-exact-v3:") || contextVerified),
      request.ticket.surface.unicodeScalars.elementsEqual(text.unicodeScalars),
      SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: context) == request.ticket.key ||
      SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: nil) == request.ticket.key {
      implicitTicket = request.ticket
    }
    var implicitTickets: [String: SengenShortLongMemoryPolicy.ConfirmationTicket] = [:]
    if let implicitTicket { implicitTickets[implicitTicket.key] = implicitTicket }
    if manual.isEmpty, !path.contains(where: \.isExplicit),
      let request = (self as? InputHandler)?.yukibaFragmentRequest,
      request.assembly == assembler.totalAssemblyRequests,
      request.lexicon == ObjectIdentifier(lm), request.revision == lm.sengenYukibaReadOnlyRevision,
      request.context == context {
      for fragment in assembler.lastYukibaFragmentEvidence {
        guard let key = fragment.confirmationKey,
          (!key.hasPrefix("sengen-exact-v3:") || contextVerified),
          let ticket = lm.sengenConfirmationTicket(key: key, timestamp: now),
          ticket.surface.unicodeScalars.elementsEqual(fragment.surface.unicodeScalars) else { continue }
        let span = Array(readings[fragment.start..<fragment.end])
        let ordinaryKey = SengenShortLongMemoryPolicy.exactKey(readings: span, precedingContext: nil)
        let contextualKey = fragment.start == 0
          ? SengenShortLongMemoryPolicy.exactKey(readings: span, precedingContext: context) : nil
        if key == ordinaryKey || key == contextualKey { implicitTickets[key] = ticket }
      }
    }
    #if DEBUG
    if manual.isEmpty {
      if !implicitTickets.isEmpty {
        SengenInputFlowDiagnostics.record("memory.confirmation.implicit.ticket_available")
      } else if assembler.lastExclusiveOutcome == .exactMemory {
        SengenInputFlowDiagnostics.record("memory.confirmation.implicit.exact_without_ticket")
      } else {
        SengenInputFlowDiagnostics.record("memory.confirmation.implicit.no_qualified_route")
      }
    }
    #endif
    let learnedUses=lm.sengenCommittedLearnedUses(text:text,readings:readings,
      precedingContext:contextVerified ? context : nil,timestamp:now)
    var confirmedPairs=Set<SengenComposition.CandidatePair>()
    for (position,candidate) in manual where candidate.keyArray.count==1 && candidate.value.count==1 &&
      lm.sengenAllowsAutomaticLearning(readings:candidate.keyArray,surface:candidate.value) {
      if let hit=path.findGram(at:position),hit.range.lowerBound==position,
        hit.gram.isExplicit,!hit.gram.isReadingMismatched,hit.gram.asCandidatePair==candidate,
        !SengenComposition.SengenMemoryPolicy.bypassesAutomaticPersonalization(value:candidate.value,readingCount:1) {
        confirmedPairs.insert(candidate)
      }
    }
    pendingSengenCharacterSelections.removeAll()
    for gram in path where gram.value.count>=2 && !gram.isReadingMismatched
      && gram.value.count==gram.keyArray.count
      && !gram.keyArray.contains(where:{$0.hasPrefix("_")})
      && !SengenComposition.SengenMemoryPolicy.bypassesAutomaticPersonalization(
        value:gram.value,readingCount:gram.keyArray.count) {
      confirmedPairs.insert(gram.asCandidatePair)
    }
    guard confirmedRejection != nil || !acceptedPrefixes.isEmpty || !candidates.isEmpty ||
      !implicitTickets.isEmpty || !learnedUses.isEmpty || !confirmedPairs.isEmpty else {return nil}
    let revision=lm.sengenYukibaReadOnlyRevision
    var consumed=false
    return { [weak active] in
      guard !consumed else {return false}
      consumed=true
      guard let active,active.isCurrentSession,active.inputMode == .imeModeCHT,
        !active.isASCIIMode,!active.host.isSecureInputActive(),
        active.inputHandler?.currentLM === lm,
        lm.sengenYukibaReadOnlyRevision==revision else {return false}
      let timestamp=active.inputHandler?.sengenMemoryNow ?? Date().timeIntervalSince1970
      guard timestamp.isFinite,timestamp>=now,let url=active.host.pomDataURL(active.inputMode),
        let capture=lm.beginSengenCommit(id:id,timestamp:timestamp,legacyURL:url) else {return false}
      var negativeChanged=false
      if timestamp.isFinite,timestamp>=now {
        for prefix in acceptedPrefixes {
          negativeChanged=lm.clearSengenAcceptedRejection(readings:prefix.readings,context:rejectionContext,
            selected:prefix.surface,timestamp:timestamp) || negativeChanged
        }
      }
      if readings.count==1, timestamp.isFinite,timestamp>=now,
        let chosen=manual[0], chosen.keyArray==readings, chosen.value==text,
        let key=SengenShortLongMemoryPolicy.shortChoiceKey(reading:readings[0]),
        candidates[key]==text {
        negativeChanged=lm.clearSengenAcceptedRejection(readings:readings,context:"",
          selected:text,timestamp:timestamp) || negativeChanged
      }
      if contextVerified,timestamp.isFinite,timestamp>=now,let chosen=manual[0],
        let key=SengenShortLongMemoryPolicy.exactKey(readings:chosen.keyArray,precedingContext:context),
        candidates[key]==chosen.value {
        negativeChanged=lm.clearSengenAcceptedRejection(readings:chosen.keyArray,context:context,
          selected:chosen.value,timestamp:timestamp) || negativeChanged
      }
      var changed=lm.recordSengenCommittedLearnedUses(learnedUses,timestamp:timestamp) || negativeChanged
      var promoted=false
      for key in implicitTickets.keys.sorted() {
        guard let ticket = implicitTickets[key],
          lm.confirmSengenVerifiedCommit(ticket,key:key,surface:ticket.surface,
            commitID:id,timestamp:timestamp,kind:.implicit) else { continue }
        promoted = true
        changed = true
      }
      for key in candidates.keys.sorted() {
        guard let value=candidates[key],lm.exactCorrection(for:key,timestamp:timestamp) != value else {continue}
        if let ticket=tickets[key],
          lm.confirmSengenVerifiedCommit(ticket,key:key,surface:value,commitID:id,
            timestamp:timestamp,kind:.manual) {
          changed=true;promoted=true;continue
        }
        // An alias can only consume the previously verified ticket.
        // Expired/stale/failed confirmation must never seed a new alias.
        if plan.crossBoundaryKeys.contains(key) {continue}
        if SengenShortLongMemoryPolicy.isShortChoiceKey(key) {
          if confirmedRejection?.key==key,confirmedRejection?.selected==value {
            lm.recordSengenVerifiedShortChoice(key:key,payload:value,commitID:id,timestamp:timestamp)
          } else {
            if lm.shortSengenCorrection(for:key,timestamp:timestamp)==value {continue}
            lm.recordSengenCorrection(key:key,payload:value,timestamp:timestamp,shortLong:true)
          }
        } else {
          lm.recordSengenVerifiedManualCorrection(key:key,payload:value,commitID:id,timestamp:timestamp)
        }
        changed=true
        if lm.exactCorrection(for:key,timestamp:timestamp)==value {promoted=true}
      }
      // Only attach after the matching positive actually entered this transaction.
      if let evidence=confirmedRejection,
         lm.recordSengenVerifiedRejection(evidence,commitID:id,timestamp:timestamp) {
        changed=true
        SengenInputFlowDiagnostics.record("memory.rejection.verified_dispatch")
        #if DEBUG
        active.inputHandler?.sengenRejectionTestObserver?(evidence,id)
        #endif
      }
      for pair in confirmedPairs.sorted(by: {
        ($0.keyArray.joined(separator:"-"),$0.value)<($1.keyArray.joined(separator:"-"),$1.value)
      }) {
        lm.recordSengenConfirmedUsage(readings:pair.keyArray,text:pair.value,timestamp:timestamp)
        changed=true
      }
      guard lm.finishSengenCommit(capture,changed:changed) else {return false}
      return promoted
    }
  }

  private func exactCorrectionKey(
    for path: [SengenComposition.GramInPath], allowExplicit: Bool = false
  ) -> String? {
    let count = path.totalKeyCount
    guard (2 ... 32).contains(count),
          path.allSatisfy({ (allowExplicit || !$0.isExplicit) && !$0.isReadingMismatched && $0.value.count == $0.segLength })
    else { return nil }
    let readings = path.flatMap(\.keyArray)
    guard readings.allSatisfy({ !$0.hasPrefix("_") }) else { return nil }
    return "sengen-exact-v1:" + readings.joined(separator: "\t") + "\n"
      + path.map(\.value).joined()
  }

  private func exactReadingKey(for path: [SengenComposition.GramInPath]) -> String? {
    guard (2 ... 32).contains(path.totalKeyCount),
          path.allSatisfy({ !$0.isReadingMismatched && $0.value.count == $0.segLength })
    else { return nil }
    let readings = path.flatMap(\.keyArray)
    guard readings.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("_") }) else { return nil }
    return SengenShortLongMemoryPolicy.exactKey(readings:readings,
      precedingContext:assembler.sengenPrecedingContext)
  }

  private func applyExactCorrection() -> Bool {
    let path = assembler.assembledSentence
    let timestamp = Date().timeIntervalSince1970
    let shortLong = SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey)
    if shortLong {
      guard canRecordCompositionMemory else { return false }
      if !path.contains(where: \.isExplicit), let key = exactReadingKey(for: path) {
        let learned = currentLM.exactCorrection(for: key, timestamp: timestamp)
        let temporary = currentLM.shortSengenCorrection(for: key, timestamp: timestamp)
        if let value = learned ?? temporary {
          // New and migrated learned entries also support real multi-node paths.
          // No fall-through to a less guarded whole-phrase override on failure.
          guard applySengenExactMemoryPath(value) else { return false }
          SengenInputFlowDiagnostics.record(learned == nil
            ? "memory.shortRecall.applied" : "memory.recall.applied")
          return true
        }
      }
    }
    if !shortLong, !path.contains(where: \.isExplicit),
       let key = exactReadingKey(for: path),
       let value = currentLM.exactCorrection(for: key, timestamp: timestamp) {
      let readings = path.flatMap(\.keyArray)
      let trial = assembler.copy
      if value.count == readings.count, trial.overrideCandidate(
        .init(keyArray: readings, value: value), at: 0,
        overrideType: .withSpecified, enforceRetokenization: true
      ), trial.assembledSentence.values.joined() == value {
        trial.limitExactRecallToCurrentReadings(original: assembler)
        assembler = trial
        SengenInputFlowDiagnostics.record("memory.recall.applied")
        return true
      }
    }
    guard assembler.sengenPrecedingContext == nil, let key = exactCorrectionKey(for: path),
          let payload = currentLM.exactCorrection(for: key, timestamp: Date().timeIntervalSince1970)
    else { return false }
    let readings = path.flatMap(\.keyArray)
    let trial = assembler.copy
    var expected = Array(path.map(\.value).joined())
    for edit in payload.split(separator: "\n") {
      let fields = edit.split(separator: "\t", maxSplits: 2)
      guard fields.count == 3, let start = Int(fields[0]), let length = Int(fields[1]),
            start >= 0, start < readings.count, length > 0, length <= readings.count - start
      else { return false }
      let range = start ..< start + length
      let value = String(fields[2])
      guard value.count == length,
            currentLM.sengenAllowsMemoryRecall(readings:Array(readings[range]),surface:value),
            trial.overrideCandidate(
              .init(keyArray: Array(readings[range]), value: value), at: start,
              overrideType: .withSpecified, enforceRetokenization: true
            )
      else { return false }
      expected.replaceSubrange(range, with: value)
    }
    guard trial.assembledSentence.map(\.value).joined() == String(expected) else { return false }
    trial.limitExactRecallToCurrentReadings(original: assembler)
    assembler = trial
    SengenInputFlowDiagnostics.record("memory.recall.applied")
    return true
  }

  /// 查詢漸退記憶，並依呼叫端要求套用。
  @discardableResult
  func retrievePOMSuggestions(
    apply: Bool,
    rawCandidates: [SengenComposition.CandidatePairWeighted]? = nil
  )
    -> [(String, SengenComposition.Gram)] {
    #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
    return []
    #else
    var arrResult = [(String, SengenComposition.Gram)]()
    /// 如果逐字選字模式有啟用的話，直接放棄執行這個函式。
    if prefs.useSCPCTypingMode { return arrResult }
    /// 如果這個開關沒打開的話，直接放棄執行這個函式。
    if !prefs.fetchSuggestionsFromPerceptionOverrideModel { return arrResult }
    // A successfully adopted event already enforced P1 and explicit locks.
    // Do not run the old post-route correction over its result.
    if assembler.yukibaExclusiveEnabled {return arrResult}
    if apply, assembler.primaryEventRouteProvider != nil, assembler.lastPrimaryRoute == .adopted {
      return arrResult
    }
    if apply, !isFuriousTypingModeEffective, applyExactCorrection() { return arrResult }
    guard currentLM.legacyPOMEnabled else { return arrResult }
    /// 獲取來自漸退記憶模組的建議結果
    /// 狂拼模式下以容錯查詢（逐段去聲調等值）取回記憶，使聲調桶／無調形代表鍵不致落空。
    let suggestion = currentLM.fetchPOMSuggestion(
      assembledResult: assembler.assembledSentence,
      cursor: actualNodeCursorPosition,
      timestamp: Date().timeIntervalSince1970,
      matchMode: isPinyinFuriousTypingModeEffective ? .toneInsensitivePrefix : .exact
    )
    // 以組字器實際返回的候選字詞權重來過濾 POM 建議：
    // 若建議的分數比當前候選的最高權重還低，則忽略以避免覆寫。
    let rawCandidates = rawCandidates ?? fetchRawQueriedCandidatesFromAssembler()
    // Do not let a previously remembered single grammar particle jump to the
    // top of the candidate list. The rest of the user's personal lexicon and
    // phrase memory remain fully active.
    let appendables = filterPOMAppendables(
      from: suggestion, rawCandidates: rawCandidates
    ).filter { item in
      !SengenComposition.SengenMemoryPolicy.bypassesAutomaticPersonalization(
        value: item.1.current,
        readingCount: item.1.keyArray.count
      )
    }
    arrResult.append(contentsOf: appendables)
    if apply {
      // P162／P181：POM 記憶對組句的影響已移交「統計路徑＋override 兜底」體系——n-gram 餵入
      // 隨 `kFetchSuggestionsFromPerceptionOverrideModel` 主開關（P182 起已無獨立開關）。
      // 此處為 contextual 記憶的自動套用處理：
      if let newestSuggestedCandidate = suggestion.candidates.last {
        if isFuriousTypingModeEffective {
          // P162（狂拼）：自動套用一律移交統計路徑——override 錨定會與狂拼的
          // trail／retokenization 語義衝突；contextual 記憶已由 DP 以 n-gram 自然選中。
          // 唯讀提取（arrResult）仍回傳、供候選窗置頂等消費端使用。
          return arrResult.stableSort { $0.1.probability > $1.1.probability }
        }
        // P181（非狂拼）：override 轉為統計路徑的兜底——當 DP 已於游標節點自然選中
        // 同一記憶詞時，不再重複以 override 錨定（消除「n-gram 加分＋override 錨定」
        // 雙重加成）；反之 DP 未選中時仍走下方 override 套用，維持「記憶詞必出」的
        // 既有 recall 體驗（P158 D.2.6 前置驗證：一般拼音／注音依賴 override 的直接浮現）。
        if newestSuggestedCandidate.previous != nil,
           assembler.assembledSentence
           .findGram(at: suggestion.overrideCursor ?? actualNodeCursorPosition)?
           .gram.value == newestSuggestedCandidate.value {
          return arrResult.stableSort { $0.1.probability > $1.1.probability }
        }
      }
      if !suggestion.isEmpty, let newestSuggestedCandidate = suggestion.candidates.last {
        // This path can install a high-score, persistent node override.
        // A legacy single-character suggestion must not preempt contextual ranking.
        if SengenComposition.SengenMemoryPolicy.bypassesAutomaticPersonalization(
          value: newestSuggestedCandidate.value,
          readingCount: newestSuggestedCandidate.keyArray.count
        ) {
          return arrResult.stableSort { $0.1.probability > $1.1.probability }
        }
        let overrideBehavior: SengenComposition.Node.OverrideType = suggestion.forceHighScoreOverride
          ? .withSpecified
          : .withTopGramScore
        let cursorForOverride = suggestion.overrideCursor ?? actualNodeCursorPosition
        var effectiveCursorForOverride = cursorForOverride
        if let gramHit = assembler.assembledSentence.findGram(at: cursorForOverride) {
          if gramHit.gram.keyArray.count > newestSuggestedCandidate.keyArray.count {
            // 當現有節點比 POM 建議長時（例：多段詞「多期」vs 單段詞「奇」），
            // 先將多段詞拆分為獨立單段詞，後續 literal override 才能正確匹配。
            let grams = gramHit.gram
            let values = grams.value.map(String.init)
            var pos = gramHit.range.lowerBound
            for (i, key) in grams.keyArray.enumerated() where i < values.count {
              _ = assembler.overrideCandidate(
                .init(keyArray: [key], value: values[i]),
                at: pos,
                overrideType: overrideBehavior,
                enforceRetokenization: false
              )
              // 記錄與 POM 建議 keyArray 一致的子位置，供後續 override 使用。
              if [key] == newestSuggestedCandidate.keyArray { effectiveCursorForOverride = pos }
              pos += 1
            }

            // 若建議會將現有節點縮短（short->long 替換），要求建議的分數
            // 必須明顯高於既有節點分數才允許套用（避免微小差異導致惡性覆寫）。
            let existingScore = gramHit.gram.score
            let suggestedScore = newestSuggestedCandidate.probability
            // 預設門檻：需要至少超越既有節點 0.5 分（可視為安全餘量）
            if !pomShortToLongAllowed(existingScore: existingScore, suggestedScore: suggestedScore) {
              return arrResult.stableSort { $0.1.probability > $1.1.probability }
            }
          }
        }
        // POM 建議的 keyArray 僅含 head reading（可能與實際候選的完整 keyArray 不符），
        // 因此一律使用 literal override（不查 keyArray）讓 Homa 按 value 搜尋重疊節點。
        _ = try? assembler.overrideCandidateLiteral(
          newestSuggestedCandidate.value,
          at: effectiveCursorForOverride,
          overrideType: overrideBehavior,
          enforceRetokenization: true
        )
      }
    }
    arrResult = arrResult.stableSort { $0.1.probability > $1.1.probability }
    return arrResult
    #endif
  }

  // MARK: - POM short->long replacement helper

  /// 判斷是否允許 POM 建議將現有節點由短取代為長（short->long）。
  ///
  /// 條件：建議分數必須超過既有節點分數加上安全餘量（margin）。
  func pomShortToLongAllowed(existingScore: Double, suggestedScore: Double) -> Bool {
    let requiredMargin = 0.5
    return suggestedScore > existingScore + requiredMargin
  }

  func letComposerAndCalligrapherDoBackSpace() {
    _ = prefs.cassetteEnabled
      ? calligrapher = String(calligrapher.dropLast(1))
      : composer.doBackSpace()
  }

  /// 生成標點符號索引鍵頭。
  /// - Parameter input: 輸入的按鍵訊號。
  /// - Returns: 生成的標點符號索引鍵頭。
  func generatePunctuationNamePrefix(withKeyCondition input: InputSignalProtocol) -> String? {
    if prefs.halfWidthPunctuationEnabled {
      let hasCtrlOrOption = input.isHoldingAny([.control, .option])
      return hasCtrlOrOption ? nil : "_half_punctuation_"
    }
    // 注意：這一行為 SHIFT+ALT+主鍵盤數字鍵專用，強制無視不同地區的鍵盤在這個按鍵組合下的符號輸入差異。
    // 但如果去掉「input.isMainAreaNumKey」這個限定條件的話，可能會影響其他依賴 Shift 鍵輸入的符號。
    if input.isMainAreaNumKey,
       input.commonKeyModifierFlags == [.option, .shift] {
      return "_shift_alt_punctuation_"
    }
    switch (input.isControlHeld, input.isOptionHeld) {
    case (true, true): return "_alt_ctrl_punctuation_"
    case (true, false): return "_ctrl_punctuation_"
    case (false, true): return "_alt_punctuation_"
    case (false, false): return "_punctuation_"
    }
  }

  /// 生成用以在詞庫內檢索標點符號按鍵資料的檢索字串陣列。
  /// - Parameter input: 輸入的按鍵訊號。
  /// - Returns: 生成的標點符號索引字串。
  func punctuationQueryStrings(input: InputSignalProtocol) -> [String]? {
    /// 如果仍無匹配結果的話，先看一下：
    /// - 是否是針對當前注音排列/拼音輸入種類專門提供的標點符號。
    /// - 是否是需要摁修飾鍵才可以輸入的那種標點符號。
    guard let punctuationNamePrefix = generatePunctuationNamePrefix(withKeyCondition: input) else {
      return nil
    }
    var result: [String] = []
    let inputText = input.text
    let parser = punctuationQueryParser
    let arrCustomPunctuations: [String] = [punctuationNamePrefix, parser, inputText]
    let customPunctuation: String = arrCustomPunctuations.joined()
    result.append(customPunctuation)
    /// 如果仍無匹配結果的話，看看這個輸入是否是不需要修飾鍵的那種標點鍵輸入。
    let arrPunctuations: [String] = [punctuationNamePrefix, inputText]
    let punctuation: String = arrPunctuations.joined()
    result.append(punctuation)
    return result
  }

  private func fetchRawQueriedCandidatesFromAssembler(
    filterOverride givenFilter: Assembler.CandidateFetchFilter? = nil
  )
    -> [SengenComposition.CandidatePairWeighted] {
    if let givenFilter {
      return assembler.fetchCandidates(filter: givenFilter)
    }
    switch prefs.useRearCursorMode {
    case false,
         true where assembler.isCursorAtAssemblerEdge(direction: .front):
      return assembler.fetchCandidates(filter: .endAt)
    case true,
         false where assembler.isCursorAtAssemblerEdge(direction: .rear):
      return assembler.fetchCandidates(filter: .beginAt)
    }
  }
}

extension InputHandlerProtocol {
  /// Homa 已內建上下文鞏固邏輯；LibVanguard 僅負責將當前游標風格轉譯給 Homa。
  func consolidateCursorContext(with theCandidate: SengenComposition.CandidatePair) {
    try? assembler.consolidateCandidateCursorContext(
      for: theCandidate,
      cursorType: homaCandidateCursorType
    )
  }

  /// 刪除鍵（dropKey）處理：該函式會在必要時判定「當前游標旁是否存在被手動覆寫的
  /// 節點（overridden node）」。若該情形成立，則會嘗試以兩個步驟回補使用者的手動
  /// 覆寫意圖，以防止 LM 或 Homa 重新分詞後導致選字被改變。
  ///
  /// 假設游標/候選/刪除方向的範例為：`(0, A1-B1-C1, front)` 與 `(3, X1-Y1-Z1, rear)`。
  /// 在刪除其中一個鍵後，期望的結果分別為 `(0, B1-C1)` 以及 `(2, X1-Y1)`。
  /// 然而，實際上，由於不同候選項之分數可能會導致排序變化，結果可能會變成
  /// `(0, B2-C2)` 與 `(2, X2-Y2)`。
  /// 類似情形還有：`(1, A1-B1-C1, front)` 與 `(2, X1-Y1-Z1, rear)`，
  /// 預期結果為 `(1, A1-C1)` 與 `(1, X1-Z1)`，但實際上可能因候選分數差異
  /// 而變成 `(1, A2-C2)` 與 `(1, X2-Z2)`。敝 API 得負責避免上述情況發生、
  /// 以維持使用者對手動覆寫（override）之預期行為。
  ///
  /// 回補策略：
  /// 1) 先判斷該刪除是否會導致游標切斷目前覆寫的節點。若是，則產生 KeyDropContext 上下文。
  /// 2) 若產生上下文成功，則先執行 `assembler.dropKey(direction:)`，再依序嘗試：
  ///    a. `reapplyCombined`：以整節新鍵陣列做整體覆寫，若成功則早早返回 true。
  ///    b. `reapplyPerKey`：若整節覆寫失敗，則對剩下每個子鍵做單鍵覆寫，嘗試維持使用者之覆寫意圖。
  ///
  /// 其他注意事項：
  /// - 當上下文無法建立時（例如該節點非手動覆寫、節點長度與讀音不對齊、或游標並非
  ///   位於切斷節點的情況），會回退至直接呼叫 `assembler.dropKey` 的行為。
  @discardableResult
  func dropKey(direction: Assembler.TypingDirection) -> Bool {
    // Bounded native structural edits already preserve original manual
    // provenance atomically. The old repair must not run a second time.
    if assembler.yukibaExclusiveEnabled,(1...32).contains(assembler.length) {
      return (try? assembler.dropKey(direction:direction)) != nil
    }
    // 先嘗試生成手動覆寫的上下文（如果是從選字窗手動覆寫而來），
    // 若無上下文，直接讓 Homa 處理 dropKey。
    let context = KeyDropContext.getManualOverrideKeyDropContext(
      for: direction,
      from: self
    )
    guard let context else {
      guard (try? assembler.dropKey(direction: direction)) != nil else { return false }
      return true
    }
    guard (try? assembler.dropKey(direction: direction)) != nil else { return false }
    guard !context.remainingKeys.isEmpty else { return true }

    if context.reapplyCombined(to: self) {
      return true
    }
    context.reapplyPerKey(to: self)
    return true
  }

  private func makeCanonicalPair(from pair: SengenComposition.CandidatePair) -> SengenComposition.CandidatePair {
    makeCanonicalPair(keyArray: pair.keyArray, value: pair.value)
  }

  private func makeCanonicalPair(keyArray: [String], value: String) -> SengenComposition.CandidatePair {
    SengenComposition.CandidatePair(keyArray: keyArray, value: value)
  }
}

// MARK: - Components for Popup Composition Buffer (PCB) Window.

/// 組字區文字上限。
/// - Remark: 該選項僅對不支援 IMKTextInput 協定的應用有用，就不交給 PrefMgr 了。
private let compositorWidthLimit = 20

extension InputHandlerProtocol {
  /// 在爬取組字結果之前，先將即將從組字區溢出的內容遞交出去。
  ///
  /// 在理想狀況之下，組字區多長都無所謂。但是，螢幕浮動組字窗的尺寸是有限的。
  /// 於是，有必要限定組字區的長度。超過該長度的內容會在組句之前先遞交出去，
  /// 使其不再記入最大相似度估算的估算對象範圍。
  /// 用比較形象且生動卻有點噁心的解釋的話，蒼蠅一邊吃一邊屙。
  var commitOverflownComposition: String {
    guard !assembler.assembledSentence.isEmpty,
          assembler.length > compositorWidthLimit,
          let session = session,
          session.clientMitigationLevel >= 2
    else { return "" }
    invalidateFuriousTrail() // 溢出遞交涉及組字器結構變更：狂拼 trail 失效。
    // 回頭在這裡插上對 Steam 的 Client Identifier 的要求。
    var textToCommit = ""
    while assembler.length > compositorWidthLimit {
      var delta = assembler.length - compositorWidthLimit
      let node = assembler.assembledSentence[0]
      if node.isReadingMismatched {
        delta = node.keyArray.count
        textToCommit += node.asCandidatePair.value
      } else {
        delta = min(delta, node.keyArray.count)
        textToCommit += node.asCandidatePair.value.map(\.description)[0 ..< delta].joined()
      }
      let newCursor = max(assembler.cursor - delta, 0)
      assembler.cursor = 0
      if !node.isReadingMismatched { consolidateCursorContext(with: node.asCandidatePair) }
      // 唯音不支援 Bigram，所以無須考慮前後節點「是否需要鞏固」。
      for _ in 0 ..< delta { try? assembler.dropKey(direction: .front) }
      assembler.cursor = newCursor
    }
    return textToCommit
  }
}
