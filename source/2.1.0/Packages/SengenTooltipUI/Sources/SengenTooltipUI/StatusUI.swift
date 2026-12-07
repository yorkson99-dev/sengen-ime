// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import SengenMacServices

// MARK: - StatusUI

/// Compact AppKit status hint with system colors, displayed below the insertion point.
public final class StatusUI: TooltipUI {
  // MARK: Public

  override public func sync(accent: HSBA?, locale: String) {
    usesCompactStatusStyle = true
    usesBoldText = true
    applyTextColor(.white)
    applyBackgroundColor(.systemBlue)
  }

  // MARK: Internal

  override func positionWindow(at point: CGPoint, heightDelta: Double) {
    guard window != nil else { return }
    let below = CGPoint(x: point.x, y: point.y - heightDelta - 4)
    set(windowTopLeftPoint: below, bottomOutOfScreenAdjustmentHeight: heightDelta, useGCD: false)
  }
}
