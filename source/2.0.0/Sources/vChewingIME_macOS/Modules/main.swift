// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import MainAssembly4Darwin

// Modern product entry. The old automatic update distro selector is retired.
#if compiler(>=6.2)
  await MainSputnik4IME.asyncInit().runNSApp()
#else
  MainSputnik4IME().runNSApp()
#endif
