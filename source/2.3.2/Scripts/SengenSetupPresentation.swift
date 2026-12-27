// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import ImageIO
import AVKit
import AVFoundation
import CryptoKit
import QuartzCore

/// UI only: no installation, privilege, or filesystem mutation.
@MainActor
private final class SengenSetupActions: NSObject, NSWindowDelegate {
  var busy = false
  var onInteraction: (() -> Void)?
  var animationLocked: (() -> Bool)?
  var onScopeChange: ((Bool) -> Void)?
  weak var personalOption: NSButton?
  weak var systemOption: NSButton?
  @objc func selectScope(_ sender: NSButton) {
    if animationLocked?() == true { return }
    onInteraction?()
    personalOption?.state = sender === personalOption ? .on : .off
    systemOption?.state = sender === systemOption ? .on : .off
    onScopeChange?(sender === systemOption)
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if busy { return false }
    onInteraction?()
    NSApp.stopModal(withCode: .cancel)
    return false
  }
  @objc func accept(_ sender: Any?) { if !busy, animationLocked?() != true { onInteraction?(); NSApp.stopModal(withCode: .OK) } }
  @objc func cancel(_ sender: Any?) { if !busy, animationLocked?() != true { onInteraction?(); NSApp.stopModal(withCode: .cancel) } }
  @objc func alternate(_ sender: Any?) { if !busy, animationLocked?() != true { onInteraction?(); NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: 1001)) } }
}

