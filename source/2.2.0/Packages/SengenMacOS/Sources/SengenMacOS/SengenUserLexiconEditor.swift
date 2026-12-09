// 川源注音：使用者詞庫的欄位式管理介面。
// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// 只重寫使用者確實編輯的記錄，其餘原始行（包含 pragma、註解、空白行）照原樣保留。
struct SengenPhraseRecord: Identifiable, Equatable {
  var lineIndex: Int
  var word: String
  var reading: String
  var weight: String
  var notes: String

  var id: Int { lineIndex }

  init(lineIndex: Int, word: String, reading: String, weight: String = "", notes: String = "") {
    self.lineIndex = lineIndex
    self.word = word
    self.reading = reading
    self.weight = weight
    self.notes = notes
  }

  init?(line: String, lineIndex: Int) {
    guard let first = line.first, first != "#", !first.isWhitespace else { return nil }
    let columns = line.split(maxSplits: 2, omittingEmptySubsequences: true) { $0.isWhitespace }
    guard columns.count >= 2 else { return nil }
    let word = String(columns[0])
    let reading = String(columns[1])
    guard !reading.hasPrefix("#") else { return nil }

    var weight = ""
    var notes = columns.count > 2 ? String(columns[2]) : ""
    let trailing = notes.split(maxSplits: 1, omittingEmptySubsequences: true) { $0.isWhitespace }
    if let firstTrailing = trailing.first, let value = Double(firstTrailing), value.isFinite {
      weight = String(firstTrailing)
      notes = trailing.count > 1 ? String(trailing[1]) : ""
    }
    if notes.hasPrefix("#") { notes.removeFirst() }
    self.init(lineIndex: lineIndex, word: word, reading: reading, weight: weight, notes: notes)
  }

  var formattedLine: String {
    var fields = [word, reading]
    if !weight.isEmpty { fields.append(weight) }
    if !notes.isEmpty { fields.append("#" + notes) }
    return fields.joined(separator: " ")
  }
}

struct SengenPhraseDocument {
  private(set) var lines: [String]

  init(source: String) {
    lines = source.components(separatedBy: "\n")
  }

  var source: String { lines.joined(separator: "\n") }

  var records: [SengenPhraseRecord] {
    lines.enumerated().compactMap { index, line in
      SengenPhraseRecord(line: line, lineIndex: index)
    }
  }

  @discardableResult
  mutating func upsert(_ record: SengenPhraseRecord, replacing index: Int?) -> Int {
    if let index, lines.indices.contains(index) {
      lines[index] = record.formattedLine
      return index
    }
    let index = lines.last == "" ? lines.count - 1 : lines.count
    if lines.count == 1, lines[0].isEmpty {
      lines[0] = record.formattedLine
    } else {
      lines.insert(record.formattedLine, at: index)
    }
    return index
  }

  /// Scan on explicit load/save, never on every keystroke. Keep comments and the first entry.
  @discardableResult
  mutating func removeDuplicates() -> Int {
    var seen = Set<String>()
    var removed = 0
    lines = lines.enumerated().compactMap { index, line in
      guard let record = SengenPhraseRecord(line: line, lineIndex: index) else { return line }
      let key = record.word.precomposedStringWithCanonicalMapping + "\u{1F}" + record.reading.precomposedStringWithCanonicalMapping
      guard seen.insert(key).inserted else { removed += 1; return nil }
      return line
    }
    return removed
  }

  mutating func remove(at index: Int) {
    guard lines.indices.contains(index) else { return }
    lines.remove(at: index)
    if lines.isEmpty { lines = [""] }
  }
}

