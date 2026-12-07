// SPDX-License-Identifier: LGPL-3.0-or-later
// S8.7-C: pure first-confirmation policy. No storage, timer or user text.
// Persist the original count=1 timestamp in the existing P1 store.
import Foundation

public enum SengenShortLongMemoryPolicy {
  public enum ManualAction: Equatable, Sendable {
    case hold, promote, restart
  }

  public static let shortSeconds: Double = 600
  // Fixed end of temporary bias; also the default manual confirmation window.
  // Extended manual confirmation must NEVER change this decay boundary.
  public static let confirmationSeconds: Double = 1800

  public static func validManualWindow(_ seconds: Double) -> Bool {
    seconds == confirmationSeconds ||
      (seconds.isFinite && (86_400...2_592_000).contains(seconds) && seconds.truncatingRemainder(dividingBy: 86_400) == 0)
  }

  public static func canRetainTicket(first: Double, now: Double, manualWindow: Double) -> Bool {
    guard validManualWindow(manualWindow), first.isFinite, now.isFinite else { return false }
    let age = now - first
    return age.isFinite && age >= 0 && age <= manualWindow
  }

  /// Single-glyph and unverified legacy entries never gain an extended lifetime.
  public static func pendingExpired(key: String, surface: String, verified: Bool,
    first: Double, now: Double, manualWindow: Double) -> Bool {
    guard supports(key: key), validManualWindow(manualWindow),
      first.isFinite, now.isFinite, now >= first else { return false }
    let age = now - first
    guard age.isFinite else { return false }
    if isShortChoiceKey(key) { return age >= confirmationSeconds }
    let window = verified && isConfirmationKey(key, surface: surface) ? manualWindow : confirmationSeconds
    return age > window
  }

  /// Shared v2/v3 lookup key. Built from current readings, never the old winner.
  public static func exactKey(readings: [String], precedingContext: String?) -> String? {
    guard (2...32).contains(readings.count), readings.allSatisfy({
      !$0.isEmpty && !$0.hasPrefix("_") && !$0.contains("\t") && !$0.contains("\n")
    }) else { return nil }
    let keys=readings.joined(separator:"\t")
    if let precedingContext { return "sengen-exact-v3:" + keys + "\n" + precedingContext }
    return "sengen-exact-v2:" + keys
  }

  /// A one-reading v2 key is reserved for the short-only manual bias.
  /// Existing multi-reading v2/v3 keys retain their original semantics.
  public static func shortChoiceKey(reading:String)->String? {
    guard !reading.isEmpty,!reading.hasPrefix("_"),!reading.contains("\t"),!reading.contains("\n")
      else {return nil}
    return "sengen-exact-v2:"+reading
  }
  public static func isShortChoiceKey(_ key:String)->Bool {
    guard key.hasPrefix("sengen-exact-v2:") else {return false}
    return shortChoiceKey(reading:String(key.dropFirst("sengen-exact-v2:".count)))==key
  }

  // V1 describes a different edit format; preserve its legacy behavior.
  public static func supports(key: String) -> Bool {
    key.hasPrefix("sengen-exact-v2:") || key.hasPrefix("sengen-exact-v3:")
  }

  public static func isShort(first: Double, now: Double) -> Bool {
    guard first.isFinite, now.isFinite else { return false }
    let age = now - first
    return age >= 0 && age < shortSeconds
  }

  /// Proposed S8.8-M decay policy. Full eligibility stays constant for
  /// the first 600s; after that only a normalized soft bonus remains.
  /// No permanent unigram mutation and no refresh from implicit use.
  public static func temporaryWeight(first: Double, now: Double) -> Double {
    guard first.isFinite, now.isFinite else { return 0 }
    let age = now - first
    guard age.isFinite, age >= 0, age < confirmationSeconds else { return 0 }
    if age < shortSeconds { return 1 }
    let tail = confirmationSeconds - shortSeconds
    let floor = exp2(-tail / 300)
    return max(0,min(1,(exp2(-(age-shortSeconds)/300)-floor)/(1-floor)))
  }

  /// S8.8-M: a pending record created by a verified manual commit.
  /// A legacy count-one record without a commit ID is not eligible for
  /// implicit promotion. The caller must obtain the ticket before the next
  /// successful commit, and revalidate its reading/surface/context span.
  public struct ConfirmationTicket: Equatable, Sendable {
    public let key: String
    public let surface: String
    public let first: Double
    public let firstCommitID: UUID
    public init(key: String, surface: String, first: Double, firstCommitID: UUID) {
      self.key = key; self.surface = surface; self.first = first; self.firstCommitID = firstCommitID
    }
  }

  public enum ConfirmationKind: Sendable {
    case manual, implicit
  }

  /// Only a multi-reading exact key, not a context-free single character
  /// or legacy edit key, can be promoted through this contract.
  public static func isConfirmationKey(_ key: String, surface: String) -> Bool {
    guard supports(key:key), !isShortChoiceKey(key) else { return false }
    let prefix = key.hasPrefix("sengen-exact-v3:") ? "sengen-exact-v3:" : "sengen-exact-v2:"
    let payload = String(key.dropFirst(prefix.count))
    let parts = payload.split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
    guard parts.count == (prefix == "sengen-exact-v3:" ? 2 : 1),
      let first = parts.first else { return false }
    let readings = first.split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
    let context: String? = parts.count == 2 ? String(parts[1]) : nil
    return surface.count == readings.count &&
      exactKey(readings:readings,precedingContext:context) == key
  }

  /// This verifies the timing and identity of a caller-verified event,
  /// not IMK delivery itself. Never pass preview or unverified text here.
  public static func canConfirm(_ ticket: ConfirmationTicket, key: String,
    surface: String, commitID: UUID, now: Double, kind: ConfirmationKind,
    manualWindow: Double = confirmationSeconds) -> Bool {
    guard isConfirmationKey(key,surface:surface), ticket.key == key,
      ticket.surface == surface, ticket.firstCommitID != commitID,
      ticket.first.isFinite, now.isFinite else { return false }
    let age = now - ticket.first
    guard age.isFinite, age >= 0 else { return false }
    switch kind {
    case .manual: return canRetainTicket(first: ticket.first, now: now, manualWindow: manualWindow)
    case .implicit: return age < shortSeconds
    }
  }

  public static func onManualCommit(first: Double, now: Double,
    sameCandidate: Bool) -> ManualAction {
    guard sameCandidate, first.isFinite, now.isFinite else { return .restart }
    let age = now - first
    guard age >= 0, age <= confirmationSeconds else { return .restart }
    return age < shortSeconds ? .hold : .promote
  }
}
