// 川源輸入法｜個人詞庫交換與管理。SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import Shared
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum SengenLexiconManagement {
  struct Entry: Codable, Equatable {
    let word: String
    let reading: String
    let weight: String
    let notes: String
  }
  struct Export: Codable {
    let format: String
    let version: Int
    let language: String
    let userCreated: [Entry]
    let imported: [SengenProfileLexicon.Source]
  }

  static func key(_ word: String, _ reading: String) -> String {
    word.precomposedStringWithCanonicalMapping + "\u{1F}" + reading.precomposedStringWithCanonicalMapping
  }

  static var importedKeys: Set<String> {
    Set(SengenProfileLexicon.importedSources.flatMap(\.terms).map {
      key($0.value, $0.readings.joined(separator: "-"))
    })
  }

  static func manualKeys(mode: Shared.InputMode = .imeModeCHT) -> Set<String> {
    let url = LXMgr.userDictDataURL(mode: mode, type: .thePhrases)
    let source = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    return Set(SengenPhraseDocument(source: source).records.map { key($0.word, $0.reading) })
  }

  static func exportData(document: SengenPhraseDocument, language: String) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    var seen = Set<String>()
    let records = document.records.filter { seen.insert(key($0.word, $0.reading)).inserted }
    return try encoder.encode(Export(format: "SengenLexicon", version: 1, language: language,
      userCreated: records.map { .init(word: $0.word, reading: $0.reading, weight: $0.weight, notes: $0.notes) },
      imported: language == "zh-Hant" ? SengenProfileLexicon.importedSources : []))
  }

  /// Copies every file before modifying any file. The receipt permits recovery.
  /// This function is called exclusively by the explicit destructive confirmation.
  static func clearUserLexicons() throws -> URL {
    var files = [URL]()
    let targets=Shared.InputMode.validCases.map { mode in
      (mode:mode,legacy:LXMgr.perceptionOverrideModelDataURL(mode),
       dictionaries:LXAssembly.ReplaceableUserDataType.allCases.map {
         LXMgr.userDictDataURL(mode:mode,type:$0)
       })
    }
    for target in targets {
      files += target.dictionaries
      let memory=LXAssembly.LXFacade.sengenMemoryURL(forLegacyURL:target.legacy)
      files += [memory,memory.appendingPathExtension("journal")]
    }
    files += SengenProfileLexicon.Profile.allCases.map {
      SengenProfileController.corpusDirectory.appendingPathComponent($0.rawValue + ".json")
    }
    // A legacy/custom setting must never redirect this action into upstream vChewing data.
    guard files.allSatisfy({ !$0.resolvingSymlinksInPath().path.localizedCaseInsensitiveContains("vChewing") }) else {
      throw NSError(domain: "SengenLexicon", code: 2, userInfo: [NSLocalizedDescriptionKey:
        "詞庫路徑指向唯音相關資料夾，已停止清除。請先在川源使用獨立資料夾。"])
    }
    let root = LXMgr.appSupportURL
      .appendingPathComponent("Sengen/LexiconBackups", isDirectory: true)
    let backup = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    #if SENGEN_STG_BUILD
      let support = LXMgr.appSupportURL
      guard (files + [backup]).allSatisfy({ SengenSTGStorage.checkedPath($0, under: support) }) else {
        throw CocoaError(.fileWriteNoPermission)
      }
    #else
      guard (files + [backup]).allSatisfy({ LXMgr.permitsExternalDataURL($0) }) else {
        throw CocoaError(.fileWriteNoPermission)
      }
    #endif
    // Check leaf links before the preflight write, not just before backup.
    guard files.allSatisfy({
      (try? FileManager.default.destinationOfSymbolicLink(atPath:$0.path))==nil
    }) else {throw CocoaError(.fileWriteNoPermission)}
    // Flush only the actual bound memory stores before backing them up.
    // A directory preference change must never redirect this clear.
    for target in targets {
      guard target.mode.lexicon.prepareNativeSengenManagement(atLegacyURL:target.legacy)
      else {throw CocoaError(.fileWriteUnknown)}
    }
    try withLexiconBackup(files: files, at: backup, reload: {
      for mode in Shared.InputMode.validCases {
        mode.lexicon.invalidateNativeSengenStorage()
      }
      try SengenProfileLexicon.configure(directory:SengenProfileController.corpusDirectory,
        preferred:.general,unified:true)
      for target in targets {
        guard LXMgr.perceptionOverrideModelDataURL(target.mode)==target.legacy,
          target.mode.lexicon.loadNativeSengenMemory(fromLegacyURL:target.legacy)
        else {throw CocoaError(.fileReadCorruptFile)}
      }
      LXMgr.loadUserPhrasesData(async: false)
    }, invalidate: {
      for mode in Shared.InputMode.validCases {
        mode.lexicon.invalidateNativeSengenStorage()
      }
    }) {
      try SengenProfileLexicon.clearImportedSources()
      for target in targets {
        guard LXMgr.perceptionOverrideModelDataURL(target.mode)==target.legacy,
          LXAssembly.ReplaceableUserDataType.allCases.map({
            LXMgr.userDictDataURL(mode:target.mode,type:$0)
          })==target.dictionaries else {throw CocoaError(.fileWriteUnknown)}
        for url in target.dictionaries {
          try "".write(to:url,atomically:true,encoding:.utf8)
          guard try Data(contentsOf:url).isEmpty else {throw CocoaError(.fileWriteUnknown)}
        }
        try target.mode.lexicon.clearNativeSengenMemory(atLegacyURL:target.legacy)
      }
      LXMgr.loadUserPhrasesData(async: false)
    }
    return backup
  }

  static func withLexiconBackup(files: [URL], at backup: URL,
                                reload: () throws -> Void, invalidate: () -> Void,
                                operation: () throws -> Void) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: backup, withIntermediateDirectories: true,
                           attributes: [.posixPermissions: 0o700])
    let files = Array(Set(files.map(\.standardizedFileURL))).sorted { $0.path < $1.path }
    var originals = [String: String]()
    var absent = [URL]()
    for (index, url) in files.enumerated() {
      guard (try? fm.destinationOfSymbolicLink(atPath: url.path)) == nil else {
        throw CocoaError(.fileWriteNoPermission)
      }
      guard fm.fileExists(atPath: url.path) else {
        absent.append(url)
        continue
      }
      let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      guard values.isRegularFile == true, values.isSymbolicLink != true else {
        throw CocoaError(.fileWriteNoPermission)
      }
      let name = "\(index)-\(url.lastPathComponent)"
      let copy=backup.appendingPathComponent(name)
      try fm.copyItem(at:url,to:copy)
      guard try Data(contentsOf:copy)==Data(contentsOf:url) else {throw CocoaError(.fileReadCorruptFile)}
      originals[name] = url.path
    }
    let encoder = JSONEncoder()
    try encoder.encode(originals).write(to: backup.appendingPathComponent("restore-paths.json"), options: .atomic)
    try encoder.encode(absent.map(\.path)).write(to: backup.appendingPathComponent("originally-absent.json"), options: .atomic)
    do {
      try operation()
    } catch {
      var failed = [String]()
      for (name, path) in originals.sorted(by: { $0.key < $1.key }) {
        do {
          let data = try Data(contentsOf: backup.appendingPathComponent(name))
          let url=URL(fileURLWithPath:path)
          guard (try? fm.destinationOfSymbolicLink(atPath:path))==nil else {
            throw CocoaError(.fileWriteNoPermission)
          }
          try data.write(to:url,options:.atomic)
          guard try Data(contentsOf:url)==data else {throw CocoaError(.fileWriteUnknown)}
        } catch { failed.append(path) }
      }
      for url in absent {
        guard fm.fileExists(atPath: url.path) ||
          (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil else { continue }
        do {
          let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
          guard values.isRegularFile == true || values.isSymbolicLink == true else {
            throw CocoaError(.fileWriteNoPermission)
          }
          try fm.removeItem(at: url)
          guard !fm.fileExists(atPath:url.path),
            (try? fm.destinationOfSymbolicLink(atPath:url.path))==nil
          else {throw CocoaError(.fileWriteUnknown)}
        } catch { failed.append(url.path) }
      }
      guard failed.isEmpty else {
        invalidate()
        throw NSError(domain: "SengenLexicon", code: 1, userInfo: [NSLocalizedDescriptionKey:
          "清除失敗，部分還原未完成。備份位於 \(backup.path)；未還原：\(failed.joined(separator: "、"))"])
      }
      do {try reload()} catch {
        invalidate()
        throw NSError(domain:"SengenLexicon",code:3,userInfo:[NSLocalizedDescriptionKey:
          "檔案已還原，但無法重新載入個人資料。備份位於 \(backup.path)。",NSUnderlyingErrorKey:error])
      }
      throw error
    }
  }
}

