// 川源輸入法｜外觀偏好。SPDX-License-Identifier: MulanPSL-2.0
import AppKit

@MainActor
enum SengenAppearanceSettings {
  static func applyDockPolicy(keeping window: NSWindow? = nil) {
    let show = UserDefaults.standard.bool(forKey: "SengenShowDockIcon")
    let windows = NSApp.windows.filter { $0.isVisible && !$0.isMiniaturized && $0.level == .normal }
    let keyWindow = NSApp.keyWindow
    let policy: NSApplication.ActivationPolicy = show ? .regular : .accessory
    guard NSApp.activationPolicy() != policy else { return }
    let foregroundWindow = window.flatMap { $0.isVisible && !$0.isMiniaturized ? $0 : nil }
    if policy == .accessory { foregroundWindow?.level = .floating }
    guard NSApp.setActivationPolicy(policy) else {
      foregroundWindow?.level = .normal
      return
    }
    if let foregroundWindow {
      foregroundWindow.orderFrontRegardless()
      // The system can switch foreground apps after setActivationPolicy returns.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak foregroundWindow] in
        guard let foregroundWindow else { return }
        foregroundWindow.level = .normal
        guard foregroundWindow.isVisible, !foregroundWindow.isMiniaturized else { return }
        NSApp.activate(ignoringOtherApps: true)
        foregroundWindow.makeKeyAndOrderFront(nil)
        foregroundWindow.orderFrontRegardless()
      }
      return
    }
    // Changing policy may hide normal windows. Restore only those already visible;
    // never reopen a closed settings window or activate an input/candidate panel.
    guard !windows.isEmpty else { return }
    DispatchQueue.main.async {
      for window in windows { window.orderFrontRegardless() }
      if let keyWindow, windows.contains(where: { $0 === keyWindow }) {
        NSApp.activate(ignoringOtherApps: true)
        keyWindow.makeKeyAndOrderFront(nil)
      }
    }
  }
  static var reduceTransparency: Bool {
    UserDefaults.standard.bool(forKey: "SengenReduceTransparency")
      || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
  }
}
