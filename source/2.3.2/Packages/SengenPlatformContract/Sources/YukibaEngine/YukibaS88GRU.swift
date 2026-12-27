// SPDX-License-Identifier: MulanPSL-2.0
// S8.8-D: isolated, untrained research inference; no runtime integration.
import Foundation

public struct YukibaS88GRU: Sendable {
  public struct Weights: Sendable {
    public let vocabulary: Int
    public let embeddingSize: Int
    public let hiddenSize: Int
    public let embedding: [Float]
    // PyTorch GRU convention: reset, update, new; row-major matrices.
    public let inputMatrix: [Float]
    public let recurrentMatrix: [Float]
    public let inputBias: [Float]
    public let recurrentBias: [Float]
    public let outputMatrix: [Float]
    public let outputBias: [Float]

    public init?(vocabulary: Int, embeddingSize: Int, hiddenSize: Int,
      embedding: [Float], inputMatrix: [Float], recurrentMatrix: [Float],
      inputBias: [Float], recurrentBias: [Float], outputMatrix: [Float],
      outputBias: [Float]) {
      guard (2...8192).contains(vocabulary), (1...128).contains(embeddingSize),
        (1...256).contains(hiddenSize) else { return nil }
      let e = embeddingSize, h = hiddenSize, v = vocabulary
      let arrays = [embedding, inputMatrix, recurrentMatrix, inputBias,
        recurrentBias, outputMatrix, outputBias]
      let counts = [v*e, 3*h*e, 3*h*h, 3*h, 3*h, v*h, v]
      guard zip(arrays, counts).allSatisfy({ $0.0.count == $0.1 }),
        counts.reduce(0,+)*4 <= 5*1024*1024,
        arrays.allSatisfy({ $0.allSatisfy({ $0.isFinite && abs($0) <= 64 }) })
      else { return nil }
      self.vocabulary=v; self.embeddingSize=e; self.hiddenSize=h
      self.embedding=embedding; self.inputMatrix=inputMatrix
      self.recurrentMatrix=recurrentMatrix; self.inputBias=inputBias
      self.recurrentBias=recurrentBias; self.outputMatrix=outputMatrix
      self.outputBias=outputBias
    }

    public var parameterBytes: Int {
      4 * (embedding.count + inputMatrix.count + recurrentMatrix.count +
        inputBias.count + recurrentBias.count + outputMatrix.count + outputBias.count)
    }
  }

  public let weights: Weights
  public init(weights: Weights) { self.weights=weights }

  public var zeroState: [Float] { Array(repeating: 0, count: weights.hiddenSize) }

  private func validState(_ state: [Float]) -> Bool {
    state.count == weights.hiddenSize && state.allSatisfy { $0.isFinite && abs($0) <= 1 }
  }

  private func sigmoid(_ value: Float) -> Float {
    1 / (1 + exp(-max(-40, min(40, value))))
  }

  public func step(token: Int, state: [Float]) -> [Float]? {
    let w=weights, h=w.hiddenSize, e=w.embeddingSize
    guard (0..<w.vocabulary).contains(token), validState(state) else { return nil }
    var x=w.inputBias, recurrent=w.recurrentBias
    for row in 0..<(3*h) {
      for col in 0..<e {
        x[row] += w.inputMatrix[row*e+col] * w.embedding[token*e+col]
      }
      for col in 0..<h {
        recurrent[row] += w.recurrentMatrix[row*h+col] * state[col]
      }
    }
    var next=zeroState
    for i in 0..<h {
      let r=sigmoid(x[i]+recurrent[i])
      let z=sigmoid(x[h+i]+recurrent[h+i])
      let n=tanh(x[2*h+i]+r*recurrent[2*h+i])
      next[i]=(1-z)*n+z*state[i]
    }
    return validState(next) ? next : nil
  }

  // Only score supplied token IDs. No vocabulary-wide generation/softmax.
  public func logit(token: Int, state: [Float]) -> Float? {
    let w=weights, h=w.hiddenSize
    guard (0..<w.vocabulary).contains(token), validState(state) else { return nil }
    var value=w.outputBias[token]
    for col in 0..<h { value += w.outputMatrix[token*h+col]*state[col] }
    return value.isFinite ? value : nil
  }

  // Already-committed context and current composition are separate inputs.
  // Token zero is an ordinary reserved ID; nil is an explicit reset boundary.
  public func seed(committed: [Int?], composition: [Int]) -> [Float]? {
    guard committed.count <= 64, composition.count <= 32 else { return nil }
    var state=zeroState
    for token in committed {
      if let token {
        guard let next=step(token:token,state:state) else { return nil }
        state=next
      } else { state=zeroState }
    }
    for token in composition {
      guard let next=step(token:token,state:state) else { return nil }
      state=next
    }
    return state
  }

  // Candidate sequences must already be legally supplied by caller.
  // Compare equal syllable spans (one glyph per token); reference is the
  // ordinary lexical leader, never gold. Scores are raw-logit differences,
  // NOT normalized sequence probabilities. Research only.
  public struct Candidate: Sendable, Equatable {
    public let id: String
    public let tokens: [Int]
    public init(id: String, tokens: [Int]) { self.id=id; self.tokens=tokens }
  }

  public struct Adjustment: Sendable, Equatable {
    public let id: String
    public let value: Double
  }

  public func relativeAdjustments(candidates: [Candidate], referenceID: String,
    state: [Float], maximumAbsoluteGain: Double = 1,
    protected: Bool = false) -> [Adjustment]? {
    guard !protected, validState(state), (1...12).contains(candidates.count),
      maximumAbsoluteGain.isFinite, (0...2).contains(maximumAbsoluteGain),
      Set(candidates.map(\.id)).count == candidates.count,
      candidates.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 128 }),
      let reference=candidates.first(where: { $0.id == referenceID }),
      (1...10).contains(reference.tokens.count),
      candidates.allSatisfy({ $0.tokens.count == reference.tokens.count })
    else { return nil }
    // Explicit bound on scalar multiply-adds; no partial results on exhaustion.
    let h=weights.hiddenSize, e=weights.embeddingSize
    let work=candidates.count*reference.tokens.count*(3*h*(e+h)+h)
    guard work <= 32_000_000 else { return nil }
    func score(_ candidate: Candidate) -> Double? {
      var s=state, sum=0.0
      for token in candidate.tokens {
        guard let value=logit(token:token,state:s),
          let next=step(token:token,state:s) else { return nil }
        sum += Double(value)
        s=next
      }
      return sum.isFinite ? sum : nil
    }
    guard let base=score(reference) else { return nil }
    var result=[Adjustment]()
    for candidate in candidates {
      guard let value=(candidate.id == referenceID ? base : score(candidate)) else { return nil }
      let delta=(value-base)/Double(reference.tokens.count)
      result.append(.init(id:candidate.id,value:max(-maximumAbsoluteGain,min(maximumAbsoluteGain,delta))))
    }
    return result
  }
}
