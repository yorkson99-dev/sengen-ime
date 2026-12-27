// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Shared

/// Explicitly opted-in, locally retained, independent of personal learning.
/// No keyboard tap, network or external text access.
@MainActor public final class SengenCorpusPilot {
  public static let shared=SengenCorpusPilot()
  public static let changed=Notification.Name("SengenCorpusPilot.Changed")
  private func notify(){NotificationCenter.default.post(name:Self.changed,object:nil)}
  public struct Options:Codable,Equatable,Sendable {
    public var frequency=true
    public var corrections=true
    public var corpus=false
    public var diagnostics=false
    public init() {}
    private enum CodingKeys:String,CodingKey {case frequency,corrections,corpus,diagnostics}
    public init(from decoder:Decoder) throws {
      let c=try decoder.container(keyedBy:CodingKeys.self)
      frequency=try c.decode(Bool.self,forKey:.frequency)
      corrections=try c.decode(Bool.self,forKey:.corrections)
      corpus=try c.decode(Bool.self,forKey:.corpus)
      diagnostics=try c.decodeIfPresent(Bool.self,forKey:.diagnostics) ?? false
    }
  }
  public struct Row:Codable,Identifiable,Sendable,Equatable {
    public var id=UUID()
    public let kind:String
    public let text:String
    public let readings:[String]
    public var before:String?
    public var position:Int?
    public var sampleID:UUID?=nil
    // Only for independently consented full corpus: final engine word
    // boundaries, not human gold segmentation.
    public var wordLengths:[Int]?=nil
    public var count:Int
    public let version:String
    public let build:String
  }
  struct Edit:Sendable {
    let start:Int
    let readings:[String]
    let before:String
    let after:String
    let prefixReadings:[String]
  }
  struct Snapshot:Sendable {
    let epoch:UUID
    let rows:[Row]
  }
  public private(set) var joined=false
  public private(set) var running=false
  public private(set) var options=Options()
  public private(set) var epoch=UUID()
  private static let consentKey="SengenCorpusPilotConsentV1"
  private static let optionsKey="SengenCorpusPilotOptionsV1"
  // Absent for existing participants: never silently migrate paused collection to on.
  private static let runningKey="SengenCorpusPilotRunningV1"
  private var reviewToken:UUID?
  private var resumeAfterReview=false
  private let defaults:UserDefaults
  private let writer:Writer
  public convenience init(defaults:UserDefaults = .standard,root:URL?=nil) {
    self.init(defaults:defaults,root:root,maxRows:8000,maxBytes:4_000_000)
  }
  init(defaults:UserDefaults,root:URL?,maxRows:Int,maxBytes:Int) {
    self.defaults=defaults
    #if SENGEN_STG_BUILD
      guard Bundle.main.bundleIdentifier == "dev.yorkson99.inputmethod.SengenSTG",
            let observed = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            let support = SengenSTGStorage.checkedSupport(realHome: FileManager.realHomeDir, observedSupport: observed) else {
        preconditionFailure("STG corpus container unavailable")
      }
      let directory = SengenSTGStorage.dataRoot(under: support).appendingPathComponent("Sengen/CorpusPilot-v1", isDirectory: true)
      guard root == nil, defaults === UserDefaults.standard,
            SengenSTGStorage.checkedPath(directory, under: support) else {
        preconditionFailure("STG corpus path blocked")
      }
    #else
      let directory=root ?? FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Sengen/CorpusPilot-v1",isDirectory:true)
      #if os(macOS)
        guard SengenEnvironmentBoundary.permitsProductionPath(directory, realHome: FileManager.realHomeDir) else {
          preconditionFailure("Reserved corpus path blocked")
        }
      #endif
    #endif
    writer=Writer(root:directory,maxRows:maxRows,maxBytes:maxBytes)
    joined=defaults.bool(forKey:Self.consentKey)
    var optionsValid=defaults.object(forKey:Self.optionsKey)==nil
    if let data=defaults.data(forKey:Self.optionsKey),
      let value=try? JSONDecoder().decode(Options.self,from:data) {
      options=value;optionsValid=true
    }
    // Only an explicit saved opt-in to collection can resume. No disk load
    // here: the existing bounded writer validates storage before any write.
    if joined,optionsValid,defaults.object(forKey:Self.runningKey) as? Bool == true {
      running=writer.setEpoch(epoch)
    } else if defaults.object(forKey:Self.runningKey) != nil {
      defaults.set(false,forKey:Self.runningKey)
    }
  }
  public func join() {
    guard !joined else {return}
    joined=true;running=false;epoch=UUID()
    defaults.set(false,forKey:Self.runningKey)
    defaults.set(true,forKey:Self.consentKey);notify()
  }
  public func setRunning(_ value:Bool) {
    guard joined else {return}
    // A review freezes the collection. A deliberate pause while reviewing
    // cancels auto-resume even though the current runtime is already paused.
    if reviewToken != nil {
      if !value {resumeAfterReview=false}
      return
    }
    updateRunning(value)
  }
  private func updateRunning(_ value:Bool) {
    if running != value {
      epoch=UUID()
      running=writer.setEpoch(value ? epoch:nil) && value
    }
    defaults.set(running,forKey:Self.runningKey);notify()
  }
  public func beginReview()->UUID? {
    guard reviewToken==nil else {return nil}
    let token=UUID()
    resumeAfterReview=joined && running
    reviewToken=token
    // Persist paused during review: a crash or quit must not silently resume.
    updateRunning(false)
    return token
  }
  public func isReviewActive(_ token:UUID)->Bool {
    reviewToken==token && !running
  }
  public func endReview(_ token:UUID) {
    guard reviewToken==token else {return}
    let resume=resumeAfterReview && joined
    reviewToken=nil;resumeAfterReview=false
    if resume {updateRunning(true)}
  }
  public func setOptions(_ value:Options) {
    guard joined else {return}
    options=value;epoch=UUID()
    defaults.set(try? JSONEncoder().encode(value),forKey:Self.optionsKey)
    resumeAfterReview=false
    if !writer.setEpoch(running ? epoch:nil) {updateRunning(false)}
    notify()
  }
  public func leave(clear:Bool) {
    reviewToken=nil;resumeAfterReview=false
    updateRunning(false);joined=false;options=Options();epoch=UUID()
    defaults.removeObject(forKey:Self.consentKey)
    defaults.removeObject(forKey:Self.optionsKey)
    defaults.removeObject(forKey:Self.runningKey)
    if clear {writer.clear()};notify()
  }
  func submit(_ snapshot:Snapshot) {
    guard joined,running,snapshot.epoch==epoch,!snapshot.rows.isEmpty,
      snapshot.rows.allSatisfy({ row in
        if !options.corpus && (row.sampleID != nil || row.position != nil || row.wordLengths != nil) {return false}
        switch row.kind {
        case "word": return options.frequency
        case "correction": return options.corrections
        case "observation": return options.frequency && options.corrections
        case "corpus": return options.corpus
        case "diagnostic": return options.diagnostics
        default: return false
        }
      }) else {return}
    let submittedEpoch=snapshot.epoch
    writer.append(snapshot) { [weak self] in
      Task { @MainActor [weak self] in
        guard let self,self.epoch==submittedEpoch,self.running else {return}
        self.updateRunning(false)
      }
    }
  }
  public func rows()->[Row] {writer.rows()}
  public func remove(_ id:UUID) {
    writer.remove(id)
    if writer.error() != nil {resumeAfterReview=false;updateRunning(false)}
  }
  public func clear() {
    epoch=UUID();writer.setEpoch(nil);writer.clear()
    if !writer.setEpoch(running ? epoch:nil) || writer.error() != nil {
      resumeAfterReview=false;updateRunning(false)
    }
  }
  public var storageError:String? {writer.error()}
  public var capacityReached:Bool {writer.full()}
  public var droppedSnapshotsThisLaunch:Int {writer.dropped()}
  nonisolated static let diagnosticLabels:Set<String> = [
    "route:contextual","route:lightContext","route:base","route:exactMemory","route:empty",
    "route:noRoute","route:legacy","route:unknown",
    "rejection:none","rejection:inputLength","rejection:gridShape","rejection:recallOrPrototype",
    "rejection:marker","rejection:explicitPrior","rejection:readingFormat","rejection:nodeSpan",
    "rejection:nodeOverride","rejection:rawCap","rejection:conditionalManual","rejection:gramShape",
    "rejection:overlappingLocks","rejection:missingLocks","rejection:emptyLattice",
    "rejection:providerMutation","rejection:reentry","rejection:providerDecline","rejection:invalidPlan",
    "rejection:unknown","reachability:unknown"
  ]
  nonisolated static func isHan(_ text:String)->Bool {
    !text.isEmpty && text.unicodeScalars.allSatisfy {
      (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) ||
      (0x20000...0x323AF).contains($0.value)
    }
  }
  nonisolated static func isPunctuation(_ text:String)->Bool {
    !text.isEmpty && text.allSatisfy {"，。！？、；：「」『』（）《》〈〉…—".contains($0)}
  }
  nonisolated static func corpusReadings(text:String,keys:[String])->[String]? {
    guard (1...64).contains(text.count),text.count==keys.count else {return nil}
    var hasHan=false
    var result=[String]()
    for (ch,key) in zip(text,keys) {
      if isHan(String(ch)),!key.isEmpty,!key.hasPrefix("_") {
        hasHan=true;result.append(key)
      } else if isPunctuation(String(ch)),key.hasPrefix("_") {
        result.append("")
      } else {return nil}
    }
    return hasHan ? result:nil
  }
  public func reportData() throws -> Data {
    struct Report:Encodable {
      let schema=3
      let droppedSnapshotsThisLaunch:Int
      let purpose="User-reviewed Sengen corpus improvement contribution; not gold or training authorization."
      let rows:[Row]
      // Derived at export from the reviewed records only; never persist a
      // second hidden copy of the user's text.
      var analysis:Analysis {Analysis(rows:rows)}
      var wordOccurrences:Int {rows.filter{$0.kind=="word"}.reduce(0){$0+$1.count}}
      var corrections:Int {rows.filter{$0.kind=="correction"}.reduce(0){$0+$1.count}}
      var utterances:Int {rows.filter{$0.kind=="corpus"}.reduce(0){$0+$1.count}}
      var diagnosticCounts:[String:Int] {
        rows.filter{$0.kind=="diagnostic"}.reduce(into:[:]){$0[$1.text,default:0]+=$1.count}
      }
      enum CodingKeys:String,CodingKey {case schema,purpose,rows,analysis,wordOccurrences,corrections,utterances,diagnosticCounts,droppedSnapshotsThisLaunch}
      func encode(to encoder:Encoder) throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(schema,forKey:.schema);try c.encode(purpose,forKey:.purpose)
        try c.encode(rows,forKey:.rows);try c.encode(analysis,forKey:.analysis);try c.encode(wordOccurrences,forKey:.wordOccurrences)
        try c.encode(corrections,forKey:.corrections);try c.encode(utterances,forKey:.utterances)
        try c.encode(diagnosticCounts,forKey:.diagnosticCounts)
        try c.encode(droppedSnapshotsThisLaunch,forKey:.droppedSnapshotsThisLaunch)
      }
    }
    let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
    return try encoder.encode(Report(droppedSnapshotsThisLaunch:droppedSnapshotsThisLaunch,rows:rows()))
  }
  /// All private disk I/O is on one queue. The queue has a bounded pending
  /// count and epoch fence; pausing waits for any already-running write.
  nonisolated private final class Writer:@unchecked Sendable {
    private let queue=DispatchQueue(label:"Sengen.CorpusPilot.disk",qos:.utility)
    private let admission=NSLock()
    private var pending=0
    private var droppedCount=0
    private var active:UUID?
    private let root:URL
    private var cached:[Row]?
    private var problem:String?
    private var reached=false
    private let maxRows:Int,maxBytes:Int
    init(root:URL,maxRows:Int,maxBytes:Int) {self.root=root;self.maxRows=maxRows;self.maxBytes=maxBytes}
    private var file:URL {root.appendingPathComponent("records.json")}
    @discardableResult func setEpoch(_ epoch:UUID?)->Bool {queue.sync {
      guard epoch==nil || problem==nil else {active=nil;return false}
      active=epoch;return true
    }}
    private func pathsSafe()->Bool {
      #if SENGEN_STG_BUILD
        guard [root, file].allSatisfy({ SengenSTGStorage.permitsDataAccess($0, realHome: FileManager.realHomeDir) })
        else { problem="資料路徑異常。";return false }
      #endif
      let fm=FileManager.default
      for (url,type) in [(root,FileAttributeType.typeDirectory),(file,.typeRegular)] {
        if (try? fm.destinationOfSymbolicLink(atPath:url.path)) != nil {
          problem="資料路徑為符號連結，已拒絕操作。";return false
        }
        if fm.fileExists(atPath:url.path) {
          guard let attrs=try? fm.attributesOfItem(atPath:url.path),
            attrs[.type] as? FileAttributeType == type else {
            problem="資料路徑異常。";return false
          }
        }
      }
      return true
    }
    private func valid(_ row:Row)->Bool {
      guard (1...1_000_000).contains(row.count) else {return false}
      if row.kind != "corpus",row.wordLengths != nil {return false}
      if row.kind=="diagnostic" {
        return SengenCorpusPilot.diagnosticLabels.contains(row.text) && row.readings.isEmpty &&
          row.before==nil && row.position==nil && row.sampleID==nil
      }
      if row.kind=="corpus" {
        guard (1...64).contains(row.text.count),row.text.count==row.readings.count,
          row.before==nil,row.position==nil else {return false}
        if let lengths=row.wordLengths {
          guard lengths.count<=64,lengths.allSatisfy({(1...64).contains($0)}),
            lengths.reduce(0,+)==row.text.count else {return false}
        }
        let keys=zip(row.text,row.readings).map {ch,key in
          SengenCorpusPilot.isPunctuation(String(ch)) && key.isEmpty ? "_punctuation":key
        }
        return SengenCorpusPilot.corpusReadings(text:row.text,keys:keys)==row.readings
      }
      guard ["word","correction","observation"].contains(row.kind),
        (1...64).contains(row.text.count),SengenCorpusPilot.isHan(row.text),
        row.readings.count==row.text.count,
        row.readings.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("_") }) else {return false}
      switch row.kind {
      case "word":return row.before==nil && row.position==nil && row.sampleID==nil
      case "correction":
        guard let before=row.before,before != row.text,before.count==row.text.count,
          SengenCorpusPilot.isHan(before) else {return false}
        return (row.position==nil)==(row.sampleID==nil) && (row.position.map{$0>=0 && $0<=64-row.text.count} ?? true)
      case "observation":
        return row.text.count==1 && row.position==nil && row.sampleID==nil &&
          (row.before.map{$0.count==1 && $0 != row.text && SengenCorpusPilot.isHan($0)} ?? true)
      default:return false
      }
    }
    private func load()->[Row]? {
      guard pathsSafe() else {return nil}
      if let cached {return cached}
      do {
        if FileManager.default.fileExists(atPath:root.path) {
          let attrs=try FileManager.default.attributesOfItem(atPath:root.path)
          guard attrs[.type] as? FileAttributeType == .typeDirectory else {problem="資料目錄異常。";return nil}
        }
        guard FileManager.default.fileExists(atPath:file.path) else {cached=[];return []}
        let a=try FileManager.default.attributesOfItem(atPath:file.path)
        guard a[.type] as? FileAttributeType == .typeRegular,
          ((a[.size] as? NSNumber)?.intValue ?? Int.max) <= maxBytes else {
          problem="資料檔案異常或超過容量。";return nil
        }
        let data=try Data(contentsOf:file)
        let result=try JSONDecoder().decode([Row].self,from:data)
        guard result.count<=maxRows,result.allSatisfy(valid) else {problem="資料格式或容量異常。";return nil}
        cached=result;return result
      } catch {problem="無法讀取本機語料資料。";return nil}
    }
    private func save(_ rows:[Row])->Bool {
      do {
        guard pathsSafe(),rows.allSatisfy(valid) else {return false}
        let data=try JSONEncoder().encode(rows)
        guard rows.count<=maxRows,data.count<=maxBytes else {reached=true;return false}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,
          attributes:[.posixPermissions:0o700])
        let attrs=try FileManager.default.attributesOfItem(atPath:root.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory else {problem="資料目錄異常。";return false}
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:root.path)
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        cached=rows;problem=nil
        reached=rows.count>=maxRows || data.count>=maxBytes
        return true
      } catch {problem="無法保存本機語料資料。";return false}
    }
    func append(_ snapshot:Snapshot,onStorageFailure:@escaping @Sendable ()->Void) {
      admission.lock()
      guard pending<16 else {droppedCount=min(Int.max-1,droppedCount)+1;admission.unlock();return}
      pending+=1;admission.unlock()
      queue.async {
        defer {self.admission.lock();self.pending-=1;self.admission.unlock()}
        guard self.active==snapshot.epoch else {return}
        guard self.problem==nil, var rows=self.load() else {
          self.active=nil;self.recordDrop();onStorageFailure();return
        }
        guard snapshot.rows.allSatisfy(self.valid) else {self.recordDrop();return}
        for row in snapshot.rows {
          if row.sampleID==nil,row.position==nil,row.kind != "corpus",
            let i=rows.firstIndex(where:{$0.kind==row.kind && $0.text==row.text && $0.before==row.before &&
            $0.sampleID==nil && $0.position==nil && $0.readings==row.readings &&
            $0.version==row.version && $0.build==row.build}) {
            rows[i].count=min(1_000_000,rows[i].count+row.count)
          } else {rows.append(row)}
        }
        if !self.save(rows) {
          self.recordDrop()
          if self.problem != nil {self.active=nil;onStorageFailure()}
        }
      }
    }
    private func recordDrop() {admission.lock();droppedCount=min(Int.max-1,droppedCount)+1;admission.unlock()}
    func dropped()->Int {admission.lock();defer{admission.unlock()};return droppedCount}
    func rows()->[Row] {queue.sync{load() ?? []}}
    func error()->String? {queue.sync{problem}}
    func full()->Bool {queue.sync{reached}}
    func remove(_ id:UUID) {queue.sync{if let rows=load() {_=save(rows.filter{$0.id != id})}}}
    func clear() {queue.sync {
      do {
        guard pathsSafe() else {return}
        if FileManager.default.fileExists(atPath:root.path) {
          let attrs=try FileManager.default.attributesOfItem(atPath:root.path)
          guard attrs[.type] as? FileAttributeType == .typeDirectory else {problem="資料目錄異常。";return}
        }
        if FileManager.default.fileExists(atPath:file.path) {try FileManager.default.removeItem(at:file)}
        cached=[];reached=false;problem=nil
        admission.lock();droppedCount=0;admission.unlock()
      } catch {problem="無法清除本機語料資料。"}
    }}
  }
}

