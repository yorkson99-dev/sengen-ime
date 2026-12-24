// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// Modified for Sengen IME (川源輸入法) by 川源文部院.
// ====================
// SPDX-License-Identifier: MulanPSL-2.0
//
// Sengen keeps the proven input-method core while exposing a compact menu.
// Retired features are intentionally not reachable from the status menu.

import AppKit

struct IMEMenuSputnik {
  init?(controllerAddr: UInt?) {
    guard let controllerAddr else { return nil }
    controllerSentinel = ControllerAddrSentinel(addr: controllerAddr)
  }

  private let controllerSentinel: ControllerAddrSentinel

  private var core: InputSession? {
    guard let controllerAddr = controllerSentinel.unwrapped else { return nil }
    let session = SessionPool.shared.session(for: controllerAddr)
    guard session?.inputControllerAssignedAddr != nil else { return nil }
    return session
  }

  private var silentMode: Bool {
    core?.clientBundleIdentifier == "com.apple.SecurityAgent"
  }
}

extension IMEMenuSputnik {
  public func build() -> NSMenu {
    // InputMethodKit sends menu actions via didCommandBySelector:client:.
    // Retain vChewing's session-safe selector registration mechanism.
    var counter = 0
    func register(_ block: @escaping () -> ()) -> Selector {
      let name = "SengenMenuAction_\(counter):"
      counter += 1
      let selector = NSSelectorFromString(name)
      let impBlock: @convention(block) (AnyObject, Selector, Any?) -> () = {
        _, _, _ in block()
      }
      let imp = imp_implementationWithBlock(impBlock)
      if class_addMethod(IMKInputSessionController.self, selector, imp, "v@:@") {
        return selector
      }
      let method = class_getInstanceMethod(IMKInputSessionController.self, selector)!
      let oldIMP = method_getImplementation(method)
      method_setImplementation(method, imp)
      imp_removeBlock(oldIMP)
      return selector
    }

    let menu = NSMenu().appendItems {
      // 使用率最高的設定入口置於最上方；「關於」移至設定視窗。
      NSMenu.Item(verbatim: "偏好設定…")?
        .act(
          register {
            SengenPreferences.show()
          }
        )
        .nulled(silentMode)

      NSMenu.Item.separator()

      NSMenu.Item(verbatim: "編輯使用者詞庫…")?
        .act(
          register {
            SengenPreferences.show(lexicon: true)
          }
        )
        .nulled(silentMode)

      NSMenu.Item(verbatim: "檢視已記憶字詞…")?
        .act(register { SengenPreferences.show(remembered: true) })
        .nulled(silentMode)
      NSMenu.Item(verbatim: "加入候選罕用字…")?
        .act(register { SengenPreferences.show(rare: true) })
        .nulled(silentMode)
      NSMenu.Item.separator()
      NSMenu.Item(verbatim: "檢查更新…")?
        .act(register { DispatchQueue.main.async { SengenUpdates.shared.fromMenu() } })
        .nulled(silentMode)
    }
    return menu
  }
}
