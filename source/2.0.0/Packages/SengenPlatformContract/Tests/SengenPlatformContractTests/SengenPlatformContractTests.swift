import Testing
@testable import SengenPlatformContract

@Test("Cross-platform contracts preserve normalized input and immutable snapshots")
func canDescribeComposition() {
  #expect(SengenInputAction.insertPhonetic("ㄓ") == .insertPhonetic("ㄓ"))
  #expect(SengenInputAction.markPhrase(.backward) == .markPhrase(.backward))
  let current = SengenCompositionSnapshot(
    generation: 3, preedit: "珍奶", cursorUTF16Offset: 2,
    candidates: [.init(text: "珍奶", reading: "ㄓㄣ-ㄋㄞˇ")]
  )
  #expect(current.preedit == "珍奶")
  #expect(current.candidates.count == 1)
  #expect(current.committedText == nil)
}

@Test("Stale model results and manual selections never overwrite composition")
func rejectStaleAndManualDecisions() {
  let alternatives: [SengenSentenceOption] = [
    .init(text: "跑的很快", homaScore: -4),
    .init(text: "跑得很快", homaScore: -5),
  ]
  let request = SengenRankingRequest(
    generation: 9, options: alternatives, containsManualSelection: false
  )
  let decision = SengenRankingDecision(generation: 9, preferredIndex: 1, confidence: 0.85)
  func snapshot(_ version: UInt64, manuallyChosen: Bool = false) -> SengenCompositionSnapshot {
    .init(
      generation: version, preedit: "跑的很快", cursorUTF16Offset: 4,
      containsManualSelection: manuallyChosen
    )
  }
  #expect(SengenRankingSafety.canApply(decision, request: request, latest: snapshot(9)))
  #expect(!SengenRankingSafety.canApply(decision, request: request, latest: snapshot(10)))
  #expect(!SengenRankingSafety.canApply(decision, request: request, latest: snapshot(9, manuallyChosen: true)))
  let manualRequest = SengenRankingRequest(
    generation: 9, options: alternatives, containsManualSelection: true
  )
  #expect(!SengenRankingSafety.canApply(decision, request: manualRequest, latest: snapshot(9)))
  #expect(!SengenRankingSafety.canApply(
    .init(generation: 9, preferredIndex: 4, confidence: 0.5),
    request: request,
    latest: snapshot(9)
  ))
  #expect(!SengenRankingSafety.canApply(
    .init(generation: 9, preferredIndex: 1, confidence: .nan),
    request: request,
    latest: snapshot(9)
  ))
}

@Test("Neural policy rejects confident baselines, excessive work, timeout and stale results")
func neuralBudgetPolicy() {
  let request = SengenRankingRequest(generation: 1, options: [
    .init(text: "他在說", homaScore: -1), .init(text: "他再說", homaScore: -1.2)
  ], containsManualSelection: false)
  let latest = SengenCompositionSnapshot(generation: 1, preedit: "他在說", cursorUTF16Offset: 3)
  let decision = SengenRankingDecision(generation: 1, preferredIndex: 1, confidence: 0.9)
  #expect(SengenNeuralBudgetPolicy.shouldRequest(request))
  #expect(SengenNeuralBudgetPolicy.canAccept(decision, request: request, latest: latest, elapsedMilliseconds: 1))
  #expect(!SengenNeuralBudgetPolicy.canAccept(decision, request: request, latest: latest, elapsedMilliseconds: 13))
  #expect(!SengenNeuralBudgetPolicy.canAccept(decision, request: request, latest: latest, elapsedMilliseconds: .nan))
  #expect(!SengenNeuralBudgetPolicy.canAccept(.init(generation: 1, preferredIndex: 1, confidence: 2), request: request, latest: latest, elapsedMilliseconds: 1))
  let moved = SengenCompositionSnapshot(generation: 2, preedit: "他在說話", cursorUTF16Offset: 4)
  #expect(!SengenNeuralBudgetPolicy.canAccept(decision, request: request, latest: moved, elapsedMilliseconds: 1))
  let unambiguous = SengenRankingRequest(generation: 1, options: [.init(text: "甲", homaScore: 0), .init(text: "乙", homaScore: -5)], containsManualSelection: false)
  #expect(!SengenNeuralBudgetPolicy.shouldRequest(unambiguous))
}
