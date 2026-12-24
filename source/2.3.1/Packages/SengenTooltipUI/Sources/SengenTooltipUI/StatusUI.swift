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
  }

  // MARK: Internal

  override func preparePresentation(for text: String) {
    let isReplay = text.hasPrefix("重播：")
    // The deleted-tail shortcut and replay preview share one appearance.
    let isDeletedTailHint = switch text {
    case "按 Control 重播", "按 Option 重播", "按 Command 重播": true
    default: false
    }
    let isReplayPreview = isDeletedTailHint || (isReplay && (
      text.hasPrefix("重播：僅預覽 ") || text.hasSuffix("（再按一次確認）")
        || text.hasSuffix("（選取原文後再按）")
        || text == "重播：請選取原英文後再按"
    ))
    if isReplayPreview {
      let amber = NSColor(srgbRed: 240.0 / 255, green: 186.0 / 255, blue: 92.0 / 255, alpha: 1)
      applyLabelAppearance(tint: amber,
        foreground: NSColor(srgbRed: 0.08, green: 0.05, blue: 0.01, alpha: 1))
    } else if isReplay || text == "無法組字" || text == "超出上限" {
      applyLabelAppearance(tint: Self.errorTint, foreground: .white)
    } else if text == "已記憶" {
      applyLabelAppearance(tint: Self.rememberedTint, foreground: .white)
    } else {
      applyLabelAppearance(tint: .systemBlue, foreground: .white)
    }
  }

  override func positionWindow(at point: CGPoint, heightDelta: Double) {
    guard window != nil else { return }
    let below = CGPoint(x: point.x, y: point.y - heightDelta - 4)
    set(windowTopLeftPoint: below, bottomOutOfScreenAdjustmentHeight: heightDelta, useGCD: false)
  }
}