@MainActor
struct SengenUserLexiconEditor: View {
  var rareCharacterOnly = false
  @Environment(\.dismiss) private var dismiss
  @State private var inputMode: Shared.InputMode = .imeModeCHT
  @State private var document = SengenPhraseDocument(source: "")
  @State private var originalSource: String?
  @State private var searchText = ""
  @State private var selectedIndex: Int?
  @State private var word = ""
  @State private var reading = ""
  @State private var weight = ""
  @State private var notes = ""
  @State private var status = ""
  @State private var statusIsError = false
  @State private var confirmDelete = false
  @State private var confirmClearManual = false
  @State private var showWordDialog = false
  @State private var showSaveError = false
  @State private var saveError = ""
  @State private var editingBatch: SengenProfileLexicon.Source?
  @State private var imported = false
  @State private var selectedBatch = ""
  @State private var confirmRemoveBatch = false
  @State private var importedRecords = [SengenPhraseRecord]()

  private var batches: [SengenProfileLexicon.Source] {
    SengenProfileLexicon.importedSources.sorted { ($0.importedAt ?? .distantPast) > ($1.importedAt ?? .distantPast) }
  }

  private var currentBatch: SengenProfileLexicon.Source? {
    batches.first { $0.id == selectedBatch }
  }

  private var filteredRecords: [SengenPhraseRecord] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    let records = imported ? importedRecords : manualDisplayRecords
    guard !query.isEmpty else { return records }
    return records.filter {
      $0.word.localizedCaseInsensitiveContains(query)
        || $0.reading.localizedCaseInsensitiveContains(query)
        || $0.notes.localizedCaseInsensitiveContains(query)
    }
  }

  var body: some View {
    if rareCharacterOnly {
      rareCharacterManager
    } else {
      editorBody
    }
  }

  private var rareCharacterRecords: [SengenPhraseRecord] {
    document.records.filter { Self.isSingleHan($0.word) }
  }

  private var rareCharacterManager: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("候選罕用字").font(.title3.bold())
      Text("顯示繁體中文使用者詞庫中的單字，包含先前加入的罕用字。")
        .font(.caption).foregroundStyle(.secondary)
      GroupBox {
        VStack(spacing: 0) {
          rareCharacterColumns("字詞", "注音")
            .font(.caption.bold()).foregroundStyle(.secondary)
          Divider()
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(rareCharacterRecords) { record in
                rareCharacterColumns(record.word, record.reading)
                  .background(selectedIndex == record.id ? Color.accentColor.opacity(0.17) : .clear)
                  .contentShape(Rectangle())
                  .onTapGesture(count: 2) { openEditor(record) }
                  .simultaneousGesture(TapGesture().onEnded { select(record) })
                Divider()
              }
            }
          }
          .frame(minHeight: 120)
          Divider()
          rareCharacterActions
        }
      }
      if !status.isEmpty {
        Text(status).font(.caption)
          .foregroundStyle(statusIsError ? Color.red : Color.secondary)
      }
      HStack {
        Spacer()
        Button("重新載入") { reload() }
        Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }
    .padding(24)
    .frame(width: 500, height: 340)
    .onAppear { reload() }
    .sheet(isPresented: $showWordDialog) { wordDialog }
    .alert("確定要刪除這個候選字？", isPresented: $confirmDelete) {
      Button("取消", role: .cancel) {}
      Button("刪除", role: .destructive) { removeSelected() }
    }
  }

  private static func isSingleHan(_ value: String) -> Bool {
    value.count == 1 && value.unicodeScalars.first?.properties.isIdeographic == true
  }

  private var editorBody: some View {
    VStack(alignment: .leading, spacing: 12) {
      SengenSection(title: "編輯詞庫", symbol: "square.and.pencil") {
        VStack(alignment: .leading, spacing: 8) {
          editorContents
          if statusIsError {
            Label(status, systemImage: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.red)
          }
        }
      }
      SengenSection(title: "匯入與匯出", symbol: "square.and.arrow.up.on.square") {
        importExportContents
      }
    }
    .sheet(isPresented: $showWordDialog) {
      wordDialog
    }
    .alert("字詞尚未儲存", isPresented: $showSaveError) {
      Button("確定", role: .cancel) {}
    } message: { Text(saveError) }
    .onAppear { reload(); consumeMenuAction() }
    .onReceive(NotificationCenter.default.publisher(for: SengenLexiconActions.notification)) { _ in consumeMenuAction() }
    .onChange(of: selectedBatch) { _ in loadBatchRecords() }
    .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SengenLexicon.Reload"))) { _ in reload() }
    .onChange(of: inputMode) { _ in reload() }
    .onChange(of: imported) { enabled in
      if enabled { inputMode = .imeModeCHT }
      reload()
    }
    .alert("清空使用者自建詞庫？", isPresented: $confirmClearManual) {
      Button("取消", role: .cancel) {}
      Button("清空詞庫", role: .destructive) { clearManualLexicon() }
    } message: {
      Text("將移除目前語言（\(inputMode == .imeModeCHT ? "繁體中文" : "簡體中文")）的 \(document.records.count) 筆自建字詞，包含其中的候選罕用字。清空前會備份原始檔。")
    }
    .alert("移除整批匯入語料？", isPresented: $confirmRemoveBatch) {
      Button("取消", role: .cancel) {}
      Button("確認移除", role: .destructive) {
        guard let batch = currentBatch else { return }
        do {
          try SengenProfileLexicon.removeImportedSource(id: batch.id)
          selectedBatch = ""
          reload()
          report("已移除此批次語料，自建詞及其他批次保留。")
        } catch { report("移除失敗：\(error.localizedDescription)", error: true) }
      }
    } message: { Text("移除「\(currentBatch?.filename ?? "舊版匯入語料")」及此批次的語境統計。") }
    .alert("確定要刪除這個字詞？", isPresented: $confirmDelete) {
      Button("刪除", role: .destructive) { removeSelected() }
      Button("取消", role: .cancel) {}
    } message: {
      Text(imported ? "刪除後將儲存於目前匯入批次；其他批次與自建詞保留。" : "刪除後將寫入使用者詞庫。")
    }
  }

  private var manualDisplayRecords: [SengenPhraseRecord] {
    document.records.filter { inputMode != .imeModeCHT || !Self.isSingleHan($0.word) }
  }


  private var editorContents: some View {
    VStack(alignment: .leading, spacing: 12) {
      Picker("", selection: $imported) {
        Text("使用者自建").tag(false)
        Text("匯入語料").tag(true)
      }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("詞庫分頁")
      HStack(spacing: 10) {
        if imported {
          Picker("匯入檔案", selection: $selectedBatch) {
            if batches.isEmpty { Text("尚無匯入語料").tag("") }
            ForEach(batches, id: \.id) { source in
              Text(source.filename ?? "舊版匯入語料（未記錄檔名）").tag(source.id)
            }
          }.frame(maxWidth: 310)
          if let batch = currentBatch {
            Text(batch.importedAt.map { $0.formatted(date: .numeric, time: .shortened) } ?? "日期未記錄")
              .font(.caption).foregroundStyle(.secondary)
          }
        } else {
          Picker("語言", selection: $inputMode) {
            Text("繁體中文").tag(Shared.InputMode.imeModeCHT)
            Text("簡體中文").tag(Shared.InputMode.imeModeCHS)
          }.frame(width: 150)
        }
        TextField("搜尋字詞、注音或備註", text: $searchText)
          .textFieldStyle(.roundedBorder)
        Button {
          reload()
        } label: {
          Label("重新載入", systemImage: "arrow.clockwise")
        }
        .help("重新讀取磁碟詞庫，包含在輸入時以 Shift＋方向鍵新增的詞語")
      }

      GroupBox {
        VStack(spacing: 0) {
          HStack(spacing: 12) {
            Text("字詞").frame(maxWidth: .infinity, alignment: .leading)
            Text("注音").frame(maxWidth: .infinity, alignment: .leading)
            Text("權重").frame(width: 60, alignment: .leading)
          }
          .font(.caption.bold())
          .foregroundColor(.secondary)
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          Divider()
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(filteredRecords) { record in
                  HStack(spacing: 12) {
                    Text(record.word)
                      .frame(maxWidth: .infinity, alignment: .leading)
                    Text(record.reading)
                      .frame(maxWidth: .infinity, alignment: .leading)
                      .lineLimit(1)
                      .truncationMode(.middle)
                    Text(record.weight.isEmpty ? "—" : record.weight)
                      .frame(width: 60, alignment: .leading)
                  }
                  .font(.system(size: 12))
                  .padding(.horizontal, 10)
                  .padding(.vertical, 7)
                  .frame(maxWidth: .infinity)
                  .background(selectedIndex == record.id ? Color.accentColor.opacity(0.17) : Color.clear)
                  .contentShape(Rectangle())
                
                .onTapGesture(count: 2) { openEditor(record) }
                .simultaneousGesture(TapGesture(count: 1).onEnded { select(record) })

                Divider()
              }
              if filteredRecords.isEmpty {
                Text("目前沒有符合條件的詞語")
                  .foregroundColor(.secondary)
                  .frame(maxWidth: .infinity)
                  .padding(18)
              }
            }
          }
          .frame(height: 170)
          Divider()
          tableActions(allowsAdding: !imported)
        }
      } label: {
        HStack {
          Label(imported ? "匯入語料" : "使用者自建", systemImage: "text.book.closed")
          Spacer()
          Text("\(imported ? importedRecords.count : manualDisplayRecords.count) 筆")
            .font(.caption)
            .foregroundColor(.secondary)
        }
      }

    }
  }

  private func rareCharacterColumns(_ word: String, _ reading: String) -> some View {
    HStack(spacing: 12) {
      Text(word).frame(maxWidth: .infinity, alignment: .leading)
      Text(reading).frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
  }

  private var rareCharacterActions: some View {
    HStack(spacing: 0) {
      Button {
        resetForm()
        editingBatch = nil
        showWordDialog = true
      } label: {
        Image(systemName: "plus").frame(width: 23, height: 23).contentShape(Rectangle())
      }
      .accessibilityLabel("新增罕用字")
      Divider().frame(height: 15)
      Button {
        confirmDelete = true
      } label: {
        Image(systemName: "minus").frame(width: 23, height: 23).contentShape(Rectangle())
      }
      .accessibilityLabel("刪除選取罕用字")
      .disabled(selectedIndex == nil)
      Spacer(minLength: 0)
    }
    .buttonStyle(.borderless)
    .font(.system(size: 11, weight: .semibold))
    .padding(.leading, 2)
  }

  private func tableActions(allowsAdding: Bool) -> some View {
    HStack(spacing: 8) {
      if allowsAdding {
        Button {
          resetForm()
          editingBatch = nil
          showWordDialog = true
        } label: {
          Text("新增字詞…")
        }
      }
      Button(role: .destructive) {
        confirmDelete = true
      } label: {
        Text("刪除選取字詞…")
      }
      .disabled(selectedIndex == nil)
      Spacer(minLength: 0)
      tableFileActions
    }
    .buttonStyle(.bordered)
    .padding(.horizontal, 4)
    .padding(.vertical, 4)
  }

  private var importExportContents: some View {
    VStack(alignment: .leading, spacing: 10) {
      // Normal settings width uses one row. At a narrow width the controls
      // wrap into two groups instead of truncating button labels.
      if #available(macOS 13.0, *) {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .top, spacing: 16) {
            backupLexiconControls
            Spacer(minLength: 12)
            externalLexiconControls
          }
          VStack(alignment: .leading, spacing: 12) {
            backupLexiconControls
            externalLexiconControls
          }
        }
      } else {
        // macOS 12 lacks ViewThatFits; preserve access to every control.
        VStack(alignment: .leading, spacing: 12) {
          backupLexiconControls
          externalLexiconControls
        }
      }
      Text("川源備份依來源匯入。外部詞庫另存為獨立語料批次。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private var backupLexiconControls: some View {
    VStack(alignment: .leading, spacing: 9) {
      Label("備份詞庫", systemImage: "archivebox")
        .font(.caption).foregroundStyle(.secondary)
      HStack {
        Button { importSengenLexicon() } label: {
          Label("匯入川源詞庫…", systemImage: "square.and.arrow.down")
        }
        Button { exportJSON() } label: {
          Label("匯出川源詞庫…", systemImage: "square.and.arrow.up")
        }
      }
    }.fixedSize(horizontal: true, vertical: false)
  }

  private var externalLexiconControls: some View {
    VStack(alignment: .leading, spacing: 9) {
      Label("外部詞庫", systemImage: "books.vertical")
        .font(.caption).foregroundStyle(.secondary)
      HStack {
        Button {
          guard SengenCorpusImporter.show() != nil else { return }
          imported = true
          selectedBatch = ""
          reload()
        } label: {
          Label("匯入語料…", systemImage: "doc.badge.plus")
        }
        Button { inputMode = .imeModeCHT; reload(); importVChewingPhrases() } label: {
          Label("匯入唯音詞庫…", systemImage: "book")
        }
      }
    }.fixedSize(horizontal: true, vertical: false)
  }

  private var tableFileActions: some View {
    HStack(spacing: 8) {
      if imported {
        Button("移除整批語料…", role: .destructive) { confirmRemoveBatch = true }
          .disabled(currentBatch == nil)
      } else {
        Button("清空詞庫...", role: .destructive) { confirmClearManual = true }
          .disabled(originalSource == nil || document.records.isEmpty)
      }
    }
    .buttonStyle(.bordered)
  }

  private func openEditor(_ record: SengenPhraseRecord) {
    select(record)
    editingBatch = imported ? currentBatch : nil
    saveError = ""
    showWordDialog = true
  }

  @ViewBuilder
  private var wordDialog: some View {
    if SengenAppearanceSettings.reduceTransparency {
      wordDialogContent.background(Color(nsColor: .windowBackgroundColor))
    } else if #available(macOS 26.0, *) {
      wordDialogContent.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
    } else {
      wordDialogContent.background(.ultraThinMaterial)
    }
  }

  private var wordDialogContent: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(rareCharacterOnly ? (selectedIndex == nil ? "加入候選罕用字" : "編輯候選罕用字") : (selectedIndex == nil ? "新增字詞" : "編輯字詞")).font(.title3.bold())
      Text(rareCharacterOnly ? "輸入一個漢字與注音。系統能辨識讀音時會自動填入，你也可以手動輸入。" : "新增字詞時會自動填入注音；你也可以修改注音與權重。")
        .foregroundStyle(.secondary)
      TextField("字詞", text: $word).textFieldStyle(.roundedBorder)
        .onChange(of: word) { value in
          guard selectedIndex == nil else { return }
          reading = (try? SengenWordReading.infer(value.trimmingCharacters(in: .whitespacesAndNewlines)).joined(separator: "-")) ?? ""
        }
        .onSubmit { saveWordDialog() }
      TextField("注音（各音節以 - 分隔）", text: $reading).textFieldStyle(.roundedBorder)
      if !rareCharacterOnly {
        TextField("權重（留空、0 或負數）", text: $weight).textFieldStyle(.roundedBorder)
      }
      if !saveError.isEmpty { Text(saveError).font(.callout).foregroundColor(.red) }
      HStack {
        Spacer()
        Button("取消") { closeWordDialog() }.keyboardShortcut(.cancelAction)
        Button("儲存字詞") { saveWordDialog() }.buttonStyle(.borderedProminent)
      }
    }.padding(24).frame(width: 380)
      .onAppear { saveError = "" }
  }

  private func closeWordDialog() {
    showWordDialog = false
  }

  private func saveWordDialog() {
    do {
      let value = word.trimmingCharacters(in: .whitespacesAndNewlines)
      if rareCharacterOnly,
         !Self.isSingleHan(value) {
        saveError = "請輸入一個漢字。"
        return
      }
      if reading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        reading = try SengenWordReading.infer(value).joined(separator: "-")
      }
      word = value
      if imported { try saveImportedTerm() } else { save() }
      if statusIsError { saveError = status; return }
      closeWordDialog()
    } catch {
      saveError = error.localizedDescription
    }
  }

  private func importVChewingPhrases() {
    guard inputMode == .imeModeCHT, originalSource != nil else {
      report("請先切換至繁體中文詞庫並完成載入。", error: true)
      return
    }
    let panel = NSOpenPanel()
    panel.title = "匯入唯音個人詞庫"
    panel.message = "選擇唯音匯出的 userdata-cht.txt。另存至匯入語料，略過重複字詞，不改寫自建詞。"
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.plainText, .utf8PlainText]
    guard panel.runModal() == .OK, let sourceURL = panel.url else { return }
    let didAccess = sourceURL.startAccessingSecurityScopedResource()
    defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }
    do {
      let attributes = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
      let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
      guard size > 0 && size <= 5 * 1024 * 1024 else {
        report("唯音詞庫須為 5 MB 以下且非空白的 UTF-8 文字檔。", error: true)
        return
      }
      let content = try String(contentsOf: sourceURL, encoding: .utf8)
      let current = try String(contentsOf: LXMgr.userDictDataURL(mode: inputMode, type: .thePhrases), encoding: .utf8)
      let preview = SengenVChewingLexiconImport.preview(source: content, into: SengenPhraseDocument(source: ""))
      var seen = Set(SengenPhraseDocument(source: current).records.map { SengenLexiconManagement.key($0.word, $0.reading) })
      seen.formUnion(SengenLexiconManagement.importedKeys)
      let fresh = preview.mergedDocument.records.filter {
        seen.insert(SengenLexiconManagement.key($0.word, $0.reading)).inserted
      }
      guard !fresh.isEmpty else { report("沒有可新增的詞語，所有有效詞音均已存在。"); return }
      let fingerprint = SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
      // A content-based identity never stores the user's original path in the archive.
      let source = SengenProfileLexicon.Source(id: UUID().uuidString, fingerprint: fingerprint,
        terms: fresh.map { .init(value: $0.word, readings: $0.reading.components(separatedBy: "-"), occurrences: 1, isProperName: true, weight: Double($0.weight)) }, contexts: [], filename: sourceURL.lastPathComponent, importedAt: Date())
      _ = try SengenProfileLexicon.importSource(source, into: .general)
      reload()
      imported = true
      report("另存匯入語料 \(fresh.count) 筆；略過重複 \(preview.duplicateCount + preview.addedCount - fresh.count) 筆、無效 \(preview.invalidCount) 筆。")
    } catch {
      report("匯入唯音詞庫失敗：\(error.localizedDescription)", error: true)
    }
  }

  private func resetForm() {
    selectedIndex = nil
    word = ""
    reading = ""
    weight = ""
    notes = ""
  }

  private func select(_ record: SengenPhraseRecord) {
    selectedIndex = record.lineIndex
    word = record.word
    reading = record.reading
    weight = record.weight
    notes = record.notes
    status = ""
    statusIsError = false
  }

  private func report(_ message: String, error: Bool = false) {
    status = message
    statusIsError = error
    if error && rareCharacterOnly { saveError = message }
    if error && !showWordDialog && !rareCharacterOnly { saveError = message; showSaveError = true }
  }

  private func reload() {
    let url = LXMgr.userDictDataURL(mode: inputMode, type: .thePhrases)
    if !FileManager.default.fileExists(atPath: url.path) {
      LXMgr.initUserLexicons()
    }
    do {
      let source = try String(contentsOf: url, encoding: .utf8)
      document = SengenPhraseDocument(source: source)
      originalSource = source
      let duplicates = rareCharacterOnly ? 0 : document.removeDuplicates()
      if duplicates > 0 {
        let backup = url.deletingLastPathComponent().appendingPathComponent("pre-dedup-" + UUID().uuidString + ".txt")
        try FileManager.default.copyItem(at: url, to: backup)
        guard try String(contentsOf: url, encoding: .utf8) == source else { throw CocoaError(.fileWriteUnknown) }
        try document.source.write(to: url, atomically: true, encoding: .utf8)
        originalSource = document.source
        LXMgr.loadUserPhrasesData(type: .thePhrases, async: false)
      }
      if !batches.contains(where: { $0.id == selectedBatch }) { selectedBatch = batches.first?.id ?? "" }
      loadBatchRecords()
      resetForm()
      report(rareCharacterOnly ? "已載入 \(rareCharacterRecords.count) 筆罕用字。" : "")
    } catch {
      originalSource = nil // 禁止在讀取失敗時用空詞庫覆寫原檔。
      report("無法讀取詞庫：\(error.localizedDescription)", error: true)
    }
  }

  private func clearManualLexicon() {
    guard !imported, !document.records.isEmpty else { return }
    var cleared = document
    for record in document.records.reversed() { cleared.remove(at: record.lineIndex) }
    persist(cleared, selecting: nil, backupBeforeWrite: true)
  }

  private func persist(
    _ updated: SengenPhraseDocument, selecting index: Int?, backupBeforeWrite: Bool = false
  ) {
    // Avoid shadowing the mutable @State originalSource with a local let.
    guard let previouslyLoadedSource = originalSource else {
      report("詞庫尚未成功載入，無法儲存。", error: true)
      return
    }
    let url = LXMgr.userDictDataURL(mode: inputMode, type: .thePhrases)
    do {
      let diskSource = try String(contentsOf: url, encoding: .utf8)
      guard diskSource == previouslyLoadedSource else {
        report("詞庫已被其他操作更新（例如快捷建詞）。請先按「重新載入」，避免覆蓋新詞。", error: true)
        return
      }
      if backupBeforeWrite {
        let backup = url.deletingLastPathComponent()
          .appendingPathComponent("pre-clear-" + UUID().uuidString + ".txt")
        try FileManager.default.copyItem(at: url, to: backup)
        guard try String(contentsOf: url, encoding: .utf8) == diskSource else {
          report("詞庫已更新，請重新載入後再清空。", error: true)
          return
        }
      }
      _ = LXMgr.saveData(mode: inputMode, type: .thePhrases, data: updated.source)
      let verifiedSource = try String(contentsOf: url, encoding: .utf8)
      guard verifiedSource == updated.source else {
        report("無法確認檔案已寫入；請檢查詞庫位置與檔案權限。", error: true)
        return
      }
      originalSource = verifiedSource
      document = updated
      if let index, let record = updated.records.first(where: { $0.id == index }) {
        select(record)
      } else {
        resetForm()
      }
      report(backupBeforeWrite ? "已清空自建詞庫並備份原始檔。" : "已儲存並重新載入使用者詞庫。")
    } catch {
      report("儲存失敗：\(error.localizedDescription)", error: true)
    }
  }

  private func save() {
    let cleanedWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedReading = reading.split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
    let cleanedWeight = weight.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleanedWord.isEmpty, !cleanedWord.contains(where: { $0.isWhitespace }),
      !cleanedWord.hasPrefix("#"),
      !cleanedReading.isEmpty,
      !cleanedReading.split(separator: "-", omittingEmptySubsequences: false).contains(where: { $0.isEmpty })
    else {
      report("請填寫不含空白的字詞及有效注音，各音節用「-」分隔。", error: true)
      return
    }
    if !cleanedWeight.isEmpty {
      guard let score = Double(cleanedWeight), score.isFinite, score <= 0 else {
        report("權重須留空或填寫有限的 0 或負數。", error: true)
        return
      }
    }
    guard !cleanedNotes.contains("\n"), !cleanedNotes.contains("\r") else {
      report("備註不可包含換行。", error: true)
      return
    }
    if document.records.contains(where: {
      $0.lineIndex != selectedIndex && $0.word == cleanedWord && $0.reading == cleanedReading
    }) {
      report("相同字詞與讀音已存在，請直接選取該筆記錄修改。", error: true)
      return
    }

    if inputMode == .imeModeCHT,
       SengenLexiconManagement.importedKeys.contains(SengenLexiconManagement.key(cleanedWord, cleanedReading)) {
      report("匯入語料已有相同字詞與讀音，不會重複建詞。", error: true)
      return
    }
    var next = document
    let row = SengenPhraseRecord(
      lineIndex: selectedIndex ?? -1,
      word: cleanedWord, reading: cleanedReading,
      weight: cleanedWeight, notes: cleanedNotes
    )
    guard SengenVChewingLexiconImport.preview(source: row.formattedLine, into: .init(source: "")).addedCount == 1 else {
      report("字數與注音音節數必須相符，且讀音只能包含合法注音與聲調。", error: true)
      return
    }
    let index = next.upsert(row, replacing: selectedIndex)
    persist(next, selecting: index)
  }

  private func loadBatchRecords() {
    resetForm()
    importedRecords = (currentBatch?.terms ?? []).enumerated().map { index, term in
      .init(lineIndex: index, word: term.value, reading: term.readings.joined(separator: "-"), weight: term.weight.map { String($0) } ?? "")
    }
  }

  private func consumeMenuAction() {
    guard let action = SengenLexiconActions.pending else { return }
    SengenLexiconActions.pending = nil
    inputMode = .imeModeCHT
    reload()
    switch action {
    case .importVChewing: importVChewingPhrases()
    case .importSengen: importSengenLexicon()
    case .exportJSON: exportJSON()
    }
  }

  private func importSengenLexicon() {
    guard SengenCorpusImporter.show(sengenLexiconOnly: true) != nil else { return }
    imported = false
    inputMode = .imeModeCHT
    selectedBatch = ""
    reload()
  }

  private func exportJSON() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue = "川源詞庫.json"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let currentURL = LXMgr.userDictDataURL(mode: .imeModeCHT, type: .thePhrases)
      let current = SengenPhraseDocument(source: try String(contentsOf: currentURL, encoding: .utf8))
      let data = try SengenLexiconManagement.exportData(document: current, language: "zh-Hant")
      try data.write(to: url, options: .atomic)
      report("已匯出 JSON，包含分開儲存的自建詞與匯入語料。")
    } catch { report("匯出失敗：\(error.localizedDescription)", error: true) }
  }

  private func saveImportedTerm() throws {
    guard let snapshot = editingBatch, let selectedIndex, snapshot.terms.indices.contains(selectedIndex) else {
      throw SengenProfileLexicon.CorpusError.staleSource
    }
    let cleanedWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedReading = reading.split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
    let cleanedWeight = weight.trimmingCharacters(in: .whitespacesAndNewlines)
    let row = SengenPhraseRecord(lineIndex: -1, word: cleanedWord, reading: cleanedReading, weight: cleanedWeight)
    guard SengenVChewingLexiconImport.preview(source: row.formattedLine, into: .init(source: "")).addedCount == 1 else {
      throw SengenProfileLexicon.CorpusError.invalidData
    }
    guard !SengenLexiconManagement.manualKeys().contains(SengenLexiconManagement.key(cleanedWord, cleanedReading)) else {
      throw SengenProfileLexicon.CorpusError.duplicateTerm
    }
    let old = snapshot.terms[selectedIndex]
    let term = SengenProfileLexicon.Term(value: cleanedWord, readings: cleanedReading.components(separatedBy: "-"),
      occurrences: old.occurrences, isProperName: old.isProperName, weight: Double(cleanedWeight))
    try SengenProfileLexicon.editImportedTerm(in: snapshot, at: selectedIndex, replacement: term)
    reload()
    report("已儲存匯入語料中的字詞。")
  }

  private func removeSelected() {
    guard let selectedIndex else { return }
    if imported {
      guard let snapshot = currentBatch else { return }
      do {
        try SengenProfileLexicon.editImportedTerm(in: snapshot, at: selectedIndex, replacement: nil)
        reload()
        report("已刪除選取的匯入字詞。")
      } catch { report("刪除失敗：\(error.localizedDescription)", error: true) }
      return
    }
    var next = document
    next.remove(at: selectedIndex)
    persist(next, selecting: nil)
  }
}