/// A finite cinematic cover absorbs pointer input; closing the window
/// remains cancellation, not an animation skip.
@MainActor
private final class SengenSetupIntroCover: NSView {
  override var acceptsFirstResponder: Bool { true }
  override func keyDown(with event: NSEvent) {}
  override func mouseDown(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func otherMouseDown(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {}
}

/// Explicit presentation facts supplied by the caller, never inferred from a title.
enum SengenSetupOutcome {
  case none, activationPending, registrationUnconfirmed, enabled, attention, failed

  static func activation(registrationFailed: Bool, isEnabled: Bool) -> Self {
    if registrationFailed { return .registrationUnconfirmed }
    return isEnabled ? .enabled : .activationPending
  }

  var symbol: String? {
    switch self {
    case .none: return nil
    case .activationPending: return "keyboard"
    case .registrationUnconfirmed, .attention: return "exclamationmark.triangle"
    case .enabled: return "checkmark.circle.fill"
    case .failed: return "xmark.octagon"
    }
  }
}

/// Static page position, independent of the asynchronous operation indicator.
@MainActor
private final class SengenSetupPageProgress: NSView {
  private(set) var current = 1
  private(set) var total = 1

  func setPage(_ current: Int, total: Int) {
    precondition(total > 0 && (1...total).contains(current))
    self.current = current
    self.total = total
    isHidden = total == 1
    setAccessibilityElement(total > 1)
    setAccessibilityRole(.progressIndicator)
    setAccessibilityLabel("頁面進度")
    setAccessibilityValue("第 \(current) 頁，共 \(total) 頁")
    needsDisplay = true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard total > 1 else { return }
    let gap: CGFloat = 5
    let width = (bounds.width - CGFloat(total - 1) * gap) / CGFloat(total)
    guard width > 0 else { return }
    effectiveAppearance.performAsCurrentDrawingAppearance {
      let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      let gold = dark
        ? NSColor(srgbRed: 0.91, green: 0.80, blue: 0.61, alpha: 1)
        : NSColor(srgbRed: 0.52, green: 0.36, blue: 0.16, alpha: 1)
      for index in 0..<total {
        (index < current ? gold : NSColor.labelColor.withAlphaComponent(0.20)).setFill()
        let segment = NSRect(x: CGFloat(index) * (width + gap), y: bounds.midY - 2, width: width, height: 4)
        NSBezierPath(roundedRect: segment, xRadius: 2, yRadius: 2).fill()
      }
    }
  }
}

/// Full-window artwork, proportionally cropped rather than stretched.
@MainActor
private final class SengenSetupArtworkView: NSView {
  override var mouseDownCanMoveWindow: Bool { true }
}

/// A single native window, reused through confirmation, execution and completion.
@MainActor
final class SengenSetupWindow {
  private let panel: NSPanel
  private let heading: NSTextField
  private let detailView: NSTextView
  private let cancel: NSButton
  private let accept: NSButton
  private let alternate: NSButton
  private let actions: SengenSetupActions
  private let progress: NSProgressIndicator
  private let pageProgress: SengenSetupPageProgress
  private let personalOption: NSButton
  private let systemOption: NSButton
  private let scopeOptions: NSStackView
  private let scopeHeight: NSLayoutConstraint
  private let tutorialView: AVPlayerView
  private let destructive: Bool
  private let backgroundArtwork: SengenSetupArtworkView
  private let brandIcon: NSImageView
  private let detailScroll: NSScrollView
  private let outcomeIcon: NSImageView
  private var completionRing: CAShapeLayer?
  private var hasPresented = false
  private var motionObserver: NSObjectProtocol?
  private var introCleanupTimer: Timer?
  private var surfaceObserver: NSObjectProtocol?
  private let operationContent: NSView
  private var introCover: SengenSetupIntroCover?
  private var cinemaWindowStyle: NSWindow.StyleMask?
  private var cinemaDefaultButton: NSButtonCell?

  init(title: String, detail: String, action: String, destructive: Bool = false) {
  self.destructive = destructive
  let artwork = Bundle.main.url(forResource: "SengenSetupBackground", withExtension: "webp")
    .flatMap { NSImage(contentsOf: $0) }
  // Original 1536×998 aspect ratio; no stretching or redraw.
  let bounds = NSRect(x: 0, y: 0, width: 768, height: 499)
  let panel = NSPanel(contentRect: bounds, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
  // Keep native window controls and the close delegate, but remove the
  // separate title-bar strip. Content and cinema use the same full bounds.
  panel.title = title
  panel.titleVisibility = .hidden
  panel.titlebarAppearsTransparent = true
  panel.isMovableByWindowBackground = true
  panel.isReleasedWhenClosed = false
  panel.hidesOnDeactivate = false
  panel.contentMinSize = NSSize(width: 600, height: 440)
  panel.contentMaxSize = NSSize(width: 1100, height: 800)
  let root = NSView(frame: bounds)
  let background = SengenSetupArtworkView(frame: bounds)
  background.autoresizingMask = [.width, .height]
  background.wantsLayer = true
  background.layer?.masksToBounds = true
  background.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
  background.layer?.contents = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
  background.layer?.contentsGravity = .resizeAspectFill
  background.setAccessibilityElement(false)
  root.addSubview(background)
  // Real Liquid Glass on macOS 26; native material on older systems.
  // A stable content host keeps all controls and their constraints intact.
  let overlay: NSView
  let operationContent = NSView()
  operationContent.wantsLayer = true
  if #available(macOS 26.0, *) {
    let glass = NSGlassEffectView()
    glass.cornerRadius = 0
    glass.contentView = operationContent
    overlay = glass
  } else {
    let material = NSVisualEffectView()
    material.material = .popover
    material.blendingMode = .withinWindow
    material.state = .followsWindowActiveState
    material.wantsLayer = true
    material.layer?.cornerRadius = 0
    material.layer?.masksToBounds = true
    material.addSubview(operationContent)
    overlay = material
  }
  overlay.translatesAutoresizingMaskIntoConstraints = false
  operationContent.translatesAutoresizingMaskIntoConstraints = false
  root.addSubview(overlay)
  NSLayoutConstraint.activate([
    operationContent.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
    operationContent.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
    operationContent.topAnchor.constraint(equalTo: overlay.topAnchor),
    operationContent.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
  ])
  let preferredWidth = overlay.widthAnchor.constraint(equalTo: root.widthAnchor, multiplier: 0.46)
  preferredWidth.priority = .defaultHigh
  NSLayoutConstraint.activate([
    // A full-bleed left column; native window clipping owns outer corners.
    overlay.leadingAnchor.constraint(equalTo: root.leadingAnchor),
    overlay.topAnchor.constraint(equalTo: root.topAnchor),
    overlay.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    overlay.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
    overlay.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
    overlay.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
    preferredWidth,
  ])
  let tutorialView = AVPlayerView()
  tutorialView.translatesAutoresizingMaskIntoConstraints = false
  tutorialView.controlsStyle = .inline
  tutorialView.videoGravity = .resizeAspect
  tutorialView.isHidden = true
  tutorialView.setAccessibilityLabel("川源輸入法啟用教學影片")
  root.addSubview(tutorialView)
  NSLayoutConstraint.activate([
    tutorialView.leadingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: 14),
    tutorialView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
    tutorialView.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
    tutorialView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
  ])
  let heading = NSTextField(wrappingLabelWithString: title)
  heading.font = .systemFont(ofSize: 23, weight: .semibold)
  heading.textColor = .labelColor
  heading.wantsLayer = true
  if #available(macOS 26.0, *) {
    heading.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading"))
  }
  let body = NSScrollView()
  body.drawsBackground = false
  body.wantsLayer = true
  body.borderType = .noBorder
  body.setAccessibilityLabel("操作說明")
  body.hasVerticalScroller = true
  body.autohidesScrollers = true
  let detailView = NSTextView(frame: NSRect(x: 0, y: 0, width: 310, height: 220))
  detailView.string = detail
  detailView.font = .systemFont(ofSize: 13)
  detailView.textColor = .labelColor
  detailView.drawsBackground = false
  detailView.isEditable = false
  detailView.isSelectable = true
  detailView.isVerticallyResizable = true
  detailView.isHorizontallyResizable = false
  detailView.minSize = .zero
  detailView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
  detailView.autoresizingMask = [.width]
  detailView.textContainer?.widthTracksTextView = true
  detailView.textContainer?.containerSize = NSSize(width: 310, height: CGFloat.greatestFiniteMagnitude)
  detailView.textContainerInset = .zero
  detailView.textContainer?.lineFragmentPadding = 0
  body.documentView = detailView
  let brand = NSTextField(labelWithString: "川源文部院 · 川源輸入法")
  brand.font = .systemFont(ofSize: 12)
  brand.textColor = .secondaryLabelColor
  let brandIcon = NSImageView()
  // Reuse the shipped icon; the preview uses an existing approved PNG rendition.
  brandIcon.image = Bundle.main.url(forResource: "SengenIcon", withExtension: "icns")
    .flatMap { NSImage(contentsOf: $0) }
    ?? Bundle.main.url(forResource: "SengenSetupIcon", withExtension: "png")
      .flatMap { NSImage(contentsOf: $0) }
  brandIcon.imageScaling = .scaleProportionallyUpOrDown
  brandIcon.wantsLayer = true
  brandIcon.translatesAutoresizingMaskIntoConstraints = false
  brandIcon.setAccessibilityElement(false)
  let outcomeIcon = NSImageView()
  outcomeIcon.wantsLayer = true
  outcomeIcon.translatesAutoresizingMaskIntoConstraints = false
  outcomeIcon.imageScaling = .scaleProportionallyUpOrDown
  outcomeIcon.setAccessibilityElement(false) // The heading and detail convey the same state.
  outcomeIcon.isHidden = true
  outcomeIcon.widthAnchor.constraint(equalToConstant: 28).isActive = true
  outcomeIcon.heightAnchor.constraint(equalToConstant: 28).isActive = true
  let brandRow = NSStackView(views: [brandIcon, brand, outcomeIcon])
  brandRow.orientation = .horizontal
  brandRow.alignment = .centerY
  brandRow.spacing = 8
  brandIcon.widthAnchor.constraint(equalToConstant: 48).isActive = true
  brandIcon.heightAnchor.constraint(equalToConstant: 48).isActive = true
  brandIcon.isHidden = brandIcon.image == nil
  let actions = SengenSetupActions()
  let cancel = NSButton(title: "取消", target: actions, action: #selector(SengenSetupActions.cancel(_:)))
  cancel.bezelStyle = .rounded
  cancel.controlSize = .large
  cancel.keyEquivalent = "\u{1B}"
  let accept = NSButton(title: action, target: actions, action: #selector(SengenSetupActions.accept(_:)))
  accept.bezelStyle = .rounded
  accept.controlSize = .large
  // Build with the macOS 26+ SDK; retain the macOS 12 deployment target.
  if #available(macOS 26.0, *) {
    cancel.bezelStyle = .glass
    accept.bezelStyle = .glass
    if !destructive {
      accept.bezelColor = .controlAccentColor
      accept.tintProminence = .primary
    }
  }
  if destructive {
    // Do not make deletion the default Return action.
    accept.keyEquivalent = ""
    accept.hasDestructiveAction = true
    accept.contentTintColor = .systemRed
  } else { accept.keyEquivalent = "\r" }
  let alternate = NSButton(title: "解除安裝", target: actions, action: #selector(SengenSetupActions.alternate(_:)))
  alternate.bezelStyle = .rounded
  alternate.controlSize = .large
  alternate.hasDestructiveAction = true
  alternate.contentTintColor = .systemRed
  alternate.keyEquivalent = ""
  alternate.isHidden = true
  if #available(macOS 26.0, *) { alternate.bezelStyle = .glass }
  for button in [cancel, alternate, accept] { button.focusRingType = .none }
  let buttons = NSStackView(views: [cancel, alternate, accept])
  buttons.orientation = .horizontal
  buttons.spacing = 8
  buttons.distribution = .fillEqually
  let pageProgress = SengenSetupPageProgress()
  pageProgress.setPage(1, total: 1)
  let progress = NSProgressIndicator()
  progress.style = .bar
  progress.isIndeterminate = true
  progress.isDisplayedWhenStopped = false
  let personalOption = NSButton(radioButtonWithTitle: "僅為目前使用者安裝（推薦）", target: actions, action: #selector(SengenSetupActions.selectScope(_:)))
  let systemOption = NSButton(radioButtonWithTitle: "為這台電腦的所有使用者安裝", target: actions, action: #selector(SengenSetupActions.selectScope(_:)))
  personalOption.focusRingType = .none
  systemOption.focusRingType = .none
  actions.personalOption = personalOption
  actions.systemOption = systemOption
  personalOption.state = .on
  systemOption.state = .off
  let scopeOptions = NSStackView(views: [personalOption, systemOption])
  scopeOptions.orientation = .vertical
  scopeOptions.alignment = .leading
  scopeOptions.spacing = 10
  scopeOptions.isHidden = true
  personalOption.isHidden = true
  systemOption.isHidden = true
  let scopeHeight = scopeOptions.heightAnchor.constraint(equalToConstant: 0)
  scopeHeight.isActive = true
  for view in [brandRow, pageProgress, heading, body, scopeOptions, progress, buttons] {
    view.translatesAutoresizingMaskIntoConstraints = false
    operationContent.addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: operationContent.leadingAnchor, constant: 32),
      view.trailingAnchor.constraint(equalTo: operationContent.trailingAnchor, constant: -20),
    ])
  }
  NSLayoutConstraint.activate([
    // Keep a dedicated native traffic-light area inside the full left column.
    brandRow.topAnchor.constraint(equalTo: operationContent.topAnchor, constant: 48),
    pageProgress.topAnchor.constraint(equalTo: brandRow.bottomAnchor, constant: 10),
    pageProgress.heightAnchor.constraint(equalToConstant: 4),
    heading.topAnchor.constraint(equalTo: pageProgress.bottomAnchor, constant: 10),
    body.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 14),
    body.bottomAnchor.constraint(equalTo: scopeOptions.topAnchor, constant: -4),
    scopeOptions.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -4),
    progress.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
    progress.heightAnchor.constraint(equalToConstant: 16),
    buttons.bottomAnchor.constraint(equalTo: operationContent.bottomAnchor, constant: -32),
    body.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
    cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
    accept.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
    alternate.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
  ])
  panel.contentView = root
  panel.delegate = actions
  panel.center()
  cancel.nextKeyView = accept
  accept.nextKeyView = detailView
  detailView.nextKeyView = cancel
  panel.initialFirstResponder = cancel
  if destructive { panel.defaultButtonCell = nil }
  else { panel.defaultButtonCell = accept.cell as? NSButtonCell }
  self.panel = panel
  self.heading = heading
  self.detailView = detailView
  self.actions = actions
  self.cancel = cancel
  self.accept = accept
  self.alternate = alternate
  self.progress = progress
  self.pageProgress = pageProgress
  self.personalOption = personalOption
  self.systemOption = systemOption
  self.scopeOptions = scopeOptions
  self.scopeHeight = scopeHeight
  self.tutorialView = tutorialView
  self.backgroundArtwork = background
  self.brandIcon = brandIcon
  self.detailScroll = body
  self.outcomeIcon = outcomeIcon
  self.operationContent = operationContent
  actions.animationLocked = { [weak self] in
    guard let self else { return false }
    return self.introCover != nil || self.introCleanupTimer != nil
  }
  actions.onInteraction = { [weak self] in self?.stopIntro() }
  surfaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
    object: nil, queue: .main
  ) { [weak self] _ in
    MainActor.assumeIsolated { self?.updateSurfaceAppearance() }
  }
  updateSurfaceAppearance()
  }

  // Callers describe navigation, not operation completion. A retry or busy
  // status leaves the current page unchanged; a Back supplies the earlier page.
  func setPage(_ current: Int, total: Int) {
    pageProgress.setPage(current, total: total)
  }

  func showLastPage() {
    setPage(pageProgress.total, total: pageProgress.total)
  }

  func showAdditionalPageBeforeLast() {
    setPage(pageProgress.total, total: pageProgress.total + 1)
  }

  private func updateSurfaceAppearance() {
    let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    operationContent.layer?.cornerRadius = 0
    operationContent.effectiveAppearance.performAsCurrentDrawingAppearance {
      operationContent.layer?.backgroundColor = opaque ? NSColor.windowBackgroundColor.cgColor : NSColor.clear.cgColor
    }
  }

  // Animation-only contour, manually traced from the official 256 px icon.
  // The actual full-colour icon remains the original bundled asset.
  private func brandTrace() -> CGPath {
    let p = CGMutablePath()
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 256 * 152, y: (256 - y) / 256 * 152) }
    func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x, y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x, y)) }
    func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
      p.addCurve(to: pt(x, y), control1: pt(x1, y1), control2: pt(x2, y2))
    }
    // White dragon: whisker, muzzle, horn, mane and the sweeping body.
    move(79, 90); curve(45, 84, 35, 127, 70, 117)
    curve(68, 106, 86, 107, 92, 94)
    curve(97, 82, 111, 76, 118, 64)
    curve(120, 78, 134, 60, 138, 49)
    curve(147, 46, 155, 41, 159, 32)
    curve(160, 49, 143, 56, 137, 66)
    curve(150, 60, 173, 57, 178, 33)
    curve(186, 60, 160, 63, 153, 70)
    curve(169, 62, 181, 67, 188, 58)
    curve(180, 76, 164, 67, 161, 77)
    curve(180, 70, 194, 98, 213, 85)
    curve(203, 105, 184, 88, 177, 94)
    curve(202, 105, 216, 139, 207, 162)
    curve(209, 134, 196, 123, 193, 120)
    curve(217, 176, 163, 223, 111, 218)
    curve(88, 219, 65, 204, 55, 180)
    curve(85, 218, 135, 213, 163, 192)
    curve(187, 174, 193, 149, 184, 132)
    curve(186, 149, 175, 162, 168, 166)
    curve(184, 139, 181, 116, 151, 104)
    curve(147, 119, 132, 104, 119, 105)
    curve(132, 107, 137, 112, 140, 113)
    curve(123, 108, 104, 116, 97, 124)
    curve(113, 123, 131, 133, 151, 126)
    curve(132, 136, 113, 116, 99, 119)
    curve(92, 131, 81, 129, 80, 123)
    curve(72, 123, 70, 118, 79, 114)
    move(98, 93); curve(104, 84, 111, 83, 115, 85)
    // The temple follows the dragon in a continuous visual sequence.
    move(70, 149); curve(86, 162, 98, 150, 104, 141)
    line(132, 141); curve(141, 152, 155, 161, 168, 149)
    curve(165, 160, 153, 165, 145, 165); line(91, 165)
    curve(79, 163, 73, 156, 70, 149)
    move(117, 140); line(117, 133); line(120, 133); line(120, 140)
    move(87, 169); line(94, 169); line(94, 185); line(87, 185); line(87, 169)
    move(114, 169); line(122, 169); line(122, 185); line(114, 185); line(114, 169)
    move(140, 169); line(148, 169); line(148, 185); line(140, 185); line(140, 169)
    move(83, 190); line(153, 190); move(77, 196); line(160, 196)
    return p
  }

  private func animate(_ layer: CALayer, keyPath: String, values: [Any], times: [NSNumber],
                       duration: CFTimeInterval, key: String) {
    let animation = CAKeyframeAnimation(keyPath: keyPath)
    animation.values = values
    animation.keyTimes = times
    animation.duration = duration
    animation.calculationMode = .linear
    animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: max(0, values.count - 1))
    layer.add(animation, forKey: key)
  }

  // The cover is a transient presentation surface, not a second window.
  // Its underlying native controls retain their final geometry and state.
  private func playIntro(full: Bool) {
    let workspace = NSWorkspace.shared
    guard !destructive, !workspace.accessibilityDisplayShouldReduceMotion,
          !workspace.accessibilityDisplayShouldReduceTransparency else { return }
    guard full, let root = panel.contentView, let icon = brandIcon.image,
          let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      playContentReveal(duration: 0.20)
      scheduleDecorationCleanup(duration: 0.20)
      return
    }
    root.layoutSubtreeIfNeeded()
    let bounds = root.bounds
    guard bounds.width > 200, bounds.height > 200 else { return }
    let duration: CFTimeInterval = 3.5
    let cover = SengenSetupIntroCover(frame: bounds)
    cover.wantsLayer = true
    cover.autoresizingMask = [.width, .height]
    cover.setAccessibilityElement(false)
    cinemaWindowStyle = panel.styleMask
    panel.styleMask.remove(.resizable)
    panel.isMovableByWindowBackground = false
    root.addSubview(cover, positioned: .above, relativeTo: nil)
    introCover = cover
    cinemaDefaultButton = panel.defaultButtonCell
    panel.defaultButtonCell = nil
    panel.makeFirstResponder(cover)
    guard let layer = cover.layer else { stopIntro(); return }
    let veil = CAGradientLayer()
    veil.frame = bounds
    veil.colors = [NSColor(srgbRed: 0.11, green: 0.10, blue: 0.09, alpha: 1).cgColor,
                   NSColor(srgbRed: 0.23, green: 0.20, blue: 0.17, alpha: 1).cgColor]
    veil.opacity = 0
    let hero = CALayer()
    hero.bounds = CGRect(x: 0, y: 0, width: 152, height: 152)
    let center = CGPoint(x: bounds.midX, y: bounds.midY + 12)
    let target = brandIcon.convert(CGPoint(x: brandIcon.bounds.midX, y: brandIcon.bounds.midY), to: root)
    hero.position = target
    hero.opacity = 0
    let outline = CAShapeLayer()
    outline.frame = hero.bounds
    outline.path = brandTrace()
    outline.fillColor = NSColor.clear.cgColor
    outline.strokeColor = NSColor(srgbRed: 0.98, green: 0.94, blue: 0.85, alpha: 1).cgColor
    outline.lineWidth = 1.65
    outline.lineCap = .round
    outline.lineJoin = .round
    outline.strokeEnd = 1
    outline.opacity = 0
    let official = CALayer()
    official.frame = hero.bounds
    official.contents = image
    official.contentsGravity = .resizeAspect
    official.opacity = 0
    let title = CATextLayer()
    title.string = "川源輸入法  ·  SENGEN"
    title.fontSize = 23
    title.alignmentMode = .center
    title.foregroundColor = NSColor.white.cgColor
    title.contentsScale = panel.backingScaleFactor
    title.frame = CGRect(x: 0, y: center.y - 118, width: bounds.width, height: 32)
    title.opacity = 0
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.addSublayer(veil)
    layer.addSublayer(hero)
    hero.addSublayer(outline)
    hero.addSublayer(official)
    layer.addSublayer(title)
    CATransaction.commit()
    animate(veil, keyPath: "opacity", values: [1, 1, 0.82, 0], times: [0, 0.66, 0.77, 1], duration: duration, key: "sengen.cinema.veil")
    animate(hero, keyPath: "opacity", values: [1, 1, 0], times: [0, 0.97, 1], duration: duration, key: "sengen.cinema.hero")
    animate(hero, keyPath: "position", values: [NSValue(point: center), NSValue(point: center), NSValue(point: target)], times: [0, 0.77, 1], duration: duration, key: "sengen.cinema.flight")
    animate(hero, keyPath: "transform.scale", values: [1, 1, 48.0 / 152.0], times: [0, 0.77, 1], duration: duration, key: "sengen.cinema.scale")
    animate(outline, keyPath: "strokeEnd", values: [0, 0, 1, 1], times: [0, 0.08, 0.60, 1], duration: duration, key: "sengen.cinema.trace")
    animate(outline, keyPath: "opacity", values: [1, 1, 0, 0], times: [0, 0.60, 0.76, 1], duration: duration, key: "sengen.cinema.ink")
    animate(official, keyPath: "opacity", values: [0, 0, 1, 1], times: [0, 0.60, 0.76, 1], duration: duration, key: "sengen.cinema.colour")
    animate(title, keyPath: "opacity", values: [0, 0, 1, 1, 0], times: [0, 0.55, 0.67, 0.77, 1], duration: duration, key: "sengen.cinema.title")
    // Hide the duplicate final icon only while the travelling copy is visible.
    if let layer = brandIcon.layer {
      animate(layer, keyPath: "opacity", values: [0, 0, 1], times: [0, 0.96, 1], duration: duration, key: "sengen.cinema.finalIcon")
    }
    // The actual glass surface becomes visible as the cover and hero depart.
    scheduleDecorationCleanup(duration: duration)
  }

  // Only newly committed text is animated; never animate buttons, hit regions,
  // keyboard focus, native glass material or an obsolete page snapshot.
  private func playContentReveal(duration: CFTimeInterval) {
    for (view, key) in [(heading as NSView, "heading"), (detailScroll as NSView, "detail")] {
      let reveal = CABasicAnimation(keyPath: "opacity")
      reveal.fromValue = key == "heading" ? 0.82 : 0.90
      reveal.toValue = 1.0
      reveal.duration = duration
      reveal.timingFunction = CAMediaTimingFunction(name: .easeOut)
      view.layer?.add(reveal, forKey: "sengen.page." + key)
    }
  }

  private func playPageTransition() {
    let workspace = NSWorkspace.shared
    guard !destructive, !workspace.accessibilityDisplayShouldReduceMotion,
          !workspace.accessibilityDisplayShouldReduceTransparency else { return }
    playContentReveal(duration: 0.20)
    scheduleDecorationCleanup(duration: 0.20)
  }

  private func scheduleDecorationCleanup(duration: CFTimeInterval) {
    motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.stopIntro() }
    }
    // Release the observer even if the user leaves the confirmation screen open.
    let cleanup = Timer(timeInterval: duration + 0.05, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.stopIntro() }
    }
    introCleanupTimer = cleanup
    RunLoop.main.add(cleanup, forMode: .common)
    RunLoop.main.add(cleanup, forMode: .modalPanel)
  }

  private func applyOutcome(_ outcome: SengenSetupOutcome) {
    let image = outcome.symbol.flatMap {
      NSImage(systemSymbolName: $0, accessibilityDescription: nil)
    }
    image?.isTemplate = true
    outcomeIcon.image = image
    outcomeIcon.isHidden = image == nil
    switch outcome {
    case .enabled: outcomeIcon.contentTintColor = .systemGreen
    case .registrationUnconfirmed, .attention: outcomeIcon.contentTintColor = .systemOrange
    case .failed: outcomeIcon.contentTintColor = .systemRed
    case .activationPending, .none: outcomeIcon.contentTintColor = .secondaryLabelColor
    }
  }

  // A central, finite completion ceremony. Only the verified outcome can enter.
  private func playCompletionFeedback(_ outcome: SengenSetupOutcome) {
    let workspace = NSWorkspace.shared
    guard case .enabled = outcome else { return }
    guard !destructive, !workspace.accessibilityDisplayShouldReduceMotion,
          !workspace.accessibilityDisplayShouldReduceTransparency,
          let root = panel.contentView, !outcomeIcon.isHidden else { return }
    stopIntro()
    root.layoutSubtreeIfNeeded()
    let bounds = root.bounds
    let duration: CFTimeInterval = 1.28
    let cover = SengenSetupIntroCover(frame: bounds)
    cover.wantsLayer = true
    cover.autoresizingMask = [.width, .height]
    cover.setAccessibilityElement(false)
    cinemaWindowStyle = panel.styleMask
    panel.styleMask.remove(.resizable)
    panel.isMovableByWindowBackground = false
    root.addSubview(cover, positioned: .above, relativeTo: nil)
    introCover = cover
    cinemaDefaultButton = panel.defaultButtonCell
    panel.defaultButtonCell = nil
    panel.makeFirstResponder(cover)
    guard let layer = cover.layer else { stopIntro(); return }
    let veil = CALayer()
    veil.frame = bounds
    veil.backgroundColor = NSColor(srgbRed: 0.13, green: 0.11, blue: 0.10, alpha: 0.92).cgColor
    veil.opacity = 0
    let center = CGPoint(x: bounds.midX, y: bounds.midY + 10)
    let ring = CAShapeLayer()
    ring.frame = CGRect(x: center.x - 65, y: center.y - 65, width: 130, height: 130)
    ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 2, dy: 2), transform: nil)
    ring.fillColor = NSColor.clear.cgColor
    ring.strokeColor = NSColor(srgbRed: 0.98, green: 0.94, blue: 0.85, alpha: 1).cgColor
    ring.lineWidth = 2.2
    ring.lineCap = .round
    ring.opacity = 0
    ring.strokeEnd = 1
    let mark = CALayer()
    mark.frame = CGRect(x: center.x - 31, y: center.y - 31, width: 62, height: 62)
    // An explicit semantic checkmark is drawn in the approved silver palette.
    let tick = CAShapeLayer()
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 10, y: 30))
    path.addLine(to: CGPoint(x: 25, y: 15))
    path.addLine(to: CGPoint(x: 52, y: 46))
    tick.frame = mark.bounds
    tick.path = path
    tick.fillColor = NSColor.clear.cgColor
    tick.strokeColor = NSColor(srgbRed: 0.98, green: 0.94, blue: 0.85, alpha: 1).cgColor
    tick.lineWidth = 5
    tick.lineCap = .round
    tick.lineJoin = .round
    tick.strokeEnd = 1
    mark.opacity = 0
    let title = CATextLayer()
    title.string = "川源已啟用"
    title.fontSize = 24
    title.alignmentMode = .center
    title.foregroundColor = NSColor.white.cgColor
    title.contentsScale = panel.backingScaleFactor
    title.frame = CGRect(x: 0, y: center.y - 112, width: bounds.width, height: 32)
    title.opacity = 0
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.addSublayer(veil)
    layer.addSublayer(ring)
    layer.addSublayer(mark)
    mark.addSublayer(tick)
    layer.addSublayer(title)
    CATransaction.commit()
    completionRing = ring
    animate(veil, keyPath: "opacity", values: [0, 1, 1, 0], times: [0, 0.16, 0.72, 1], duration: duration, key: "sengen.completion.veil")
    animate(ring, keyPath: "strokeEnd", values: [0, 1, 1], times: [0, 0.43, 1], duration: duration, key: "sengen.completion.trace")
    animate(ring, keyPath: "opacity", values: [0, 1, 1, 0], times: [0, 0.12, 0.72, 1], duration: duration, key: "sengen.completion.fade")
    animate(mark, keyPath: "opacity", values: [0, 1, 1, 0], times: [0, 0.35, 0.72, 1], duration: duration, key: "sengen.completion.mark")
    animate(tick, keyPath: "strokeEnd", values: [0, 0, 1, 1], times: [0, 0.29, 0.55, 1], duration: duration, key: "sengen.completion.tick")
    animate(title, keyPath: "opacity", values: [0, 0, 1, 1, 0], times: [0, 0.28, 0.50, 0.72, 1], duration: duration, key: "sengen.completion.title")
    scheduleDecorationCleanup(duration: duration)
  }

  private func stopIntro() {
    introCleanupTimer?.invalidate()
    introCleanupTimer = nil
    completionRing?.removeAnimation(forKey: "sengen.completion.trace")
    completionRing?.removeAnimation(forKey: "sengen.completion.fade")
    completionRing?.removeFromSuperlayer()
    completionRing = nil
    heading.layer?.removeAnimation(forKey: "sengen.page.heading")
    detailScroll.layer?.removeAnimation(forKey: "sengen.page.detail")
    brandIcon.layer?.removeAnimation(forKey: "sengen.cinema.finalIcon")
    let wasCinematic = introCover != nil
    introCover?.removeFromSuperview()
    introCover = nil
    if let style = cinemaWindowStyle {
      panel.styleMask = style
      panel.isMovableByWindowBackground = true
      cinemaWindowStyle = nil
    }
    if wasCinematic {
      if accept.isEnabled && !actions.busy { panel.defaultButtonCell = cinemaDefaultButton }
      cinemaDefaultButton = nil
    }
    if wasCinematic, panel.isVisible {
      if !scopeOptions.isHidden {
        panel.makeFirstResponder(systemOption.state == .on ? systemOption : personalOption)
      } else {
        panel.makeFirstResponder(cancel.isHidden ? accept : cancel)
      }
    }
    if let observer = motionObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      motionObserver = nil
    }
  }

  private func update(title: String, detail: String, action: String, secondary: String?, outcome: SengenSetupOutcome = .none) {
    stopIntro()
    updateSurfaceAppearance()
    let pageChanged = heading.stringValue != title || detailView.string != detail || accept.title != action
    panel.title = "川源輸入法安裝管理程式"
    heading.stringValue = title
    applyOutcome(outcome)
    alternate.isHidden = true
    detailView.string = detail
    // Reset the previous page's scroll and selection without moving keyboard focus.
    if pageChanged {
      detailView.setSelectedRange(NSRange(location: 0, length: 0))
      detailView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
    accept.title = action
    cancel.title = secondary ?? "取消"
    cancel.isHidden = secondary == nil
    accept.isEnabled = true
    cancel.isEnabled = true
    let removing = action == "解除安裝" || action == "完整移除" || action == "清除殘留資料"
    accept.hasDestructiveAction = removing
    accept.contentTintColor = removing ? .systemRed : nil
    accept.keyEquivalent = removing ? "" : "\r"
    if #available(macOS 26.0, *) {
      accept.bezelColor = removing ? nil : .controlAccentColor
      if !removing { accept.tintProminence = .primary }
    }
    panel.defaultButtonCell = removing ? nil : accept.cell as? NSButtonCell
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(secondary == nil ? accept : cancel)
    if !hasPresented {
      hasPresented = true
      panel.contentView?.layoutSubtreeIfNeeded()
      let full = title == "安裝川源輸入法" || title == "選擇安裝方式" || title == "更新川源輸入法"
      if !removing { playIntro(full: full) }
    } else if pageChanged && !removing {
      playPageTransition()
    }
    playCompletionFeedback(outcome)
  }

  func ask(title: String, detail: String, action: String, secondary: String? = "取消",
           autoComplete: (() -> Bool)? = nil, automaticOnly: Bool = false,
           tutorial: Bool = false, outcome: SengenSetupOutcome = .none, onShow: (() -> Void)? = nil) -> Bool {
    update(title: title, detail: detail, action: action, secondary: secondary, outcome: outcome)
    if tutorial, let movie = sengenVerifiedTutorialURL() {
      tutorialView.player = AVPlayer(url: movie)
      tutorialView.isHidden = false
    }
    defer {
      tutorialView.player?.pause()
      tutorialView.player = nil
      tutorialView.isHidden = true
    }
    if automaticOnly {
      accept.isEnabled = false
      panel.defaultButtonCell = nil
    }
    let timer: Timer? = autoComplete.map { check in
      Timer(timeInterval: 0.5, repeats: true) { _ in
        MainActor.assumeIsolated {
          if self.introCover == nil && self.introCleanupTimer == nil && check() {
            NSApp.stopModal(withCode: .OK)
          }
        }
      }
    }
    if let timer {
      RunLoop.main.add(timer, forMode: .common)
      RunLoop.main.add(timer, forMode: .modalPanel)
    }
    defer { timer?.invalidate() }
    onShow?()
    return NSApp.runModal(for: panel) == .OK
  }

  enum InstallScope { case personal, system, back, cancel }

  func chooseScope(detail: String, selected: InstallScope = .personal, allowBack: Bool = false,
                   page: Int? = nil) -> InstallScope {
    // Personal: scope, confirmation, result. System: scope, native handoff.
    chooseOptions(title: "選擇安裝方式", detail: detail,
      first: "僅為目前使用者安裝（推薦）", second: "為這台電腦的所有使用者安裝", selected: selected, allowBack: allowBack,
      scopePage: page)
  }

  enum RemovalScope { case keepData, complete, cancel }

  func chooseRemovalScope(detail: String) -> RemovalScope {
    switch chooseOptions(title: "選擇解除安裝方式", detail: detail,
      first: "僅移除輸入法（保留個人資料）", second: "完整移除（包含個人資料）") {
    case .personal: return .keepData
    case .system: return .complete
    case .back, .cancel: return .cancel
    }
  }

  private func chooseOptions(title: String, detail: String, first: String, second: String,
                             selected: InstallScope = .personal, allowBack: Bool = false,
                             scopePage: Int? = nil) -> InstallScope {
    if let scopePage {
      setPage(scopePage, total: scopePage + (selected == .system ? 1 : 2))
      actions.onScopeChange = { [weak self] system in
        self?.setPage(scopePage, total: scopePage + (system ? 1 : 2))
      }
    }
    defer { actions.onScopeChange = nil }
    update(title: title, detail: detail, action: "繼續", secondary: "取消")
    personalOption.title = first
    systemOption.title = second
    let oldMinimum = panel.contentMinSize
    panel.contentMinSize = NSSize(width: 700, height: 500)
    let currentSize = panel.contentRect(forFrameRect: panel.frame).size
    if currentSize.width < 700 || currentSize.height < 500 {
      panel.setContentSize(NSSize(width: max(currentSize.width, 700), height: max(currentSize.height, 500)))
    }
    personalOption.state = selected == .system ? .off : .on
    systemOption.state = selected == .system ? .on : .off
    configureAlternate(title: "上一步", visible: allowBack, destructive: false)
    scopeHeight.constant = 58
    personalOption.isHidden = false
    systemOption.isHidden = false
    scopeOptions.isHidden = false
    cancel.nextKeyView = personalOption
    personalOption.nextKeyView = systemOption
    systemOption.nextKeyView = allowBack ? alternate : accept
    alternate.nextKeyView = accept
    if introCover == nil { panel.makeFirstResponder(selected == .system ? systemOption : personalOption) }
    defer {
      scopeOptions.isHidden = true
      personalOption.isHidden = true
      systemOption.isHidden = true
      scopeHeight.constant = 0
      panel.contentMinSize = oldMinimum
      alternate.isHidden = true
      cancel.nextKeyView = accept
    }
    let result = NSApp.runModal(for: panel)
    if allowBack && result.rawValue == 1001 { return .back }
    guard result == .OK else { return .cancel }
    return systemOption.state == .on ? .system : .personal
  }

  enum Choice { case primary, remove, cancel }
  enum Step { case proceed, back, cancel }

  private func configureAlternate(title: String, visible: Bool, destructive: Bool) {
    alternate.title = title
    alternate.isHidden = !visible
    alternate.hasDestructiveAction = destructive
    alternate.contentTintColor = destructive ? .systemRed : nil
  }

  // A distinct third result, not a relabelled Cancel/Escape/window-close.
  func confirmStep(title: String, detail: String, action: String, tutorial: Bool = false) -> Step {
    switch choose(title: title, detail: detail, action: action, secondary: "取消",
      allowRemoval: true, alternateTitle: "上一步", alternateDestructive: false, tutorial: tutorial) {
    case .primary: return .proceed
    case .remove: return .back
    case .cancel: return .cancel
    }
  }

  func choose(title: String, detail: String, action: String, secondary: String? = "關閉",
              allowRemoval: Bool, alternateTitle: String = "解除安裝",
              alternateDestructive: Bool = true, tutorial: Bool = false) -> Choice {
    update(title: title, detail: detail, action: action, secondary: secondary)
    configureAlternate(title: alternateTitle, visible: allowRemoval, destructive: alternateDestructive)
    if tutorial, let movie = sengenVerifiedTutorialURL() {
      tutorialView.player = AVPlayer(url: movie)
      tutorialView.isHidden = false
    }
    cancel.nextKeyView = allowRemoval ? alternate : accept
    alternate.nextKeyView = accept
    defer {
      alternate.isHidden = true
      cancel.nextKeyView = accept
      tutorialView.player?.pause()
      tutorialView.player = nil
      tutorialView.isHidden = true
    }
    let result = NSApp.runModal(for: panel)
    if result == .OK { return .primary }
    if result.rawValue == 1001 && allowRemoval { return .remove }
    return .cancel
  }

  // The same busy UI is used by real operations and isolated previews.
  // No estimated percentage or synthetic completion; the caller owns the outcome.
  private func beginBusyPresentation(title: String) {
    actions.busy = true
    accept.isEnabled = false
    cancel.isEnabled = false
    alternate.isEnabled = false
    panel.defaultButtonCell = nil
    progress.setAccessibilityLabel(title + "，處理中")
    progress.startAnimation(nil)
  }

  private func endBusyPresentation() {
    progress.stopAnimation(nil)
    actions.busy = false
    accept.isEnabled = true
    cancel.isEnabled = true
    alternate.isEnabled = true
  }

  /// No artificial percentage. The UI stays responsive until the actual child exits.
  func run(_ process: Process, title: String, detail: String, poll: () -> Void = {}) throws -> SengenSetupCommandResult {
    update(title: title, detail: detail, action: "處理中⋯", secondary: nil)
    beginBusyPresentation(title: title)
    defer { endBusyPresentation() }
    // A private temporary file avoids a child blocking on a full stdout/stderr pipe.
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = directory.appendingPathComponent("command.log")
    guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
      throw NSError(domain: "SengenSetup", code: 1, userInfo: [NSLocalizedDescriptionKey: "無法建立暫存安裝紀錄。"])
    }
    let handle = try FileHandle(forWritingTo: log)
    defer { try? handle.close() }
    process.standardOutput = handle
    process.standardError = handle
    try process.run()
    let session = NSApp.beginModalSession(for: panel)
    defer { NSApp.endModalSession(session) }
    while process.isRunning {
      poll()
      _ = NSApp.runModalSession(session)
      if !RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) {
        Thread.sleep(forTimeInterval: 0.03)
      }
    }
    process.waitUntilExit()
    let output = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    return SengenSetupCommandResult(status: process.terminationStatus, detail: String(output.suffix(3000)))
  }

  #if SENGEN_SETUP_PREVIEW
  /// 僅供獨立預覽執行檔：呈現忙碌狀態，不建立 Process 或操作檔案。
  func previewProgress() {
    update(title: "正在安裝川源", detail: "介面預覽：模擬處理中，不會安裝任何程式。", action: "處理中⋯", secondary: nil)
    beginBusyPresentation(title: "正在安裝川源（預覽）")
    let timer = Timer(timeInterval: 5, repeats: false) { _ in
      MainActor.assumeIsolated { NSApp.stopModal(withCode: .OK) }
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
    defer {
      timer.invalidate()
      endBusyPresentation()
    }
    _ = NSApp.runModal(for: panel)
  }
  #endif

  func close() {
    stopIntro()
    if let observer = surfaceObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      surfaceObserver = nil
    }
    tutorialView.player?.pause()
    panel.orderOut(nil)
  }
}

