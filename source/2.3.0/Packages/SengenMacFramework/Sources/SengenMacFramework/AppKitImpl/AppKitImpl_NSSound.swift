// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

#if canImport(AppKit)

  import AppKit

  extension NSSound {
    /// Use the system alert sound; the legacy argument is retained for source compatibility.
    public static func buzz(fart _: Bool = false) {
      NSSound.beep()
    }

    public static func buzz(fart: Bool = false, count: Int) {
      if count <= 1 {
        NSSound.buzz(fart: fart)
        return
      }
      for _ in 0 ... count {
        NSSound.buzz(fart: fart)
        usleep(500_000)
      }
    }
  }

#endif
