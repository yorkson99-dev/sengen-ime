// 川源輸入法｜原生 macOS 玻璃材質設定視窗。SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import SengenUpdateBridge
import Foundation
import QuartzCore
import SwiftUI
import LexiconAssembly


struct SengenUpdateRecord: Codable {
  var checked: Date?
  var succeeded: Date?
  var latest: String?
  var failure: String?

  mutating func receive(_ status: Int, _ data: Data, at date: Date) {
    checked = date
    failure = nil
    switch status {
    case 200:
      guard data.count <= 32, let tag = String(data: data, encoding: .utf8),
            let parts = Self.versionParts(tag) else {
        failure = "無法辨識 GitHub 回傳的版本。"
        return
      }
      latest = parts.map(String.init).joined(separator: ".")
      succeeded = date
    case 404:
      latest = nil
      succeeded = date
    case 429: failure = "GitHub 暫時限制查詢次數，請稍後再試。"
    case 403: failure = "GitHub 拒絕存取，請稍後再試。"
    case -1001: failure = "查詢逾時，請稍後再試。"
    case -1009: failure = "目前離線，請確認網路連線。"
    case -3000: failure = "無法啟動更新查詢服務，請確認安裝是否完整。"
    case ..<0: failure = "無法連線至 GitHub，請檢查網路或連線權限。"
    default: failure = "無法取得版本資訊，請稍後再試。"
    }
  }

  func summary(local: String, preview: Bool) -> String {
    if let failure { return failure }
    guard succeeded != nil else { return "尚未檢查更新" }
    guard let latest else { return "查無公開正式版" }
    guard let server = Self.versionParts(latest), let installed = Self.versionParts(local)
    else { return "無法比對版本" }
    if installed.lexicographicallyPrecedes(server) || (preview && installed == server) {
      return "有新版本可用"
    }
    return "目前沒有更新的正式版"
  }

  private static func versionParts(_ input: String) -> [Int]? {
    let value = input.hasPrefix("v") ? input.dropFirst() : input[...]
    let fields = value.split(separator: ".", omittingEmptySubsequences: false)
    guard fields.count == 3 else { return nil }
    let values = fields.compactMap { field -> Int? in
      guard !field.isEmpty, field.count <= 9,
            (field.count == 1 || field.first != "0"),
            field.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
      return Int(field)
    }
    return values.count == 3 ? values : nil
  }
}

@MainActor
final class SengenUpdates: ObservableObject {
  static let shared = SengenUpdates()
  static let consent = "川源將透過獨立程式連線至 GitHub 查詢版本，不會傳送輸入內容或詞庫。"
  private static let key = "Sengen.UpdateCheck.Record.v1"
  @Published private(set) var record: SengenUpdateRecord
  @Published private(set) var busy = false
  private var connection: NSXPCConnection?
  private var request: UUID?
  private var deadline: Task<Void, Never>?
  private var panel: NSPanel?

  private init() {
    record = UserDefaults.standard.data(forKey: Self.key).flatMap {
      try? JSONDecoder().decode(SengenUpdateRecord.self, from: $0)
    } ?? SengenUpdateRecord()
  }

  func checkAfterConsent() {
    guard !busy else { return }
    let id = UUID()
    request = id
    busy = true
    guard let bundleID = Bundle.main.bundleIdentifier else {
      finish(id, -3000, Data())
      return
    }
    let name = bundleID + ".UpdateChecker"
    let path = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/SengenUpdateChecker.xpc")
    guard let service = Bundle(url: path), service.bundleIdentifier == name,
          let executable = service.executablePath, FileManager.default.isExecutableFile(atPath: executable)
    else { finish(id, -3000, Data()); return }

    deadline = Task { @MainActor [weak self] in
      do { try await Task.sleep(nanoseconds: 13_000_000_000) } catch { return }
      self?.finish(id, -1001, Data())
    }
    connection = Self.beginQuery(client: NSXPCConnection(serviceName: name)) { [weak self] status, bytes in
      Task { @MainActor in self?.finish(id, status, bytes) }
    }
  }

  // NSXPC invokes replies, invalidation and proxy failures on its own queues.
  // Construct every callback outside MainActor, including the proxy error handler.
  nonisolated static func beginQuery(
    client: NSXPCConnection, complete: @escaping @Sendable (Int, Data) -> Void
  ) -> NSXPCConnection {
    SengenStartReleaseQuery(client) { @Sendable status, bytes in
      complete(status, bytes)
    }
    return client
  }

  private func finish(_ id: UUID, _ status: Int, _ data: Data) {
    guard request == id else { return }
    request = nil
    deadline?.cancel()
    deadline = nil
    connection?.invalidationHandler = nil
    connection?.interruptionHandler = nil
    connection?.invalidate()
    connection = nil
    record.receive(status, data, at: Date())
    if let data = try? JSONEncoder().encode(record) {
      UserDefaults.standard.set(data, forKey: Self.key)
    }
    busy = false
  }

  func fromMenu() {
    NSApp.activate(ignoringOtherApps: true)
    let needsConsent = !busy
    if needsConsent {
      let alert = NSAlert()
      alert.messageText = "允許檢查軟體更新？"
      alert.informativeText = Self.consent
      alert.addButton(withTitle: "允許")
      alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    if panel == nil {
      let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 246),
                           styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
      window.title = "川源輸入法・軟體更新"
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.isMovableByWindowBackground = true
      window.isReleasedWhenClosed = false
      window.hidesOnDeactivate = false
      window.isOpaque = false
      window.backgroundColor = .clear
      let host = NSHostingView(rootView: SengenUpdatePanel())
      if #available(macOS 13.0, *) { host.sizingOptions = [] }
      host.autoresizingMask = [.width, .height]
      window.contentView = host
      window.setContentSize(NSSize(width: 390, height: 246))
      window.center()
      panel = window
    }
    panel?.makeKeyAndOrderFront(nil)
    if needsConsent { checkAfterConsent() }
  }

  func closePanel() {
    panel?.close()
    panel = nil
  }
}

private struct SengenUpdateStatus: View {
  @ObservedObject var updates = SengenUpdates.shared
  var body: some View {
    let record = updates.record
    let local = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let stage = Bundle.main.object(forInfoDictionaryKey: "SengenStageVersion") as? String ?? ""
    VStack(alignment: .leading, spacing: 7) {
      if updates.busy {
        ProgressView("正在檢查更新…").controlSize(.small)
      } else {
        Text(record.summary(local: local, preview: !stage.isEmpty)).font(.callout.weight(.medium))
        if let latest = record.latest {
          Text((record.failure == nil ? "最新正式版　" : "上次取得的正式版　") + latest)
        }
        if let checked = record.checked {
          Text("上次檢查　" + checked.formatted(date: .numeric, time: .standard))
            .font(.caption).foregroundStyle(.secondary)
        }
        if record.failure != nil, let success = record.succeeded {
          Text("上次成功　" + success.formatted(date: .numeric, time: .standard))
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }
}

private struct SengenUpdatePanel: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @AppStorage("SengenReduceTransparency") private var localReduce = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
        VStack(alignment: .leading) {
          Text("川源輸入法・軟體更新").font(.headline)
          Text("目前版本　" + SengenAppVersion.marketing).font(.caption)
        }
      }
      SengenUpdateStatus()
      HStack {
        if let url = URL(string: "https://github.com/yorkson99-dev/sengen-ime/releases") {
          Link("前往公開發行頁面 ↗", destination: url)
        }
        Spacer()
        Button("完成") { SengenUpdates.shared.closePanel() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(.horizontal, 24).padding(.top, 32).padding(.bottom, 18)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      if reduceTransparency || localReduce {
        Color(nsColor: .windowBackgroundColor)
      } else if #available(macOS 26.0, *) {
        Color.clear.glassEffect(.regular, in: Rectangle())
      } else {
        Rectangle().fill(.ultraThinMaterial)
      }
    }
    .ignoresSafeArea(.container, edges: .all)
  }
}

private extension Notification.Name {
  static let sengenShowLexicon = Notification.Name("SengenPreferences.ShowLexicon")
  static let sengenShowRemembered = Notification.Name("SengenPreferences.ShowRemembered")
  static let sengenShowRare = Notification.Name("SengenPreferences.ShowRare")
}

@MainActor
enum SengenPreferences {
  private static var window: NSWindow?

  /// 內容變化時只調整設定視窗，不影響輸入法處理按鍵的關鍵路徑。
  private static var diagramAnchor: CGFloat?

  static func resize(for page: Int, diagram: Bool = false) {
    guard let window else { return }
    let width: CGFloat = page == 1 ? 840 : (page == 4 ? 800 : 730)
    let old = window.frame
    var height: CGFloat = page == 1 ? 650 : (page == 4 ? 645 : 550)
    var top = old.maxY
    if page == 4 && diagram {
      diagramAnchor = top
      height = 698
      if let visible = window.screen?.visibleFrame {
        height = min(height, visible.height)
        top = min(visible.maxY, max(top, visible.minY + height))
      }
    } else if let anchor = diagramAnchor {
      diagramAnchor = nil
      if let visible = window.screen?.visibleFrame {
        top = min(visible.maxY, max(anchor, visible.minY + height))
      }
    }
    let size = NSSize(width: width, height: height)
    let frame = NSRect(x: old.midX - width / 2, y: top - height,
                       width: size.width, height: size.height)
    guard old != frame else { return }
    // 讓視窗在切頁時由右側自然展開／收合，並保留標題列位置。
    NSAnimationContext.runAnimationGroup { context in
      context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.22
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      window.animator().setFrame(frame, display: true)
    }
  }

  /// Only the settings window resets its navigation; other windows are ignored.
  static func ownsWindow(_ object: Any?) -> Bool {
    guard let candidate = object as? NSWindow, let window else { return false }
    return candidate === window
  }

  static func applyDockPreference() {
    SengenAppearanceSettings.applyDockPolicy(keeping: window)
  }

  static func show(lexicon: Bool = false, remembered: Bool = false, rare: Bool = false) {
    let fresh = window == nil
    if window == nil {
      let panel = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 730, height: 550),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false
      )
      panel.title = "川源輸入法設定"
      panel.titleVisibility = .hidden
      panel.titlebarAppearsTransparent = true
      panel.isMovableByWindowBackground = true
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.isReleasedWhenClosed = false
      panel.collectionBehavior.insert(.moveToActiveSpace)
      panel.minSize = NSSize(width: 680, height: 440)
      panel.contentView = NSHostingView(rootView: SengenSettingsView(initialPage: lexicon ? 1 : 0, initialRemembered: remembered, initialRare: rare))
      panel.center()
      window = panel
    }

    if lexicon {
      NotificationCenter.default.post(name: .sengenShowLexicon, object: nil)
    }
    guard let panel = window else { return }
    panel.collectionBehavior.insert(.moveToActiveSpace)
    if panel.isMiniaturized { panel.deminiaturize(nil) }
    SengenAppearanceSettings.applyDockPolicy(keeping: panel)
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    DispatchQueue.main.async { [weak panel] in
      guard let panel, panel.isVisible, !panel.isMiniaturized, !panel.isKeyWindow else { return }
      NSApp.activate(ignoringOtherApps: true)
      panel.makeKeyAndOrderFront(nil)
    }
    if lexicon { resize(for: 1) }
    if !fresh && (remembered || rare) {
      NotificationCenter.default.post(name: remembered ? .sengenShowRemembered : .sengenShowRare, object:nil)
    }
  }
}

@MainActor
private enum SengenAppVersion {
  static var stage: String {
    (Bundle.main.object(forInfoDictionaryKey: "SengenStageVersion") as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
  static var channel: String {
    let explicit = (Bundle.main.object(forInfoDictionaryKey: "SengenBuildChannel") as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if !explicit.isEmpty { return explicit }
    if stage.lowercased().contains("beta.") { return "Beta" }
    if stage.lowercased().contains("rc.") { return "RC" }
    return ""
  }
  static var versionType: String {
    if !stage.isEmpty { return stage }
    if marketing.contains("-") || (!channel.isEmpty && channel.uppercased() != "PROD") { return "預發行版" }
    return marketing == "未標記" ? "版本資訊不足" : "正式版"
  }
  static var compact: String {
    let suffix = stage.lowercased()
    guard let range = suffix.range(of: #"(beta|rc)\.[0-9]+$"#, options: .regularExpression)
    else { return marketing }
    return marketing + " · " + String(suffix[range])
  }
  static var compositionEngine:String {
    #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
    return "雪牙（Yukiba）"
    #elseif SENGEN_YUKIBA_RUNTIME
    if SengenYukibaRuntime.nativePrimaryEnabled {
      if UserDefaults.standard.bool(forKey:"SengenYukibaExclusiveTrialEnabled") {
        return "雪牙（執行期獨占模式；舊解碼仍在包內）"
      }
      return "雪牙（Yukiba）優先／Homa 備援"
    }
    return "Homa（雪牙原生選路未啟用）"
    #else
    return "Homa"
    #endif
  }

  // 顯示的是當次 App 封裝的版本清冊，不讀取開發目錄或個人資料。
  static var usesYukiba: Bool {
    #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
    return true
    #elseif SENGEN_YUKIBA_RUNTIME
    return SengenYukibaRuntime.nativePrimaryEnabled
    #else
    return false
    #endif
  }

  static var moduleRows: [(title: String, value: String)] {
    moduleRows(from: Bundle.main.object(forInfoDictionaryKey: "SengenModuleVersions"))
  }

  static func moduleRows(from manifest: Any?) -> [(title: String, value: String)] {
    SengenModuleSnapshot(manifest: manifest, memory: false, yukiba: false).items.map {
      ($0.id == "setup" ? "安裝程式（發行配套）" : $0.title, $0.version)
    }
  }

  static var moduleVersionText: String {
    moduleRows.map { "\($0.title)：\($0.value)" }.joined(separator: "\n")
  }

  static var marketing: String {
    guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      as? String, !version.isEmpty else { return "未標記" }
    return "v" + version
  }

  static var build: String {
    guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
      as? String, !build.isEmpty else { return "未標記" }
    return build
  }
}

private struct SengenSettingsLabel: View {
  let title: String
  let symbol: String

  init(_ title: String, symbol: String) {
    self.title = title
    self.symbol = symbol
  }

  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: symbol)
        .frame(width: 17, alignment: .leading)
        .accessibilityHidden(true)
      Text(title)
    }
  }
}

/// macOS 26+ 使用系統 Liquid Glass；較早版本回退到系統材質。
/// 只用在偏好設定靜態卡片，沒有任何常駐動畫或逐鍵 UI 工作。
struct SengenSection<Content: View>: View {
  @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
  @AppStorage("SengenReduceTransparency") private var reduceTransparency = false
  let title: String
  let symbol: String
  let content: Content

  let headerHelp: String?
  @State private var showsHeaderHelp = false

  init(title: String, symbol: String, headerHelp: String? = nil, @ViewBuilder content: () -> Content) {
    self.headerHelp = headerHelp
    self.title = title
    self.symbol = symbol
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        SengenSettingsLabel(title, symbol: symbol)
          .accessibilityAddTraits(.isHeader)
        if let headerHelp {
          Button { showsHeaderHelp.toggle() } label: {
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text(title + "說明"))
          .popover(isPresented: $showsHeaderHelp, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            Text(headerHelp).font(.callout).fixedSize(horizontal: false, vertical: true)
              .frame(width: 260, alignment: .leading).padding(16)
          }
        }
      }