struct SengenSetupCommandResult {
  let status: Int32
  let detail: String
  var cancelled: Bool { status != 0 && detail.contains("(-128)") }
}

// Apple owns the administrator prompt. The child receives a fixed, quoted command;
// no password is requested, collected or stored by Sengen.
func sengenAdministratorCommand(_ script: String) -> Process {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
  process.arguments = ["-e", "on run argv",
    "-e", "do shell script (item 1 of argv) with administrator privileges",
    "-e", "end run", script]
  return process
}

func sengenShellQuote(_ value: String) -> String {
  "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

@MainActor
func sengenSetupConfirm(title: String, detail: String, action: String, destructive: Bool = false) -> Bool {
  let window = SengenSetupWindow(title: title, detail: detail, action: action, destructive: destructive)
  defer { window.close() }
  return window.ask(title: title, detail: detail, action: action)
}

/// Non-mutating check for the packaged artwork, usable with the desktop locked.
func sengenSetupArtworkIsValid() -> Bool {
  guard let url = Bundle.main.url(forResource: "SengenSetupBackground", withExtension: "webp"),
        let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
  return image.width == 1536 && image.height == 998
}

/// Preview is deliberately isolated from installation paths, TIS and privilege prompts.
/// Both confirmation results are discarded by the entry point.
@MainActor
func sengenPreviewSetup(destructive: Bool) {
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  app.activate(ignoringOtherApps: true)
  let accepted = sengenSetupConfirm(
    title: destructive ? "解除安裝川源輸入法？" : "安裝川源輸入法",
    detail: destructive
      ? "將移除川源安裝，並保留個人詞庫、匯入語料與設定。\n\n介面預覽：不會停用輸入法、移除任何資料或要求管理員授權。"
      : "將川源安裝至目前的 Mac 帳號，一般安裝不需要管理員授權。\n\n介面預覽：不會安裝任何程式。",
    action: destructive ? "解除安裝" : "安裝",
    destructive: destructive
  )
  print(accepted ? "PREVIEW_CONFIRM_NO_ACTION" : "PREVIEW_CANCEL_NO_ACTION")
}


/// Resolve the trusted wrapper location while rejecting linked resources.
func setupResourceURL(_ name: String) -> URL? {
  let url = Bundle.main.bundleURL.resolvingSymlinksInPath().appendingPathComponent("Contents/Resources/" + name)
  return url.resolvingSymlinksInPath().path == url.path ? url : nil
}

/// Video bytes are verified against the sealed build metadata before playback.
func sengenVerifiedTutorialURL() -> URL? {
  guard let url = setupResourceURL("SengenActivationTutorial.mp4"),
        let expected = Bundle.main.infoDictionary?["SengenTutorialSHA256"] as? String,
        let data = try? Data(contentsOf: url, options: .mappedIfSafe),
        SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected else { return nil }
  return url
}