extension InputSession {
  func stageCorpusPilotEdit(candidate:SengenComposition.CandidatePair,original:[SengenComposition.GramInPath],position:Int) {
    guard !isRecoveryPreview, host.allowsCorpusPilot else { return }
    let pilot=corpusPilotInstance
    guard pilot.joined,pilot.running,pilot.options.corrections,!host.isSecureInputActive(),
      !isASCIIMode,inputMode == .imeModeCHT,let handler=inputHandler,handler.canRecordCompositionMemory,
      let hit=handler.assembler.assembledSentence.findGram(at:position),
      hit.gram.isExplicit,hit.gram.asCandidatePair==candidate,!hit.gram.isReadingMismatched,
      original.flatMap(\.keyArray)==handler.assembler.assembledSentence.flatMap(\.keyArray)
      else {return}
    guard corpusPilotEpoch==pilot.epoch else {return}
    let chars=Array(original.values.joined()),start=hit.range.lowerBound,end=hit.range.upperBound
    guard start>=0,end<=chars.count,start<end,candidate.value.count==end-start else {return}
    let before=String(chars[start..<end])
    guard before != candidate.value else {return}
    let prefix=original.flatMap(\.keyArray).prefix(end)
    let overlap=corpusPilotEdits.filter{$0.start<end && start<$0.start+$0.readings.count}
    if let prior=overlap.first,overlap.count==1,prior.start==start,
      prior.readings==candidate.keyArray,prior.prefixReadings==Array(prefix),prior.after==before {
      corpusPilotEdits.removeAll{$0.start==start}
      if prior.before != candidate.value {
        corpusPilotEdits.append(.init(start:start,readings:candidate.keyArray,before:prior.before,
          after:candidate.value,prefixReadings:Array(prefix)))
      }
    } else if !overlap.isEmpty || corpusPilotEdits.count>=16 {
      // No invented original winner after overlapping or untrackable edits.
      corpusPilotEdits=[];corpusPilotCorrectionsReliable=false
    } else if corpusPilotCorrectionsReliable {
      corpusPilotEdits.append(.init(start:start,readings:candidate.keyArray,before:before,
        after:candidate.value,prefixReadings:Array(prefix)))
    }
  }
  func corpusPilotSnapshot(_ buffer:String)->SengenCorpusPilot.Snapshot? {
    defer {corpusPilotEdits=[];corpusPilotEpoch=nil}
    guard !isRecoveryPreview, host.allowsCorpusPilot else { return nil }
    let pilot=corpusPilotInstance
    guard pilot.joined,pilot.running,corpusPilotEpoch==pilot.epoch,!host.isSecureInputActive(),!isASCIIMode,
      inputMode == .imeModeCHT,!isServingIMEItself,clientProxy?.hasClient()==true,
      let handler=inputHandler,handler.canRecordCompositionMemory,
      handler.currentTypingMethod == .vChewingFactory,
      !handler.isFuriousTypingModeEffective,!prefs.cassetteEnabled,
      (1...64).contains(buffer.count) else {return nil}
    let path=handler.assembler.assembledSentence
    guard path.values.joined()==buffer,path.allSatisfy({$0.value.count==$0.keyArray.count &&
      (!$0.isReadingMismatched || SengenCorpusPilot.isPunctuation($0.value))}),
      let readings=SengenCorpusPilot.corpusReadings(text:buffer,keys:path.flatMap(\.keyArray))
      else {return nil}
    let sampleID=pilot.options.corpus ? UUID():nil
    let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "unknown"
    let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "unknown"
    func row(_ kind:String,_ text:String,_ keys:[String],before:String?=nil,position:Int?=nil)->SengenCorpusPilot.Row {
      .init(kind:kind,text:text,readings:keys,before:before,position:position,sampleID:kind=="word" || kind=="diagnostic" ? nil:sampleID,count:1,version:version,build:build)
    }
    var rows=[SengenCorpusPilot.Row]()
    if pilot.options.frequency {
      // Sort unlinked word records; do not preserve utterance ordering.
      rows += path.filter{SengenCorpusPilot.isHan($0.value)}.map{row("word",$0.value,$0.keyArray)}.sorted{
        if $0.text != $1.text {return $0.text<$1.text}
        return $0.readings.lexicographicallyPrecedes($1.readings)
      }
    }
    var confirmed=[SengenCorpusPilot.Edit]()
    if pilot.options.corrections,corpusPilotEpoch==pilot.epoch,corpusPilotCorrectionsReliable {
      for edit in corpusPilotEdits {
        guard let hit=path.findGram(at:edit.start),hit.range.lowerBound==edit.start,
          hit.gram.isExplicit,hit.gram.keyArray==edit.readings,hit.gram.value==edit.after,
          Array(readings.prefix(edit.start+edit.readings.count))==edit.prefixReadings,
          SengenCorpusPilot.isHan(edit.before),SengenCorpusPilot.isHan(edit.after) else {continue}
        confirmed.append(edit)
        rows.append(row("correction",edit.after,edit.readings,before:edit.before,
          position:pilot.options.corpus ? edit.start:nil))
      }
    }
    if pilot.options.frequency,pilot.options.corrections,corpusPilotCorrectionsReliable,
      confirmed.count==corpusPilotEdits.count {
      var changed=[Int:String]()
      for edit in confirmed {
        for (offset,pair) in zip(edit.before,edit.after).enumerated() where pair.0 != pair.1 {
          changed[edit.start+offset]=String(pair.0)
        }
      }
      // Joint-consent denominator: final glyph occurrences with a confirmed
      // observed correction where available, NOT a gold error-rate sample.
      for (i,glyph) in buffer.enumerated() where SengenCorpusPilot.isHan(String(glyph)) {
        rows.append(.init(kind:"observation",text:String(glyph),readings:[readings[i]],
          before:changed[i],count:1,version:version,build:build))
      }
    }
    if pilot.options.corpus {
      var record=row("corpus",buffer,readings)
      record.wordLengths=path.map{$0.value.count}
      rows.append(record)
    }
    if pilot.options.diagnostics {
      let assembler=handler.assembler
      // Last assembly only, not per-keystroke coverage or reference reachability.
      let route=assembler.lastExclusiveOutcome.rawValue
      let label=route=="notRequested"
        ? (assembler.lastAssemblyHomaRuns>0 ? "route:legacy":"route:unknown")
        : "route:"+route
      let rejection=assembler.lastPrimaryRoute == .notRequested
        ? "rejection:unknown":"rejection:"+assembler.lastPrimaryRejection.rawValue
      for key in [label,rejection,"reachability:unknown"] {
        let safe=SengenCorpusPilot.diagnosticLabels.contains(key) ? key :
          (key.hasPrefix("route:") ? "route:unknown":"rejection:unknown")
        rows.append(row("diagnostic",safe,[]))
      }
    }
    return .init(epoch:pilot.epoch,rows:rows)
  }
}

