// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import CoreText
import QuartzCore
import SengenMacServices

// MARK: - TooltipUI

public class TooltipUI: NSWindowController, TooltipUIProtocol {
  // MARK: Lifecycle

  public init() {
    let contentRect = CGRect(x: 128.0, y: 128.0, width: 300.0, height: 20.0)
    let styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
    let panel = NSPanel(
      contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false
    )
    panel.level = NSWindow.Level(Int(max(CGShieldingWindowLevel(), kCGPopUpMenuWindowLevel)) + 2)
    panel.hasShadow = true
    if #available(macOS 10.13, *) {
      panel.backgroundColor = .clear
      panel.isOpaque = false
    } else {
      panel.backgroundColor = NSColor.windowBackgroundColor
      panel.isOpaque = true
    }
    panel.isMovable = false
    self.tooltipView = TooltipContentView(frame: CGRect(origin: .zero, size: contentRect.size))
    tooltipView.wantsLayer = true
    tooltipView.layer?.cornerRadius = 7
    tooltipView.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    tooltipView.layer?.masksToBounds = true
    tooltipView.textColor = NSColor.textColor
    tooltipView.translatesAutoresizingMaskIntoConstraints = true
    if #available(macOS 10.13, *) {
      panel.contentView = tooltipView
    } else {
      panel.contentView = tooltipView
    }
    Self.currentWindow = panel
    super.init(window: panel)

    tooltipView.onIntrinsicSizeChanged = { [weak self] newSize in
      self?.updateWindowSize(to: newSize)
    }
    updateWindowSize(to: tooltipView.intrinsicContentSize)

    self.observation = Broadcaster.shared
      .observe(\.eventForClosingAllPanels, options: [.new]) { [weak self] _, _ in
        asyncOnMain {
          self?.hide()
        }
      }
  }

  @available(*, unavailable)
  public required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    mainSync {
      observation?.invalidate()
    }
  }

  // MARK: Public

  public var direction: UILayoutOrientation = .horizontal {
    didSet {
      if let preferred = Bundle.main.preferredLocalizations.first, preferred == "en",
         direction != .horizontal {
        direction = .horizontal
        return
      }
      tooltipView.writingDirection = direction
      adjustSize()
    }
  }

  /// 視窗目前是否顯示中。
  public var isShown: Bool {
    window?.isVisible ?? false
  }

  public func show(
    tooltip: String, at point: CGPoint,
    bottomOutOfScreenAdjustmentHeight heightDelta: Double,
    direction: UILayoutOrientation = .horizontal, duration: Double
  ) {
    showGeneration += 1
    let currentGeneration = showGeneration
    self.direction = direction
    let stored = UserDefaults.standard.double(forKey: "SengenHintPointSize")
    tooltipView.hintPointSize = stored.isFinite && stored > 0 ? CGFloat(min(24, max(10, stored))) : nil
    self.tooltip = tooltip
    preparePresentation(for: tooltip)
    let animates = usesDecoratedLabel && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    window?.setIsVisible(false)
    tooltipView.layer?.removeAnimation(forKey: Self.labelEntranceKey)
    window?.alphaValue = 1
    window?.orderFront(nil)
    positionWindow(at: point, heightDelta: heightDelta)
    if animates { animateLabelEntrance(duration: duration) }
    window?.setIsVisible(true)
    if duration > 0 {
      asyncOnMain(after: duration) { [weak self] in
        guard let self, self.showGeneration == currentGeneration else { return }
        self.showGeneration += 1
        self.window?.orderOut(nil)
        self.tooltipView.layer?.removeAnimation(forKey: Self.labelEntranceKey)
        self.window?.alphaValue = 1
      }
    }
  }

  public func setColor(state: TooltipColorState) {
    hintColorState = state
    var backgroundColor = NSColor.controlBackgroundColor
    var textColor = NSColor.textColor
    switch state {
    case .normal:
      backgroundColor = NSColor(
        red: 0.18, green: 0.18, blue: 0.18, alpha: 1.00
      )
      textColor = NSColor.white
    case .information:
      backgroundColor = NSColor(
        red: 0.09, green: 0.14, blue: 0.16, alpha: 1.00
      )
      textColor = NSColor(
        red: 0.91, green: 0.92, blue: 0.95, alpha: 1.00
      )
    case .redAlert:
      backgroundColor = NSColor(
        red: 0.55, green: 0.00, blue: 0.00, alpha: 1.00
      )
      textColor = NSColor.white
    case .warning:
      backgroundColor = NSColor.purple
      textColor = NSColor.white
    case .succeeded:
      backgroundColor = NSColor(
        red: 0.21, green: 0.15, blue: 0.02, alpha: 1.00
      )
      textColor = NSColor.white
    case .denialOverflow:
      backgroundColor = NSColor(
        red: 0.13, green: 0.08, blue: 0.00, alpha: 1.00
      )
      textColor = NSColor(
        red: 1.00, green: 0.60, blue: 0.00, alpha: 1.00
      )
    case .denialInsufficiency:
      backgroundColor = NSColor(
        red: 0.15, green: 0.15, blue: 0.15, alpha: 1.00
      )
      textColor = NSColor(
        red: 0.88, green: 0.88, blue: 0.88, alpha: 1.00
      )
    case .prompt:
      backgroundColor = NSColor(
        red: 0.09, green: 0.16, blue: 0.14, alpha: 1.00
      )
      textColor = NSColor(
        red: 0.91, green: 0.95, blue: 0.92, alpha: 1.00
      )
    }
    if !NSApplication.isDarkMode, #available(macOS 10.10, *) {
      let colorInterchange = backgroundColor
      backgroundColor = textColor
      textColor = colorInterchange
    }
    if usesCompactStatusStyle {
      backgroundColor = .systemBlue
      textColor = .white
    }
    // StatusUI 的明確色層只於實際顯示時決定；hide 不覆蓋配色。
    if usesCompactStatusStyle { return }
    tooltipView.layer?.backgroundColor = backgroundColor.cgColor
    if let window, window.isOpaque {
      window.backgroundColor = backgroundColor
    }
    tooltipView.textColor = textColor
  }

  public func resetColor() {
    setColor(state: .normal)
  }

  /// TooltipUI 不需外觀同步（配色由 setColor 管理）；以顯式 no-op 滿足協定必備需求。
  public func sync(accent _: HSBA?, locale _: String) {}

  // 6.2 側的 `mainSync` 收 `@MainActor` 閉包，故 `nonisolated` 的 `hide()` 可自其中觸及 MainActor 成員；
  // 5.10 側的 `mainSync` 收非隔離閉包，而 `setColor(state:)` 屬 MainActor 成員，故該側採 legacy 的寫法
  // （`hide()` 不標 `nonisolated`，直接於其 body 內呼叫——與 `vChewing-OSX-Legacy` 逐字相同）。
  #if compiler(>=6.2)
    nonisolated public func hide() {
      mainSync {
        self.showGeneration += 1
        self.window?.orderOut(nil)
        self.tooltipView.layer?.removeAnimation(forKey: Self.labelEntranceKey)
        self.setColor(state: .normal)
        self.window?.alphaValue = 1
      }
    }
  #else
    public func hide() {
      showGeneration += 1
      window?.orderOut(nil)
      tooltipView.layer?.removeAnimation(forKey: Self.labelEntranceKey)
      setColor(state: .normal)
      window?.alphaValue = 1
    }
  #endif

  /// 依現有文案選擇性收起提示，沿用 hide() 取消舊淡入及逾時動作。
  public func hide(ifTextHasPrefix prefix: String) {
    guard !prefix.isEmpty, tooltip.hasPrefix(prefix) else { return }
    hide()
  }

  // MARK: Internal

  /// 短系統提示使用統一膠囊；一般長句及標記提示仍使用原本排版。
  func preparePresentation(for text: String) {
    if text == "已記憶" {
      applyLabelAppearance(tint: Self.rememberedTint, foreground: .white)
      return
    }
    switch hintColorState {
    case .redAlert, .denialOverflow, .denialInsufficiency:
      applyLabelAppearance(tint: Self.errorTint, foreground: .white)
    case .succeeded:
      applyLabelAppearance(tint: Self.rememberedTint, foreground: .white)
    default:
      usesDecoratedLabel = false
      tooltipView.layer?.borderWidth = 0
      if window?.isOpaque == false { window?.backgroundColor = .clear }
      setColor(state: hintColorState)
      adjustSize()
    }
  }

  static var rememberedTint: NSColor {
    // 略深於原建議綠色，以改善白字對比。
    NSColor(srgbRed: 35.0 / 255, green: 122.0 / 255, blue: 89.0 / 255, alpha: 1)
  }

  static var errorTint: NSColor {
    NSColor(srgbRed: 193.0 / 255, green: 77.0 / 255, blue: 77.0 / 255, alpha: 1)
  }

  /// 直接使用不透明色層，細亮邊及既有 NSWindow.hasShadow；
  /// 不使用毛玻璃、Liquid Glass、額外面板或背景擷取。
  func applyLabelAppearance(tint: NSColor, foreground: NSColor) {
    usesDecoratedLabel = true
    applyTextColor(foreground)
    tooltipView.layer?.backgroundColor = tint.cgColor
    tooltipView.layer?.borderWidth = 0.6
    tooltipView.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
    window?.backgroundColor = .clear
    adjustSize()
  }

  /// 模型 layer 始終維持最終尺寸與透明度。只對呈現層加一次進場動畫，
  /// 不改視窗座標、焦點或原逾時；快速切換/隱藏直接移除同名動畫。
  private func animateLabelEntrance(duration: Double) {
    guard let layer = tooltipView.layer else { return }
    let seconds = duration > 0 ? min(0.22, duration / 2) : 0.22
    let initialScale: CGFloat = 0.73
    // AppKit backing layer 的 anchorPoint 未必在中心；補償位移而不修改 anchor。
    var initial = CATransform3DMakeScale(initialScale, initialScale, 1)
    initial.m41 = (0.5 - layer.anchorPoint.x) * layer.bounds.width * (1 - initialScale)
    initial.m42 = (0.5 - layer.anchorPoint.y) * layer.bounds.height * (1 - initialScale)
    let scale = CABasicAnimation(keyPath: "transform")
    scale.fromValue = NSValue(caTransform3D: initial)
    scale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
    scale.duration = seconds
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0.32
    fade.toValue = 1.0
    fade.duration = seconds
    let entrance = CAAnimationGroup()
    entrance.animations = [scale, fade]
    entrance.duration = seconds
    entrance.timingFunction = CAMediaTimingFunction(name: .easeOut)
    entrance.isRemovedOnCompletion = true
    layer.add(entrance, forKey: Self.labelEntranceKey)
  }

  @objc
  var observation: NSKeyValueObservation?

  /// 供子類別（StatusUI）設定的粗體文字旗標。
  var usesBoldText: Bool = false {
    didSet {
      tooltipView.usesBoldText = usesBoldText
    }
  }

  /// StatusUI 的小型切換提示（不改一般長句 tooltip 的字級與排版）。
  var usesCompactStatusStyle = false {
    didSet {
      tooltipView.usesCompactStatusStyle = usesCompactStatusStyle
      tooltipView.layer?.masksToBounds = true
      tooltipView.layer?.borderWidth = usesCompactStatusStyle ? 0.6 : 0
      tooltipView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
      if usesCompactStatusStyle { window?.backgroundColor = .clear }
    }
  }

  /// 設定文字顏色（供子類別於 sync(accent:locale:) 使用）。
  func applyTextColor(_ color: NSColor) {
    tooltipView.textColor = color
  }

  /// 設定視圖／視窗背景色（實色、不透明）。
  func applyBackgroundColor(_ color: NSColor) {
    tooltipView.layer?.backgroundColor = color.cgColor
    if let window {
      window.backgroundColor = usesCompactStatusStyle ? .clear : color
    }
  }

  /// 視窗定位掛鉤：預設將給定點視為視窗左上角（沿用既有定位邏輯）。
  /// 子類別可覆寫以變更點位語義（例如 StatusUI 將點視為視窗左下角）。
  func positionWindow(at point: CGPoint, heightDelta: Double) {
    set(windowTopLeftPoint: point, bottomOutOfScreenAdjustmentHeight: heightDelta, useGCD: false)
  }

  // MARK: Private

  private static var currentWindow: NSWindow? {
    willSet {
      currentWindow?.orderOut(nil)
    }
  }

  /// 用於取消已被覆寫的延遲消失任務。
  private var showGeneration: Int = 0
  private static let labelEntranceKey = "sengen.label.entrance"
  private var usesDecoratedLabel = false
  private var hintColorState: TooltipColorState = .normal

  private let tooltipView: TooltipContentView

  private var tooltip: String = "" {
    didSet {
      tooltipView.text = tooltip
      adjustSize()
    }
  }

  private func adjustSize() {
    updateWindowSize(to: tooltipView.intrinsicContentSize)
  }

  private func updateWindowSize(to contentSize: CGSize) {
    guard let window else { return }
    let adjustedSize = CGSize(
      width: max(contentSize.width, TooltipContentView.minimumSize.width),
      height: max(contentSize.height, TooltipContentView.minimumSize.height)
    )
    tooltipView.frame = CGRect(origin: .zero, size: adjustedSize)
    tooltipView.layer?.cornerRadius = (usesCompactStatusStyle || usesDecoratedLabel)
      ? min(adjustedSize.width, adjustedSize.height) / 2 : 7
    window.setContentSize(adjustedSize)
    window.invalidateShadow()
  }
}

