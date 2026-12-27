// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SengenPersonalization

// MARK: - InputHandler

/// InputHandler 輸入調度模組。
public final class InputHandler: InputHandlerProtocol {
  // MARK: Lifecycle

  /// 初期化。
  public init(
    lx: LXAssembly.LXFacade,
    pref: PrefMgrProtocol,
    errorCallback: ((_ message: String) -> ())? = nil,
    filterabilityChecker: ((_ state: IMEStateData) -> Bool)? = nil,
    notificationCallback: ((_ message: String) -> ())? = nil,
    pomSaveCallback: (() -> ())? = nil,
    useSharedNarrator: Bool = true
  ) {
    self.prefs = pref
    self.currentLM = lx
    self.pomSaveCallback = pomSaveCallback
    self.errorCallback = errorCallback
    self.filterabilityChecker = filterabilityChecker
    self.notificationCallback = notificationCallback
    self.narrator = useSharedNarrator ? SessionHost.shared.narrator() : nil
    /// 組字器初期化（先用空閉包，待 self 完成初期化後再指定真正的閉包）。
    self.assembler = Assembler(
      gramQuerier: { _ in [] }
    )
    // Sengen: discourage only weakly justified changes to earlier text when
    // a new reading is appended. In-place editing keeps the original DP.
    assembler.appendStabilityEnabled = true
    assembler.sengenSemanticRankingEnabled = true
    #if SENGEN_YUKIBA_RUNTIME
    assembler.yukibaExclusiveEnabled = UserDefaults.standard.bool(forKey:"SengenYukibaExclusiveTrialEnabled")
    if assembler.yukibaExclusiveEnabled {
      assembler.yukibaExclusiveMemory = { [weak self] readings,context in
        guard Thread.isMainThread else {return nil}
        return MainActor.assumeIsolated {
          guard let self else { return nil }
          self.yukibaTemporaryMemoryRequest = nil
          guard self.canRecallCompositionMemory,self.pendingExactCorrection==nil,
            self.pendingSengenCharacterSelections.isEmpty,self.pendingYukibaLocalSelections.isEmpty,!self.isFuriousTypingModeEffective,
            SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey) else {return nil}
          let lm = self.currentLM
          let now = self.sengenMemoryNow
          switch lm.sengenNativeExactMemory(readings: readings, precedingContext: context, timestamp: now) {
          case .learned(let value):
            return value
          case .temporary(let value):
            // A preview may rank a temporary memory, but never obtains a
            // confirmation ticket that can be transferred or learned.
            if (self.session as? InputSession)?.isRecoveryPreview == true { return value }
            let keys = [SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: context),
                        SengenShortLongMemoryPolicy.exactKey(readings: readings, precedingContext: nil)]
            if let key = keys.compactMap({ $0 }).first(where: {
              lm.shortSengenCorrection(for: $0, timestamp: now) == value
            }), let ticket = lm.sengenConfirmationTicket(key: key, timestamp: now) {
              self.yukibaTemporaryMemoryRequest = (self.assembler.totalAssemblyRequests,
                ObjectIdentifier(lm), lm.sengenYukibaReadOnlyRevision, context, ticket)
            }
            return value
          case .none, .unavailable:
            return nil
          }
        }
      }
      assembler.yukibaShortChoices = { [weak self] readings in
        guard Thread.isMainThread else {return [:]}
        return MainActor.assumeIsolated {
          guard let self,self.canRecallCompositionMemory,self.pendingExactCorrection==nil,
            self.pendingSengenCharacterSelections.isEmpty,self.pendingYukibaLocalSelections.isEmpty,
            !self.isFuriousTypingModeEffective,
            SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey) else {return [:]}
          return self.currentLM.sengenNativeShortChoices(readings:readings,timestamp:self.sengenMemoryNow)
        }
      }
      assembler.yukibaRejections = { [weak self] readings,context in
        guard Thread.isMainThread else {return [:]}
        return MainActor.assumeIsolated {
          guard let self,self.canRecallCompositionMemory,self.pendingExactCorrection==nil,
            self.pendingSengenCharacterSelections.isEmpty,self.pendingYukibaLocalSelections.isEmpty,
            !self.isFuriousTypingModeEffective,
            SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey) else {return [:]}
          return self.currentLM.sengenNativeRejections(readings:readings,precedingContext:context,timestamp:self.sengenMemoryNow)
        }
      }
      assembler.yukibaMemoryFragments = { [weak self] readings,context in
        guard Thread.isMainThread else {return []}
        return MainActor.assumeIsolated {
          guard let self,self.canRecallCompositionMemory,self.pendingExactCorrection==nil,
            self.pendingSengenCharacterSelections.isEmpty,self.pendingYukibaLocalSelections.isEmpty,!self.isFuriousTypingModeEffective,
            SengenExperimentalFeatures.isEnabled(SengenExperimentalFeatures.shortLongMemoryKey) else {return []}
          let lm = self.currentLM
          let fragments = lm.sengenNativeMemoryFragments(readings:readings,
            precedingContext:context,timestamp:self.sengenMemoryNow)
          if (self.session as? InputSession)?.isRecoveryPreview != true {
            self.yukibaFragmentRequest = (self.assembler.totalAssemblyRequests, ObjectIdentifier(lm),
              lm.sengenYukibaReadOnlyRevision, context)
          }
          return fragments
        }
      }
    }
    #endif
    /// 同步組字器單個詞的幅節長度上限。
    assembler.maxSegLength = prefs.maxCandidateLength
    /// 將真正的 LM 查詢閉包綁至組字器。
    assembler.gramQuerier = { [weak self] keyArray in
      guard let self else { return [] }
      return self.currentLM.lxQuerier.grams(for: keyArray)
    }
    /// 將輕量級在庫檢查閉包綁至組字器，避免 insertKeys() 用完整查詢做 existence check。
    assembler.gramAvailabilityChecker = { [weak self] keyArray in
      guard let self else { return false }
      return self.currentLM.lxQuerier.hasGrams(for: keyArray)
    }
    /// 注拼槽初期化。
    ensureKeyboardParser()
  }

  // MARK: Public

  public typealias State = IMEState
  public typealias Session = InputSession

  public static var keySeparator: String { Assembler.theSeparator }

  public var isJISKeyboard: (() -> Bool)? = { SessionHost.shared.isKeyboardJIS() }

  /// 委任物件 (InputSession)，以便呼叫其中的函式。
  public weak var session: Session?
  public var prefs: PrefMgrProtocol
  public var errorCallback: ((String) -> ())?
  public var notificationCallback: ((String) -> ())?
  public var pomSaveCallback: (() -> ())?
  public var filterabilityChecker: ((_ state: IMEStateData) -> Bool)?
  public var markingTooltipGenerator: ((_ state: State) -> (tooltip: String, colorState: TooltipColorState))?
  public var narrator: (any SpeechNarratorProtocol)?

  /// 用來記錄「叫出選字窗前」的游標位置的變數。
  public var backupCursor: Int?
  /// 當前的打字模式。
  public var currentTypingMethod: TypingMethod = .vChewingFactory

  public var strCodePointBuffer = "" // 內碼輸入專用組碼區
  public var calligrapher = "" // 磁帶專用組筆區
  public var mixedAlnumConfig = MixedAlnumConfig() // 中英混打模式之執行期狀態
  public var furiousConfig = FuriousTypingConfig() // 狂拼模式之執行期狀態
  /// 雙拼模式之執行期狀態（方案快取＋鍵序翻譯器）。未選雙拼時為 `nil`。
  public var dualpinConfig: DualpinConfig?
  public var composer: Composer = .init() // 注拼槽
  public var suppressesCompositionMemory = false
  public var pendingSengenCharacterSelections: [Int: SengenComposition.CandidatePair] = [:]
  #if DEBUG
  var sengenMemoryTestClock: (() -> TimeInterval)?
  var sengenRejectionTestObserver: ((YukibaLocalMemoryScope.Rejection,UUID) -> Void)?
  #endif

  var sengenMemoryNow: TimeInterval {
    #if DEBUG
    if let sengenMemoryTestClock { return sengenMemoryTestClock() }
    #endif
    return Date().timeIntervalSince1970
  }

  var yukibaFragmentRequest: (assembly: UInt64, lexicon: ObjectIdentifier, revision: UInt64, context: String?)?
  var yukibaTemporaryMemoryRequest: (
    assembly: UInt64, lexicon: ObjectIdentifier, revision: UInt64, context: String?, ticket: SengenShortLongMemoryPolicy.ConfirmationTicket
  )?
  var pendingYukibaRejection: (evidence:YukibaLocalMemoryScope.Rejection,anchor:Int,
    assembly:UInt64,readings:[String],lexicon:ObjectIdentifier,revision:UInt64)?
  var pendingYukibaSelectionEvidence:[SengenComposition.ManualSelectionEvidence]=[]
  public var pendingYukibaLocalSelections:[Int:SengenComposition.CandidatePair]=[:] {
    didSet {if pendingYukibaLocalSelections.isEmpty {pendingYukibaSelectionEvidence.removeAll()}}
  }
  public var pendingExactCorrection: (key: String, payload: String, text: String, readings: [String])?
  public var assembler: Assembler // 組字器

  public var currentLM: LXAssembly.LXFacade {
    didSet {
      clear()
    }
  }
}
