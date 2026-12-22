// SPDX-License-Identifier: MulanPSL-2.0
import Foundation

/// The product uses numeric SemVer beta.N / rc.N / final, with a numeric build.
/// Refuse unknown version formats rather than guessing and accidentally downgrading.
struct SengenSetupVersion: Comparable, CustomStringConvertible {
  let major: Int
  let minor: Int
  let patch: Int
  let stage: Int
  let iteration: Int
  let build: Int
  let raw: String

  init?(_ version: String, _ buildString: String) {
    let pieces = version.split(separator: "-", omittingEmptySubsequences: false)
    guard (1...2).contains(pieces.count),
          let build = Self.number(buildString), build > 0 else { return nil }
    let core = pieces[0].split(separator: ".", omittingEmptySubsequences: false)
    guard core.count == 3,
          let major = Self.number(String(core[0])),
          let minor = Self.number(String(core[1])),
          let patch = Self.number(String(core[2])) else { return nil }
    var stage = 2
    var iteration = 0
    if pieces.count == 2 {
      let suffix = pieces[1].split(separator: ".", omittingEmptySubsequences: false)
      guard suffix.count == 2, let n = Self.number(String(suffix[1])), n > 0 else { return nil }
      switch suffix[0] {
      case "beta": stage = 0
      case "rc": stage = 1
      default: return nil
      }
      iteration = n
    }
    self.major = major; self.minor = minor; self.patch = patch
    self.stage = stage; self.iteration = iteration; self.build = build; self.raw = version
  }

  private static func number(_ s: String) -> Int? {
    guard !s.isEmpty, s.utf8.allSatisfy({ (48...57).contains($0) }),
          s.count == 1 || !s.hasPrefix("0") else { return nil }
    return Int(s)
  }
  private var order: [Int] { [major, minor, patch, stage, iteration, build] }
  static func < (lhs: Self, rhs: Self) -> Bool { lhs.order.lexicographicallyPrecedes(rhs.order) }
  static func == (lhs: Self, rhs: Self) -> Bool { lhs.order == rhs.order }
  var description: String { "\(raw)（組建 \(build)）" }

  static func selfTest() throws {
    func require(_ condition: Bool) throws {
      guard condition else { throw NSError(domain: "SengenSetupVersion", code: 1) }
    }
    let beta = Self("2.0.0-beta.10", "99")!
    let rc4 = Self("2.0.0-rc.4", "13")!
    let rc5 = Self("2.0.0-rc.5", "14")!
    try require(beta < rc4)
    try require(rc4 < rc5)
    try require(rc5 < Self("2.0.0-rc.5", "15")!)
    try require(rc5 < Self("2.0.0-rc.10", "20")!)
    try require(rc5 < Self("2.0.0", "1")!)
    try require(Self("2.0.1-beta.1", "1")! > rc5)
    try require(rc5 == Self("2.0.0-rc.5", "14")!)
    for bad in ["", "2.0", "2.0.0-rc.x", "2.0.0-rc.0", "2.0.0-alpha.1", "02.0.0", "2.0.0-rc.01"] {
      try require(Self(bad, "14") == nil)
    }
    try require(Self("2.0.0-rc.5", "bad") == nil)
    print("SETUP_VERSION_SELF_TEST_PASS")
  }
}
