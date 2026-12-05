// © 2026 川源文部院。
// 跨平台契約只使用 Swift 標準函式庫；不 import AppKit、InputMethodKit、Win32、CoreML。
// 這是未來適配器的介面，並非已移植完成的 Windows 輸入法。

/// Mac IMK／Windows TSF 將各自的按鍵事件轉換成標準化輸入動作。
/// 注音鍵盤配置及實體鍵碼由平台層處理，不出現在核心契約內。
public enum SengenCursorDirection: Sendable, Equatable {
  case backward
  case forward
}

public enum SengenInputAction: Sendable, Equatable {
  /// 插入已由平台鍵盤映射產生的一個注音輸入 token（或完成的讀音）。
  case insertPhonetic(String)
  case deleteBackward
  case moveCursor(SengenCursorDirection)
  case markPhrase(SengenCursorDirection)
  /// 候選序號一律使用 0 起算，由各平台 UI 轉換選字鍵。
  case selectCandidate(Int)
  case commit
  case cancel
}

public struct SengenDisplayCandidate: Sendable, Equatable {
  public let text: String
  public let reading: String

  public init(text: String, reading: String) {
    self.text = text
    self.reading = reading
  }
}

/// 快照由引擎產生，Windows／Mac 的視窗處理器只讀取呈現。
/// cursorUTF16Offset 由核心輸出 UTF-16 code unit 位置，對接原生文字 API；
/// 平台適配器負責邊界檢查及候選窗座標。
public struct SengenCompositionSnapshot: Sendable, Equatable {
  public let generation: UInt64
  public let preedit: String
  public let cursorUTF16Offset: Int
  public let candidates: [SengenDisplayCandidate]
  public let committedText: String?
  public let containsManualSelection: Bool

  public init(
    generation: UInt64,
    preedit: String,
    cursorUTF16Offset: Int,
    candidates: [SengenDisplayCandidate] = [],
    committedText: String? = nil,
    containsManualSelection: Bool = false
  ) {
    self.generation = generation
    self.preedit = preedit
    self.cursorUTF16Offset = cursorUTF16Offset
    self.candidates = candidates
    self.committedText = committedText
    self.containsManualSelection = containsManualSelection
  }
}

/// 由 Homa/Tekkon 所屬的各平台組裝層實作，不要求在此介面新增模型依賴。
/// 同一 session 接收到每次有效編輯後，generation 必須遞增。
public protocol SengenInputEngine: AnyObject {
  func process(_ action: SengenInputAction) -> SengenCompositionSnapshot
  func snapshot() -> SengenCompositionSnapshot
  func reset() -> SengenCompositionSnapshot
}

/// 神經模型與 Homa 之間的獨立資料契約，未直接結合平台 UI。
public struct SengenSentenceOption: Sendable, Equatable {
  public let text: String
  public let homaScore: Double

  public init(text: String, homaScore: Double) {
    self.text = text
    self.homaScore = homaScore
  }
}

/// 由引擎供給「少數已存在的候選句」，而非讓模型掃描所有詞庫。
public struct SengenRankingRequest: Sendable, Equatable {
  public let generation: UInt64
  public let options: [SengenSentenceOption]
  public let containsManualSelection: Bool

  public init(
    generation: UInt64,
    options: [SengenSentenceOption],
    containsManualSelection: Bool
  ) {
    self.generation = generation
    self.options = options
    self.containsManualSelection = containsManualSelection
  }
}

public struct SengenRankingDecision: Sendable, Equatable {
  public let generation: UInt64
  public let preferredIndex: Int
  /// 由各實作解讀的比較分數，本契約不要求固定的神經模型。
  public let confidence: Double

  public init(generation: UInt64, preferredIndex: Int, confidence: Double) {
    self.generation = generation
    self.preferredIndex = preferredIndex
    self.confidence = confidence
  }
}

/// 未來可由 Core ML、Windows 原生推論後端或完全不啟用模型的 null scorer 實作。
/// 輸入引擎不應在每個按鍵同步等待此介面；推論排程由平台層決定。
public protocol SengenSentenceReranker {
  func suggest(_ request: SengenRankingRequest) -> SengenRankingDecision?
}

/// 背景推論必須使用「當次組字版本」與人工選字標記避免過期覆寫。
/// 可用於 Mac／Windows 兩邊的 adapter，不能直接提交舊結果。
public enum SengenRankingSafety {
  public static func canApply(
    _ decision: SengenRankingDecision,
    request: SengenRankingRequest,
    latest: SengenCompositionSnapshot
  ) -> Bool {
    decision.generation == request.generation
      && decision.generation == latest.generation
      && !request.containsManualSelection
      && !latest.containsManualSelection
      && decision.preferredIndex >= 0
      && decision.preferredIndex < request.options.count
      && decision.confidence.isFinite
      && (0...1).contains(decision.confidence)
  }
}

/// Experimental worker policy only. This package is not linked into the macOS Release app.
public enum SengenNeuralBudgetPolicy {
  public static func shouldRequest(_ request: SengenRankingRequest) -> Bool {
    guard !request.containsManualSelection, (2...4).contains(request.options.count),
      Set(request.options.map(\.text)).count == request.options.count,
      request.options.allSatisfy({ !$0.text.isEmpty && $0.text.count <= 24 && $0.homaScore.isFinite }) else { return false }
    let scores = request.options.map(\.homaScore).sorted(by: >)
    return scores[0] - scores[1] <= 0.3
  }

  public static func canAccept(_ decision: SengenRankingDecision, request: SengenRankingRequest,
                              latest: SengenCompositionSnapshot, elapsedMilliseconds: Double,
                              deadlineMilliseconds: Double = 12) -> Bool {
    shouldRequest(request) && elapsedMilliseconds.isFinite && elapsedMilliseconds >= 0
      && deadlineMilliseconds.isFinite && deadlineMilliseconds > 0
      && elapsedMilliseconds <= deadlineMilliseconds && decision.confidence >= 0.75
      && SengenRankingSafety.canApply(decision, request: request, latest: latest)
  }
}
