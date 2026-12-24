// SPDX-License-Identifier: MulanPSL-2.0
// S8.7-E-R1: separate observation from client-verified decisions.
// A no-write result is never an authorization to update preedit.
public struct YukibaS87ObservationPolicy: Sendable, Equatable {
  public let productMode: Bool
  public let visibleAtStart: Bool
  public init(productMode: Bool, visibleAtStart: Bool) {
    self.productMode=productMode;self.visibleAtStart=visibleAtStart
  }
  public var observationOnly: Bool { productMode && !visibleAtStart }
  public var requiresClientVerification: Bool { !observationOnly }
  public func permitsWrite(visibleNow: Bool, clientVerified: Bool) -> Bool {
    productMode && visibleAtStart && visibleNow && clientVerified
  }
  public static func timing(keyStart: UInt64, enqueued: UInt64, started: UInt64)
    -> (preEnqueue: Double, queue: Double)? {
    guard keyStart<=enqueued,enqueued<=started else {return nil}
    return (Double(enqueued-keyStart)/1_000_000,Double(started-enqueued)/1_000_000)
  }
  public static func inDeadline(keyStart: UInt64, now: UInt64) -> Bool {
    now>=keyStart && now-keyStart<=12_000_000
  }
}