// MARK: - TooltipContentView

private final class TooltipContentView: NSView {
  // MARK: Lifecycle

  override init(frame frameRect: CGRect) {
    self.attributedText = NSAttributedString(string: "")
    super.init(frame: frameRect)
    commonInit()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: Internal

  static let minimumSize = CGSize(width: 32, height: 20)

  override var isFlipped: Bool {
    true
  }

  override var intrinsicContentSize: CGSize {
    cachedIntrinsicSize
  }

  var onIntrinsicSizeChanged: ((CGSize) -> ())?

  var text: String = "" {
    didSet {
      if text != oldValue {
        rebuildAttributedText()
      }
    }
  }

  var writingDirection: UILayoutOrientation = .horizontal {
    didSet {
      if writingDirection != oldValue {
        rebuildAttributedText()
      }
    }
  }

  var textColor: NSColor = .textColor {
    didSet {
      if textColor != oldValue {
        rebuildAttributedText()
      }
    }
  }

  var usesBoldText = false {
    didSet {
      if usesBoldText != oldValue {
        rebuildAttributedText()
      }
    }
  }

  var usesCompactStatusStyle = false {
    didSet {
      if usesCompactStatusStyle != oldValue { rebuildAttributedText() }
    }
  }

  override func draw(_ dirtyRect: CGRect) {
    super.draw(dirtyRect)
    guard attributedText.length > 0 else { return }

    let origin = textDrawingOrigin()
    if usesVerticalTypesetting {
      drawVerticalText(at: origin)
    } else {
      let drawingRect = CGRect(
        origin: origin,
        size: CGSize(
          width: bounds.width - textPadding * 2,
          height: bounds.height - textPadding * 2
        )
      )
      attributedText.draw(
        with: drawingRect,
        options: [.usesLineFragmentOrigin, .usesFontLeading]
      )
    }
  }

  // MARK: Private

  private var attributedText: NSAttributedString
  private var cachedIntrinsicSize: CGSize = .init(width: 300, height: 20)
  private var cachedTextMetrics: CGSize = .zero

  private var textPadding: CGFloat {
    usesCompactStatusStyle ? 3 : ceil(NSFont.systemFontSize / 2)
  }

  private var usesVerticalTypesetting: Bool {
    if #available(macOS 10.13, *) {
      return writingDirection == .vertical
    }
    return false
  }

