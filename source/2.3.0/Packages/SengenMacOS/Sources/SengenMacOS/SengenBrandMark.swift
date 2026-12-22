// 川源輸入法｜白龍、聖山與文部院品牌圖。SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import SwiftUI

struct SengenBrandMark: View {
  private static let artwork = Bundle.module.url(forResource: "SengenBrand", withExtension: "png")
    .flatMap { NSImage(contentsOf: $0) } ?? NSImage()

  var body: some View {
    Image(nsImage: Self.artwork)
      .resizable()
      .aspectRatio(1, contentMode: .fit)
      .accessibilityLabel("川源輸入法：白龍環抱聖山與文部院")
  }
}
