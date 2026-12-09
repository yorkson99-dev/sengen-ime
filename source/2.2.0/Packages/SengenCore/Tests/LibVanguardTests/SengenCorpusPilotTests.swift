// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import Testing
@testable import SengenInputRuntime

@MainActor struct SengenCorpusPilotTests {
  private func fixture(_ body:(SengenCorpusPilot,UserDefaults,URL)throws->Void) throws {
    let id=UUID().uuidString
    let defaults=try #require(UserDefaults(suiteName:id))
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(id)
    defer {defaults.removePersistentDomain(forName:id);try? FileManager.default.removeItem(at:root)}
    try body(SengenCorpusPilot(defaults:defaults,root:root),defaults,root)
  }
  private func word()->SengenCorpusPilot.Row {
    .init(kind:"word",text:"測試",readings:["ㄘㄜˋ","ㄕˋ"],count:1,version:"test",build:"0")
  }
  @Test func exportIsReadOnlyAndDeletionSurvivesRestart() throws {
    try fixture { pilot, defaults, root in
      pilot.join()
      pilot.setRunning(true)
      pilot.submit(.init(epoch: pilot.epoch, rows: [word()]))
      let row = try #require(pilot.rows().first)
      let report = try #require(JSONSerialization.jsonObject(with: pilot.reportData()) as? [String: Any])
      #expect(report["schema"] as? Int == 3)
      #expect(report["wordOccurrences"] as? Int == 1)
      #expect(report["utterances"] as? Int == 0)
      #expect(pilot.rows().first?.id == row.id)
      pilot.remove(row.id)
      #expect(pilot.rows().isEmpty)
      pilot.setRunning(false)
      let restarted = SengenCorpusPilot(defaults: defaults, root: root)
      #expect(!restarted.running)
      #expect(restarted.rows().isEmpty)
    }
  }