      if reduceTransparency || systemReduceTransparency {
        content.padding(.horizontal, 18).padding(.vertical, 15)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 17))
          .overlay {
            RoundedRectangle(cornerRadius: 17)
              .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
              .allowsHitTesting(false)
          }
      } else if #available(macOS 26.0, *) {
        content
          .padding(.horizontal, 18).padding(.vertical, 15)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background {
            Color.clear
              .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
          }
      } else {
        content
          .padding(.horizontal, 18).padding(.vertical, 15)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
      }
    }
  }
}

// Keep native popup tracking, keyboard interaction, and menu state marks.
// Draw the closed control ourselves: SwiftUI Menu flattens its custom label
// on macOS, losing the background, fixed width, and right-hand arrow.
@MainActor
private final class SengenSettingsPopupButton: NSPopUpButton {
  var onSelection: ((Int) -> Void)?
  var constrainedSize: CGSize? {
    didSet {
      if constrainedSize != oldValue { invalidateIntrinsicContentSize() }
    }
  }

  override var intrinsicContentSize: NSSize {
    constrainedSize ?? super.intrinsicContentSize
  }

  override init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
    super.init(frame: buttonFrame, pullsDown: flag)
    isBordered = false
    font = .systemFont(ofSize: 13)
    focusRingType = .default
    target = self
    action = #selector(selectionChanged(_:))
    menu?.autoenablesItems = false
    menu?.showsStateColumn = true
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  func configure(titles: [String], selected: Int?) {
    if itemTitles != titles {
      removeAllItems()
      // Insert unique temporary titles through the native popup API so its
      // item actions stay intact. Rename after insertion: two imported
      // batches with the same filename remain independently selectable.
      addItems(withTitles: titles.indices.map { String($0) })
      for (index, title) in titles.enumerated() {
        item(at: index)?.title = title
      }
    }
    menu?.showsStateColumn = true
    menu?.autoenablesItems = false
    selectItem(at: selected ?? -1)
    synchronizeTitleAndSelectedItem()
    syncStateMarks()
    needsDisplay = true
  }

  private func syncStateMarks() {
    for (index, item) in itemArray.enumerated() {
      item.state = index == indexOfSelectedItem ? .on : .off
    }
  }

  @objc private func selectionChanged(_ sender: NSPopUpButton) {
    syncStateMarks()
    needsDisplay = true
    if indexOfSelectedItem >= 0 { onSelection?(indexOfSelectedItem) }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
    guard rect.width > 0, rect.height > 0 else { return }
    // No outline or accent fill; the neutral rounded background is visible
    // even before interaction and does not depend on native Menu label layout.
    NSColor.labelColor.withAlphaComponent(0.085).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
    let color = isEnabled ? NSColor.labelColor : NSColor.disabledControlTextColor
    let font = NSFont.systemFont(ofSize: 13)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingMiddle
    let title = (titleOfSelectedItem ?? "未選取") as NSString
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: color, .paragraphStyle: paragraph
    ]
    let height = ceil(title.size(withAttributes: attributes).height)
    title.draw(in: NSRect(x: rect.minX + 10, y: rect.midY - height / 2,
                          width: max(0, rect.width - 36), height: height), withAttributes: attributes)
    // A fixed arrow column at the trailing edge for every control.
    let x = rect.maxX - 14, y = rect.midY
    let chevrons = NSBezierPath()
    chevrons.move(to: NSPoint(x: x - 3.5, y: y - 2))
    chevrons.line(to: NSPoint(x: x, y: y - 5.5))
    chevrons.line(to: NSPoint(x: x + 3.5, y: y - 2))
    chevrons.move(to: NSPoint(x: x - 3.5, y: y + 2))
    chevrons.line(to: NSPoint(x: x, y: y + 5.5))
    chevrons.line(to: NSPoint(x: x + 3.5, y: y + 2))
    chevrons.lineWidth = 1.5
    chevrons.lineCapStyle = .round
    chevrons.lineJoinStyle = .round
    color.setStroke()
    chevrons.stroke()
  }
}

@MainActor
struct SengenSettingsDropdown<Selection: Hashable>: View {
  let title: String
  @Binding var selection: Selection
  let options: [(value: Selection, title: String)]
  var labelWidth: CGFloat? = nil
  var controlWidth: CGFloat? = nil
  var controlHeight: CGFloat? = nil

  static func textWidth(for titles: [String]) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 13)
    return ceil(titles.map {
      ($0 as NSString).size(withAttributes: [.font: font]).width
    }.max() ?? 0)
  }

  private struct NativePopup: NSViewRepresentable {
    let title: String
    @Binding var selection: Selection
    let options: [(value: Selection, title: String)]
    let constrainedSize: CGSize?

    func makeNSView(context: Context) -> SengenSettingsPopupButton {
      SengenSettingsPopupButton(frame: .zero, pullsDown: false)
    }

    func updateNSView(_ button: SengenSettingsPopupButton, context: Context) {
      button.constrainedSize = constrainedSize
      button.setAccessibilityLabel(title)
      button.onSelection = { index in
        guard options.indices.contains(index) else { return }
        selection = options[index].value
      }
      button.configure(titles: options.map { $0.title },
                       selected: options.firstIndex { $0.value == selection })
    }
  }

  var body: some View {
    let width = controlWidth ?? (labelWidth ?? Self.textWidth(for: options.map { $0.title } + ["未選取"])) + 37
    let constrainedSize = controlHeight.map { CGSize(width: max(0, width), height: max(0, $0)) }
    NativePopup(title: title, selection: $selection, options: options, constrainedSize: constrainedSize)
      .frame(width: max(0, width), height: constrainedSize?.height ?? 27)
  }
}

@MainActor
private struct SengenSettingsView: View {
  @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
  @Environment(\.colorSchemeContrast) private var colorSchemeContrast
  @State private var page: Int
  @State private var hoveredSidebar: Int?
  @State private var scrollReset = 0
  // The hosting view already respects the native title-bar safe area.
  // This is additional content spacing, not a second title-bar reservation.
  private let pageTopSpacing: CGFloat = 10
  @AppStorage("SengenHintPointSize") private var hintPointSize = 11.0
  @State private var candidateFontSize = Double(PrefMgr.shared.candidateListTextSize)
  @State private var followAccent = PrefMgr.shared.respectClientAccentColor
  @State private var leftShift = PrefMgr.shared.togglingAlphanumericalModeWithLShift
  @State private var rightShift = PrefMgr.shared.togglingAlphanumericalModeWithRShift
  @State private var showRememberedWords = false
  private struct RememberedWord: Identifiable {
    let mode: Shared.InputMode
    let key: String
    let text: String
    let readings: String
    let frequency: Int
    var expiresAt:Double? = nil
    var isShort:Bool {expiresAt != nil}
    var id: String { mode.rawValue + ":" + key }
  }
  @State private var rememberedWords: [RememberedWord] = []
  @State private var temporaryMemoryWords: [RememberedWord] = []
  @State private var showsTemporaryMemory = false
  @State private var selectedRejectionDetails: String?
  private struct RejectionWord: Identifiable {
    let mode: Shared.InputMode
    let record: LXAssembly.LXFacade.SengenRejectionRecord
    var id:String {mode.rawValue+":"+record.key}
  }
  @State private var rejectionWords:[RejectionWord]=[]
  @AppStorage(SengenRememberedWordSettings.limitConfirmationKey) private var limitsMemoryConfirmation = true
  @State private var selectedRememberedWord: String?
  @State private var rememberedWordStatus = ""
  @AppStorage(SengenRememberedWordSettings.cleanupEnabledKey) private var cleansUnusedRememberedWords = false
  @AppStorage(SengenRememberedWordSettings.showLabelKey) private var showsRememberedWordLabel = true
  @AppStorage(SengenRememberedWordSettings.cleanupDaysKey) private var rememberedWordCleanupDays =
    SengenRememberedWordSettings.defaultCleanupDays
  @State private var remembersSelections = PrefMgr.shared.fetchSuggestionsFromPerceptionOverrideModel
  @State private var hint = PrefMgr.shared.showNotificationsWhenTogglingShift
  @State private var recoveryModifier = (0...2).contains(PrefMgr.shared.zhuyinRecoveryModifier)
    ? PrefMgr.shared.zhuyinRecoveryModifier : 0
  @State private var recoveryShowsPreview = PrefMgr.shared.zhuyinRecoveryShowsPreview
  @State private var recoveryShowsDeleteHint = PrefMgr.shared.zhuyinRecoveryShowsDeleteHint
  @State private var showsRecoveryHelp = false
  @AppStorage("SengenShowDockIcon") private var showDockIcon = false
  @AppStorage("SengenReduceTransparency") private var reduceTransparency = false
  @State private var showRareCharacterEditor = false
  @State private var showsRareCharacterAddHelp = false
  @State private var rareCharacters = PrefMgr.shared.cns11643Enabled
  @State private var halfWidth = PrefMgr.shared.halfWidthPunctuationEnabled
  @AppStorage(SengenExperimentalFeatures.adjacentKey) private var adjacentKeyEnabled = false

  init(initialPage: Int = 0, initialRemembered: Bool = false, initialRare: Bool = false) {
    _page = State(initialValue: initialPage)
    _showRememberedWords=State(initialValue:initialRemembered)
    _showRareCharacterEditor=State(initialValue:initialRare)
  }

  var body: some View {
    HStack(spacing: 0) {
      sidebar
      Rectangle().fill(Color(nsColor: .separatorColor))
        .frame(width: colorSchemeContrast == .increased ? 2 : 1)
        .ignoresSafeArea(edges: .top)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
      if page == 4 {
        aboutSettings
      } else {
      ScrollView {
        VStack(alignment: .leading, spacing: 17) {
          let titles = ["輸入", "詞庫", "外觀", "進階", "關於", "實驗"]
          let icons = ["keyboard", "books.vertical", "paintpalette", "gearshape", "info.circle", "flask"]
          Label(titles[page], systemImage: icons[page])
            .font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 3)
          if page == 0 {
            inputSettings
          } else if page == 1 {
            lexiconSettings
          } else if page == 2 {
            appearanceSettings
          } else if page == 3 {
            advancedSettings
          } else if page == 5 {
            experimentSettings
          }
        }
        .frame(maxWidth: page == 1 || page == 4 ? .infinity : 560, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 22)
        .padding(.top, pageTopSpacing)
        .padding(.bottom, 24)
      }
      .id("\(page)-\(scrollReset)")
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background { settingsBackground.ignoresSafeArea(edges: .top) }
    .sheet(isPresented: $showRareCharacterEditor) {
      SengenUserLexiconEditor(rareCharacterOnly: true)
    }
    .toggleStyle(SengenRightAlignedSwitchStyle())
    .onChange(of: page) { newPage in
      resetNavigation()
      SengenPreferences.resize(for: newPage)
    }
    .onChange(of: aboutPage == .moduleVersions) { diagram in
      if page == 4 {
        SengenPreferences.resize(for: page, diagram: diagram)
      }
    }
    .onChange(of: shortcutGroup) { _ in
      scrollReset &+= 1
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
      if SengenPreferences.ownsWindow(event.object) { resetNavigation() }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { event in
      if SengenPreferences.ownsWindow(event.object) { resetNavigation() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .sengenShowLexicon)) { _ in
      page = 1
    }
    .onReceive(NotificationCenter.default.publisher(for:.sengenShowRemembered)) { _ in
      showRareCharacterEditor=false;page=0;rememberedWordStatus=""
      DispatchQueue.main.async {showRememberedWords=true}
    }
    .onReceive(NotificationCenter.default.publisher(for:.sengenShowRare)) { _ in
      showRememberedWords=false;page=0
      DispatchQueue.main.async {showRareCharacterEditor=true}
    }
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("川源輸入法")
        .font(.headline)
        .padding(.leading, 9)
        .padding(.bottom, 18)

      sidebarRow("輸入", icon: "keyboard", id: 0)
      sidebarRow("詞庫", icon: "books.vertical", id: 1)

      sidebarRow("外觀", icon: "paintpalette", id: 2)
      sidebarRow("進階", icon: "gearshape", id: 3)
      sidebarRow("實驗", icon: "flask", id: 5)
      sidebarRow("關於", icon: "info.circle", id: 4)
      Spacer(minLength: 24)
    }
    .padding(.horizontal, 14)
    .padding(.top, pageTopSpacing)
    .padding(.bottom, 18)
    .frame(width: 155)
    .frame(maxHeight: .infinity)
    .background { settingsBackground.ignoresSafeArea(edges: .top) }
  }

  private func sidebarRow(_ title: String, icon: String, id: Int) -> some View {
    Button {
      if page == id { resetNavigation() }
      else { page = id }
    } label: {
      HStack(spacing: 9) {
        Image(systemName: icon).frame(width: 20, alignment: .center).accessibilityHidden(true)
        Text(title).frame(maxWidth: .infinity, alignment: .leading)
      }
        .font(.callout.weight(page == id ? .semibold : .regular))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(RoundedRectangle(cornerRadius: 11))
        .background(
          RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(page == id ? Color.accentColor.opacity(0.19)
              : (hoveredSidebar == id ? Color.primary.opacity(0.09) : .clear))
        )
        .foregroundStyle(page == id ? Color.accentColor : Color.primary)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(title))
    .accessibilityAddTraits(page == id ? .isSelected : [])
    .accessibilityIdentifier("sengen.settings.sidebar.\(id)")
    .onHover { hoveredSidebar = $0 ? id : nil }
  }

  private static let shiftPickerTitles = ["停用", "⇧ 左 Shift", "⇧ 右 Shift", "⇧ 左右 Shift"]
  private static let recoveryPickerTitles = ["⌃ Control", "⌥ Option", "⌘ Command"]
  private var recoveryKeyName: String {
    Self.recoveryPickerTitles[Self.recoveryPickerTitles.indices.contains(recoveryModifier) ? recoveryModifier : 0]
  }

  // Measure the actual displayed font, not the wider native popup chrome.
  // Both labels share this text width and the same compact arrow/insets.
  private static let inputKeyPickerWidth = SengenSettingsDropdown<Int>.textWidth(
    for: shiftPickerTitles + recoveryPickerTitles
  )

  private var inputSettings: some View {
    VStack(alignment: .leading, spacing: 17) {
      SengenSection(title: "中英文切換", symbol: "arrow.left.arrow.right") {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Text("切換鍵")
            Spacer(minLength: 0)
            SengenSettingsDropdown(title: "切換鍵", selection: shiftSelection,
              options: [1, 2, 3, 0].map { (value: $0, title: Self.shiftPickerTitles[$0]) },
              labelWidth: Self.inputKeyPickerWidth)
          }
          Toggle("切換時顯示「注／A」小提示", isOn: $hint)
            .onChange(of: hint) { PrefMgr.shared.showNotificationsWhenTogglingShift = $0 }
        }
      }

      SengenSection(title: "鍵序重播", symbol: "arrow.counterclockwise",
        headerHelp: "忘記切回中文時，使用此鍵將誤輸入的英文轉為中文組字。") {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Text("觸發鍵")
            Button { showsRecoveryHelp.toggle() } label: {
              Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("觸發鍵與快捷鍵說明"))
            .popover(isPresented: $showsRecoveryHelp, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
              Text("英文模式\n單按並放開 \(recoveryKeyName) → 鍵序重播\n\n中文模式\n\(recoveryKeyName) ＋ 上排數字 → 半形數字\n\(recoveryKeyName) ＋ Shift ＋ 上排數字 → 全形數字\n\(recoveryKeyName) ＋ 字母 → 小寫半形英文\n\nOption 可直接輸入英文，Control 僅限組字中。系統快捷鍵優先。Command 搭配字母或上排數字（含 Shift）保留給應用程式。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading).padding(16)
            }
            Spacer(minLength: 0)
            SengenSettingsDropdown(title: "觸發鍵", selection: $recoveryModifier,
              options: Self.recoveryPickerTitles.indices.map { (value: $0, title: Self.recoveryPickerTitles[$0]) },
              labelWidth: Self.inputKeyPickerWidth)
            .onChange(of: recoveryModifier) {
              guard (0...2).contains($0) else { return }
              PrefMgr.shared.zhuyinRecoveryModifier = $0
            }
          }
          SengenHelpSwitch("顯示重播預覽", isOn: $recoveryShowsPreview,
            explanation: "開啟時，按一次觸發鍵預覽，再按一次確認；關閉時，按一次即可重播。")
            .onChange(of: recoveryShowsPreview) { PrefMgr.shared.zhuyinRecoveryShowsPreview = $0 }
          SengenHelpSwitch("顯示「退格重播」小提示", isOn: $recoveryShowsDeleteHint,
            explanation: "連按退格鍵時，提示可進行鍵序重播。")
            .onChange(of: recoveryShowsDeleteHint) { PrefMgr.shared.zhuyinRecoveryShowsDeleteHint = $0 }
        }
      }