  private func commonInit() {
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.masksToBounds = true
    layer?.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
    rebuildAttributedText()
  }

  private func rebuildAttributedText() {
    let newAttributedText = buildAttributedString()
    attributedText = newAttributedText
    updateLayout()
  }

  private func buildAttributedString() -> NSAttributedString {
    guard !text.isEmpty else {
      return NSAttributedString(string: "")
    }

    let font = tooltipFont()
    let paragraphStyle = paragraphStyleFor(font: font)

    var attributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: textColor,
      .paragraphStyle: paragraphStyle,
      .kern: 0,
    ]

    var text = text
    if usesVerticalTypesetting {
      attributes[.verticalGlyphForm] = true
      attributes[NSAttributedString.Key(rawValue: "CTVerticalForms")] = true
      text = normalizedVerticalString(text)
    }

    return NSAttributedString(string: text, attributes: attributes)
  }

  private func paragraphStyleFor(font: NSFont) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.alignment = usesCompactStatusStyle ? .center : .left
    style.lineBreakMode = .byClipping
    if usesVerticalTypesetting, #available(macOS 10.13, *) {
      let lineHeight = font.pointSize * 1.1
      style.minimumLineHeight = lineHeight
      style.maximumLineHeight = lineHeight
      style.lineSpacing = -font.pointSize * 0.1
    }
    return style
  }

  var hintPointSize: CGFloat? {
    didSet {
      if oldValue != hintPointSize { rebuildAttributedText() }
    }
  }

  private func tooltipFont() -> NSFont {
    if let size = hintPointSize {
      return usesCompactStatusStyle || usesBoldText
        ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
    }
    if usesCompactStatusStyle {
      return NSFont.boldSystemFont(ofSize: 11)
    }
    if usesBoldText {
      return NSFont.boldSystemFont(ofSize: max(12, NSFont.systemFontSize + 1))
    }
    return NSFont.systemFont(ofSize: max(12, NSFont.systemFontSize + 1))
  }

  private func updateLayout() {
    let metrics = calculateTextMetrics()
    cachedTextMetrics = metrics

    let paddedWidth = max(metrics.width + textPadding * 2, textPadding * 2)
    let paddedHeight = max(metrics.height + textPadding * 2, textPadding * 2)

    let newSize = CGSize(width: paddedWidth, height: paddedHeight)
    if cachedIntrinsicSize != newSize {
      cachedIntrinsicSize = newSize
      invalidateIntrinsicContentSize()
      onIntrinsicSizeChanged?(newSize)
    }

    needsDisplay = true
  }

  private func drawVerticalText(at point: CGPoint) {
    let graphicsContext: CGContext?
    if #unavailable(macOS 10.10) {
      guard let currentContext = NSGraphicsContext.current else { return }
      let contextPtr = Unmanaged<CGContext>.fromOpaque(currentContext.graphicsPort)
      graphicsContext = contextPtr.takeUnretainedValue()
    } else {
      graphicsContext = NSGraphicsContext.current?.cgContext
    }
    guard let context = graphicsContext, attributedText.length > 0 else { return }

    let textWidth = max(cachedTextMetrics.width, 1)
    let textHeight = max(cachedTextMetrics.height, 1)

    let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
    let frameAttributes: [CFString: Any] = [
      kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue,
    ]

    context.saveGState()
    context.textMatrix = .identity
    context.translateBy(x: 0, y: bounds.height)
    context.scaleBy(x: 1, y: -1)

    let path = CGMutablePath()
    let frameRect = CGRect(
      x: point.x,
      y: bounds.height - point.y - textHeight,
      width: textWidth,
      height: textHeight
    )
    path.addRect(frameRect)

    let frame = CTFramesetterCreateFrame(
      framesetter,
      CFRangeMake(0, attributedText.length),
      path,
      frameAttributes as CFDictionary
    )
    CTFrameDraw(frame, context)
    context.restoreGState()
  }

  private func textDrawingOrigin() -> CGPoint {
    CGPoint(x: textPadding, y: usesCompactStatusStyle
      ? max(0, (bounds.height - cachedTextMetrics.height) / 2) : textPadding)
  }

  private func calculateTextMetrics() -> CGSize {
    guard attributedText.length > 0 else {
      return .zero
    }

    let usedRect = attributedText.boundingRect(
      with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    )

    var contentWidth = ceil(max(usedRect.width, 1))
    var contentHeight = ceil(max(usedRect.height, 1))

    if usesVerticalTypesetting {
      let verticalSize = measureVerticalTextSize()
      if verticalSize != .zero {
        contentWidth = ceil(max(verticalSize.width, 1))
        contentHeight = max(contentHeight, ceil(max(verticalSize.height, 1)))
      }
    }

    return CGSize(width: contentWidth, height: contentHeight)
  }

  private func measureVerticalTextSize() -> CGSize {
    let font = tooltipFont()
    let normalizedText = normalizedVerticalString(attributedText.string)

    guard !normalizedText.isEmpty else {
      return .zero
    }

    let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
    let frameAttributes: [CFString: Any] = [
      kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue,
    ]

    let minimumAdvance = verticalGlyphAdvance(for: font, including: normalizedText)
    let minimumWidth = max(minimumAdvance, 1)
    let minimumHeight = max(ceil(font.pointSize), 1)

    let constraints = CGSize(
      width: CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude
    )

    var fitRange = CFRange(location: 0, length: 0)
    var suggestedSize = CTFramesetterSuggestFrameSizeWithConstraints(
      framesetter,
      CFRangeMake(0, attributedText.length),
      frameAttributes as CFDictionary,
      constraints,
      &fitRange
    )

    if !suggestedSize.width.isFinite {
      suggestedSize.width = 0
    }
    if !suggestedSize.height.isFinite {
      suggestedSize.height = 0
    }

    let finalWidth: CGFloat = max(ceil(suggestedSize.width), minimumWidth)
    let finalHeight: CGFloat = max(ceil(suggestedSize.height), minimumHeight)

    return CGSize(width: finalWidth, height: finalHeight)
  }

  private func normalizedVerticalString(_ text: String) -> String {
    text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "˙", with: "･")
      .replacingOccurrences(of: "\u{A0}", with: "　")
      .replacingOccurrences(of: "+", with: "")
      .replacingOccurrences(of: "Shift", with: "⇧")
      .replacingOccurrences(of: "Control", with: "⌃")
      .replacingOccurrences(of: "Enter", with: "⏎")
      .replacingOccurrences(of: "Command", with: "⌘")
      .replacingOccurrences(of: "Delete", with: "⌦")
      .replacingOccurrences(of: "BackSpace", with: "⌫")
      .replacingOccurrences(of: "Space", with: "␣")
      .replacingOccurrences(of: "SHIFT", with: "⇧")
      .replacingOccurrences(of: "CONTROL", with: "⌃")
      .replacingOccurrences(of: "ENTER", with: "⏎")
      .replacingOccurrences(of: "COMMAND", with: "⌘")
      .replacingOccurrences(of: "DELETE", with: "⌦")
      .replacingOccurrences(of: "BACKSPACE", with: "⌫")
      .replacingOccurrences(of: "SPACE", with: "␣")
  }

  private func verticalGlyphAdvance(for font: NSFont, including text: String) -> CGFloat {
    let ctFont = font as CTFont
    var uniqueSamples: Set<String> = [
      "漢", "字", "A", "0", "・", "　", "💩",
      "･", "　", "", "⇧", "⌃", "⏎", "⌘",
      "⌦", "⌫", "␣", "⇧", "⌃", "⏎", "⌘",
      "⌦", "⌫", "␣",
    ]

    for character in text where character != "\n" {
      uniqueSamples.insert(String(character))
    }

    var maxAdvance: CGFloat = 0

    for sample in uniqueSamples {
      let utf16 = Array(sample.utf16)
      guard !utf16.isEmpty else { continue }

      var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
      utf16.withUnsafeBufferPointer { charPtr in
        glyphs.withUnsafeMutableBufferPointer { glyphPtr in
          guard let charBase = charPtr.baseAddress, let glyphBase = glyphPtr.baseAddress else {
            return
          }
          CTFontGetGlyphsForCharacters(ctFont, charBase, glyphBase, utf16.count)
        }
      }

      for glyph in glyphs where glyph != 0 {
        var advance = CGSize.zero
        _ = withUnsafePointer(to: glyph) { glyphPtr in
          withUnsafeMutablePointer(to: &advance) { advancePtr in
            CTFontGetAdvancesForGlyphs(ctFont, .vertical, glyphPtr, advancePtr, 1)
          }
        }
        maxAdvance = max(maxAdvance, abs(advance.height))
      }
    }

    return ceil(maxAdvance)
  }
}

// MARK: - ShadowHostingView
