// 川源輸入法｜雪牙 R0：純 Swift、平台無關、不可變候選格契約。
// SPDX-License-Identifier: MulanPSL-2.0
//
// R0 does not instantiate a decoder, contact an input client, or alter P1 memory.
// This file is deliberately NOT added to the macOS app's runtime dependencies.

/// 已完成注音解析、但尚未決定輸出中文字的音碼序列。
/// 不接收實體鍵碼、AppKit 狀態或已輸入的私人前文。
private enum YukibaR0Phonetics {
  /// Validate a single completed Bopomofo reading without introducing
  /// Chinese phonotactics or Taiwan-specific tone inference in this contract.
  static func isSyllable(_ text: String) -> Bool {
    let scalars = Array(text.unicodeScalars)
    guard !scalars.isEmpty && scalars.count <= 12 else { return false }
    let tones: Set<UInt32> = [0x02CA, 0x02C7, 0x02CB, 0x02D9]
    let toneCount = scalars.filter { tones.contains($0.value) }.count
    guard toneCount <= 1 else { return false }
    if toneCount == 1 && !tones.contains(scalars[scalars.count - 1].value) {
      return false
    }
    let phonemes = scalars.filter { !tones.contains($0.value) }
    return !phonemes.isEmpty && phonemes.allSatisfy { (0x3105...0x3129).contains($0.value) }
  }
}

public struct YukibaReadingInput: Sendable, Equatable {
  public let generation: UInt64
  public let syllables: [String]
  public let containsManualSelection: Bool

  public init?(
    generation: UInt64,
    syllables: [String],
    containsManualSelection: Bool = false
  ) {
    // R0 supports the empty composition and at most 64 completed syllables.
    guard syllables.count <= 64,
      syllables.allSatisfy(YukibaR0Phonetics.isSyllable)
    else { return nil }
    self.generation = generation
    self.syllables = syllables
    self.containsManualSelection = containsManualSelection
  }
}

/// 詞庫來源僅供辨認；個人選字記憶由 PR #35 的獨立模組負責。
public enum YukibaLexiconOrigin: String, Sendable, Equatable {
  case factory
  /// Merged candidate from the legacy LXFacade. Its individual origin may
  /// include factory, user phrases, or other enabled sources.
  case legacyMerged
  /// Existing, separately validated MOE Concised Dictionary supplement.
  /// It is a read-only lexical candidate source, NOT neural training text.
  case moeConcised
  case userDictionary
  case supplemental
}

/// 一個候選邊佔用音碼的半開區間 [start, end)。
/// ID 須在同一格內唯一，避免相同字面但不同讀音被誤合併。
public struct YukibaCandidateEdge: Sendable, Equatable {
  public let id: String
  public let start: Int
  public let end: Int
  public let syllables: [String]
  public let text: String
  public let lexicalScore: Double
  public let origin: YukibaLexiconOrigin

  public init?(
    id: String,
    start: Int,
    end: Int,
    syllables: [String],
    text: String,
    lexicalScore: Double,
    origin: YukibaLexiconOrigin
  ) {
    guard !id.isEmpty, !text.isEmpty,
      start >= 0, end > start, end - start == syllables.count,
      lexicalScore.isFinite, !syllables.contains(where: \.isEmpty)
    else { return nil }
    self.id = id
    self.start = start
    self.end = end
    self.syllables = syllables
    self.text = text
    self.lexicalScore = lexicalScore
    self.origin = origin
  }
}

/// 只接收與指定輸入完全一致的邊；不把「讀音不符」候選偷偷加入格。
public struct YukibaCandidateLattice: Sendable, Equatable {
  public let input: YukibaReadingInput
  public let edges: [YukibaCandidateEdge]

  public init?(input: YukibaReadingInput, edges: [YukibaCandidateEdge]) {
    var ids = Set<String>()
    for edge in edges {
      guard edge.end <= input.syllables.count,
        Array(input.syllables[edge.start..<edge.end]) == edge.syllables,
        ids.insert(edge.id).inserted
      else { return nil }
    }
    self.input = input
    self.edges = edges
  }
}

/// 解碼結果只回傳候選邊 ID，完整路徑須能覆蓋全部音碼且字面一致。
/// score 可包含詞彙／搭配評分；不會修改外部選字記憶。
public struct YukibaDecodedPath: Sendable, Equatable {
  public let generation: UInt64
  public let edgeIDs: [String]
  public let text: String
  public let score: Double

  public init?(generation: UInt64, edgeIDs: [String], text: String, score: Double) {
    guard score.isFinite else { return nil }
    self.generation = generation
    self.edgeIDs = edgeIDs
    self.text = text
    self.score = score
  }

  public func isComplete(on lattice: YukibaCandidateLattice) -> Bool {
    guard generation == lattice.input.generation else { return false }
    if lattice.input.syllables.isEmpty {
      return edgeIDs.isEmpty && text.isEmpty
    }
    let byID = Dictionary(uniqueKeysWithValues: lattice.edges.map { ($0.id, $0) })
    var position = 0
    var joined = ""
    for id in edgeIDs {
      guard let edge = byID[id], edge.start == position else { return false }
      position = edge.end
      joined += edge.text
    }
    return position == lattice.input.syllables.count && joined == text
  }
}

/// 供未來 Homa 與雪牙組句器共用的純資料協定。
/// R0 不實作演算法，不讀檔、不觸發計時器或雲端請求。
public protocol YukibaCandidateProviding {
  func candidates(for input: YukibaReadingInput) -> YukibaCandidateLattice?
}

public protocol YukibaDecoding {
  func decode(_ lattice: YukibaCandidateLattice) -> YukibaDecodedPath?
}

public enum YukibaR0Mode: Sendable, Equatable {
  case homaOnly
  case experimentalShadow
}

/// R0 僅判斷診斷試驗是否有資格執行；不自動將候選送到輸入客體。
/// 預設返回 Homa。PR #35 的 30 分鐘／兩次人工確認記憶不經由此路由。
public enum YukibaR0Route: Sendable, Equatable {
  case homa
  case shadowEligible
}

public enum YukibaR0Router {
  public static func route(
    input: YukibaReadingInput,
    lattice: YukibaCandidateLattice?,
    proposed: YukibaDecodedPath?,
    mode: YukibaR0Mode = .homaOnly
  ) -> YukibaR0Route {
    guard mode == .experimentalShadow,
      !input.containsManualSelection, !input.syllables.isEmpty,
      let lattice, lattice.input == input,
      let proposed, proposed.isComplete(on: lattice)
    else { return .homa }
    return .shadowEligible
  }
}
