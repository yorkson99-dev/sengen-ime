// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import ImageIO
import AVKit
import AVFoundation
import CryptoKit

/// UI only: no installation, privilege, or filesystem mutation.
@MainActor
private final class SengenSetupActions: NSObject, NSWindowDelegate {
  var busy = false
  weak var personalOption: NSButton?
  weak var systemOption: NSButton?
  @objc func selectScope(_ sender: NSButton) {
    personalOption?.state = sender === personalOption ? .on : .off
    systemOption?.state = sender === systemOption ? .on : .off
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if busy { return false }
    NSApp.stopModal(withCode: .cancel)
    return false
  }
  @objc func accept(_ sender: Any?) { if !busy { NSApp.stopModal(withCode: .OK) } }
  @objc func cancel(_ sender: Any?) { if !busy { NSApp.stopModal(withCode: .cancel) } }
  @objc func alternate(_ sender: Any?) { if !busy { NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: 1001)) } }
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
  private let personalOption: NSButton
  private let systemOption: NSButton
  private let scopeOptions: NSStackView
  private let scopeHeight: NSLayoutConstraint
  private let tutorialView: AVPlayerView
  private let destructive: Bool

  init(title: String, detail: String, action: String, destructive: Bool = false) {
  self.destructive = destructive
  let artwork = Bundle.main.url(forResource: "SengenSetupBackground", withExtension: "webp")
    .flatMap { NSImage(contentsOf: $0) }
  // Original 1536×998 aspect ratio; no stretching or redraw.
  let bounds = NSRect(x: 0, y: 0, width: 768, height: 499)
  let panel = NSPanel(contentRect: bounds, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
  panel.title = title
  panel.isReleasedWhenClosed = false
  panel.hidesOnDeactivate = false
  panel.contentMinSize = NSSize(width: 600, height: 390)
  panel.contentMaxSize = NSSize(width: 1100, height: 800)
  let root = NSView(frame: bounds)
  let background = NSImageView(frame: bounds)
  background.image = artwork
  background.imageScaling = .scaleProportionallyUpOrDown
  background.autoresizingMask = [.width, .height]
  root.addSubview(background)
  // Native semantic material for content, not a simulated Liquid Glass surface.
  // AppKit supplies appearance and accessibility adaptation.
  let overlay = NSVisualEffectView()
  overlay.material = .popover
  overlay.blendingMode = .withinWindow
  overlay.state = .followsWindowActiveState
  overlay.wantsLayer = true
  overlay.layer?.cornerRadius = 17
  overlay.layer?.masksToBounds = true
  overlay.translatesAutoresizingMaskIntoConstraints = false
  root.addSubview(overlay)
  let preferredWidth = overlay.widthAnchor.constraint(equalTo: root.widthAnchor, multiplier: 0.48)
  preferredWidth.priority = .defaultHigh
  NSLayoutConstraint.activate([
    overlay.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
    overlay.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
    overlay.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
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
  if #available(macOS 26.0, *) {
    heading.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading"))
  }
  let body = NSScrollView()
  body.drawsBackground = false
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
  let buttons = NSStackView(views: [cancel, alternate, accept])
  buttons.orientation = .horizontal
  buttons.spacing = 8
  buttons.distribution = .fillEqually
  let progress = NSProgressIndicator()
  progress.style = .bar
  progress.isIndeterminate = true
  progress.isDisplayedWhenStopped = false
  let personalOption = NSButton(radioButtonWithTitle: "僅為目前使用者安裝（推薦）", target: actions, action: #selector(SengenSetupActions.selectScope(_:)))
  let systemOption = NSButton(radioButtonWithTitle: "為這台電腦的所有使用者安裝", target: actions, action: #selector(SengenSetupActions.selectScope(_:)))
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
  for view in [brand, heading, body, scopeOptions, progress, buttons] {
    view.translatesAutoresizingMaskIntoConstraints = false
    overlay.addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 20),
      view.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -20),
    ])
  }
  NSLayoutConstraint.activate([
    brand.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 22),
    heading.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 18),
    body.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 14),
    body.bottomAnchor.constraint(equalTo: scopeOptions.topAnchor, constant: -4),
    scopeOptions.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -4),
    progress.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
    progress.heightAnchor.constraint(equalToConstant: 16),
    buttons.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -20),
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
  self.personalOption = personalOption
  self.systemOption = systemOption
  self.scopeOptions = scopeOptions
  self.scopeHeight = scopeHeight
  self.tutorialView = tutorialView
  }

  private func update(title: String, detail: String, action: String, secondary: String?) {
    panel.title = "川源輸入法安裝管理程式"
    heading.stringValue = title
    alternate.isHidden = true
    detailView.string = detail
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
  }

  func ask(title: String, detail: String, action: String, secondary: String? = "取消",
           autoComplete: (() -> Bool)? = nil, automaticOnly: Bool = false,
           tutorial: Bool = false, onShow: (() -> Void)? = nil) -> Bool {
    update(title: title, detail: detail, action: action, secondary: secondary)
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
          if check() { NSApp.stopModal(withCode: .OK) }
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

  func chooseScope(detail: String, selected: InstallScope = .personal, allowBack: Bool = false) -> InstallScope {
    chooseOptions(title: "選擇安裝方式", detail: detail,
      first: "僅為目前使用者安裝（推薦）", second: "為這台電腦的所有使用者安裝", selected: selected, allowBack: allowBack)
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
                             selected: InstallScope = .personal, allowBack: Bool = false) -> InstallScope {
    update(title: title, detail: detail, action: "繼續", secondary: "取消")
    personalOption.title = first
    systemOption.title = second
    let oldMinimum = panel.contentMinSize
    panel.contentMinSize = NSSize(width: 700, height: 470)
    let currentSize = panel.contentRect(forFrameRect: panel.frame).size
    if currentSize.width < 700 || currentSize.height < 470 {
      panel.setContentSize(NSSize(width: max(currentSize.width, 700), height: max(currentSize.height, 470)))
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
    panel.makeFirstResponder(selected == .system ? systemOption : personalOption)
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

  /// No artificial percentage. The UI stays responsive until the actual child exits.
  func run(_ process: Process, title: String, detail: String, poll: () -> Void = {}) throws -> SengenSetupCommandResult {
    update(title: title, detail: detail, action: "處理中⋯", secondary: nil)
    actions.busy = true
    accept.isEnabled = false
    cancel.isEnabled = false
    progress.startAnimation(nil)
    defer {
      progress.stopAnimation(nil)
      actions.busy = false
      accept.isEnabled = true
      cancel.isEnabled = true
    }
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

  func close() { tutorialView.player?.pause(); panel.orderOut(nil) }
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