      SengenSection(title: "標點符號", symbol: "ellipsis.bubble") {
        VStack(alignment: .leading, spacing: 5) {
          SengenHelpSwitch("使用半形標點", isOn: $halfWidth, explanation: "全形標點下，反斜線輸入「、」，Shift ＋ 減號的「—」可改選「／」或「＼」。單引號輸入「⋯⋯」，Shift ＋ 反斜線輸入「│」。")
            .onChange(of: halfWidth) { PrefMgr.shared.halfWidthPunctuationEnabled = $0 }
        }
      }

      rememberedWordSettings

      SengenSection(title: "罕用字", symbol: "character.book.closed") {
        VStack(alignment: .leading, spacing: 5) {
          SengenHelpSwitch("啟用罕用字候選（CNS）", isOn: $rareCharacters, explanation: "預設關閉。開啟後增加擴充字集；缺字仍取決於 Mac 可用字型。")
            .onChange(of: rareCharacters) { PrefMgr.shared.cns11643Enabled = $0 }
          HStack(spacing: 8) {
            Button { showRareCharacterEditor = true } label: {
              Label("加入候選罕用字…", systemImage: "plus.square")
            }
            Button { showsRareCharacterAddHelp.toggle() } label: {
              Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("加入候選罕用字說明"))
            .popover(isPresented: $showsRareCharacterAddHelp, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
              Text("將罕用字加入對應字音的候選字清單。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading).padding(16)
            }
          }
          .padding(.top, 5)

        }
      }

    }
  }

  @ViewBuilder
  private var settingsBackground: some View {
    if reduceTransparency || systemReduceTransparency {
      Color(nsColor: .windowBackgroundColor)
    } else { Rectangle().fill(.ultraThinMaterial) }
  }

  // About cards obey the same local and live system transparency preference.
  @ViewBuilder
  private func aboutCardBackground(radius: CGFloat) -> some View {
    if reduceTransparency || systemReduceTransparency {
      RoundedRectangle(cornerRadius: radius)
        .fill(Color(nsColor: .controlBackgroundColor))
        .overlay {
          RoundedRectangle(cornerRadius: radius)
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    } else {
      RoundedRectangle(cornerRadius: radius).fill(.regularMaterial)
    }
  }

  private var appearanceSettings: some View {
    VStack(alignment: .leading, spacing: 17) {
      Toggle(isOn: $showDockIcon) { SengenSettingsLabel("顯示 Dock 圖像", symbol: "dock.rectangle") }
        .padding(.trailing, 18)
        .onChange(of: showDockIcon) { _ in SengenPreferences.applyDockPreference() }
      Toggle(isOn: $reduceTransparency) { SengenSettingsLabel("減少透明度", symbol: "square.on.square") }
        .padding(.trailing, 18)

      SengenSection(title: "候選字外觀", symbol: "list.bullet.rectangle") {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 14) {
            Text("候選文字大小")
            Slider(value: $candidateFontSize, in: 14 ... 32, step: 1)
              .onChange(of: candidateFontSize) {
                PrefMgr.shared.candidateListTextSize = Int($0)
              }
            Text("\(Int(candidateFontSize)) pt")
              .font(.callout.monospacedDigit())
              .foregroundStyle(.secondary).frame(width: 47, alignment: .trailing)
          }
          Toggle("候選窗強調色跟隨目前應用程式", isOn: $followAccent)
            .onChange(of: followAccent) {
              PrefMgr.shared.respectClientAccentColor = $0
            }
        }
      }

      SengenSection(title: "小提示外觀", symbol: "text.bubble") {
        HStack(spacing: 14) {
          Text("小提示文字大小")
          Slider(value: $hintPointSize, in: 10 ... 24, step: 1)
          Text("\(Int(hintPointSize)) pt")
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary).frame(width: 47, alignment: .trailing)
        }
      }

    }
  }

  private var lexiconSettings: some View {
    VStack(alignment: .leading, spacing: 15) {
      SengenUserLexiconEditor()

    }
  }

  private enum AboutPage: String, CaseIterable {
    case home = "關於", engine = "雪牙引擎", chihane = "千羽辭庫"
    case brand = "品牌與開發理念", version = "版本資訊", moduleVersions = "模組架構"
    case update = "軟體更新", guide = "使用說明", thanks = "開發與致謝", license = "授權資訊"
  }
  @Environment(\.accessibilityReduceMotion) private var reduceAboutMotion
  @State private var aboutFrames: [String:CGRect] = [:]
  @State private var aboutOrigin: CGRect?
  @State private var aboutPointer = AboutPointerSpace.Reference()
  @State private var aboutPage: AboutPage = .home
  @State private var aboutTechnologyParent: AboutPage = .home
  @State private var diagramParent: AboutPage = .home
  @State private var showsUpdateConsent = false
  @ObservedObject private var updates = SengenUpdates.shared

  private enum AboutTopic: String {
    case start = "快速入門", keys = "基本操作與快捷鍵", composition = "智慧組字"
    case replay = "鍵序重播"
    case memory = "選字記憶", lexicon = "個人詞庫與罕用字", appearance = "外觀與個人化設定"
    case corpus = "語料分析改進計畫", privacy = "隱私與安全"
    case setup = "安裝與疑難排解"
    case development = "開發與維護", upstream = "開源專案", contributors = "作者與貢獻者", providers = "語言資料提供者"
    case software = "川源輸入法", components = "第三方開源元件", dictionaries = "詞庫與辭典"
    case models = "語料與模型", artwork = "品牌與圖像"
  }

  private struct AboutEntry: Identifiable {
    let id: AboutTopic
    let symbol: String
    let detail: String

    init(_ id: AboutTopic, _ symbol: String, _ detail: String) {
      self.id = id
      self.symbol = symbol
      self.detail = detail
    }
  }

  private enum GuideShortcutGroup: String, CaseIterable {
    case basic = "基本", candidates = "選字", phrases = "建詞"
    case punctuation = "標點", brackets = "引號括號", zhuyin = "純注音"
  }
  @State private var shortcutGroup: GuideShortcutGroup = .basic
  @State private var aboutTopic: AboutTopic?
  private enum AboutDocument: String {
    case authors = "上游作者及貢獻者", license = "MulanPSL-2.0 授權全文"
    case overview = "川源授權與來源", credits = "上游致謝與授權聲明", vanguard = "LibVanguard 授權全文"
    case gpl = "GNU GPLv3 授權全文"

    var relativePath: String {
      switch self {
      case .authors: return "ThirdPartyNotices/AUTHORS"
      case .license: return "LICENSE.txt"
      case .overview: return "ThirdPartyNotices/SENGEN-RELEASE-NOTICES.txt"
      case .credits: return "ThirdPartyNotices/COPYING"
      case .vanguard: return "ThirdPartyNotices/LibVanguard-LICENSE"
      case .gpl: return "ThirdPartyNotices/licenses/GPL-3.0.txt"
      }
    }
  }
  @State private var aboutDocument: AboutDocument?
  @State private var aboutDocumentText = ""

  private func resetNavigation() {
    showsTemporaryMemory = false
    temporaryMemoryWords = []
    rejectionWords=[]
    showRememberedWords = false
    shortcutGroup = .basic
    aboutOrigin = nil
    aboutFrames = [:]
    aboutPage = .home
    aboutTechnologyParent = .home
    aboutTopic = nil
    aboutDocument = nil
    aboutDocumentText = ""
    scrollReset &+= 1
  }

  private var advancedSettings: some View {
    VStack(alignment: .leading, spacing: 18) {
      SengenSection(title: "使用者資料", symbol: "externaldrive") {
        SengenUserDataControls()
      }
    }
  }

  private func reloadRememberedWords() {
    rememberedWords = Shared.InputMode.validCases.flatMap { mode in
      mode.lexicon.rememberedCorrections().map {
        RememberedWord(mode: mode, key: $0.key, text: $0.text, readings: $0.readings, frequency: $0.frequency)
      }
    }
    if !rememberedWords.contains(where: { $0.id == selectedRememberedWord }) {
      selectedRememberedWord = nil
    }
    if showsTemporaryMemory { reloadTemporaryMemory() }
    reloadRejectionMemory()
  }

  private func reloadRejectionMemory() {
    rejectionWords=Shared.InputMode.validCases.flatMap { mode in
      mode.lexicon.activeSengenRejectionRecords().map { RejectionWord(mode:mode,record:$0) }
    }
  }

  private func removeRejectionWord(_ word:RejectionWord) {
    switch word.mode.lexicon.forgetSengenRejection(word.record) {
    case .deleted: rememberedWordStatus="已刪除該筆負向記憶。"
    case .stale: rememberedWordStatus="記憶已變更，請重新確認後再刪除。"
    case .unavailable: rememberedWordStatus="無法確認儲存結果；未宣稱刪除成功。"
    }
    reloadRememberedWords()
  }

  private func relatedRejection(_ word:RememberedWord,now:Double=Date().timeIntervalSince1970)->RejectionWord? {
    rejectionWords.first {
      word.expiresAt==$0.record.expiresAt && $0.mode==word.mode && $0.record.relatedPositiveKey==word.key &&
        $0.record.relatedPositiveText==word.text && $0.record.expiresAt>now
    }
  }

  @discardableResult
  private func removePairedMemory(_ word:RejectionWord)->Bool {
    let result=word.mode.lexicon.forgetSengenPairedMemory(word.record)
    switch result {
    case .deleted: rememberedWordStatus="已刪除本次記憶及其關聯降權。"
    case .stale: rememberedWordStatus="記憶已變更，請重新確認後再刪除。"
    case .unavailable: rememberedWordStatus="無法確認儲存結果；未宣稱刪除成功。"
    }
    reloadRememberedWords()
    return result == .deleted
  }

  // No second clock. Paired words are visible on the positive row, while
  // evidence and management actions stay in a compact details popover.
  @ViewBuilder
  private func rejectionDetail(_ word:RejectionWord)->some View {
    Text("關聯降權："+word.record.text)
    Text(word.record.context+" · "+word.record.readings)
    Text(word.mode == .imeModeCHT ? "繁體" : "簡體")
    Button("解除暫時降權") {removeRejectionWord(word)}
    Button("刪除本次記憶",role:.destructive) {removePairedMemory(word)}
  }

  private func rejectionBadge(_ word:RejectionWord)->some View {
    Button {
      selectedRejectionDetails = word.id
    } label: {
      Text(word.record.text)
        .font(.body)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .buttonStyle(.plain)
    .help("「"+word.record.text+"」降權中，點按管理")
    .accessibilityLabel(Text("「"+word.record.text+"」降權中，檢視詳細資料"))
    .popover(isPresented:Binding(get:{selectedRejectionDetails==word.id},set:{
      if !$0 && selectedRejectionDetails==word.id {selectedRejectionDetails=nil}
    })) {
      VStack(alignment:.leading,spacing:8) {
        rejectionDetail(word)
      }
      .padding(12)
      .frame(maxWidth:300,alignment:.leading)
    }
  }

  private func reloadTemporaryMemory() {
    temporaryMemoryWords = Shared.InputMode.validCases.flatMap { mode in
      mode.lexicon.activeSengenShortMemories().map {
        RememberedWord(mode:mode,key:$0.key,text:$0.text,readings:$0.readings,frequency:0,expiresAt:$0.expiresAt)
      }
    }
  }

  @discardableResult
  private func removeRememberedWord(_ word: RememberedWord)->Bool {
    guard !word.isShort else { return false }
    #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
    if word.key.hasPrefix("sengen-exact-v2:") || word.key.hasPrefix("sengen-exact-v3:") {
      let result=word.mode.lexicon.forgetSengenUnpairedLearnedMemory(key:word.key,text:word.text)
      switch result {
      case .deleted: rememberedWordStatus="已刪除記憶。"
      case .stale: rememberedWordStatus="記憶已變更，請重新確認後再刪除。"
      case .unavailable: rememberedWordStatus="無法確認儲存結果；未宣稱刪除成功。"
      }
      reloadRememberedWords()
      return result == .deleted
    }
    #endif
    word.mode.lexicon.forgetRememberedCorrection(key: word.key) {
      LXMgr.savePerceptionOverrideModelData()
    }
    reloadRememberedWords()
    return !rememberedWords.contains(where:{$0.id==word.id})
  }

  private func transferRememberedWord(_ word: RememberedWord) {
    guard !word.isShort else {return}
    let key = SengenLexiconManagement.key(word.text, word.readings)
    let alreadySaved = SengenLexiconManagement.manualKeys(mode: word.mode).contains(key)
    let phrase = UserPhraseInsertable(
      keyArray: word.readings.components(separatedBy: "-"), value: word.text, inputMode: word.mode
    )
    guard alreadySaved || LXMgr.writeUserPhrasesAtOnce(phrase, areWeFiltering: false) else {
      rememberedWordStatus = "無法寫入自建詞庫，已保留原詞條。"
      return
    }
    if removeRememberedWord(word) {
      rememberedWordStatus = "已轉入使用者自建詞庫。"
    } else {
      rememberedWordStatus = "已寫入自建詞庫，但未確認原記憶移除；請重新整理。"
    }
  }

  private var rememberedWordSettings: some View {
    SengenSection(title: "選字記憶", symbol: "text.book.closed") {
      VStack(alignment: .leading, spacing: 8) {
        SengenHelpSwitch("啟用選字記憶", isOn: $remembersSelections, explanation: "手動改選並送出後建立短效記憶，前 10 分鐘充分升權，後 20 分鐘逐步衰退；符合確認條件才晉升長效，資料留在這台 Mac。")
          .onChange(of: remembersSelections) {
            PrefMgr.shared.fetchSuggestionsFromPerceptionOverrideModel = $0
          }
        Toggle("顯示「已記憶」小提示", isOn: $showsRememberedWordLabel)
          .disabled(!remembersSelections)
        SengenHelpSwitch("限制長效記憶晉升期限為 30 分鐘", isOn: $limitsMemoryConfirmation, explanation: "關閉後，延長人工選字記憶的確認期間。")
          .disabled(!remembersSelections)
        SengenHelpSwitch("定期清理未用詞條", isOn: $cleansUnusedRememberedWords, explanation: "開啟後依長效記憶最後使用時間清理，從未使用則依學成時間計算。可輸入 1 至 30 天，預設 3 天。") {
          HStack(spacing: 6) {
            Text("定期清理天數")
            TextField("定期清理天數", value: Binding(
              get: { rememberedWordCleanupDays },
              set: { days in
                let range = SengenRememberedWordSettings.allowedCleanupDays
                rememberedWordCleanupDays = min(max(days, range.lowerBound), range.upperBound)
              }
            ), format: .number.grouping(.never))
              .labelsHidden()
              .textFieldStyle(.roundedBorder)
              .frame(width: 40)
            Text("天")
          }
          .font(.caption)
          .foregroundStyle(.secondary)
          .disabled(!remembersSelections || !cleansUnusedRememberedWords)
          .opacity(cleansUnusedRememberedWords ? 1 : 0)
          .accessibilityHidden(!cleansUnusedRememberedWords)
        }
        .onChange(of: cleansUnusedRememberedWords) { _ in reloadRememberedWords() }
        .disabled(!remembersSelections)
        Button {
          rememberedWordStatus = ""
          showRememberedWords = true
        } label: {
          Label("檢視已記憶字詞…", systemImage: "clock.arrow.circlepath")
        }
        .sheet(isPresented: $showRememberedWords) {
          VStack(alignment: .leading, spacing: 12) {
            Text("已記憶字詞").font(.title3.bold())
            HStack {
              Text("長效記憶").font(.headline)
              Spacer()
              Text("\(rememberedWords.count) 筆詞條").font(.caption).foregroundStyle(.secondary)
            }
            Table(rememberedWords, selection: $selectedRememberedWord) {
              TableColumn("字詞", value: \.text)
              TableColumn("注音", value: \.readings)
              TableColumn("狀態") { word in
                HStack(spacing:4) {
                  Text("長效 · \(word.frequency) 次")
                }
              }.width(178)
            }
            Button {
              showsTemporaryMemory.toggle()
              if showsTemporaryMemory {
                reloadTemporaryMemory()
                reloadRejectionMemory()
              } else { temporaryMemoryWords = [] }
            } label: {
              HStack(spacing: 8) {
                Image(systemName: showsTemporaryMemory ? "chevron.down" : "chevron.right")
                  .foregroundStyle(.secondary)
                Text("暫時升權狀態").font(.headline)
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 8)
              .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("暫時升權狀態"))
            .accessibilityValue(Text(showsTemporaryMemory ? "已展開" : "已收合"))
            if showsTemporaryMemory {
              temporaryMemoryStatus
            }
            Text(rememberedWordStatus.isEmpty ? "長效記憶可轉入自建詞庫；相關短效修正可按需檢視。" : rememberedWordStatus)
              .font(.caption).foregroundStyle(.secondary)
            HStack {
              Button("轉入使用者自建詞庫") {
                if let word = rememberedWords.first(where: { $0.id == selectedRememberedWord }) {
                  transferRememberedWord(word)
                }
              }
              .disabled(!rememberedWords.contains(where:{$0.id==selectedRememberedWord && !$0.isShort}))
              Button("重新整理") {reloadRememberedWords()}
              Button("刪除", role: .destructive) {
                if let word = rememberedWords.first(where: { $0.id == selectedRememberedWord }) {
                  removeRememberedWord(word)
                }
              }
              .disabled(selectedRememberedWord == nil)
              Spacer()
              Button("完成") { showRememberedWords = false }.keyboardShortcut(.cancelAction)
            }
          }
          .padding(20)
          .frame(width:560,height:showsTemporaryMemory ? 550 : 410)
          .onAppear {
            showsTemporaryMemory = false
            temporaryMemoryWords = []
            rejectionWords=[]
            reloadRememberedWords()
          }
          .onDisappear {
            showsTemporaryMemory = false
            selectedRejectionDetails = nil
            temporaryMemoryWords = []
            rejectionWords=[]
          }
        }
      }
    }
  }

  // One visible, expanded view owns the clock; no per-row TimelineView,
  // no polling the lexicon on a tick. Refresh snapshots only on demand.
  private var temporaryMemoryStatus: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let now = context.date.timeIntervalSince1970
      let active = temporaryMemoryWords.filter {
        guard let expiry = $0.expiresAt else { return false }
        return expiry > now && expiry - now <= 1800
      }
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text("同次改選的暫時升權與降權共用倒數。")
          Spacer()
          Text("\(active.count) 筆")
        }
        .font(.caption).foregroundStyle(.secondary)
        // Compact table with optional attached details; keep the long-term table's text scale
        // and alternating rows, with explicit horizontal row separators.
        let rejectionWidth: CGFloat = 96
        let statusWidth: CGFloat = 74
        let timeWidth: CGFloat = 64
        let progressWidth: CGFloat = 112
        VStack(spacing: 0) {
          HStack(spacing: 12) {
            Text("字詞").frame(maxWidth: .infinity, alignment: .leading)
            Text("同步降權").frame(width: rejectionWidth, alignment: .leading)
            Text("狀態").frame(width: statusWidth, alignment: .leading)
            Text("階段剩餘").frame(width: timeWidth, alignment: .trailing)
            Text("進度").frame(width: progressWidth, alignment: .leading)
          }
          .font(.caption.weight(.medium))
          .padding(.horizontal, 8)
          .frame(height: 24)
          .overlay(alignment: .bottom) { Divider() }
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(active.indices, id: \.self) { index in
                let word = active[index]
                if let expiry = word.expiresAt {
                  let remaining = expiry - now
                  let full = remaining > 1200
                  let phaseRemaining = full ? remaining - 1200 : remaining
                  let seconds = Int(ceil(phaseRemaining))
                  let color: Color = full ? .red : .green
                  HStack(spacing: 12) {
                    Text(word.text).lineLimit(1).truncationMode(.tail)
                      .frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                      if let related=relatedRejection(word,now:now) {
                        rejectionBadge(related)
                      } else {
                        Text("—").foregroundStyle(.secondary)
                      }
                    }
                    .frame(width: rejectionWidth, alignment: .leading)
                    Text(full ? "充分升權" : "衰退")
                      .foregroundStyle(color)
                      .frame(width: statusWidth, alignment: .leading)
                    Text("\(seconds / 60):\(String(format: "%02d", seconds % 60))")
                      .monospacedDigit()
                      .foregroundStyle(color)
                      .frame(width: timeWidth, alignment: .trailing)
                    ProgressView(value: min(1, max(0, phaseRemaining / (full ? 600 : 1200))))
                      .progressViewStyle(.linear)
                      .tint(color)
                      .frame(width: progressWidth)
                      .accessibilityLabel("階段剩餘進度")
                  }
                  .font(.body)
                  .padding(.horizontal, 8)
                  .frame(height: 24)
                  .background(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.035))
                  .overlay(alignment: .bottom) { Divider() }
                  .id(word.id)
                }
              }
              if active.isEmpty {
                Text("目前無暫時升權字詞")
                  .font(.caption).foregroundStyle(.secondary)
                  .padding(8)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
        }
        .frame(height: 108)
      }
    }
  }

  private var experimentSettings: some View {
    VStack(alignment: .leading, spacing: 18) {
      SengenSection(title: "鄰鍵容錯", symbol: "keyboard") {
        VStack(alignment: .leading, spacing: 8) {
          SengenHelpSwitch("啟用鄰鍵容錯", isOn: $adjacentKeyEnabled, explanation: "大千注音查不到詞且音節不合法時，嘗試更正一個鄰鍵。若有兩到三個可能讀音，只有其中一個能與前後相鄰的讀音成詞時才會更正。")
        }
      }

      #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
      SengenSection(title:"語料分析改進計畫",symbol:"chart.bar.doc.horizontal") {
        SengenCorpusPilotSettings()
      }
      #endif


    }
  }

  private func technologyVersion(_ id: String) -> String {
    let snapshot = SengenModuleSnapshot(
      manifest: Bundle.main.object(forInfoDictionaryKey: "SengenModuleVersions"),
      memory: false, yukiba: SengenAppVersion.usesYukiba)
    return snapshot.items.first { $0.id == id }?.version ?? "未標記"
  }

  // Snapshot the source before scrollReset replaces the old scroll view.
  private func markOrigin(_ id: String?, size: CGFloat) -> CGRect? {
    guard !reduceAboutMotion else { return nil }
    if let id, let rect = aboutFrames[id], !rect.isEmpty { return rect }
    guard let area = aboutFrames["viewport"], !area.isEmpty else { return nil }
    return CGRect(x: area.midX-size/2, y: area.midY-size/2, width: size, height: size)
  }

  private func pointerOrigin() -> CGRect? {
    guard !reduceAboutMotion else { return nil }
    // Keyboard and accessibility activation have no pointer origin.
    guard let point = aboutPointer.click else { return markOrigin(nil, size: 32) }
    return CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
  }

  private func openBrand(fromLogo: Bool) {
    aboutOrigin = fromLogo ? markOrigin("sengen", size: 88) : pointerOrigin()
    aboutPage = .brand
    scrollReset &+= 1
  }

  private func openAboutTechnology(_ destination: AboutPage, from parent: AboutPage) {
    let id = destination == .engine ? "yukiba" : "chihane"
    switch parent {
    case .moduleVersions: aboutOrigin = markOrigin("diagram." + id, size: 32)
    case .brand: aboutOrigin = markOrigin(id, size: 44)
    case .home where destination == .engine: aboutOrigin = pointerOrigin()
    default: aboutOrigin = nil
    }
    if destination == .moduleVersions { diagramParent = parent } else { aboutTechnologyParent = parent }
    aboutPage = destination
    scrollReset &+= 1
  }

  private func goBackAbout() {
    aboutOrigin = nil
    if aboutDocument != nil {
      aboutDocument = nil
      aboutDocumentText = ""
    } else if aboutTopic != nil {
      shortcutGroup = .basic
      aboutTopic = nil
    } else if aboutPage == .moduleVersions {
      aboutPage = diagramParent
    } else if aboutPage == .engine || aboutPage == .chihane {
      aboutPage = aboutTechnologyParent
      aboutTechnologyParent = .home
    } else {
      aboutPage = .home
      aboutTechnologyParent = .home
    }
    scrollReset &+= 1
  }

  private var aboutParentTitle: String {
    if aboutDocument != nil { return aboutTopic?.rawValue ?? aboutPage.rawValue }
    if aboutTopic != nil { return aboutPage.rawValue }
    if aboutPage == .moduleVersions { return diagramParent.rawValue }
    if aboutPage == .engine || aboutPage == .chihane { return aboutTechnologyParent.rawValue }
    return "關於"
  }

  private var aboutTitle: String {
    aboutDocument?.rawValue ?? aboutTopic?.rawValue ?? aboutPage.rawValue
  }

  private var aboutSettings: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        if aboutPage == .home {
          Label("關於", systemImage: "info.circle").font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 0)
        } else {
          Button(action: goBackAbout) {
            Label(aboutParentTitle, systemImage: "chevron.left")
              .font(.callout.weight(.medium))
              .padding(.horizontal, 10)
              .frame(minWidth: 88, minHeight: 44, alignment: .leading)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("返回" + aboutParentTitle))
          .accessibilityIdentifier("sengen.about.back")
          Spacer(minLength: 12)
          Text(aboutTitle).font(.headline).multilineTextAlignment(.trailing)
        }
      }
      .frame(minHeight: 44)
      .padding(.horizontal, 22).padding(.top, pageTopSpacing).padding(.bottom, 12)
      ScrollView {
        VStack(alignment: .leading, spacing: aboutTopic != nil || aboutDocument != nil ? 24 : 18) {
          if let document = aboutDocument {
            Text(document.rawValue).font(.title2.weight(.semibold))
              .accessibilityAddTraits(.isHeader)
            Text(aboutDocumentText).font(.system(size: 13, weight: .regular)).lineSpacing(6)
              .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
          } else if let topic = aboutTopic {
            aboutTopicContent(topic)
          } else {
            aboutContent
          }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22).padding(.bottom, 20)
      }
      .id("\(aboutPage.rawValue)-\(aboutTopic?.rawValue ?? "")-\(aboutDocument?.rawValue ?? "")-\(scrollReset)")
      .accessibilityIdentifier("sengen.about.scroll")
      .background(AboutMarkFrame(id: "viewport"))
    }
    .background(AboutPointerSpace(reference: aboutPointer).allowsHitTesting(false))
    .coordinateSpace(name: "sengen.about.motion")
    .onPreferenceChange(AboutFrames.self) { [frames = $aboutFrames] value in
      frames.wrappedValue = value
    }
    .onChange(of: reduceAboutMotion) { reduced in
      if reduced { aboutOrigin = nil }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  @ViewBuilder private var aboutContent: some View {
    switch aboutPage {
    case .home:
      HStack(alignment: .center, spacing: 20) {
        Button { openBrand(fromLogo: true) } label: {
          SengenBrandMark().frame(width: 88, height: 88)
            .modifier(AboutHoverMark(id: "sengen", tint: .orange))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("品牌與開發理念")
        .accessibilityIdentifier("sengen.about.brand.logo")
        VStack(alignment: .leading, spacing: 5) {
          Text("川源輸入法").font(.title.weight(.semibold))
          Text("Sengen Input Method").font(.callout).foregroundStyle(.secondary)
          Text(versionText).font(.caption).foregroundStyle(.secondary)
          Text("為臺灣繁體中文打造的輕量化注音輸入法。")
            .font(.system(size: 13, weight: .regular)).lineSpacing(5)
          Button {
            openAboutTechnology(.engine, from: .home)
          } label: {
            #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
            Text("Powered by Yukiba Engine")
            #else
            Text("認識雪牙引擎")
            #endif
          }.buttonStyle(.link)
        }
        Spacer(minLength: 0)
      }
      .padding(.vertical, 4).padding(.horizontal, 8)
      .accessibilityIdentifier("sengen.about.productHeader")
      VStack(spacing: 0) {
        aboutRow("模組架構", symbol: "cpu", detail: "雪牙・千羽") { openAboutTechnology(.moduleVersions, from: .home) }
        Divider()
        aboutRow("品牌與開發理念", symbol: "building.columns", detail: "川源文部院") { openBrand(fromLogo: false) }
        Divider()
        aboutRow("版本資訊", symbol: "doc.text", detail: SengenAppVersion.compact) { aboutPage = .version }
        Divider()
        aboutRow("軟體更新", symbol: "arrow.clockwise", detail: "") { aboutPage = .update }
        Divider()
        aboutRow("使用說明", symbol: "book", detail: "") { aboutPage = .guide }
        Divider()
        aboutRow("開發與致謝", symbol: "heart", detail: "") { aboutPage = .thanks }
        Divider()
        aboutRow("授權資訊", symbol: "scalemass", detail: "") { aboutPage = .license }
      }
      .padding(.horizontal, 16)
      .background { aboutCardBackground(radius: 16) }
      VStack(spacing: 6) {
        Button("專案首頁 ↗") { openProject("") }.buttonStyle(.link)
        Text("川源輸入法 © 2026 川源文部院 · 開放原始碼")
          .font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity)
    case .engine:
      HStack(alignment: .center, spacing: 20) {
        AboutLanding(origin: aboutOrigin, size: 88) {
          SengenCoreMark(id: "yukiba", size: 88)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("雪牙犬品牌圖示")
        .zIndex(1)
        VStack(alignment: .leading, spacing: 6) {
          Text("雪牙引擎").font(.title.weight(.semibold))
          Text("Yukiba Engine ・ " + technologyVersion("yukiba")).font(.callout).foregroundStyle(.secondary)
          Text("敏捷如狼，忠實於每一次輸入。")
            .font(.system(size: 13, weight: .medium)).lineSpacing(5)
        }
        Spacer(minLength: 0)
      }
      .padding(.vertical, 4).padding(.horizontal, 8)
      .accessibilityIdentifier("sengen.about.engineHeader")
      .zIndex(1)
      Divider()
      aboutParagraph("命名由來", "「雪牙」源自《天魔舞》中棲息於龍界赫緹瑪嘉索大陸的高山巨犬，白毛藍眼，外型似狼。犬的忠誠象徵精準掌握輸入意圖，狼的敏捷則象徵迅速選路。")
      Divider()
      Text("引擎特色").font(.system(size: 15, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 20, alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 16) {
        aboutFeature("語境感知選路", "依上下文判斷適切字詞", "point.topleft.down.curvedto.point.bottomright.up")
        aboutFeature("智慧動態斷詞", "依語境調整字詞邊界", "scissors")
        aboutFeature("適應性選字記憶", "學習個人選字習慣", "person.crop.circle")
        aboutFeature("尊重使用者意圖", "優先尊重手動選字", "cursorarrow")
        aboutFeature("臺灣語言在地化", "貼近臺灣繁體中文", "character.book.closed")
        aboutFeature("輕量化本機運算", "以低延遲及低資源為目標", "bolt")
      }
      Divider()
      VStack(spacing: 6) {
        Text("讓引擎適應使用者，而非讓使用者適應引擎。")
          .font(.callout.weight(.medium)).multilineTextAlignment(.center)
        Text("敏銳・迅捷・精準").font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity)
    case .chihane:
      HStack(alignment: .center, spacing: 20) {
        AboutLanding(origin: aboutOrigin, size: 88) {
          SengenCoreMark(id: "chihane", size: 88)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("千羽辭庫品牌圖示")
        .zIndex(1)
        VStack(alignment: .leading, spacing: 6) {
          Text("千羽辭庫").font(.title.weight(.semibold))
          Text("Chihane Lexicon ・ " + technologyVersion("chihane")).font(.callout).foregroundStyle(.secondary)
          Text("聚千羽，成萬言。")
            .font(.system(size: 13, weight: .medium)).lineSpacing(5)
        }
        Spacer(minLength: 0)
      }
      .padding(.vertical, 4).padding(.horizontal, 8)
      .accessibilityIdentifier("sengen.about.chihaneHeader")
      .zIndex(1)
      Divider()
      aboutParagraph("命名由來", "千羽匯聚而成翼，萬言積累而成典。\n「千羽」源自《天魔舞》中伊奇天達山地區的特有種白鷹。其羽翼象徵多元語彙的匯聚，寓意語言知識的典藏與傳承。")
      Divider()
      Text("辭庫特色").font(.system(size: 15, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 20, alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 16) {
        aboutFeature("臺灣繁體詞音", "整合繁體中文詞語與讀音", "character.book.closed")
        aboutFeature("多源詞頻融合", "整合不同來源的詞頻資訊", "chart.bar.xaxis")
        aboutFeature("臺灣在地詞彙", "收錄生活用語及地名", "map")
        aboutFeature("自主詞權校正", "累積已知錯選的修正成果", "slider.horizontal.3")
        aboutFeature("功能字元資產", "保留英數、標點及符號", "keyboard")
        aboutFeature("輕量辭庫索引", "以精簡資料及快速查詢為目標", "bolt")
      }
      Divider()
      VStack(spacing: 6) {
        Text("聚千羽，成萬言。")
          .font(.callout.weight(.medium)).multilineTextAlignment(.center)
        Text("匯聚・典藏・傳承").font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity)
    case .brand:
      VStack(spacing: 10) {
        AboutLanding(origin: aboutOrigin, size: 72) {
          SengenBrandMark().frame(width: 72, height: 72)
        }.zIndex(1)
        AboutBranches(animate: aboutOrigin != nil) {
          VStack(spacing: 10) {
            Text("川源文部院").font(.title2.weight(.semibold))
            Text("開發品牌").font(.caption).foregroundStyle(.secondary)
            Image(systemName: "arrow.down").foregroundStyle(.secondary)
            Text("川源").font(.title3.weight(.semibold))
            Text("SENGEN · 臺灣繁體中文輸入法").font(.caption).foregroundStyle(.secondary)
            GeometryReader { geometry in
              let width = geometry.size.width
              let height = geometry.size.height
              // Align the two branches with the centers of the equal-width brand buttons.
              let left = (width - 12) / 4
              let right = width - left
              let center = width / 2
              let junction = height / 2
              Path { path in
                path.move(to: CGPoint(x: center, y: 0))
                path.addLine(to: CGPoint(x: center, y: junction))
                path.move(to: CGPoint(x: left, y: height))
                path.addLine(to: CGPoint(x: left, y: junction))
                path.addLine(to: CGPoint(x: right, y: junction))
                path.addLine(to: CGPoint(x: right, y: height))
              }
              .stroke(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 24)
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 12) {
              Button {
                openAboutTechnology(.engine, from: .brand)
              } label: {
                VStack(spacing: 5) {
                  SengenCoreMark(id: "yukiba", size: 44)
                    .modifier(AboutHoverMark(id: "yukiba", tint: .blue))
                  Text("雪牙").font(.title3.weight(.semibold))
                  Text("YUKIBA").font(.caption).foregroundStyle(.secondary)
                  Text("核心語意引擎").font(.system(size: 13, weight: .medium))
                  Text("敏銳・迅捷・精準").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("雪牙引擎")
              .accessibilityIdentifier("sengen.about.brand.yukiba")
              Button {
                openAboutTechnology(.chihane, from: .brand)
              } label: {
                VStack(spacing: 5) {
                  SengenCoreMark(id: "chihane", size: 44)
                    .modifier(AboutHoverMark(id: "chihane", tint: .teal))
                  Text("千羽").font(.title3.weight(.semibold))
                  Text("CHIHANE").font(.caption).foregroundStyle(.secondary)
                  Text("核心語言資產").font(.system(size: 13, weight: .medium))
                  Text("匯聚・典藏・傳承").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("千羽辭庫")
              .accessibilityIdentifier("sengen.about.brand.chihane")
            }
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("sengen.about.technologyBrands")
          }
        }
      }.frame(maxWidth: .infinity)
      Divider()
      aboutParagraph("開發理念", "將複雜留給開發者，將簡單留給使用者。川源由開發者承擔引擎調校與產品體驗的責任，以最少的設定與必要的自訂，追求自然、流暢、準確的輸入體驗。保留使用者的選字與資料自主權，讓文字輸入回歸思考本身。")
    case .version:
      Text("版本資訊").font(.title2.weight(.semibold))
      VStack(spacing: 0) {
        aboutValue("產品版本", SengenAppVersion.marketing)
        Divider()
        aboutValue("組建編號", SengenAppVersion.build)
        Divider()
        aboutValue("版本類型", SengenAppVersion.versionType)
        if !SengenAppVersion.channel.isEmpty {
          Divider()
          aboutValue("建置通道", SengenAppVersion.channel)
        }
        Divider()
        Button {
          openAboutTechnology(.moduleVersions, from: .version)
        } label: {
          HStack {
            Text("模組架構").font(.callout.weight(.medium))
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
          }.padding(.vertical, 13).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("sengen.about.moduleVersionsLink")
      }.padding(.horizontal, 14).background { aboutCardBackground(radius: 12) }
      Button {
        NSPasteboard.general.clearContents()
        var lines = ["川源輸入法 \(SengenAppVersion.marketing)", "組建編號：\(SengenAppVersion.build)", "版本類型：\(SengenAppVersion.versionType)"]
        if !SengenAppVersion.channel.isEmpty { lines.append("建置通道：" + SengenAppVersion.channel) }
        lines.append("\n模組版本：\n" + SengenAppVersion.moduleVersionText)
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
      } label: { Label("複製版本資訊", systemImage: "doc.on.doc") }
    case .moduleVersions:
      Text("模組架構").font(.title2.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
      SengenModulePage(memory: remembersSelections) { id in
        openAboutTechnology(id == "yukiba" ? .engine : .chihane, from: .moduleVersions)
      }
      .accessibilityIdentifier("sengen.about.moduleVersions")

    case .update:
      softwareUpdatePane
    case .guide:
      aboutTopicList(guideEntries)
    case .thanks:
      aboutTopicList([
        AboutEntry(.development, "building.columns", "川源文部院"),
        AboutEntry(.upstream, "chevron.left.forwardslash.chevron.right", "開源專案"),
        AboutEntry(.contributors, "person.2", "原始作者清單"),
        AboutEntry(.providers, "books.vertical", "千羽辭庫與語言資料"),
      ])
    case .license:
      aboutTopicList([
        AboutEntry(.software, "doc.text", "軟體授權與來源"),
        AboutEntry(.components, "square.stack", "元件授權及附加條款"),
        AboutEntry(.dictionaries, "book", "千羽辭庫・資料來源與使用條件"),
        AboutEntry(.models, "externaldrive", "語言資產相關授權"),
        AboutEntry(.artwork, "photo", "品牌資產權利聲明"),
      ])
    }
  }

  private var guideEntries: [AboutEntry] {
    var entries = [
      AboutEntry(.start, "keyboard", "開始使用川源"),
      AboutEntry(.keys, "command", "選字、切換及建詞"),
      AboutEntry(.composition, "point.topleft.down.curvedto.point.bottomright.up", "語境判讀與自動斷詞"),
      AboutEntry(.replay, "arrow.counterclockwise", "忘記切換中英文時的快速補救"),
      AboutEntry(.memory, "person.crop.circle", "學習與管理"),
      AboutEntry(.lexicon, "books.vertical", "新增及匯入字詞"),
      AboutEntry(.appearance, "paintpalette", "調整輸入體驗"),
    ]
    #if SENGEN_YUKIBA_EXCLUSIVE_BUILD
    entries.append(AboutEntry(.corpus, "chart.bar", "自願參與及資料管理"))
    #endif
    entries.append(contentsOf: [
      AboutEntry(.privacy, "shield", "本機運算及資料保護"),
      AboutEntry(.setup, "shippingbox", "更新、移除與備份"),
    ])
    return entries
  }

  private func aboutTopicList(_ entries: [AboutEntry]) -> some View {
    VStack(spacing: 0) {
      ForEach(entries) { entry in
        aboutRow(entry.id.rawValue, symbol: entry.symbol, detail: entry.detail) {
          aboutTopic = entry.id
        }
        if entry.id != entries.last?.id { Divider() }
      }
    }
    .padding(.horizontal, 16)
    .background { aboutCardBackground(radius: 16) }
  }

  @ViewBuilder private func aboutTopicContent(_ topic: AboutTopic) -> some View {
    switch topic {
    case .start:
      guideBlock("開始輸入", icon: "keyboard", items: [
        "從 macOS 輸入選單選擇川源繁體。",
        "用大千注音輸入字詞；讀音完成後會轉成漢字。",
        "按 ↓ 開啟候選字清單，選字後繼續輸入，最後按 Return 送出。",
      ])
      guideBlock("找不到川源？", icon: "questionmark.circle", items: [
        "前往系統設定 → 鍵盤 → 輸入來源，確認川源已加入。",
      ])
    case .keys:
      guideKeyTables
    case .composition:
      guideBlock("自動判斷", icon: "point.topleft.down.curvedto.point.bottomright.up", items: [
        "雪牙依上下文選擇字詞，並嘗試調整詞界。",
        "遇到不符預期的字詞，先將游標移到欲修正字詞之後，再按 ↓ 開啟候選清單。",
        "手動改選後可繼續輸入；完成整句再按 Return。",
      ])
      guideKeyTable("選字操作", icon: "list.bullet", rows: [
        ("開啟候選字", "↓"),
        ("展開直式候選清單", "→"),
        ("確認高亮候選字", "Return"),
      ])
    case .replay:
      guideBlock("如何重播", icon: "arrow.counterclockwise", items: [
        "在英文模式誤打注音時，不必刪除重打。單按 \(recoveryKeyName)，查看中文預覽，再按一次確認。",
        "重播後可以像平常一樣繼續輸入、選字，按 Return 送出。",
      ])
      guideKeyTable("重播後的操作", icon: "keyboard", rows: [
        ("刪除組字內容", "Delete ⌫"),
        ("恢復原本的英文", "Esc"),
        ("恢復英文後再次重播", recoveryKeyName),
      ])
      guideBlock("調整操作方式", icon: "gearshape", items: [
        "前往設定 → 輸入 → 鍵序重播，選擇習慣的觸發鍵。",
        "若不想先看預覽，可關閉「顯示重播預覽」，單按 \(recoveryKeyName) 直接轉換。",
      ])
    case .memory:
      guideBlock("建立記憶", icon: "person.crop.circle", items: [
        "前往輸入設定，啟用選字記憶。",
        "手動改選字詞並成功送出，可依條件建立短效記憶。",
      ])
      guideControlExample("啟用選字記憶", icon: "switch.2")
      guideKeyTable("短效記憶", icon: "clock", rows: [
        ("前 10 分鐘", "升權"),
        ("後 20 分鐘", "逐步衰退"),
      ], keyCaps: false)
      guideBlock("長效學習", icon: "checkmark.circle", items: [
        "前 10 分鐘內再次有效採用並送出，或在確認期間內再次手動改選並送出，符合條件才會晉升。",
        "取消、未送出或不符語境不算確認；單字不會晉升長效記憶。可關閉 30 分鐘限制，延長人工確認期間。",
      ])
      guideBlock("管理記憶", icon: "books.vertical", items: [
        "在輸入設定開啟記憶管理，查看、刪除或重新整理。",
        "長效記憶可轉入自建詞庫。定期清理可設定 1 至 30 天（預設 3 天）。",
      ])
      guideControlExample("檢視已記憶字詞…", icon: "clock.arrow.circlepath")
    case .lexicon:
      guideBlock("自建詞庫", icon: "books.vertical", items: [
        "在詞庫設定新增、修改或刪除自建詞。",
        "也可在組字時用 Shift ＋ ←／→ 標記範圍，再按 Return 建詞。",
      ])
      guideControlExample("新增字詞…", icon: "plus")
      guideBlock("匯入與備份", icon: "square.and.arrow.down", items: [
        "匯入或匯出川源詞庫，可備份個人詞庫。",
        "匯入語料或唯音詞庫會另存為批次；可獨立管理。匯入前核對字形、讀音與來源。",
      ])
      guideControlExample("匯入川源詞庫…", icon: "square.and.arrow.down")
      guideControlExample("匯出川源詞庫…", icon: "square.and.arrow.up")
      guideBlock("罕用字", icon: "character.book.closed", items: [
        "前往輸入 → 罕用字，增加 CNS 候選或新增個別罕字。",
        "顯示仍取決於 Mac 的字型支援。",
      ])
    case .appearance:
      guideBlock("候選視窗", icon: "paintpalette", items: [
        "前往外觀，調整候選文字大小（14 至 32 pt）及候選窗強調色。",
        "可設定 Dock 圖示與減少透明度。",
      ])
      guideBlock("標點及切換提示", icon: "keyboard", items: [
        "前往輸入，設定半形標點與注／A 切換提示。",
      ])
      guideControlExample("使用半形標點", icon: "switch.2")
    case .corpus:
      guideBlock("自願參與", icon: "chart.bar", items: [
        "在實驗加入計畫後可開始或暫停；每次重新啟動預設暫停。",
        "未組字時單擊 ～ 鍵，選擇第一項可快速切換收集。",
        "完整輸入語句須另外同意。",
      ])
      guideBlock("資料由你管理", icon: "lock.shield", items: [
        "紀錄留在本機，不自動上傳。",
        "可暫停、檢視、刪除或自行匯出 JSON；退出時可選擇保留或清除。",
        "匯出前請檢視私人資訊；匯出不等於授權訓練。",
      ])
    case .privacy:
      guideBlock("本機運算", icon: "desktopcomputer", items: [
        "核心組字在 Mac 本機完成。",
        "偵測到 macOS 安全輸入時，暫停記錄當次組字的選字與使用頻率。",
      ])
      guideBlock("保護私人資訊", icon: "shield", items: [
        "安全輸入並非全面隱私保證。",
        "涉及機密或私人資料時，請先暫停研究收集。",
      ])
    case .setup:
      guideBlock("安裝與更新", icon: "shippingbox", items: [
        "使用川源安裝程式開啟 macOS 安裝套件；系統安裝需要管理員授權。",
        "更新前建議備份個人資料。",
      ])
      guideBlock("解除安裝", icon: "trash", items: [
        "使用川源解除安裝程式移除輸入法。",
        "個人詞庫、匯入語料及設定會保留；必要時登出再登入。",
      ])
    case .development:
      guideBlock("川源文部院", icon: "building.columns", items: ["川源（SENGEN）、雪牙（YUKIBA）與千羽辭庫（CHIHANE）為川源文部院旗下技術品牌。"])
    case .upstream:
      guideBlock("唯音（vChewing）", icon: "chevron.left.forwardslash.chevron.right", items: ["感謝 The vChewing Project 及上游開發者。川源從唯音的原始程式及相關元件發展；獨立雪牙解碼不消除上游作者與授權歸屬。"])
      guideDocumentButton("閱讀上游致謝與授權聲明", document: .credits)
      guideBlock("Mozc", icon: "arrow.counterclockwise", items: ["川源的鍵序重播功能參考 Mozc 管理組字生命週期的設計。"])
      if let url = URL(string: "https://github.com/google/mozc") {
        Link("Mozc 專案首頁 ↗", destination: url)
      }
    case .contributors:
      guideBlock("上游貢獻者", icon: "person.2", items: ["Shiki Suen、Hiraku Wang、Isaac Xen；Hotenka 源自 Nick Chen 的 NCChineseConverter。感謝 Pan93412、Ryan Wu 及所有支持上游專案的人。"])
      guideDocumentButton("閱讀隨附的完整作者清單", document: .authors)
      guideDocumentButton("閱讀上游致謝與授權聲明", document: .credits)
    case .providers:
      guideBlock("千羽辭庫與語言資料", icon: "books.vertical", items: ["感謝 VanguardLexicon、LibTaBE、全字庫及中華民國教育部《國語辭典簡編本》等資料與工具的提供者。各來源的實際使用及授權依隨附清冊與發行成品為準。"])
    case .software:
      guideBlock("軟體與原始碼", icon: "doc.text", items: ["川源基於唯音發展，保留原作者與檔案授權。主程式及相關元件涉及 MulanPSL-2.0、LGPL-3.0-or-later 及個別附加許可，不能概括為單一授權。"])
      guideDocumentButton("川源授權與來源", document: .overview)
      guideDocumentButton("MulanPSL-2.0 授權全文（繁體中文）", document: .license)
    case .components:
      guideBlock("完整第三方文件", icon: "folder", items: ["以下文件以此安裝版本實際附帶的聲明為準，可離線閱讀。個別元件的授權、例外與詞庫資料清單位於隨附資源。"])
      guideDocumentButton("LibVanguard（LGPLv3）授權全文", document: .vanguard)
      guideDocumentButton("GNU GPLv3 授權全文", document: .gpl)
      guideDocumentButton("上游致謝與授權聲明", document: .credits)
      aboutNoticeFolder
    case .dictionaries:
      guideBlock("千羽辭庫｜詞庫與辭典", icon: "book", items: ["VanguardLexicon 與各來源詞庫依個別條款處理。中華民國教育部《國語辭典簡編本》詞音資料（2014_20260929）適用 CC BY-ND 3.0 TW 及教育部額外聲明；實際索引及散布條件須依發行版的授權紀錄。"])
      if let url = URL(string: "https://dict.concised.moe.edu.tw/") {
        Link("國語辭典簡編本 ↗", destination: url)
      }
      guideDocumentButton("川源授權與來源", document: .overview)
      aboutNoticeFolder
    case .models:
      guideBlock("語料與模型", icon: "externaldrive", items: ["各資產依其來源與適用條款管理；私人原文、未准入資料及研究產物不因開源程式而取得散布權。"])
      guideDocumentButton("川源授權與來源", document: .overview)
    case .artwork:
      guideBlock("品牌與圖像", icon: "photo", items: ["雪牙及川源品牌圖片另依其權利聲明，不因程式採開源授權而自動適用相同條款。"])
      guideDocumentButton("川源授權與來源", document: .overview)
    }
    if aboutPage == .license {
      Text("此頁為來源及條款說明，不代表所有資料已通過再散布審查。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private func guideDocumentButton(_ title: String, document: AboutDocument) -> some View {
    Button { showAboutDocument(document) } label: {
      Label(title, systemImage: "doc.text").padding(.vertical, 5)
    }.buttonStyle(.bordered)
  }

  @ViewBuilder private var aboutNoticeFolder: some View {
    if let url = Bundle.main.resourceURL?.appendingPathComponent("ThirdPartyNotices", isDirectory: true),
       FileManager.default.fileExists(atPath: url.path) {
      Button {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } label: {
        Label("在 Finder 顯示隨附第三方聲明", systemImage: "folder").padding(.vertical, 5)
      }.buttonStyle(.bordered)
    } else {
      Text("本組建未找到 ThirdPartyNotices 目錄，請向開發者索取相應文件。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  // Guide: descriptions are contextual, and output examples are not promises
  // about every keyboard layout or user-modified punctuation dictionary.
  private var guideKeyTables: some View {
    VStack(alignment: .leading, spacing: 18) {
      Picker("操作分類", selection: $shortcutGroup) {
        ForEach(GuideShortcutGroup.allCases, id: \.self) { group in
          Text(group.rawValue).tag(group)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .accessibilityIdentifier("sengen.about.shortcuts.categories")
      switch shortcutGroup {
      case .basic:
      guideKeyTable("基本輸入", icon: "keyboard", rows: [
        ("中英文切換（對應 Shift 須啟用）", "Shift（單按）"),
        ("送出目前組字內容", "Return"),
        ("移動組字游標", "← ／ →"),
        ("依字詞節點移動組字游標", "Option ＋ ←／→"),
        ("刪除前一個輸入單位", "Delete ⌫"),
        ("取消組字（依設定）", "Esc"),
        ("未組字時的半形空白", "Space"),
        ("未組字時的全形空白（預設）", "Shift ＋ Space"),
      ])
      Text("組音時空白鍵可用於確認陰平；選字與組字中的空白鍵行為依設定而異。")
        .font(.caption).foregroundStyle(.secondary).lineSpacing(4)
      guideKeyTable("鍵序重播與中英混輸", icon: "keyboard", rows: [
        ("鍵序重播（英文模式）", "單按並放開 \(recoveryKeyName)"),
        ("半形數字", "\(recoveryKeyName) ＋ 上排數字"),
        ("全形數字", "\(recoveryKeyName) ＋ Shift ＋ 上排數字"),
        ("小寫半形英文", "\(recoveryKeyName) ＋ 英文字母"),
      ])
      Text("在「輸入」→「鍵序重播」中，觸發鍵可選 Control、Option（新安裝預設） 或 Command。中文模式下，請先完成當前注音並離開選字清單。組字中可在游標處插入英文或數字，繼續輸入中文。Option 可直接輸入英文，Control 僅限組字中。系統快捷鍵優先，Command 搭配字母或上排數字（含 Shift）保留給應用程式。")
        .font(.caption).foregroundStyle(.secondary).lineSpacing(4)
      case .candidates:
      guideKeyTable("選字與候選清單", icon: "list.bullet.rectangle", rows: [
        ("讀音已完成時開啟候選字清單", "↓ ／ ↑"),
        ("開啟候選字清單（讀音已完成、預設設定）", "Space"),
        ("直式清單：向右展開；展開後往右移欄", "→"),
        ("直式清單：往左移欄；最左欄再收合", "←"),
        ("直式清單：移動高亮候選", "↑ ／ ↓"),
        ("選取對應候選（預設數字鍵）", "1–9"),
        ("確認高亮候選", "Return"),
        ("上一頁／下一頁", "Page Up ／ Page Down"),
        ("在候選間前進／後退（預設）", "Tab ／ Shift ＋ Tab"),
        ("取消選字，返回組字", "Esc"),
      ])
      Text("以下以川源預設的橫排書寫、直式候選清單為準。候選視窗未開啟時，方向鍵會依組字狀態執行不同操作。")
        .font(.caption).foregroundStyle(.secondary).lineSpacing(4)
      case .phrases:
      guideKeyTable("自建詞語", icon: "books.vertical", rows: [
        ("在未送出的組字區標記建詞範圍", "Shift ＋ ←／→"),
        ("確認標記範圍，存入自建詞庫", "Return"),
        ("取消標記，返回組字", "Esc"),
      ])
      Text("建詞須在組字區完成，並符合詞音配對及範圍限制；不是選取已送出的文件文字。")
        .font(.caption).foregroundStyle(.secondary).lineSpacing(4)
      case .punctuation:
      guideKeyTable("常用中文標點", icon: "textformat", rows: [
        ("，", "Shift ＋ , ／ Control ＋ ,"),
        ("。", "Shift ＋ . ／ Control ＋ ."),
        ("、", "反斜線（、）／ Control ＋ '"),
        ("？", "Shift ＋ / ／ Control ＋ /"),
        ("！", "Shift ＋ 1"),
        ("：", "Shift ＋ ;"),
        ("；", "Control ＋ ; ／ Shift ＋ '"),
        ("⋯⋯（可改選 …… 或 …）", "單引號（'）"),
        ("│", "Shift ＋ 反斜線"),
        ("—（可改選 ／ 或 ＼）", "Shift ＋ -"),
        ("其他符號：開啟分類選單後選取", "～（單按實體鍵）"),
      ])
      guidePunctuationNote
      case .brackets:
      guideKeyTable("引號與括號", icon: "quote.opening", rows: [
        ("「 ／ 」", "[ ／ ]"),
        ("『 ／ 』", "Shift ＋ [ ／ Shift ＋ ]"),
        ("（ ／ ）", "Shift ＋ 9 ／ Shift ＋ 0"),
        ("〈 ／ 《（候選）", "Shift ＋ , → 選字"),
        ("〉 ／ 》（候選）", "Shift ＋ . → 選字"),
        ("【 ／ ［（候選）", "[ → 選字"),
        ("】 ／ ］（候選）", "] → 選字"),
      ])
      guidePunctuationNote
      case .zhuyin:
      guideKeyTable("純注音符號", icon: "character.book.closed", rows: [
        ("ㄅ（尚未轉成漢字）", "1，Return"),
        ("ㄅㄨㄝ（尚未轉成漢字）", "依序 1、J、逗號鍵、Return"),
        ("已組成漢字的讀音串（依輸出設定）", "Control ＋ Command ＋ Return"),
        ("讀音串以連字號分隔", "Control ＋ Shift ＋ Command ＋ Return"),
      ])
      Text("直接輸出注音時，不要先按聲調鍵或空白鍵完成音節；仍在注音組音狀態時按 Return。已轉成漢字時，使用 Control ＋ Command ＋ Return 輸出讀音串。")
        .font(.caption).foregroundStyle(.secondary).lineSpacing(4)
      }
    }
  }

  private var guidePunctuationNote: some View {
    Text("以上按鍵以川源預設的繁體、大千注音、全形標點與臺灣／US 鍵盤為準。標點可能有多個候選，可在組字區開啟候選清單改選；實際首選會受詞庫與使用習慣影響。")
      .font(.caption).foregroundStyle(.secondary).lineSpacing(4)
  }

  private func guideHeading(_ heading: String, icon: String) -> some View {
    Label(heading, systemImage: icon)
      .font(.system(size: 15, weight: .semibold))
      .accessibilityAddTraits(.isHeader)
  }

  private func guideBlock(_ heading: String, icon: String, items: [String]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      guideHeading(heading, icon: icon)
      ForEach(items.indices, id: \.self) { index in
        HStack(alignment: .top, spacing: 10) {
          Image(systemName: "circle.fill").font(.system(size: 5))
            .foregroundStyle(.secondary).padding(.top, 6).accessibilityHidden(true)
          Text(items[index]).font(.system(size: 13, weight: .regular))
            .lineSpacing(6).fixedSize(horizontal: false, vertical: true)
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func guideControlExample(_ title: String, icon: String) -> some View {
    // Illustrative control only; never performs a setting change or import.
    HStack(spacing: 8) {
      Label(title, systemImage: icon)
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
      Text("介面示意").font(.caption).foregroundStyle(.secondary)
    }.accessibilityElement(children: .combine)
  }

  private func guideKeyTable(_ heading: String, icon: String, rows: [(String, String)], keyCaps: Bool = true) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      guideHeading(heading, icon: icon)
      VStack(spacing: 0) {
        ForEach(rows.indices, id: \.self) { index in
          HStack(alignment: .center, spacing: 12) {
            Text(rows[index].0).font(.system(size: 13, weight: .regular))
              .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, alignment: .leading)
            if keyCaps {
              Text(rows[index].1).font(.callout.monospaced())
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: 260, alignment: .trailing)
            } else {
              Text(rows[index].1).font(.callout).foregroundStyle(.secondary)
            }
          }.padding(.vertical, 10)
          if index != rows.count - 1 { Divider() }
        }
      }
      .padding(.horizontal, 14)
      .background { aboutCardBackground(radius: 12) }
    }
  }

  private func showAboutDocument(_ document: AboutDocument) {
    if let url = Bundle.main.resourceURL?.appendingPathComponent(document.relativePath),
       let content = try? String(contentsOf: url, encoding: .utf8), !content.isEmpty {
      aboutDocumentText = content
    } else {
      aboutDocumentText = "本組建未找到此授權文件，請向開發者索取相應版本。"
    }
    aboutDocument = document
  }

  private func aboutParagraph(_ heading: String, _ content: String) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(heading).font(.system(size: 15, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
      Text(content).font(.system(size: 13, weight: .regular)).lineSpacing(6)
        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func aboutFeature(_ title: String, _ detail: String, _ symbol: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: symbol).font(.title3).foregroundStyle(Color.accentColor).frame(width: 25)
      VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.system(size: 13, weight: .semibold))
        Text(detail).font(.system(size: 12, weight: .regular))
          .foregroundStyle(.secondary).lineSpacing(4)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func aboutValue(_ title: String, _ value: String) -> some View {
    HStack(alignment: .top) {
      Text(title)
      Spacer(minLength: 12)
      Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing).textSelection(.enabled)
    }.font(.callout).padding(.vertical, 10)
  }

  private var softwareUpdatePane: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("軟體更新").font(.title2.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
        .padding(.bottom, 8)
      VStack(spacing: 0) {
        aboutValue("目前版本", SengenAppVersion.compact).frame(minHeight: 46)
        Divider()
        HStack(alignment: .center, spacing: 16) {
          SengenUpdateStatus()
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 8)
          Button("檢查更新…") { showsUpdateConsent = true }
            .controlSize(.regular)
            .disabled(updates.busy)
        }
        .padding(.vertical, 9).frame(minHeight: 46)
        if updates.record.checked != nil && !updates.busy {
          Divider()
          HStack {
            Spacer()
            Button("前往公開發行頁面 ↗") { openProject("/releases") }.buttonStyle(.link)
          }.frame(minHeight: 40)
        }
      }
      .padding(.horizontal, 16)
      .background { aboutCardBackground(radius: 12) }
      Text("僅在您同意後連線至 GitHub 查詢公開版本資訊，不會自動下載或安裝更新。")
        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 2)
    }
    .alert("允許檢查軟體更新？", isPresented: $showsUpdateConsent) {
      Button("取消", role: .cancel) {}
      Button("允許") { DispatchQueue.main.async { SengenUpdates.shared.checkAfterConsent() } }
    } message: {
      Text(SengenUpdates.consent)
    }
  }

  private var versionText: String {
    let version = "\(SengenAppVersion.compact) （組建 \(SengenAppVersion.build)）"
    return version
  }

  private func openProject(_ suffix: String) {
    guard let url = URL(string: "https://github.com/yorkson99-dev/sengen-ime" + suffix) else { return }
    NSWorkspace.shared.open(url)
  }

  private func aboutRow(_ title: String, symbol: String, detail: String, brand: String? = nil,
                        action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        if let brand {
          SengenCoreMark(id: brand, size: 22)
        } else {
          Image(systemName: symbol).frame(width: 22).accessibilityHidden(true)
        }
        Text(title).font(.callout.weight(.medium))
        Spacer(minLength: 8)
        if !detail.isEmpty {
          Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
      .padding(.vertical, 13)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }

  // Retain the two existing persisted preferences; no new key or migration
  // write on opening Settings, including previously stored false/false.
  private var shiftSelection: Binding<Int> {
    Binding(get: { (leftShift ? 1 : 0) | (rightShift ? 2 : 0) }, set: { value in
      guard (0...3).contains(value) else { return }
      leftShift = (value & 1) != 0
      rightShift = (value & 2) != 0
      PrefMgr.shared.togglingAlphanumericalModeWithLShift = leftShift
      PrefMgr.shared.togglingAlphanumericalModeWithRShift = rightShift
      SessionUI.shared.resyncShiftKeyUpCheckerSettings()
    })
  }
}


private struct SengenRightAlignedSwitchStyle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 12) {
      configuration.label
        .accessibilityHidden(true)
      Spacer(minLength: 0)
      Toggle(isOn: configuration.$isOn) { configuration.label }
        .toggleStyle(.switch)
        .labelsHidden()
    }
  }
}

struct SengenHelpSwitch<Trailing: View>: View {
  let title: String
  @Binding var isOn: Bool
  let explanation: String
  let trailing: Trailing
  @State private var showsExplanation = false

  init(_ title: String, isOn: Binding<Bool>, explanation: String, @ViewBuilder trailing: () -> Trailing) {
    self.title = title
    _isOn = isOn
    self.explanation = explanation
    self.trailing = trailing()
  }

  var body: some View {
    HStack(spacing: 8) {
      Text(title).accessibilityHidden(true)
      Button {
        showsExplanation.toggle()
      } label: {
        Image(systemName: "questionmark.circle")
          .foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(title + "說明"))
      .popover(isPresented: $showsExplanation, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
        Text(explanation)
          .font(.callout)
          .fixedSize(horizontal: false, vertical: true)
          .frame(width: 260, alignment: .leading)
          .padding(16)
      }
      Spacer(minLength: 0)
      trailing
      Toggle(title, isOn: $isOn)
        .toggleStyle(.switch)
        .labelsHidden()
    }
    .onDisappear { showsExplanation = false }
  }
}

extension SengenHelpSwitch where Trailing == EmptyView {
  init(_ title: String, isOn: Binding<Bool>, explanation: String) {
    self.init(title, isOn: isOn, explanation: explanation) { EmptyView() }
  }
}


// Architecture is a projection of the installed bundle. Never load a model to inspect it.
struct SengenModuleSnapshot {
  enum Status: String {
    case enabled = "啟用中", disabled = "已停用", bundled = "已封裝", pending = "尚未就緒", invalid = "資料異常"
  }
  struct Item {
    let id: String
    let title: String
    let version: String
    let status: Status
  }
  let items: [Item]

  init(manifest: Any?, memory: Bool, yukiba: Bool, splitReady: Bool? = nil) {
    guard let root = manifest as? [String: Any],
          root["schema"] as? String == "sengen.modules.v1",
          let entries = root["modules"] as? [String: Any] else {
      items = []
      return
    }
    let names = ["yukiba":"雪牙引擎", "chihane":"千羽辭庫", "personalization":"個人化記憶",
                 "functional":"功能字元", "interface":"操作介面", "setup":"安裝程式"]
    let order = ["yukiba", "chihane", "personalization", "functional", "interface"]
    let keys = (order + ["setup"]).filter { entries[$0] != nil }
    items = keys.map { key in
      let fields = entries[key] as? [String: String]
      let value = fields?["version"] ?? ""
      let valid = value.range(of: #"\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z"#, options: .regularExpression) != nil
      let status: Status
      if !valid || fields?["contract"]?.range(of: #"\A[1-9][0-9]*\z"#, options: .regularExpression) == nil {
        status = .invalid
      } else {
        switch key {
        case "chihane", "functional": status = splitReady.map { $0 ? .enabled : .pending } ?? .bundled
        case "interface": status = .enabled
        case "personalization": status = memory ? .enabled : .disabled
        case "yukiba": status = yukiba ? .enabled : .disabled
        default: status = .bundled
        }
      }
      return Item(id: key, title: names[key] ?? key, version: valid ? "v" + value : "未標記", status: status)
    }
  }
}

// Keep the native thumb without the opaque legacy track in light mode.
// Scope this to the diagram's own scroll view, including appearance changes.
private struct DiagramScrollStyle: NSViewRepresentable {
  @Environment(\.colorScheme) private var scheme
  final class Probe: NSView {
    weak var scroll: NSScrollView?
    var original: NSScroller.Style?
    var light = false
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      apply()
    }
    func restore() {
      if let original { scroll?.scrollerStyle = original }
      original = nil
      scroll = nil
    }
    func apply() {
      guard light, window != nil, let owner = enclosingScrollView else {
        restore()
        return
      }
      if scroll !== owner {
        restore()
        scroll = owner
        original = owner.scrollerStyle
      }
      if owner.scrollerStyle != .overlay { owner.scrollerStyle = .overlay }
    }
  }
  func makeNSView(context: Context) -> Probe { Probe() }
  func updateNSView(_ view: Probe, context: Context) {
    view.light = scheme == .light
    view.apply()
  }
  static func dismantleNSView(_ view: Probe, coordinator: ()) { view.restore() }
}

private struct SengenModulePage: View {
  let memory: Bool
  let showTechnology: (String) -> Void
  @State private var splitReady: Bool?

  private func refresh() {
    #if SENGEN_SPLIT_ASSETS
    splitReady = LXMgr.isCoreDBConnected
    #endif
  }

  var body: some View {
    SengenModuleDiagram(snapshot: SengenModuleSnapshot(
      manifest: Bundle.main.object(forInfoDictionaryKey: "SengenModuleVersions"),
      memory: memory, yukiba: SengenAppVersion.usesYukiba, splitReady: splitReady
    ), showTechnology: showTechnology)
    .background(DiagramScrollStyle().allowsHitTesting(false))
    .onAppear { refresh() }
    .onReceive(NotificationCenter.default.publisher(for: .sengenSplitConnectionChanged)) { note in
      if note.userInfo?["pending"] as? Bool == true { splitReady = false }
      else { refresh() }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
  }
}

private struct ModuleGlow: ViewModifier {
  let over: Bool
  let tint: Color
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.controlActiveState) private var activity
  func body(content: Content) -> some View {
    let active = over && activity == .key
    content
      .scaleEffect(active && !reduced ? 1.055 : 1)
      .shadow(color: tint.opacity(active ? 0.24 : 0), radius: 8)
      .animation(reduced || activity != .key ? nil : .easeOut(duration: 0.18), value: active)
  }
}

private struct AboutFrames: PreferenceKey {
  static let defaultValue: [String:CGRect] = [:]
  static func reduce(value: inout [String:CGRect], nextValue: () -> [String:CGRect]) {
    value.merge(nextValue(), uniquingKeysWith: { _,new in new })
  }
}

// This background shares the named motion space, outside the scrolling content.
// Convert at activation so the animation never follows subsequent mouse motion.
@MainActor
private struct AboutPointerSpace: NSViewRepresentable {
  @MainActor final class Reference {
    weak var view: NSView?
    var click: CGPoint? {
      guard let view, let window = view.window, let event = NSApp.currentEvent,
            event.window === window, event.type == .leftMouseUp || event.type == .leftMouseDown
      else { return nil }
      let p = view.convert(event.locationInWindow, from: nil)
      let rect = view.bounds
      guard rect.contains(p) else { return nil }
      return CGPoint(x: p.x - rect.minX, y: view.isFlipped ? p.y - rect.minY : rect.maxY - p.y)
    }
  }
  let reference: Reference
  func makeNSView(context: Context) -> NSView {
    let view = NSView(frame: .zero)
    reference.view = view
    return view
  }
  func updateNSView(_ view: NSView, context: Context) { reference.view = view }
}

private struct AboutMarkFrame: View {
  let id: String
  var body: some View {
    GeometryReader { proxy in
      Color.clear.preference(key: AboutFrames.self,
        value: [id:proxy.frame(in: .named("sengen.about.motion"))])
    }.allowsHitTesting(false)
  }
}

private struct AboutHoverMark: ViewModifier {
  let id: String
  let tint: Color
  @State private var inside = false
  func body(content: Content) -> some View {
    content.background(AboutMarkFrame(id: id))
      .modifier(ModuleGlow(over: inside, tint: tint))
      .contentShape(Rectangle())
      .onHover { inside = $0 }
  }
}

private enum AboutTiming {
  static let travel: Double = 0.39
  static let unfold: Double = 0.32
  static let move = Animation.timingCurve(0.22, 0.78, 0.24, 1, duration: travel)
}

// Animate a single, destination-sized image. The layout slot stays fixed so
// neither the source nor the animated image can feed back into measurement.
private struct AboutLanding<Mark: View>: View {
  let origin: CGRect?
  let size: CGFloat
  @ViewBuilder let mark: () -> Mark
  @State private var arrived = false

  var body: some View {
    GeometryReader { proxy in
      let target = proxy.frame(in: .named("sengen.about.motion"))
      let start = origin ?? target
      mark()
        .frame(width: size, height: size)
        .scaleEffect(arrived ? 1 : start.width / size)
        .offset(x: arrived ? 0 : start.midX-target.midX,
                y: arrived ? 0 : start.midY-target.midY)
        .animation(origin == nil ? nil : AboutTiming.move, value: arrived)
        .onAppear { arrived = true }
    }
    .frame(width: size, height: size)
    .allowsHitTesting(false)
  }
}

private struct AboutBranches<Content: View>: View {
  let animate: Bool
  @ViewBuilder let content: () -> Content
  @State private var expanded = false
  @State private var ready = false

  var body: some View {
    content()
      .mask(alignment: .top) {
        Rectangle().scaleEffect(x: 1, y: expanded || !animate ? 1 : 0, anchor: .top)
          .animation(animate ? .easeInOut(duration: AboutTiming.unfold) : nil, value: expanded)
      }
      .allowsHitTesting(!animate || ready)
      .accessibilityHidden(animate && !ready)
      .task(id: animate) {
        guard animate else { return }
        do {
          try await Task.sleep(nanoseconds: UInt64(AboutTiming.travel * 1_000_000_000))
          try Task.checkCancellation()
          expanded = true
          try await Task.sleep(nanoseconds: UInt64(AboutTiming.unfold * 1_000_000_000))
          try Task.checkCancellation()
          ready = true
        } catch { return }
      }
  }
}

private struct SengenCoreMark: View {
  let id: String
  let size: CGFloat
  private static let yukiba = artwork("YukibaBrand")
  private static let chihane = artwork("ChihaneBrand")

  private static func artwork(_ name: String) -> NSImage? {
    guard let url = Bundle.module.url(forResource: name, withExtension: "webp") else { return nil }
    return NSImage(contentsOf: url)
  }

  var body: some View {
    Group {
      if let image = (id == "yukiba" ? Self.yukiba : Self.chihane) {
        Image(nsImage: image).resizable().scaledToFit()
      } else {
        Image(systemName: id == "yukiba" ? "snowflake" : "leaf").resizable().scaledToFit()
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
  }
}

private struct SengenModuleDiagram: View {
  typealias Item = SengenModuleSnapshot.Item
  let snapshot: SengenModuleSnapshot
  var showTechnology: ((String) -> Void)? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.controlActiveState) private var activity
  @State private var hovered: String?
  @FocusState private var focused: String?
  @State private var visible = false
  @State private var entrance: CFTimeInterval?

  @State private var selected: String?
  @Environment(\.colorScheme) private var scheme


  private func symbol(_ id: String) -> String {
    switch id {
    case "yukiba": return "snowflake"
    case "chihane": return "leaf"
    case "interface": return "macwindow"
    case "personalization": return "brain"
    case "functional": return "character.textbox"
    default: return "puzzlepiece.extension"
    }
  }

  private func explanation(_ id: String) -> String {
    switch id {
    case "yukiba": return "解析注音，依照語境組字並排列候選字詞。"
    case "chihane": return "提供臺灣繁體中文詞彙、注音及詞頻資料。"
    case "interface": return "顯示組字與候選字，也可查詢千羽讀音及管理選字記憶。"
    case "personalization": return "根據選字習慣調整候選排序及管理個人化記憶。"
    case "functional": return "提供標點符號與特殊字元。"
    default: return "此擴充模組已列入本次封裝清冊。"
    }
  }

  private func node(_ item: Item, width: CGFloat) -> some View {
    let core = item.id == "yukiba" || item.id == "chihane"
    let tint: Color = item.id == "yukiba" ? .blue : (item.id == "chihane" ? .teal : .secondary)
    let enhanced = scheme == .light && core
    let cardColor = enhanced && item.id == "chihane" ? Color(red: 0.02, green: 0.68, blue: 0.46) : tint
    let fillAlpha: Double = core ? 0.17 : 0.12
    let borderAlpha: Double = enhanced ? (core ? 0.52 : 0.36) : (core ? 0.42 : 0.22)
    let status: Color = item.status == .enabled ? .green : (item.status == .invalid ? .red : .secondary)
    let active = selected == item.id || (selected == nil && focused == item.id)
    let over = hovered == item.id && activity == .key
    let shape = RoundedRectangle(cornerRadius: core ? 14 : 12, style: .continuous)
    return Button {
      if core { showTechnology?(item.id); return }
      selected = selected == item.id ? nil : item.id
    } label: {
      VStack(spacing: 5) {
        if core {
          SengenCoreMark(id: item.id, size: 32)
            .background(AboutMarkFrame(id: "diagram." + item.id))
        } else {
          Image(systemName: symbol(item.id))
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Color(red: 0.46, green: 0.55, blue: 0.65))
        }
        Text(item.title).font(.system(size: core ? 16 : 12, weight: .semibold))
          .lineLimit(1).minimumScaleFactor(0.8)
        if core {
          Text(item.id == "yukiba" ? "YUKIBA" : "CHIHANE")
            .tracking(2).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
        }
        HStack(spacing: 5) {
          Circle().fill(status).frame(width: 6, height: 6)
          Text(item.status.rawValue).font(.caption).foregroundStyle(status)
        }
      }
      .frame(width: width, height: core ? 118 : 72)
      .background {
        shape.fill(Color(nsColor: .controlBackgroundColor)).shadow(color: .black.opacity(0.08), radius: 4, y: 2)
        if enhanced { shape.fill(cardColor.opacity(fillAlpha)) }
      }
      .overlay {
        if !enhanced {
          shape.fill(tint.opacity(core ? 0.13 : 0.035)).allowsHitTesting(false)
        }
      }
      .overlay(shape.stroke(cardColor.opacity(borderAlpha)).allowsHitTesting(false))
      .overlay(shape.inset(by: -3).stroke(Color.accentColor.opacity(active ? 0.78 : 0), lineWidth: 2))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .focused($focused, equals: item.id)
    .accessibilityLabel(Text(item.title))
    .accessibilityValue(Text(item.status.rawValue + "，" + item.version))
    .accessibilityHint(Text(core ? "開啟技術說明" : "切換固定顯示"))
    .modifier(ModuleGlow(over: over, tint: tint))
    .onHover { inside in
      if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
    }
  }

  // Logical feature relationships, not per-key traffic. The reverse lookup
  // and memory editor paths bypass the decoder. Split assets share LXFacade.
  private nonisolated struct Edge: Equatable {
    let points: [CGPoint]
    let enabled: Bool
    let teal: Bool
  }

  private struct Traces: NSViewRepresentable {
    let edges: [Edge]
    let height: CGFloat
    let animate: Bool
    let entrance: CFTimeInterval?

    final class Surface: NSView {
      var drawn: [Edge] = []
      var running = false
      var diagramHeight: CGFloat = 0
      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewWillMove(toWindow newWindow: NSWindow?) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
          NotificationCenter.default.addObserver(self, selector: #selector(syncVisibility(_:)),
            name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
        }
      }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateVisibility()
      }

      @objc private func syncVisibility(_ note: Notification) { updateVisibility() }

      private func updateVisibility() {
        layer?.speed = window?.occlusionState.contains(.visible) == true ? 1 : 0
      }
    }

    func makeNSView(context: Context) -> Surface {
      let view = Surface(frame: .zero)
      view.wantsLayer = true
      return view
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
      view.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    func updateNSView(_ view: Surface, context: Context) {
      guard let root = view.layer, view.drawn != edges || view.running != animate || view.diagramHeight != height else { return }
      view.diagramHeight = height
      view.drawn = edges
      view.running = animate
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }
      root.sublayers?.forEach { $0.removeFromSuperlayer() }
      for (index, edge) in edges.enumerated() {
        // AppKit's unflipped layer has its origin at the lower left.
        let points = edge.points.map { CGPoint(x: $0.x, y: height - $0.y) }
        let path = CGMutablePath()
        path.move(to: points[0])
        for i in stride(from: 1, to: points.count, by: 3) {
          path.addCurve(to: points[i + 2], control1: points[i], control2: points[i + 1])
        }
        let ink = edge.teal ? NSColor.systemTeal : NSColor.systemBlue
        let line = CAShapeLayer()
        line.path = path
        line.fillColor = nil
        line.strokeColor = (edge.enabled ? ink : NSColor.systemGray).withAlphaComponent(0.42).cgColor
        line.lineWidth = 1.4
        line.lineCap = .round
        if !edge.enabled { line.lineDashPattern = [4, 4] }
        root.addSublayer(line)
        let now = CACurrentMediaTime()
        let outer = points.count == 7
        let drawDuration = outer ? 0.34 : 0.21
        let drawStart = (entrance ?? 0) + 0.46 + Double(index) * 0.05
        let drawEnd = drawStart + drawDuration
        if animate && entrance != nil && now < drawEnd {
          let reveal = CABasicAnimation(keyPath: "strokeEnd")
          reveal.fromValue = 0
          reveal.toValue = 1
          reveal.beginTime = drawStart
          reveal.duration = drawDuration
          reveal.fillMode = .backwards
          reveal.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          line.add(reveal, forKey: "entrance")
        }
        guard animate && edge.enabled else { continue }

        let duration = outer ? 3.4 : 1.55 + Double(index % 3) * 0.19
        let epoch = entrance == nil ? now - Double(index) * 0.51 : drawEnd + 0.04
        let trail = CAShapeLayer()
        trail.path = path
        trail.fillColor = nil
        trail.strokeColor = ink.withAlphaComponent(0.88).cgColor
        trail.lineCap = .round
        trail.lineWidth = 2.5
        trail.strokeEnd = 0
        let start = CABasicAnimation(keyPath: "strokeStart")
        start.fromValue = 0
        start.toValue = 1
        start.beginTime = duration * 0.19
        start.duration = duration * 0.81
        let end = CABasicAnimation(keyPath: "strokeEnd")
        end.fromValue = 0
        end.toValue = 1
        end.duration = duration * 0.81
        end.fillMode = .forwards
        let group = CAAnimationGroup()
        group.animations = [start, end]
        group.duration = duration
        group.repeatCount = .infinity
        group.beginTime = epoch
        root.addSublayer(trail)
        trail.add(group, forKey: "trail")

        let spark = CALayer()
        spark.bounds = CGRect(x: 0, y: 0, width: 5, height: 5)
        spark.cornerRadius = 2.5
        spark.backgroundColor = NSColor.white.cgColor
        spark.borderColor = ink.cgColor
        spark.borderWidth = 0.8
        spark.shadowColor = ink.cgColor
        spark.shadowRadius = 4
        spark.shadowOffset = .zero
        spark.shadowOpacity = 1
        spark.shadowPath = CGPath(ellipseIn: spark.bounds, transform: nil)
        spark.opacity = 0
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.calculationMode = .paced
        move.duration = duration * 0.81
        move.fillMode = .forwards
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.12, 0.82, 1]
        fade.duration = move.duration
        let pulse = CAAnimationGroup()
        pulse.animations = [move, fade]
        pulse.beginTime = epoch
        pulse.duration = duration
        pulse.repeatCount = .infinity
        root.addSublayer(spark)
        spark.add(pulse, forKey: "spark")
      }
    }
  }

  private func packageRow(_ title: String, symbol: String, version: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Color.accentColor)
        .frame(width: 20).accessibilityHidden(true)
      Text(title).font(.callout.weight(.medium))
      Spacer()
      Text(version).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
    }.frame(minHeight: 46)
  }

  private var hasBase: Bool { snapshot.items.contains { ["interface","yukiba","chihane","personalization","functional"].contains($0.id) } }
  private var diagramHeight: CGFloat { hasBase ? 332 : 0 }

  private func topology(_ modules: [Item], width: CGFloat) -> some View {
    let small = min(width * 0.22, 120)
    let large = min(width * 0.38, 208)
    let left = width * 0.25
    let right = width * 0.75
    let positions: [String: CGPoint] = [
      "interface": .init(x: width / 2, y: 44),
      "yukiba": .init(x: left, y: 166), "chihane": .init(x: right, y: 166),
      "personalization": .init(x: left, y: 288), "functional": .init(x: right, y: 288)
    ]
    let mid = width / 2
    // Order the three UI paths first, then the shared and lower links.
    // Each route uses one or two cubic segments for both drawing and travel.
    let upperX = mid - small * 0.30
    let lowerX = left + large * 0.22
    let gapX = left + large / 2
    let routes: [(String, String, [CGPoint])] = [
      ("interface", "yukiba", [
        CGPoint(x: upperX, y: 80), CGPoint(x: upperX, y: 98),
        CGPoint(x: lowerX, y: 89), CGPoint(x: lowerX, y: 107)
      ]),
      ("interface", "chihane", [
        CGPoint(x: width - upperX, y: 80), CGPoint(x: width - upperX, y: 98),
        CGPoint(x: width - lowerX, y: 89), CGPoint(x: width - lowerX, y: 107)
      ]),
      ("interface", "personalization", [
        CGPoint(x: mid - small / 2, y: 44), CGPoint(x: 8, y: 44),
        CGPoint(x: 8, y: 64), CGPoint(x: 8, y: 166),
        CGPoint(x: 8, y: 253), CGPoint(x: 8, y: 288), CGPoint(x: left - small / 2, y: 288)
      ]),
      ("yukiba", "chihane", [
        CGPoint(x: gapX, y: 166), CGPoint(x: mid, y: 155),
        CGPoint(x: mid, y: 177), CGPoint(x: width - gapX, y: 166)
      ]),
      ("yukiba", "personalization", [
        CGPoint(x: left + 16, y: 225), CGPoint(x: left + 16, y: 241),
        CGPoint(x: left, y: 236), CGPoint(x: left, y: 252)
      ]),
      ("chihane", "functional", [
        CGPoint(x: right - 16, y: 225), CGPoint(x: right - 16, y: 241),
        CGPoint(x: right, y: 236), CGPoint(x: right, y: 252)
      ])
    ]
    let edges: [Edge] = routes.compactMap { a, b, points in
      guard let first = modules.first(where: { $0.id == a }),
            let last = modules.first(where: { $0.id == b }) else { return nil }
      return Edge(points: points, enabled: first.status == .enabled && last.status == .enabled,
                  teal: a == "chihane" || b == "chihane")
    }
    return ZStack(alignment: .topLeading) {
      Traces(edges: edges, height: diagramHeight, animate: visible && !reduceMotion && activity == .key, entrance: entrance)
        .opacity(visible || reduceMotion ? 1 : 0)
        .frame(width: width, height: diagramHeight)
        .allowsHitTesting(false).accessibilityHidden(true)
      ForEach(modules, id: \.id) { item in
        if let point = positions[item.id] {
          let core = item.id == "yukiba" || item.id == "chihane"
          let delay = item.id == "interface" ? 0.065 : (core ? 0.105 : 0.15)
          let expanded = visible || reduceMotion
          node(item, width: core ? large : small)
            .scaleEffect(expanded ? 1 : 0.14)
            .opacity(expanded ? 1 : 0)
            .position(expanded ? point : CGPoint(x: mid, y: 166))
            .animation(visible && entrance != nil
              ? .timingCurve(0.22, 0.78, 0.25, 1, duration: 0.34).delay(delay) : nil,
              value: visible)
        }
      }
      if !reduceMotion {
        SengenBrandMark()
          .frame(width: 72, height: 72)
          .scaleEffect(visible ? 0.72 : 1)
          .opacity(visible ? 0 : 1)
          .position(x: mid, y: 166)
          .animation(visible && entrance != nil ? .easeInOut(duration: 0.23).delay(0.09) : nil,
                     value: visible)
          .allowsHitTesting(false).accessibilityHidden(true)
      }
    }.frame(width: width, height: diagramHeight)
  }

  @ViewBuilder private func detail(_ modules: [Item]) -> some View {
    let target = selected.flatMap { id in modules.contains { $0.id == id } ? id : nil } ?? hovered ?? focused
    if let item = modules.first(where: { $0.id == target }) {
      HStack {
        if item.id == "yukiba" || item.id == "chihane" {
          SengenCoreMark(id: item.id, size: 20)
          Text(item.title).font(.headline)
        } else {
          Label(item.title, systemImage: symbol(item.id)).font(.headline)
        }
        if selected != nil { Image(systemName: "pin.fill").foregroundStyle(Color.accentColor).accessibilityLabel("已固定") }
        Spacer()
        Text("版本 " + item.version).foregroundStyle(.secondary)
      }
      Text(explanation(item.id)).font(.callout).foregroundStyle(.secondary)
    } else {
      HStack {
        Text("川源輸入法").font(.headline)
        Spacer()
        Text("\(modules.filter { $0.status == .enabled }.count) / \(modules.count) 個模組啟用")
          .foregroundStyle(.secondary)
      }
      Text("雪牙引擎與千羽辭庫分別提供語意運算及語言資料。點選模組查看資訊。").font(.callout).foregroundStyle(.secondary)
    }
  }

  var body: some View {
    let modules = snapshot.items.filter { $0.id != "setup" }
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 10) {
        if modules.isEmpty {
          Text("無法讀取模組清冊。")
        } else {
          GeometryReader { proxy in topology(modules, width: proxy.size.width) }
            .frame(height: diagramHeight)
          Divider()
          detail(modules)
        }
      }
      .padding(16).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
      if hasBase || snapshot.items.contains(where: { $0.id == "setup" }) {
      Text("發行配套").font(.headline).padding(.top, 10)
      VStack(spacing: 0) {
        if let setup = snapshot.items.first(where: { $0.id == "setup" }) {
          packageRow("安裝程式", symbol: "shippingbox", version: setup.version)
        }
        if let bundleID = Bundle.main.bundleIdentifier,
           let service = Bundle(url: Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/SengenUpdateChecker.xpc")),
           service.bundleIdentifier == bundleID + ".UpdateChecker" {
          if snapshot.items.contains(where: { $0.id == "setup" }) { Divider() }
          if let path = service.executablePath, FileManager.default.isExecutableFile(atPath: path),
             let version = service.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            packageRow("更新查詢程式", symbol: "arrow.triangle.2.circlepath", version: "v" + version)
          } else {
            packageRow("更新查詢程式", symbol: "exclamationmark.triangle", version: "封裝異常")
          }
        }
      }
      .padding(.horizontal, 16)
      .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.18)))
      }
      Text("點選雪牙或千羽可開啟技術說明；其他模組可固定顯示資訊。")
        .font(.caption).foregroundStyle(.secondary)
    }
    .task {
      guard !visible else { return }
      // Give the centred mark a rendered frame before moving the nodes.
      if !reduceMotion && activity == .key {
        do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
      }
      guard !Task.isCancelled else { return }
      entrance = !reduceMotion && activity == .key ? CACurrentMediaTime() : nil
      visible = true
    }
    .onChange(of: modules.map(\.id)) { ids in
      if let id = selected, !ids.contains(id) { selected = nil }
      if let id = hovered, !ids.contains(id) { hovered = nil }
    }
    .onChange(of: activity) { state in
      if state != .key { entrance = nil }
    }
    .onChange(of: reduceMotion) { reduced in
      if reduced { entrance = nil }
    }
    .onDisappear {
      entrance = nil
      visible = false
      hovered = nil
    }
  }
}
