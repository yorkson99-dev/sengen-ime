// SPDX-License-Identifier: MIT
// Sengen compatibility adapter for the MIT capslkagent-based native bridge.
// See capslkagent-MIT.txt in ThirdPartyNotices/licenses.

import CapsLockToggler
import Shared

public enum CapsLockToggler: CapsLockTogglerProtocol {
  case shared

  public var isOn: Bool {
    get { sengen_capslock_read() == 1 }
    set { _ = sengen_capslock_set(newValue) }
  }
}