@MainActor
struct SengenUserDataControls: View {
  @State private var confirmClear = false
  @State private var confirmation = ""
  @State private var status = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("清空自建詞、匯入語料、個人選字記憶與自訂詞庫資料。內建詞典及唯音資料保留。")
        .font(.callout).foregroundStyle(.secondary)
      Button("刪除使用者資料…", role: .destructive) {
        confirmation = ""
        confirmClear = true
      }
      if !status.isEmpty { Text(status).font(.caption).textSelection(.enabled) }
    }
    .sheet(isPresented: $confirmClear) {
      VStack(alignment: .leading, spacing: 16) {
        Text("清空所有個人詞庫？").font(.headline)
        Text("只清除川源個人詞庫，先建立本機備份；內建詞典與唯音資料保留。請先完成組字。")
          .fixedSize(horizontal: false, vertical: true)
        TextField("輸入「清空」以確認", text: $confirmation).textFieldStyle(.roundedBorder)
        HStack {
          Spacer()
          Button("取消") { confirmClear = false }.keyboardShortcut(.cancelAction)
          Button("確認清空", role: .destructive) {
            guard confirmation == "清空" else { return }
            do {
              let backup = try SengenLexiconManagement.clearUserLexicons()
              status = "已清空個人詞庫。清除前備份：\(backup.path)"
              NotificationCenter.default.post(name: Notification.Name("SengenLexicon.Reload"), object: nil)
            } catch { status = "清除未完成：\(error.localizedDescription)" }
            confirmClear = false
          }.disabled(confirmation != "清空")
        }
      }.padding(24).frame(width: 390)
    }
  }
}

@MainActor
enum SengenLexiconActions {
  enum Action { case importVChewing, importSengen, exportJSON }
  static let notification = Notification.Name("SengenLexicon.MenuAction")
  static var pending: Action?

  static func request(_ action: Action) {
    pending = action
    SengenPreferences.show(lexicon: true)
    DispatchQueue.main.async { NotificationCenter.default.post(name: notification, object: nil) }
  }
}