// Distinct node identity: never compare a user-supplied symbol's visible name.
final class SengenCorpusPilotActionNode:CandidateNode {
  init(running:Bool) {super.init(name:running ? "暫停語料收集":"開始語料收集")}
}
extension SengenCorpusPilot {
  func symbolRoot(secure:Bool)->CandidateNode {
    let original=CandidateNode.root
    guard joined,(!secure || running) else {return original}
    func clone(_ node:CandidateNode)->CandidateNode {
      .init(name:node.name,members:node.members.map(clone))
    }
    return .init(name:original.name,members:[SengenCorpusPilotActionNode(running:running)]+original.members.map(clone))
  }
}

extension SengenCorpusPilot {
  /// Machine-consumable counts, partitioned by build; no inferred readings
  /// or unobserved correct/incorrect labels.
  struct Analysis:Encodable {
    struct Key:Hashable {
      let version:String,build:String,text:String,readings:[String]
      let before:String?
    }
    struct Count:Encodable {
      let version:String,build:String,text:String,readings:[String]
      let before:String?
      let count:Int
    }
    struct Incidence:Encodable {
      let version:String,build:String,text:String,readings:[String]
      let observedFinal:Int,manuallyChangedTo:Int
      var manualChangeFraction:Double {Double(manuallyChangedTo)/Double(observedFinal)}
      enum CodingKeys:String,CodingKey {case version,build,text,readings,observedFinal,manuallyChangedTo,manualChangeFraction}
      func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(version,forKey:.version);try c.encode(build,forKey:.build)
        try c.encode(text,forKey:.text);try c.encode(readings,forKey:.readings)
        try c.encode(observedFinal,forKey:.observedFinal);try c.encode(manuallyChangedTo,forKey:.manuallyChangedTo)
        try c.encode(manualChangeFraction,forKey:.manualChangeFraction)
      }
    }
    let wordFrequency:[Count]
    let glyphFrequency:[Count]
    let readingFrequency:[Count]
    let mistakenGlyphFrequency:[Count]
    let manualChangeIncidence:[Incidence]
    let wordCorrections:[Count]
    let glyphCorrections:[Count]
    let jointObservations:[Count]
    let observationMeaning="Final glyph occurrences under joint consent; before is a confirmed differing manual source when observed. No before does not prove correctness. Schema 2 history has no joint denominator."
    init(rows:[Row]) {
      var words=[Key:Int](),glyphs=[Key:Int](),readings=[Key:Int](),mistaken=[Key:Int]()
      var pairs=[Key:Int](),charPairs=[Key:Int](),observations=[Key:Int](),denominators=[Key:Int](),changed=[Key:Int]()
      func add(_ map:inout [Key:Int],_ row:Row,_ text:String,_ keys:[String],_ before:String?=nil) {
        let key=Key(version:row.version,build:row.build,text:text,readings:keys,before:before)
        map[key,default:0]+=row.count
      }
      for row in rows {
        switch row.kind {
        case "word":
          add(&words,row,row.text,row.readings)
          for (glyph,key) in zip(row.text,row.readings) {
            add(&glyphs,row,String(glyph),[key]);add(&readings,row,"",[key])
          }
        case "correction":
          guard let before=row.before,before.count==row.text.count else {continue}
          add(&pairs,row,row.text,row.readings,before)
          for (pair,key) in zip(zip(before,row.text),row.readings) where pair.0 != pair.1 {
            add(&charPairs,row,String(pair.1),[key],String(pair.0))
            add(&mistaken,row,String(pair.0),[key])
          }
        case "observation":
          add(&observations,row,row.text,row.readings,row.before)
          add(&denominators,row,row.text,row.readings)
          if row.before != nil {add(&changed,row,row.text,row.readings)}
        default:break
        }
      }
      func sorted(_ map:[Key:Int])->[Count] {
        map.map{key,value in Count(version:key.version,build:key.build,text:key.text,readings:key.readings,
          before:key.before,count:value)}.sorted {
          if $0.version != $1.version {return $0.version<$1.version}
          if $0.build != $1.build {return $0.build<$1.build}
          if $0.count != $1.count {return $0.count>$1.count}
          if $0.text != $1.text {return $0.text<$1.text}
          if $0.readings != $1.readings {return $0.readings.lexicographicallyPrecedes($1.readings)}
          return ($0.before ?? "")<($1.before ?? "")
        }
      }
      wordFrequency=sorted(words);glyphFrequency=sorted(glyphs);readingFrequency=sorted(readings)
      mistakenGlyphFrequency=sorted(mistaken)
      manualChangeIncidence=sorted(denominators).map { item in
        let key=Key(version:item.version,build:item.build,text:item.text,readings:item.readings,before:nil)
        return Incidence(version:item.version,build:item.build,text:item.text,readings:item.readings,
          observedFinal:item.count,manuallyChangedTo:changed[key,default:0])
      }
      wordCorrections=sorted(pairs);glyphCorrections=sorted(charPairs);jointObservations=sorted(observations)
    }
  }
}
