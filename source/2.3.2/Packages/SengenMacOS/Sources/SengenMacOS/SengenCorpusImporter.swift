// Sengen IME — manual JSON/TXT import into a selected local typing profile.
// © 2026 川源文部院. SPDX-License-Identifier: MulanPSL-2.0

import AppKit
import CryptoKit
import Foundation
import UniformTypeIdentifiers

@MainActor
enum SengenCorpusImporter {
  typealias Profile = SengenProfileLexicon.Profile

  private static let maximumBytes = 20 * 1_024 * 1_024
  private static let allowedPhonetics = CharacterSet(charactersIn:
    "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙"
  )

  struct Plan {
    let profile: Profile
    let names: Set<String>
    let terms: [String]
    let counts: [String: Int]
    let pairs: [SengenCorpusAnalyzer.BigramCount]
    let details: String
  }

  static func show(sengenLexiconOnly: Bool = false) -> Profile? {
    #if SENGEN_STG_BUILD
      return nil // External grants are deliberately absent from the STG lane.
    #endif
    let panel = NSOpenPanel()
    panel.title = sengenLexiconOnly ? "匯入川源詞庫" : "匯入川源個人語料"
    panel.message = sengenLexiconOnly ? "選擇川源匯出的 JSON 詞庫。" : "選擇小說 TXT 或百科內容 JSON；檔案只在 Mac 本機讀取。"
    panel.allowedContentTypes = sengenLexiconOnly ? [.json] : [.json, .plainText]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let url = panel.url,
          LXMgr.permitsExternalDataURL(url) else { return nil }

    let didAccess = url.startAccessingSecurityScopedResource()
    defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

    do {
      let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
      guard size <= maximumBytes else {
        showError("檔案超過 20 MB，請分批匯出。")
        return nil
      }
      let bytes = try Data(contentsOf: url)
      guard !bytes.isEmpty && bytes.count <= maximumBytes else {
        showError("檔案為空，或超過 20 MB。")
        return nil
      }
      let isJSON = url.pathExtension.lowercased() == "json"
      if isJSON, let exchange = try? JSONDecoder().decode(SengenLexiconManagement.Export.self, from: bytes) {
        guard exchange.format == "SengenLexicon", exchange.version == 1,
              exchange.language == "zh-Hant" else {
          showError("不支援的川源 JSON 格式或語言；目前匯入語料支援繁體中文。")
          return nil
        }
        let mode: Shared.InputMode = .imeModeCHT
        let manualURL = LXMgr.userDictDataURL(mode: mode, type: .thePhrases)
        let originalBytes = try readRegularManualFile(manualURL)
        guard let original = String(data: originalBytes, encoding: .utf8) else {
          throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let corpusGeneration = SengenProfileLexicon.generation
        var manual = SengenPhraseDocument(source: original)
        var seen = Set(manual.records.map { SengenLexiconManagement.key($0.word, $0.reading) })
        var manualCount = 0
        var invalidCount = 0
        for entry in exchange.userCreated {
          guard ![entry.word, entry.reading, entry.weight, entry.notes].contains(where: { $0.contains(where: \.isNewline) }) else {
            invalidCount += 1
            continue
          }
          let record = SengenPhraseRecord(lineIndex: -1, word: entry.word, reading: entry.reading,
            weight: entry.weight, notes: entry.notes)
          guard SengenVChewingLexiconImport.validate(record) else {
            invalidCount += 1
            continue
          }
          if seen.insert(SengenLexiconManagement.key(record.word, record.reading)).inserted {
            manual.upsert(record, replacing: nil)
            manualCount += 1
          }
        }
        seen.formUnion(SengenLexiconManagement.importedKeys)
        let corpus = exchange.imported.flatMap(\.terms)
        let fresh = corpus.filter {
          guard (1...40).contains($0.value.count),
                $0.value.count == $0.readings.count,
                $0.value.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }),
                $0.readings.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowedPhonetics.contains) }),
                (1...1_000_000).contains($0.occurrences),
                $0.weight.map({ $0.isFinite && $0 <= 0 }) ?? true else {
            invalidCount += 1
            return false
          }
          return seen.insert(SengenLexiconManagement.key($0.value, $0.readings.joined(separator: "-"))).inserted
        }
        guard manualCount > 0 || !fresh.isEmpty else {
          showError("沒有可新增的字詞。可能已存在於詞庫，或檔案沒有有效的記錄。")
          return nil
        }
        let duplicateCount = exchange.userCreated.count + corpus.count - invalidCount - manualCount - fresh.count
        let alert = NSAlert()
        alert.messageText = "匯入川源詞庫"
        alert.informativeText = "使用者自建新增 \(manualCount) 筆，匯入語料新增 \(fresh.count) 筆。略過重複 \(duplicateCount) 筆及無效 \(invalidCount) 筆。"
        alert.addButton(withTitle: "匯入")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        guard LXMgr.userDictDataURL(mode:mode,type:.thePhrases)==manualURL,
          SengenProfileLexicon.generation == corpusGeneration,
          try readRegularManualFile(manualURL) == originalBytes else {
          showError("自建詞庫或個人語料已更新，請重新匯入以確認最新筆數。")
          return nil
        }
        if !fresh.isEmpty { try SengenProfileLexicon.validateImportSnapshot() }
        let proposedBytes = Data(manual.source.utf8)
        do {
          if manualCount > 0 {
            try proposedBytes.write(to: manualURL, options: .atomic)
            guard try readRegularManualFile(manualURL) == proposedBytes
            else {throw CocoaError(.fileWriteUnknown)}
          }
          if !fresh.isEmpty {
            _ = try SengenProfileLexicon.importSource(.init(id: UUID().uuidString, fingerprint: checksum(bytes),
              terms: fresh, contexts: [], filename: url.lastPathComponent, importedAt: Date()), into: .general)
          }
        } catch {
          if manualCount > 0 {
            do {
              let observed = try readRegularManualFile(manualURL)
              if observed != originalBytes {
                guard observed == proposedBytes else { throw SengenProfileLexicon.CorpusError.staleSource }
                try originalBytes.write(to: manualURL, options: .atomic)
                guard try readRegularManualFile(manualURL) == originalBytes
                else { throw CocoaError(.fileWriteUnknown) }
              }
            } catch {
              LXMgr.loadUserPhrasesData(type: .thePhrases, async: false)
              showError("匯入失敗，自建詞庫已變動或無法確認還原；未覆寫不明內容，請重新檢查詞庫。")
              return nil
            }
          }
          throw error
        }
        if manualCount > 0 { LXMgr.loadUserPhrasesData(type: .thePhrases, async: false) }
        return .general
      }
      if sengenLexiconOnly {
        showError("請選擇由川源匯出的 JSON 詞庫。")
        return nil
      }
      guard let choices = askOptions(isJSON: isJSON) else { return nil }
      let plan = try makePlan(
        data: bytes,
        isJSON: isJSON,
        profile: choices.profile,
        includeSpoilers: choices.includeSpoilers,
        includeDrafts: choices.includeDrafts,
        includeBody: choices.includeBody
      )
      let sourceID = UUID().uuidString
      let fingerprint = checksum(bytes)
      return previewAndImport(plan: plan, sourceID: sourceID, fingerprint: fingerprint,
        filename: url.lastPathComponent, includeAlternateReadings: choices.includeAlternateReadings
      )
    } catch {
      showError("無法處理語料：\(error.localizedDescription)")
      return nil
    }
  }

  /// Extra heteronym/tone readings require the explicit JSON option.
  /// TXT has no such checkbox, so it must not opt into every alternative.
  static func includeAllAlternateReadings(isJSON: Bool, userOptedIn: Bool) -> Bool {
    isJSON && userOptedIn
  }

  private static func askOptions(isJSON: Bool)
    -> (profile: Profile, includeSpoilers: Bool, includeDrafts: Bool, includeBody: Bool, includeAlternateReadings: Bool)? {
    let spoiler = NSButton(checkboxWithTitle: "包含劇透條目", target: nil, action: nil)
    let drafts = NSButton(checkboxWithTitle: "包含尚未定案條目", target: nil, action: nil)
    spoiler.state = .off
    drafts.state = .off
    let alternateReadings = NSButton(checkboxWithTitle: "匯入所有備選讀音（可在預覽調整）", target: nil, action: nil)
    alternateReadings.state = .off
    let stack = NSStackView(views: isJSON ? [spoiler, drafts, alternateReadings] : [])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.distribution = .fill
    stack.spacing = 9
    stack.frame = NSRect(x: 0, y: 0, width: 395, height: isJSON ? 100 : 40)

    let alert = NSAlert()
    alert.messageText = "匯入個人語料"
    alert.informativeText = isJSON
      ? "僅擷取有效條目的名稱與別名；不分析正文。預設只啟用首選讀音，其他備選須自行選取；所有讀音與聲調都請在預覽確認。"
      : "將本機 TXT 的重複詞語與搭配納入個人詞庫。原文不會保存，也不會上傳。"
    if isJSON { alert.accessoryView = stack }
    alert.addButton(withTitle: "預覽語料")
    alert.addButton(withTitle: "取消")
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    return (
      profile: .general,
      includeSpoilers: isJSON && spoiler.state == .on,
      includeDrafts: isJSON && drafts.state == .on,
      includeBody: !isJSON,
      includeAlternateReadings: includeAllAlternateReadings(isJSON: isJSON, userOptedIn: alternateReadings.state == .on)
    )
  }

  static func makePlan(
    data: Data,
    isJSON: Bool,
    profile: Profile,
    includeSpoilers: Bool,
    includeDrafts: Bool,
    includeBody: Bool
  ) throws -> Plan {
    var names = Set<String>()
    var text = [String]()
    var details: String
    if isJSON {
      let extraction = try SengenJSONVocabulary.extract(
        from: data,
        options: .init(
          includeSpoilers: includeSpoilers,
          includeDrafts: includeDrafts,
          includeBody: false
        )
      )
      names = Set(extraction.terms)
      text = extraction.passages
      details = "百科 \(extraction.sourceEntryCount) 筆，略過 \(extraction.omittedEntries) 筆；正式名稱／別名 \(names.count) 個。"
    } else {
      guard let decoded = String(data: data, encoding: .utf8)
        ?? String(data: data, encoding: .utf16) else {
        throw NSError(domain: "SengenCorpus", code: 4, userInfo: [
          NSLocalizedDescriptionKey: "TXT 需為 UTF-8 或 UTF-16 編碼。"
        ])
      }
      text = [decoded]
      details = "TXT 已讀取 \(decoded.count) 字元。"
    }
    let stats = !isJSON && includeBody ? SengenCorpusAnalyzer.analyze(text) : .init(
      terms: [], bigrams: [], examinedCharacters: 0
    )
    let counts = Dictionary(stats.terms.map { ($0.value, $0.count) },
      uniquingKeysWith: max
    )
    let candidates = names.union(stats.terms.map(\.value))
    let terms = candidates.sorted { lhs, rhs in
      if names.contains(lhs) != names.contains(rhs) { return names.contains(lhs) }
      let a = counts[lhs, default: 0], b = counts[rhs, default: 0]
      return a == b ? lhs < rhs : a > b
    }
    guard !terms.isEmpty else {
      throw NSError(domain: "SengenCorpus", code: 5, userInfo: [
        NSLocalizedDescriptionKey: "沒有找到合格的名稱或重複出現的中文詞語。"
      ])
    }
    details += " 另分析 \(stats.examinedCharacters) 字元，取得 \(stats.terms.count) 個重複詞及 \(stats.bigrams.count) 組搭配。"
    return .init(
      profile: profile,
      names: names,
      terms: Array(terms.prefix(1_200)),
      counts: counts,
      pairs: stats.bigrams,
      details: details
    )
  }

  /// A pure preview draft: dictionary alternatives are only *proposals*.
  /// The checked backup path and existing corpus store remain unchanged until
  /// the user confirms the edited preview through validateEditedPreview.
  struct ReadingPreview {
    let text: String
    let uncertainCount: Int
    let unresolvedCount: Int
  }

  static func readingPreview(
    terms: [String],
    includeAlternateReadings: Bool,
    resolve: (String) throws -> [[String]]
  ) -> ReadingPreview {
    var lines = [String]()
    var uncertain = 0
    var unresolved = 0
    for term in terms {
      guard let readings = try? resolve(term), !readings.isEmpty else {
        lines.append("# 查無注音，請自行補全：\(term)")
        unresolved += 1
        continue
      }
      // The preview must never silently activate extra heteronym readings.
      // Even in "all" mode the user can comment individual lines back out.
      for (index, reading) in readings.enumerated() {
        let prefix = index == 0 || includeAlternateReadings ? "" : "# "
        lines.append("\(prefix)\(term) \(reading.joined(separator: "-"))")
      }
      if readings.count > 1 { uncertain += 1 }
    }
    return ReadingPreview(
      text: lines.joined(separator: "\n"),
      uncertainCount: uncertain,
      unresolvedCount: unresolved
    )
  }

  private static func previewAndImport(
    plan: Plan, sourceID: String, fingerprint: String, filename: String,
    includeAlternateReadings: Bool
  ) -> Profile? {
    let draft = readingPreview(
      terms: plan.terms,
      includeAlternateReadings: includeAlternateReadings,
      resolve: { try SengenWordReading.corpusReadings(for: $0) }
    )

    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 570, height: 300))
    editor.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    editor.isRichText = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.minSize = NSSize(width: 570, height: 300)
    editor.maxSize = NSSize(width: 570, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.containerSize = NSSize(width: 570, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.widthTracksTextView = true
    editor.string = draft.text

    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 590, height: 300))
    scroll.documentView = editor
    scroll.borderType = .bezelBorder
    scroll.hasVerticalScroller = true
    let allowed = Set(plan.terms)

    while true {
      let alert = NSAlert()
      alert.messageText = "核對「\(plan.profile.displayName)」的候選詞語"
      alert.informativeText =
        plan.details + "\n"
        + "預覽 \(plan.terms.count) 詞，\(draft.uncertainCount) 詞含多音字，\(draft.unresolvedCount) 詞待補音。\n"
        + "讀音由本機詞庫推測，破音字與聲調仍需核對。每行「詞語 注音-注音」；刪除備選讀音前的 # 可單獨加入，在不適用的讀音前加 # 或刪除該行即可略過。"
      alert.accessoryView = scroll
      alert.addButton(withTitle: "確認加入詞庫")
      alert.addButton(withTitle: "取消")
      guard alert.runModal() == .alertFirstButtonReturn else { return nil }
      let checked = SengenJSONVocabulary.validateEditedPreview(
        editor.string, allowedNames: allowed
      )
      guard checked.problems.isEmpty else {
        showError(checked.problems.prefix(5).joined(separator: "\n"))
        continue
      }
      guard !checked.pairs.isEmpty else {
        showError("至少保留一個已校對注音的詞。")
        continue
      }
      let selected = Dictionary(checked.pairs.map { ($0.name, $0.readings) },
        uniquingKeysWith: { previous, _ in previous }
      )
      var seen = SengenLexiconManagement.manualKeys()
      // Re-imports replace their own source, but must not duplicate other sources.
      for source in SengenProfileLexicon.importedSources where source.id != sourceID {
        for term in source.terms { seen.insert(SengenLexiconManagement.key(term.value, term.readings.joined(separator: "-"))) }
      }
      let freshPairs = checked.pairs.filter {
        seen.insert(SengenLexiconManagement.key($0.name, $0.readings.joined(separator: "-"))).inserted
      }
      let duplicateCount = checked.pairs.count - freshPairs.count
      guard !freshPairs.isEmpty else { showError("所有詞語均已存在，沒有重複匯入。"); return nil }
      let terms = freshPairs.map { pair in
        SengenProfileLexicon.Term(
          value: pair.name, readings: pair.readings,
          occurrences: max(1, plan.counts[pair.name, default: 1]),
          isProperName: plan.names.contains(pair.name)
        )
      }
      let freshNames = Set(freshPairs.map(\.name))
      let contexts = plan.pairs.compactMap { observed -> SengenProfileLexicon.Context? in
        guard freshNames.contains(observed.value), let readings = selected[observed.value],
              selected[observed.previous] != nil else { return nil }
        return .init(
          previous: observed.previous,
          value: observed.value,
          readings: readings,
          occurrences: observed.count
        )
      }
      let source = SengenProfileLexicon.Source(
        id: sourceID, fingerprint: fingerprint,
        terms: terms, contexts: contexts, filename: filename, importedAt: Date()
      )
      do {
        let result = try SengenProfileLexicon.importSource(source, into: plan.profile)
        let confirmation = NSAlert()
        confirmation.messageText = result.unchanged
          ? "此來源已匯入，內容沒有變更"
          : "語料已加入「\(plan.profile.displayName)」"
        confirmation.informativeText = result.unchanged
          ? "沒有重新累加相同來源的詞頻。"
          : "詞語 \(result.terms) 筆、語境搭配 \(result.contexts) 組，略過重複 \(duplicateCount) 詞。"
            + (result.replacedSource ? " 已替換同一來源的舊統計。" : "")
            + " 原始 TXT／JSON 及原有使用者辭庫均未修改。"
        confirmation.addButton(withTitle: "確定")
        confirmation.runModal()
        return plan.profile
      } catch {
        showError("儲存語料失敗：\(error.localizedDescription)")
        return nil
      }
    }
  }

  private static func readRegularManualFile(_ url: URL) throws -> Data {
    guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else {
      throw SengenProfileLexicon.CorpusError.unsafeDirectory
    }
    let kind = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard kind.isRegularFile == true, kind.isSymbolicLink != true else {
      throw SengenProfileLexicon.CorpusError.unsafeDirectory
    }
    return try Data(contentsOf: url)
  }

  private static func checksum(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }

  private static func showError(_ details: String) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "川源個人語料"
    alert.informativeText = details
    alert.addButton(withTitle: "確定")
    alert.runModal()
  }
}
