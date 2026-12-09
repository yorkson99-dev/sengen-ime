// Sengen IME — isolated corpus profile integration tests.
// © 2026 川源文部院. SPDX-License-Identifier: LGPL-3.0-or-later

import Foundation
import LXAssemblyMaterials4Tests
import Testing

@testable import LexiconAssembly

@Suite(.serialized)
struct SengenProfileLexiconTests {
  @Test("Sengen: imported proper names are candidates for their stored readings")
  func importedNameReachesCandidateQuery() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let readings = ["ㄇㄨˇ", "ㄒㄧˋ", "ㄨˋ", "ㄓˋ"]
    let name = "鉧系物質"
    let source = SengenProfileLexicon.Source(id: "reading-test", fingerprint: "v1",
      terms: [.init(value: name, readings: readings, occurrences: 1, isProperName: true)], contexts: [])
    _ = try SengenProfileLexicon.importSource(source, into: .general)
    let facade = LXAssembly.LXFacade(isCHS: false)
    #expect(facade.hasUnigramsForFast(keyArray: readings))
    #expect(facade.unigramsFor(keyArray: readings).contains { $0.current == name })
    #expect(!facade.unigramsFor(keyArray: ["ㄇㄨˇ", "ㄒㄧˋ", "ㄨˋ", "ㄓˊ"])
      .contains { $0.current == name })
  }

  @Test("Sengen: audit local imported corpus when requested")
  func auditLocalCorpus() throws {
    guard let directory = ProcessInfo.processInfo.environment["SENGEN_CORPUS_AUDIT_DIR"] else { return }
    try SengenProfileLexicon.configure(
      directory: URL(fileURLWithPath: directory), preferred: .general, unified: true
    )
    let facade = LXAssembly.LXFacade(isCHS: false)
    let terms = SengenProfileLexicon.importedSources.flatMap(\.terms)
    let missing = terms.filter { term in
      !facade.hasUnigramsForFast(keyArray: term.readings)
        || !facade.unigramsFor(keyArray: term.readings).contains { $0.current == term.value }
    }
    print("Local corpus audit: \(terms.count) terms, \(missing.count) missing from exact candidate queries")
    #expect(!terms.isEmpty)
    #expect(missing.isEmpty)
  }

  @Test("Sengen: old imported terms decode without an explicit weight")
  func legacyWeight() throws {
    let bytes = Data(#"{"value":"川源","readings":["ㄔㄨㄢ","ㄩㄢˊ"],"occurrences":2,"isProperName":true}"#.utf8)
    #expect(try JSONDecoder().decode(SengenProfileLexicon.Term.self, from: bytes).weight == nil)
  }

  @Test("Sengen: imported term edits persist within the batch and update candidate weight")
  func editImportedBatch() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let original = SengenProfileLexicon.Source(id: "edit-test", fingerprint: "original",
      terms: [
        .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 2, isProperName: true),
        .init(value: "萬芳", readings: ["ㄨㄢˋ", "ㄈㄤ"], occurrences: 1, isProperName: true)
      ], contexts: [], filename: "test.json", importedAt: Date(timeIntervalSince1970: 1234))
    _ = try SengenProfileLexicon.importSource(original, into: .general)
    let replacement = SengenProfileLexicon.Term(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"],
      occurrences: 2, isProperName: true, weight: -0.25)
    try SengenProfileLexicon.editImportedTerm(in: original, at: 0, replacement: replacement)
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let edited = try #require(SengenProfileLexicon.importedSources.first)
    #expect(edited.filename == original.filename && edited.importedAt == original.importedAt)
    #expect(edited.terms[0].weight == -0.25)
    #expect(SengenProfileLexicon.unigrams(readings: replacement.readings).first?.probability == -0.25)
    #expect(throws: SengenProfileLexicon.CorpusError.self) {
      try SengenProfileLexicon.editImportedTerm(in: original, at: 0, replacement: nil)
    }
    #expect(throws: SengenProfileLexicon.CorpusError.self) {
      try SengenProfileLexicon.editImportedTerm(in: edited, at: 2, replacement: replacement)
    }
    #expect(throws: SengenProfileLexicon.CorpusError.self) {
      try SengenProfileLexicon.editImportedTerm(in: edited, at: 1, replacement: replacement)
    }
    try SengenProfileLexicon.editImportedTerm(in: edited, at: 0, replacement: nil)
    #expect(SengenProfileLexicon.importedSources.first?.terms.map(\.value) == ["萬芳"])
    #expect(!SengenProfileLexicon.hasEntry(readings: replacement.readings))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("EditBackups").path))
  }

  @Test("Sengen: external archive changes cannot be overwritten by an editor snapshot")
  func staleDiskEdit() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let original = SengenProfileLexicon.Source(id: "stale", fingerprint: "v1",
      terms: [.init(value: "萬芳", readings: ["ㄨㄢˋ", "ㄈㄤ"], occurrences: 1, isProperName: true)], contexts: [])
    _ = try SengenProfileLexicon.importSource(original, into: .general)
    let path = folder.appendingPathComponent("general.json")
    let external = Data("external change".utf8)
    try external.write(to: path, options: .atomic)
    #expect(throws: (any Error).self) {
      try SengenProfileLexicon.editImportedTerm(in: original, at: 0, replacement: nil)
    }
    #expect(try Data(contentsOf: path) == external)
    #expect(SengenProfileLexicon.importedSources.first == original)
  }

  @Test("Sengen: unified corpus includes legacy sources and general reimport replaces same source")
  func unifiedCorpus() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .creative)
    let old = SengenProfileLexicon.Source(id: "same", fingerprint: "v1", terms: [
      .init(value: "紫霷", readings: ["ㄗˇ", "ㄧㄤˊ"], occurrences: 2, isProperName: true)
    ], contexts: [])
    _ = try SengenProfileLexicon.importSource(old, into: .creative)
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    #expect(SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˊ"]))
    let updated = SengenProfileLexicon.Source(id: "same", fingerprint: "v2", terms: [
      .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 3, isProperName: true)
    ], contexts: [])
    _ = try SengenProfileLexicon.importSource(updated, into: .general)
    #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˊ"]))
    #expect(SengenProfileLexicon.hasEntry(readings: ["ㄔㄨㄢ", "ㄩㄢˊ"]))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("creative.json").path))
  }

  @Test("Sengen: user corpus stays isolated from general and official profiles")
  func modesAreIsolated() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("sengen-test-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }

    try SengenProfileLexicon.configure(directory: folder, preferred: .general)
    let source = SengenProfileLexicon.Source(
      id: "source-A", fingerprint: "version-1",
      terms: [
        .init(value: "紫霷", readings: ["ㄗˇ", "ㄧㄤˊ"], occurrences: 9, isProperName: true),
        .init(value: "本護龍", readings: ["ㄅㄣˇ", "ㄏㄨˋ", "ㄌㄨㄥˊ"], occurrences: 6, isProperName: true),
      ],
      contexts: [
        .init(
          previous: "本護龍", value: "紫霷",
          readings: ["ㄗˇ", "ㄧㄤˊ"], occurrences: 5
        ),
      ]
    )
    let initial = try SengenProfileLexicon.importSource(source, into: .creative)
    #expect(initial.terms == 2)
    #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˊ"]))

    SengenProfileLexicon.activate(.creative)
    #expect(SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˊ"]))
    #expect(SengenProfileLexicon.unigrams(readings: ["ㄗˇ", "ㄧㄤˊ"]).contains {
      $0.current == "紫霷"
    })
    #expect(SengenProfileLexicon.contextualGrams(readings: ["ㄗˇ", "ㄧㄤˊ"]).contains {
      $0.current == "紫霷" && $0.previous == "本護龍"
    })

    SengenProfileLexicon.activate(.official)
    #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˊ"]))
    try SengenProfileLexicon.configure(directory: folder, preferred: .creative)
    #expect(SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˊ"]))
  }

  @Test("Sengen: updating same source replaces rather than doubles data")
  func sourceReimportReplacesPreviousTerms() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("sengen-replace-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .creative)
    let first = SengenProfileLexicon.Source(
      id: "same-document", fingerprint: "v1",
      terms: [
        .init(value: "舊角色", readings: ["ㄐㄧㄡˋ", "ㄐㄩㄝˊ", "ㄙㄜˋ"], occurrences: 3, isProperName: true),
      ],
      contexts: []
    )
    _ = try SengenProfileLexicon.importSource(first, into: .creative)
    let unchanged = try SengenProfileLexicon.importSource(first, into: .creative)
    #expect(unchanged.unchanged)

    let updated = SengenProfileLexicon.Source(
      id: "same-document", fingerprint: "v2",
      terms: [
        .init(value: "新角色", readings: ["ㄒㄧㄣ", "ㄐㄩㄝˊ", "ㄙㄜˋ"], occurrences: 5, isProperName: true),
      ],
      contexts: []
    )
    let result = try SengenProfileLexicon.importSource(updated, into: .creative)
    #expect(result.replacedSource)
    #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄐㄧㄡˋ", "ㄐㄩㄝˊ", "ㄙㄜˋ"]))
    #expect(SengenProfileLexicon.hasEntry(readings: ["ㄒㄧㄣ", "ㄐㄩㄝˊ", "ㄙㄜˋ"]))
  }

  @Test("Sengen: correcting a name's Zhuyin reimports even with unchanged source bytes")
  func sourceReadingCorrectionReplacesPreviousCandidate() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("sengen-correct-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .creative)
    let original = SengenProfileLexicon.Source(
      id: "novel-json", fingerprint: "unchanged-content",
      terms: [.init(
        value: "紫霷", readings: ["ㄗˇ", "ㄧㄤˇ"], occurrences: 1, isProperName: true
      )], contexts: []
    )
    _ = try SengenProfileLexicon.importSource(original, into: .creative)
    let revised = SengenProfileLexicon.Source(
      id: "novel-json", fingerprint: "unchanged-content",
      terms: [.init(
        value: "紫霷", readings: ["ㄗˇ", "ㄧㄤˊ"], occurrences: 1, isProperName: true
      )], contexts: []
    )
    let result = try SengenProfileLexicon.importSource(revised, into: .creative)
    #expect(!result.unchanged)
    #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˇ"]))
    #expect(SengenProfileLexicon.hasEntry(readings: ["ㄗˇ", "ㄧㄤˊ"]))
  }

  @Test("Sengen: profile terms participate in actual CHT candidate queries")
  func profileWordsAreQueryable() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("sengen-query-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .creative)
    _ = try SengenProfileLexicon.importSource(
      .init(
        id: "book", fingerprint: "hash",
        terms: [.init(value: "紫霷", readings: ["ㄗˇ", "ㄧㄤˊ"], occurrences: 8, isProperName: true)],
        contexts: [.init(
          previous: "本護龍", value: "紫霷",
          readings: ["ㄗˇ", "ㄧㄤˊ"], occurrences: 4
        )]
      ),
      into: .creative
    )
    let lexicon = LXAssembly.LXFacade(isCHS: false)
    lexicon.setOptions { config in
      config.isCassetteEnabled = false
      config.alwaysSupplyETenDOSUnigrams = false
      config.bypassUserPhrasesData = false
    }
    #expect(lexicon.hasUnigramsForFast(keyArray: ["ㄗˇ", "ㄧㄤˊ"]))
    #expect(lexicon.unigramsFor(keyArray: ["ㄗˇ", "ㄧㄤˊ"]).contains {
      $0.current == "紫霷" && $0.previous == nil
    })
    #expect(lexicon.unigramsFor(keyArray: ["ㄗˇ", "ㄧㄤˊ"]).contains {
      $0.current == "紫霷" && $0.previous == "本護龍"
    })
    SengenProfileLexicon.activate(.general)
    #expect(!lexicon.unigramsFor(keyArray: ["ㄗˇ", "ㄧㄤˊ"]).contains {
      $0.current == "紫霷"
    })
  }
  @Test("Imported snapshot and clear affect only the configured temporary corpus")
  func clearImportedCorpus() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let source = SengenProfileLexicon.Source(id: "example", fingerprint: "one", terms: [
      .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    _ = try SengenProfileLexicon.importSource(source, into: .general)
    #expect(SengenProfileLexicon.importedSources.count == 1)
    let generation = SengenProfileLexicon.generation
    try SengenProfileLexicon.clearImportedSources()
    #expect(SengenProfileLexicon.importedSources.isEmpty)
    #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄔㄨㄢ", "ㄩㄢˊ"]))
    #expect(SengenProfileLexicon.generation > generation)
    try SengenProfileLexicon.configure(directory: folder, preferred: .general)
    #expect(SengenProfileLexicon.importedSources.isEmpty)
  }
  @Test("Batch metadata survives reload and removal keeps other batches")
  func batchMetadataAndRemoval() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let date = Date(timeIntervalSince1970: 12345)
    for id in ["first", "second"] {
      _ = try SengenProfileLexicon.importSource(.init(id: id, fingerprint: id,
        terms: [.init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 1, isProperName: true)],
        contexts: [], filename: id + ".json", importedAt: date), into: .general)
    }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    #expect(SengenProfileLexicon.importedSources.first?.filename == "first.json")
    #expect(SengenProfileLexicon.importedSources.first?.importedAt == date)
    try SengenProfileLexicon.removeImportedSource(id: "first")
    #expect(SengenProfileLexicon.importedSources.map(\.id) == ["second"])
    #expect(SengenProfileLexicon.hasEntry(readings: ["ㄔㄨㄢ", "ㄩㄢˊ"]))
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    #expect(SengenProfileLexicon.importedSources.map(\.id) == ["second"])
  }

  @Test("Legacy source without filename or date remains decodable")
  func legacySourceMetadata() throws {
    let bytes = Data(#"{"id":"old","fingerprint":"v1","terms":[],"contexts":[]}"#.utf8)
    let old = try JSONDecoder().decode(SengenProfileLexicon.Source.self, from: bytes)
    #expect(old.filename == nil)
    #expect(old.importedAt == nil)
    #expect(old.id == "old")
  }
  @Test("Imported proper name updates warm candidate caches even when factory already contains it")
  func importedNameRanking() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let factory = LXAssembly.LXFacade.makeTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    let lexicon = LXAssembly.LXFacade(isCHS: false, factory: factory)
    lexicon.setOptions { config in
      config.isCassetteEnabled = false
      config.bypassUserPhrasesData = false
      config.alwaysSupplyETenDOSUnigrams = false
      config.fetchSuggestionsFromPerceptionOverrideModel = false
    }
    let keys = ["ㄋㄧㄢˊ", "ㄓㄨㄥ"]
    let before = lexicon.unigramsFor(keyArray: keys)
    #expect(before.contains { $0.current == "年中" })
    _ = try SengenProfileLexicon.importSource(.init(id: "name", fingerprint: "new",
      terms: [.init(value: "年中", readings: keys, occurrences: 1, isProperName: true)], contexts: []), into: .general)
    let after = lexicon.unigramsFor(keyArray: keys)
    #expect(after.first?.current == "年中")
    #expect(after.first?.probability == -0.5)
    #expect(after.filter { $0.current == "年中" && $0.isUnigram }.count == 1)
    // Manual dictionary scoring remains authoritative even if deliberately lowered.
    lexicon.replaceData(textData: "年中 ㄋㄧㄢˊ-ㄓㄨㄥ -9\n", for: .thePhrases, save: false)
    #expect(lexicon.unigramsFor(keyArray: keys).first(where: { $0.current == "年中" })?.probability == -9)
    try SengenProfileLexicon.removeImportedSource(id: "name")
    #expect(lexicon.unigramsFor(keyArray: keys).first?.probability != -0.5)
    lexicon.replaceData(textData: "", for: .thePhrases, save: false)
    _ = try SengenProfileLexicon.importSource(.init(id: "ordinary", fingerprint: "low",
      terms: [.init(value: "年中", readings: keys, occurrences: 1, isProperName: false)], contexts: []), into: .general)
    #expect(lexicon.unigramsFor(keyArray: keys).first(where: { $0.current == "年中" })?.probability == -5.33)
  }

  @Test("Sengen: importing or repeating an import rejects external changes in every profile")
  func staleImportAcrossProfiles() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let first = SengenProfileLexicon.Source(id: "first", fingerprint: "v1", terms: [
      .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    let second = SengenProfileLexicon.Source(id: "second", fingerprint: "v2", terms: [
      .init(value: "萬芳", readings: ["ㄨㄢˋ", "ㄈㄤ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    for target in SengenProfileLexicon.Profile.allCases {
      for changed in SengenProfileLexicon.Profile.allCases {
        let folder = root.appendingPathComponent(target.rawValue + "-" + changed.rawValue)
        try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
        _ = try SengenProfileLexicon.importSource(first, into: target)
        let path = folder.appendingPathComponent(changed.rawValue + ".json")
        let destination = folder.appendingPathComponent(target.rawValue + ".json")
        let external = Data("external change".utf8)
        try external.write(to: path, options: .atomic)
        let destinationBytes = try Data(contentsOf: destination)
        let generation = SengenProfileLexicon.generation
        #expect(throws: (any Error).self) {
          try SengenProfileLexicon.importSource(second, into: target)
        }
        #expect(throws: (any Error).self) {
          try SengenProfileLexicon.importSource(first, into: target)
        }
        #expect(try Data(contentsOf: path) == external)
        #expect(try Data(contentsOf: destination) == destinationBytes)
        #expect(SengenProfileLexicon.importedSources == [first])
        #expect(SengenProfileLexicon.generation == generation)
      }
    }
  }

  @Test("Sengen: rejected corpus root clears the old index without touching either root")
  func rejectedCorpusRootInvalidatesOldIndex() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let old = root.appendingPathComponent("old")
    let next = root.appendingPathComponent("next")
    let source = SengenProfileLexicon.Source(id: "root", fingerprint: "v1", terms: [
      .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    try SengenProfileLexicon.configure(directory: old, preferred: .general, unified: true)
    _ = try SengenProfileLexicon.importSource(source, into: .general)
    let original = old.appendingPathComponent("general.json")
    let originalBytes = try Data(contentsOf: original)
    let generation = SengenProfileLexicon.generation
    try fm.createDirectory(at: next, withIntermediateDirectories: true)
    let bad = next.appendingPathComponent("official.json")
    let badBytes = Data("broken".utf8)
    try badBytes.write(to: bad)
    #expect(throws: (any Error).self) {
      try SengenProfileLexicon.configure(directory: next, preferred: .general, unified: true)
    }
    #expect(SengenProfileLexicon.generation > generation)
    #expect(SengenProfileLexicon.importedSources.isEmpty)
    #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄔㄨㄢ", "ㄩㄢˊ"]))
    #expect(throws: (any Error).self) { try SengenProfileLexicon.importSource(source, into: .general) }
    #expect(try Data(contentsOf: original) == originalBytes)
    #expect(try Data(contentsOf: bad) == badBytes)
    try fm.removeItem(at: bad)
    try SengenProfileLexicon.configure(directory: next, preferred: .general, unified: true)
    #expect(SengenProfileLexicon.importedSources.isEmpty)
    try SengenProfileLexicon.configure(directory: old, preferred: .general, unified: true)
    #expect(SengenProfileLexicon.importedSources == [source])
  }

  @Test("Sengen: dangling corpus symlinks are rejected instead of becoming archive files")
  func danglingCorpusLinkRejected() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: folder) }
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let path = folder.appendingPathComponent("general.json")
    let missing = folder.appendingPathComponent("missing.json")
    try fm.createSymbolicLink(at: path, withDestinationURL: missing)
    let link = try fm.destinationOfSymbolicLink(atPath: path.path)
    let source = SengenProfileLexicon.Source(id: "link", fingerprint: "v1", terms: [
      .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    #expect(throws: (any Error).self) { try SengenProfileLexicon.importSource(source, into: .general) }
    #expect(try fm.destinationOfSymbolicLink(atPath: path.path) == link)
    #expect(!fm.fileExists(atPath: missing.path))
    #expect(SengenProfileLexicon.importedSources.isEmpty)
  }

  @Test("Sengen: batch deletion checks all profile archives before modifying any file")
  func staleBatchDeletionPreservesDisk() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let common = SengenProfileLexicon.Source(id: "common", fingerprint: "v1", terms: [
      .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    let other = SengenProfileLexicon.Source(id: "other", fingerprint: "v2", terms: [
      .init(value: "萬芳", readings: ["ㄨㄢˋ", "ㄈㄤ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    for changed in SengenProfileLexicon.Profile.allCases {
      let folder = root.appendingPathComponent(changed.rawValue)
      try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
      _ = try SengenProfileLexicon.importSource(common, into: .general)
      _ = try SengenProfileLexicon.importSource(common, into: .creative)
      _ = try SengenProfileLexicon.importSource(other, into: .official)
      let changedURL = folder.appendingPathComponent(changed.rawValue + ".json")
      try Data("external change".utf8).write(to: changedURL, options: .atomic)
      let urls = SengenProfileLexicon.Profile.allCases.map {
        folder.appendingPathComponent($0.rawValue + ".json")
      }
      let bytes = try urls.map { try Data(contentsOf: $0) }
      let generation = SengenProfileLexicon.generation
      #expect(throws: (any Error).self) {
        try SengenProfileLexicon.removeImportedSource(id: common.id)
      }
      #expect(try urls.map { try Data(contentsOf: $0) } == bytes)
      #expect(SengenProfileLexicon.generation == generation)
    }
  }

  @Test("Sengen: deleting a shared batch preserves other batches and a missing batch is a no-op")
  func batchDeletionAcrossProfiles() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try SengenProfileLexicon.configure(directory: folder, preferred: .general, unified: true)
    let source = SengenProfileLexicon.Source(id: "common", fingerprint: "v1", terms: [
      .init(value: "川源", readings: ["ㄔㄨㄢ", "ㄩㄢˊ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    let keep = SengenProfileLexicon.Source(id: "keep", fingerprint: "v1", terms: [
      .init(value: "萬芳", readings: ["ㄨㄢˋ", "ㄈㄤ"], occurrences: 1, isProperName: true)
    ], contexts: [])
    for profile in SengenProfileLexicon.Profile.allCases {
      _ = try SengenProfileLexicon.importSource(source, into: profile)
      _ = try SengenProfileLexicon.importSource(keep, into: profile)
    }
    try SengenProfileLexicon.removeImportedSource(id: source.id)
    #expect(SengenProfileLexicon.importedSources == [keep])
    let generation = SengenProfileLexicon.generation
    try SengenProfileLexicon.removeImportedSource(id: source.id)
    #expect(SengenProfileLexicon.generation == generation)
    for profile in SengenProfileLexicon.Profile.allCases {
      try SengenProfileLexicon.configure(directory: folder, preferred: profile)
      #expect(SengenProfileLexicon.importedSources == [keep])
      #expect(!SengenProfileLexicon.hasEntry(readings: ["ㄔㄨㄢ", "ㄩㄢˊ"]))
      #expect(SengenProfileLexicon.hasEntry(readings: ["ㄨㄢˋ", "ㄈㄤ"]))
    }
  }
}