  @Test func defaultOffAndStaleEpochCannotWrite() throws {
    try fixture {pilot,_,_ in
      #expect(!pilot.joined && !pilot.running && !pilot.options.corpus)
      pilot.submit(.init(epoch:pilot.epoch,rows:[word()]))
      #expect(pilot.rows().isEmpty)
      pilot.join();pilot.setRunning(true)
      let old=pilot.epoch
      pilot.setRunning(false)
      pilot.submit(.init(epoch:old,rows:[word()]))
      #expect(pilot.rows().isEmpty)
      pilot.setRunning(true)
      pilot.submit(.init(epoch:old,rows:[word()]))
      #expect(pilot.rows().isEmpty)
    }
  }
  @Test func frequencyAggregatesAndExplicitPauseSurvivesRestart() throws {
    try fixture {pilot,defaults,root in
      pilot.join();pilot.setRunning(true)
      for _ in 0..<2 {pilot.submit(.init(epoch:pilot.epoch,rows:[word()]))}
      let rows=pilot.rows()
      #expect(rows.count==1 && rows.first?.count==2)
      #expect(rows.first?.sampleID==nil)
      pilot.setRunning(false)
      let reopened=SengenCorpusPilot(defaults:defaults,root:root)
      #expect(reopened.joined && !reopened.running)
      #expect(reopened.rows()==rows)
      let id=try #require(rows.first?.id)
      reopened.remove(id);#expect(reopened.rows().isEmpty)
    }
  }
  @Test func explicitStartResumesAndLegacyConsentStaysPaused() throws {
    try fixture {pilot,defaults,root in
      pilot.join()
      let legacy=SengenCorpusPilot(defaults:defaults,root:root)
      #expect(legacy.joined && !legacy.running)
      pilot.setRunning(true)
      let restarted=SengenCorpusPilot(defaults:defaults,root:root)
      #expect(restarted.joined && restarted.running && !restarted.options.corpus)
      restarted.submit(.init(epoch:restarted.epoch,rows:[word()]))
      #expect(restarted.rows().count==1)
      restarted.leave(clear:false)
      let exited=SengenCorpusPilot(defaults:defaults,root:root)
      #expect(!exited.joined && !exited.running)
    }
  }
  @Test func legacyMissingRunningPreferenceStaysPaused() throws {
    try fixture {_,defaults,root in
      defaults.set(true,forKey:"SengenCorpusPilotConsentV1")
      #expect(!SengenCorpusPilot(defaults:defaults,root:root).running)
    }
  }
  @Test func malformedOptionsNeverAutoResume() throws {
    try fixture {pilot,defaults,root in
      pilot.join();pilot.setRunning(true)
      defaults.set(Data("invalid".utf8),forKey:"SengenCorpusPilotOptionsV1")
      #expect(!SengenCorpusPilot(defaults:defaults,root:root).running)
    }
  }
  @Test func reviewFencesWritesAndRestoresOnlyValidIntent() throws {
    try fixture {pilot,defaults,root in
      pilot.join();pilot.setRunning(true)
      let old=pilot.epoch
      let token=try #require(pilot.beginReview())
      #expect(pilot.isReviewActive(token) && !pilot.running)
      #expect(!SengenCorpusPilot(defaults:defaults,root:root).running)
      pilot.setRunning(true)
      #expect(!pilot.running)
      pilot.submit(.init(epoch:old,rows:[word()]))
      #expect(pilot.rows().isEmpty)
      pilot.endReview(UUID())
      #expect(!pilot.running)
      pilot.endReview(token)
      #expect(pilot.running)
      let second=try #require(pilot.beginReview())
      pilot.setRunning(false)
      pilot.endReview(second)
      #expect(!pilot.running)
      let third=try #require(pilot.beginReview())
      pilot.leave(clear:false)
      pilot.join()
      pilot.endReview(third)
      #expect(!pilot.running)
    }
  }
  @Test func reviewOptionsChangeCancelsAutomaticResume() throws {
    try fixture {pilot,_,_ in
      pilot.join();pilot.setRunning(true)
      let token=try #require(pilot.beginReview())
      var opts=pilot.options;opts.frequency=false
      pilot.setOptions(opts)
      pilot.endReview(token)
      #expect(!pilot.running)
    }
  }
  @Test func optionEpochAndExitClearAreIndependent() throws {
    try fixture {pilot,defaults,root in
      pilot.join();pilot.setRunning(true)
      let old=pilot.epoch
      var opts=pilot.options;opts.frequency=false
      pilot.setOptions(opts)
      pilot.submit(.init(epoch:old,rows:[word()]))
      #expect(pilot.rows().isEmpty)
      pilot.leave(clear:true)
      #expect(!pilot.joined && !pilot.running)
      #expect(SengenCorpusPilot(defaults:defaults,root:root).rows().isEmpty)
    }
  }
  @Test func capacityDoesNotPreventExistingFrequencyAggregation() throws {
    try fixture {_,defaults,root in
      let pilot=SengenCorpusPilot(defaults:defaults,root:root,maxRows:1,maxBytes:20_000)
      pilot.join();pilot.setRunning(true)
      pilot.submit(.init(epoch:pilot.epoch,rows:[word()]))
      #expect(pilot.rows().count==1)
      #expect(pilot.capacityReached)
      let other=SengenCorpusPilot.Row(kind:"word",text:"其他",readings:["ㄑㄧˊ","ㄊㄚ"],count:1,version:"test",build:"0")
      pilot.submit(.init(epoch:pilot.epoch,rows:[other]))
      #expect(pilot.rows().count==1)
      #expect(pilot.droppedSnapshotsThisLaunch==1)
      pilot.submit(.init(epoch:pilot.epoch,rows:[word()]))
      #expect(pilot.rows().first?.count==2)
      let id=try #require(pilot.rows().first?.id)
      pilot.remove(id)
      #expect(!pilot.capacityReached)
      pilot.submit(.init(epoch:pilot.epoch,rows:[other]))
      #expect(pilot.rows().first?.text=="其他")
    }
  }
  @Test func fullSentenceConsentAlsoGatesLinkMetadata() throws {
    try fixture {pilot,_,_ in
      pilot.join();pilot.setRunning(true)
      let linked=SengenCorpusPilot.Row(kind:"correction",text:"測試",readings:["ㄘㄜˋ","ㄕˋ"],
        before:"側試",position:0,sampleID:UUID(),count:1,version:"test",build:"0")
      pilot.submit(.init(epoch:pilot.epoch,rows:[linked]))
      #expect(pilot.rows().isEmpty)
    }
  }
  @Test func punctuationAlignmentRejectsUntrustedText() {
    #expect(SengenCorpusPilot.corpusReadings(text:"你好，",keys:["ㄋㄧˇ","ㄏㄠˇ","_punctuation"]) == ["ㄋㄧˇ","ㄏㄠˇ",""])
    #expect(SengenCorpusPilot.corpusReadings(text:"你好A",keys:["ㄋㄧˇ","ㄏㄠˇ","_a"]) == nil)
    #expect(SengenCorpusPilot.corpusReadings(text:"你好，",keys:["ㄋㄧˇ","ㄏㄠˇ","ㄚ"]) == nil)
    #expect(SengenCorpusPilot.corpusReadings(text:"，",keys:["_punctuation"]) == nil)
  }
  @Test func legacyConsentDoesNotEnableDiagnostics() throws {
    let data=Data(#"{"frequency":true,"corrections":true,"corpus":false}"#.utf8)
    let options=try JSONDecoder().decode(SengenCorpusPilot.Options.self,from:data)
    #expect(!options.diagnostics)
  }
  @Test func diagnosticRowsAreBoundedVocabulary() throws {
    try fixture {pilot,_,_ in
      pilot.join();pilot.setRunning(true)
      let row=SengenCorpusPilot.Row(kind:"diagnostic",text:"route:base",readings:[],count:1,version:"test",build:"0")
      pilot.submit(.init(epoch:pilot.epoch,rows:[row]))
      #expect(pilot.rows().isEmpty)
      var opts=pilot.options;opts.diagnostics=true;pilot.setOptions(opts)
      for _ in 0..<2 {pilot.submit(.init(epoch:pilot.epoch,rows:[row]))}
      #expect(pilot.rows().first?.count==2)
      let bad=SengenCorpusPilot.Row(kind:"diagnostic",text:"私人內容",readings:[],count:1,version:"test",build:"0")
      pilot.submit(.init(epoch:pilot.epoch,rows:[bad]))
      #expect(pilot.rows().count==1)
      #expect(pilot.droppedSnapshotsThisLaunch==1)
    }
  }
  @Test func rejectsSymlinkRecordFile() throws {
    try fixture {pilot,_,root in
      let fm=FileManager.default
      try fm.createDirectory(at:root,withIntermediateDirectories:true)
      let target=root.appendingPathComponent("unrelated")
      let original=Data("untouched".utf8)
      try original.write(to:target)
      try fm.createSymbolicLink(at:root.appendingPathComponent("records.json"),withDestinationURL:target)
      pilot.join();pilot.setRunning(true)
      pilot.submit(.init(epoch:pilot.epoch,rows:[word()]))
      #expect(pilot.rows().isEmpty)
      #expect(pilot.storageError != nil)
      #expect(try Data(contentsOf:target)==original)
      pilot.clear()
      #expect(try Data(contentsOf:target)==original)
    }
  }
  @Test func shortcutNodeOnlyAppearsForParticipantsAndDoesNotAlterOriginal() throws {
    try fixture {pilot,_,_ in
      let original=CandidateNode.root.members.map(\.name)
      #expect(pilot.symbolRoot(secure:false).members.map(\.name)==original)
      pilot.join()
      #expect(pilot.symbolRoot(secure:false).members.first is SengenCorpusPilotActionNode)
      #expect(pilot.symbolRoot(secure:true).members.map(\.name)==original)
      pilot.setRunning(true)
      #expect(pilot.symbolRoot(secure:true).members.first?.name=="暫停語料收集")
      #expect(Array(pilot.symbolRoot(secure:false).members.dropFirst()).map(\.name)==original)
      #expect(CandidateNode.root.members.map(\.name)==original)
      pilot.leave(clear:false)
      #expect(pilot.symbolRoot(secure:false).members.map(\.name)==original)
    }
  }

  @Test func schemaThreeAggregatesByReadingBuildAndChangedGlyphOnly() throws {
    try fixture {pilot,_,_ in
      pilot.join();pilot.setRunning(true)
      let r=["ㄧˇ","ㄍㄥ","ㄒㄧㄣ"]
      let rows:[SengenCorpusPilot.Row]=[
        .init(kind:"word",text:"已更新",readings:r,count:3,version:"test",build:"6"),
        .init(kind:"correction",text:"已更新",readings:r,before:"以更新",count:2,version:"test",build:"6"),
        .init(kind:"observation",text:"已",readings:[r[0]],before:"以",count:2,version:"test",build:"6"),
        .init(kind:"observation",text:"已",readings:[r[0]],count:1,version:"test",build:"6"),
        .init(kind:"word",text:"已",readings:[r[0]],count:7,version:"test",build:"7"),
      ]
      pilot.submit(.init(epoch:pilot.epoch,rows:rows))
      let report=try #require(JSONSerialization.jsonObject(with:pilot.reportData()) as? [String:Any])
      #expect(report["schema"] as? Int==3)
      let analysis=try #require(report["analysis"] as? [String:Any])
      let glyphs=try #require(analysis["glyphFrequency"] as? [[String:Any]])
      #expect(glyphs.filter{$0["text"] as? String=="已"}.count==2)
      let pairs=try #require(analysis["glyphCorrections"] as? [[String:Any]])
      #expect(pairs.count==1)
      #expect(pairs.first?["before"] as? String=="以")
      #expect(pairs.first?["text"] as? String=="已")
      #expect(pairs.first?["count"] as? Int==2)
      let incidence=try #require(analysis["manualChangeIncidence"] as? [[String:Any]])
      #expect(incidence.count==1)
      #expect(incidence.first?["observedFinal"] as? Int==3)
      #expect(incidence.first?["manuallyChangedTo"] as? Int==2)
    }
  }
  @Test func observationsRequireBothOptionsAndUnlinkedPairsAggregate() throws {
    try fixture {pilot,_,_ in
      pilot.join();pilot.setRunning(true)
      let row=SengenCorpusPilot.Row(kind:"correction",text:"已",readings:["ㄧˇ"],before:"以",count:1,version:"test",build:"6")
      let observation=SengenCorpusPilot.Row(kind:"observation",text:"已",readings:["ㄧˇ"],before:"以",count:1,version:"test",build:"6")
      for _ in 0..<2 {pilot.submit(.init(epoch:pilot.epoch,rows:[row,observation]))}
      #expect(pilot.rows().count==2)
      #expect(pilot.rows().allSatisfy{$0.count==2})
      var opts=pilot.options;opts.frequency=false;pilot.setOptions(opts)
      pilot.submit(.init(epoch:pilot.epoch,rows:[observation]))
      #expect(pilot.rows().allSatisfy{$0.count==2})
      let bad=SengenCorpusPilot.Row(kind:"correction",text:"已",readings:["ㄧˇ"],before:"以更新",count:1,version:"test",build:"6")
      pilot.submit(.init(epoch:pilot.epoch,rows:[bad]))
      #expect(pilot.rows().count==2)
    }
  }

  @Test func corpusWordBoundariesRequireSeparateConsentAndValidAlignment() throws {
    try fixture {pilot,_,_ in
      pilot.join();pilot.setRunning(true)
      let row=SengenCorpusPilot.Row(kind:"corpus",text:"先不要",readings:["ㄒㄧㄢ","ㄅㄨˋ","ㄧㄠˋ"],
        sampleID:UUID(),wordLengths:[1,2],count:1,version:"test",build:"6")
      pilot.submit(.init(epoch:pilot.epoch,rows:[row]))
      #expect(pilot.rows().isEmpty)
      var opts=pilot.options;opts.corpus=true;pilot.setOptions(opts)
      pilot.submit(.init(epoch:pilot.epoch,rows:[row]))
      #expect(pilot.rows().first?.wordLengths==[1,2])
      var invalid=row;invalid.wordLengths=[1,1]
      pilot.submit(.init(epoch:pilot.epoch,rows:[invalid]))
      #expect(pilot.rows().count==1)
    }
  }
}
