// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation
import SengenPersonalization
import Testing
@testable import LexiconAssembly

@Suite(.serialized)
struct SengenShortLongMemoryTests {
  private let t = 1_800_000_000.0
  private let key = "sengen-exact-v2:ㄓㄜˋ\tㄨㄢˇ\tㄊㄤ"
  private let v3 = "sengen-exact-v3:ㄑㄩㄢˊ\tㄌㄧˋ\n保障人民的"

  private func record(_ p:LXAssembly.LXPerceptor,_ key:String,_ value:String,_ age:Double,
    active:Bool=true) {
    p.memorizePerception((key,value),timestamp:t+age,shortLongSengen:active,saveCallback:{})
  }

  @Test func hanSingletonScoreLeavesCompoundFrequenciesUnchanged() {
    let score=LXAssembly.LXFacade.sengenHanSingletonScore
    let reading=["ㄏㄢˋ"]
    #expect(score(reading,"和",-10,0) > score(reading,"漢",0,0))
    #expect(score(reading,"和",-10,0) > score(reading,"汗",3,0))
    #expect(score(["ㄏㄢˋ","ㄗˋ"],"漢字",3,0)==3)
    #expect(score(["ㄏㄜˊ"],"和",3,0)==3)
  }

  @Test func isolatedRejectedCharacterExpiresAndCanBeReversed() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let r=["ㄏㄢˋ"]
    let event=try #require(R.captureIsolated(readings:r,rejected:"漢",selected:"和",wasExplicit:false))
    let key=try #require(event.storageKey)
    #expect(R.captureIsolated(readings:r,rejected:"漢",selected:"和",wasExplicit:true)==nil)
    #expect(R.captureIsolated(readings:r+["ㄗˋ"],rejected:"漢字",selected:"和字",wasExplicit:false)==nil)
    let p=LXAssembly.LXPerceptor()
    let id=UUID()
    p.memorizePerception((event.key,event.selected),timestamp:t,shortLongSengen:true,verifiedManualCommitID:id,saveCallback:{})
    #expect(p.recordSengenRejection(event,commitID:id,timestamp:t))
    #expect(p.sengenRejections(keys:[key],timestamp:t+599)[key]?.surface=="漢")
    #expect(p.sengenRejections(keys:[key],timestamp:t+1800).isEmpty)
    #expect(p.clearSengenRejection(key:key,selected:"漢",timestamp:t+1))
    #expect(p.sengenRejections(keys:[key],timestamp:t+2).isEmpty)
  }

  @Test func verifiedNegativeStoreIsBoundedIsolatedAndReversible() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let readings=["ㄑㄩㄢˊ","ㄌㄧˋ"]
    let evidence=try #require(R.capture(readings:readings,rejected:"權力",selected:"權利",
      precedingContext:"保障人民的",start:0,wasExplicit:false))
    let negative=try #require(evidence.storageKey)
    let other=try #require(R.storageKey(readings:readings,context:"行使"))
    let p=LXAssembly.LXPerceptor(capacity:3)
    record(p,key,"這碗湯",0)
    let id=UUID()
    p.memorizePerception((v3,"權利"),timestamp:t,shortLongSengen:true,verifiedManualCommitID:id,saveCallback:{})
    #expect(p.recordSengenRejection(evidence,commitID:id,timestamp:t))
    #expect(!p.recordSengenRejection(evidence,commitID:id,timestamp:t+1))
    #expect(!p.recordSengenRejection(evidence,commitID:UUID(),timestamp:t-1))
    #expect(p.sengenRejections(keys:[negative,other,v3],timestamp:t+599)[negative]?.surface=="權力")
    #expect(p.sengenRejections(keys:[negative,other,v3],timestamp:t+599).count==1)
    #expect((p.sengenRejections(keys:[negative],timestamp:t+900)[negative]?.weight ?? 0) < 1)
    #expect(R.storageKey(readings:readings,context:"的")==nil)
    #expect(p.sengenRejections(keys:[negative],timestamp:t+1800).isEmpty)
    #expect(p.sengenRejections(keys:[negative],timestamp:t-1).isEmpty)
    #expect(p.shortSengenCorrection(for:negative,timestamp:t)==nil)
    #expect(p.sengenConfirmationTicket(for:negative,timestamp:t)==nil)
    let bytes=try JSONEncoder().encode(p.getSavableData())
    let reopened=LXAssembly.LXPerceptor(capacity:3)
    reopened.loadData(from:try JSONDecoder().decode([LXAssembly.LXPerceptor.KeyPerceptionPair].self,from:bytes))
    #expect(reopened.sengenRejections(keys:[negative],timestamp:t+1)[negative]?.surface=="權力")
    #expect(!reopened.clearSengenRejection(key:negative,selected:"權利",timestamp:t+2))
    #expect(reopened.clearSengenRejection(key:negative,selected:"權力",timestamp:t+2))
    #expect(reopened.sengenRejections(keys:[negative],timestamp:t+2).isEmpty)
    #expect(!reopened.recordSengenRejection(evidence,commitID:UUID(),timestamp:t+3))
    #expect(reopened.recordSengenRejection(evidence,commitID:id,timestamp:t))
    record(reopened,"sengen-exact-v2:ㄧˇ","已",4)
    #expect(reopened.sengenRejections(keys:[negative],timestamp:t+4).isEmpty)
    #expect(reopened.shortSengenCorrection(for:key,timestamp:t+4)=="這碗湯")
    #expect(reopened.shortSengenCorrection(for:v3,timestamp:t+4)=="權利")
    #expect(!reopened.recordSengenRejection(evidence,commitID:UUID(),timestamp:t+5))
  }

  @Test func twoReadingEditRequiresMatchingWholePositive() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let readings=["ㄑㄩㄢˊ","ㄌㄧˋ"]
    let e=try #require(R.captureWholeLearnedEdit(readings:readings,original:"權力",corrected:"權利",
      manualStart:1,manualSurface:"利",precedingContext:nil,learnedWinner:false))
    let p=LXAssembly.LXPerceptor(),id=UUID()
    let k=try #require(SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:nil))
    #expect(!p.recordSengenRejection(e,commitID:id,timestamp:t))
    p.memorizePerception((k,"權利"),timestamp:t,shortLongSengen:true,verifiedManualCommitID:id,saveCallback:{})
    #expect(p.recordSengenRejection(e,commitID:id,timestamp:t))
    #expect(p.sengenRejectionRows(timestamp:t+1).first?.positiveKey==k)
  }

  @Test func internalNegativeStoreRoundTripsAndRemainsSeparateFromHostContext() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let keys=["ㄅㄠˇ","ㄓㄤˋ","ㄑㄩㄢˊ","ㄌㄧˋ"]
    let e=try #require(R.captureWithinComposition(readings:keys,original:"保障權力",corrected:"保障權利",
      wordStart:2,wordLength:2,manualStart:2,manualLength:2,manualSurface:"權利",
      precedingContext:nil,verifiedWordSpan:false,wasExplicit:false))
    let key=try #require(e.storageKey)
    let hostKey=try #require(R.storageKey(readings:keys,context:"行使"))
    let p=LXAssembly.LXPerceptor(capacity:64)
    let id=UUID()
    let positive=try #require(SengenShortLongMemoryPolicy.exactKey(readings:keys,precedingContext:nil))
    p.memorizePerception((positive,e.selected),timestamp:t,shortLongSengen:true,verifiedManualCommitID:id,saveCallback:{})
    #expect(p.recordSengenRejection(e,commitID:id,timestamp:t))
    let bytes=try JSONEncoder().encode(p.getSavableData())
    let reopened=LXAssembly.LXPerceptor(capacity:64)
    reopened.loadData(from:try JSONDecoder().decode([LXAssembly.LXPerceptor.KeyPerceptionPair].self,from:bytes))
    #expect(reopened.sengenRejections(keys:[key,hostKey],timestamp:t+1)[key]?.surface=="保障權力")
    #expect(reopened.sengenRejections(keys:[hostKey],timestamp:t+1).isEmpty)
    #expect(reopened.clearSengenRejection(key:key,selected:"保障權力",timestamp:t+2))
    #expect(reopened.sengenRejections(keys:[key],timestamp:t+2).isEmpty)
  }

  @Test func verifiedWholeEditDefersOnlyTheRejectedCompositionAndContext() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let keys=["ㄧ","ㄨㄢˇ","ㄊㄤ"]
    let evidence=try #require(R.captureWholeLearnedEdit(readings:keys,original:"一晚湯",
      corrected:"一碗湯",manualStart:1,manualSurface:"碗",precedingContext:"剛剛喝了"))
    #expect(evidence.matches(readings:keys,surface:"一碗湯",context:"剛剛喝了",verified:true))
    #expect(!evidence.matches(readings:keys,surface:"一碗湯",context:"昨晚睡了",verified:true))
    #expect(R.captureWholeLearnedEdit(readings:keys,original:"一晚湯",corrected:"兩碗湯",
      manualStart:1,manualSurface:"碗",precedingContext:nil) == nil)
    let store=LXAssembly.LXPerceptor(capacity:64)
    let exact=try #require(evidence.storageKey)
    let otherContext=try #require(R.storageKey(readings:keys,context:"昨晚睡了"))
    let otherReadings=try #require(R.storageKey(readings:["ㄧ","ㄨㄢˇ","ㄈㄢˋ"],context:"剛剛喝了"))
    let id=UUID()
    store.memorizePerception((evidence.key,evidence.selected),timestamp:t,shortLongSengen:true,verifiedManualCommitID:id,saveCallback:{})
    #expect(store.recordSengenRejection(evidence,commitID:id,timestamp:t))
    let hits=store.sengenRejections(keys:[exact,otherContext,otherReadings],timestamp:t+1)
    #expect(hits[exact]?.surface=="一晚湯")
    #expect(hits.count==1)
  }

  @Test func pairedManagementRejectsStaleDeletionAndReleasesOnPromotion() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let readings=["ㄑㄩㄢˊ","ㄌㄧˋ"]
    let p=LXAssembly.LXPerceptor(capacity:64),id=UUID()
    let a=try #require(R.capture(readings:readings,rejected:"權力",selected:"權利",
      precedingContext:"保障人民的",start:0,wasExplicit:false))
    let b=try #require(R.capture(readings:readings,rejected:"權利",selected:"權力",
      precedingContext:"行使",start:0,wasExplicit:false))
    for e in [a,b] {
      p.memorizePerception((e.key,e.selected),timestamp:t,shortLongSengen:true,verifiedManualCommitID:id,saveCallback:{})
      #expect(p.recordSengenRejection(e,commitID:id,timestamp:t))
    }
    let keyA=try #require(a.storageKey),keyB=try #require(b.storageKey)
    #expect(!p.clearSengenPairedMemory(positiveKey:v3,positiveSurface:a.selected,
      negativeKey:keyA,negativeSurface:a.rejected,expectedCommitID:UUID(),timestamp:t+1))
    #expect(!p.clearSengenPairedMemory(positiveKey:v3,positiveSurface:a.selected,
      negativeKey:keyB,negativeSurface:b.rejected,expectedCommitID:id,timestamp:t+1))
    let ticket=try #require(p.sengenConfirmationTicket(for:v3,timestamp:t+1))
    #expect(p.confirmSengenMemory(ticket,key:v3,surface:a.selected,commitID:UUID(),
      timestamp:t+1,kind:.implicit,saveCallback:{}))
    #expect(p.exactCorrection(for:v3,timestamp:t+2)==a.selected)
    #expect(p.sengenRejectionRows(timestamp:t+2).map(\.key)==[keyB])
    #expect(p.clearSengenRejection(key:keyB,selected:b.rejected,timestamp:t+2,expectedCommitID:id))
    #expect(p.shortSengenCorrection(for:b.key,timestamp:t+3)==b.selected)
    #expect(p.exactCorrection(for:v3,timestamp:t+3)==a.selected)
  }

  @Test func isolatedPairSharesExpiryWithoutPromotingOrGuessingOldAssociation() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let reading="ㄧˇ"
    let evidence=try #require(R.captureIsolated(readings:[reading],rejected:"已",selected:"以",wasExplicit:false))
    let negative=try #require(evidence.storageKey),positive=evidence.key,id=UUID()
    let store=LXAssembly.LXPerceptor()
    #expect(!store.recordSengenRejection(evidence,commitID:id,timestamp:t))
    store.memorizePerception((positive,"以"),timestamp:t,shortLongSengen:true,saveCallback:{})
    #expect(store.sengenRejectionRows(timestamp:t+1).first?.positiveKey==nil)

    let sameEvent=LXAssembly.LXPerceptor()
    sameEvent.memorizePerception((positive,"以"),timestamp:t,shortLongSengen:true,
      verifiedManualCommitID:id,saveCallback:{})
    #expect(sameEvent.recordSengenRejection(evidence,commitID:id,timestamp:t))
    #expect(sameEvent.sengenRejectionRows(timestamp:t+1).first?.positiveSurface=="以")
    #expect(sameEvent.sengenConfirmationTicket(for:positive,timestamp:t+10)==nil)
    for time in [t+599,t+600,t+1799,t+1800] {
      let raised=sameEvent.sengenFragmentCorrections(keys:[positive],timestamp:time,includeDecay:true)[positive]
      let lowered=sameEvent.sengenRejections(keys:[negative],timestamp:time)[negative]
      #expect(raised?.weight==lowered?.weight)
      #expect((raised != nil)==(time < t+1800))
    }

    let differentEvent=LXAssembly.LXPerceptor()
    differentEvent.memorizePerception((positive,"以"),timestamp:t+1,shortLongSengen:true,
      verifiedManualCommitID:id,saveCallback:{})
    #expect(!differentEvent.recordSengenRejection(evidence,commitID:id,timestamp:t+2))
    #expect(differentEvent.sengenRejectionRows(timestamp:t+2).isEmpty)
  }

  @Test func repeatedManualChoiceRefreshesBothAndRejectsStaleRemoval() throws {
    let e=try #require(YukibaLocalMemoryScope.Rejection.captureIsolated(readings:["ㄧˇ"],
      rejected:"以",selected:"已",wasExplicit:false))
    let p=LXAssembly.LXPerceptor(),id=UUID(),next=UUID(),k=try #require(e.storageKey)
    p.memorizePerception((e.key,e.selected),timestamp:t,shortLongSengen:true,verifiedManualCommitID:id,saveCallback:{})
    #expect(!p.recordSengenRejection(e,commitID:next,timestamp:t))
    #expect(p.recordSengenRejection(e,commitID:id,timestamp:t))
    p.memorizePerception((e.key,e.selected),timestamp:t+5,shortLongSengen:true,verifiedManualCommitID:next,saveCallback:{})
    #expect(p.sengenRejections(keys:[k],timestamp:t+6).isEmpty)
    #expect(p.recordSengenRejection(e,commitID:next,timestamp:t+5))
    #expect(!p.clearSengenRejection(key:k,selected:"以",timestamp:t+6,expectedCommitID:id))
    #expect(p.sengenRejectionRows(timestamp:t+1801).first?.positiveSurface=="已")
    #expect(p.clearSengenPairedMemory(positiveKey:e.key,positiveSurface:"已",negativeKey:k,
      negativeSurface:"以",expectedCommitID:next,timestamp:t+1802))
    #expect(p.sengenRejectionRows(timestamp:t+1803).isEmpty)
  }

  @Test func expiredPairedRejectionDoesNotBlockOrdinaryLearnedDeletion() throws {
    typealias R=YukibaLocalMemoryScope.Rejection
    let evidence=try #require(R.capture(readings:["ㄑㄩㄢˊ","ㄌㄧˋ"],rejected:"權力",selected:"權利",
      precedingContext:"保障人民的",start:0,wasExplicit:false))
    let p=LXAssembly.LXPerceptor(),id=UUID()
    p.memorizePerception((v3,"權利"),timestamp:t,shortLongSengen:true,
      verifiedManualCommitID:id,saveCallback:{})
    #expect(p.recordSengenRejection(evidence,commitID:id,timestamp:t))
    let ticket=try #require(p.sengenConfirmationTicket(for:v3,timestamp:t+1))
    #expect(p.confirmSengenMemory(ticket,key:v3,surface:"權利",commitID:UUID(),
      timestamp:t+1,kind:.implicit,saveCallback:{}))
    #expect(!p.clearSengenUnpairedLearnedMemory(key:v3,surface:"權力",timestamp:t+1800))
    #expect(p.sengenRejectionRows(timestamp:t+1800).isEmpty)
    #expect(p.clearSengenUnpairedLearnedMemory(key:v3,surface:"權利",timestamp:t+1800))
    #expect(p.exactCorrection(for:v3,timestamp:t+1801)==nil)
  }

  @Test func nativeLookupSharesExistingExactKeys() {
    let readings=["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"]
    #expect(SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:nil)==key)
    #expect(SengenShortLongMemoryPolicy.exactKey(readings:["ㄑㄩㄢˊ","ㄌㄧˋ"],precedingContext:"保障人民的")==v3)
    #expect(SengenShortLongMemoryPolicy.exactKey(readings:["ㄨㄢˇ"],precedingContext:nil)==nil)
    #expect(SengenShortLongMemoryPolicy.exactKey(readings:["_symbol","ㄊㄤ"],precedingContext:nil)==nil)
    #expect(SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:"別的前文") != key)
  }

  @Test func firstTimestampDoesNotMoveAndNoEarlyPromotion() throws {
    let p=LXAssembly.LXPerceptor()
    record(p,key,"這碗湯",0)
    for age in [0.0,1,300,599.999] {
      #expect(p.shortSengenCorrection(for:key,timestamp:t+age)=="這碗湯")
      #expect(p.exactCorrection(for:key,timestamp:t+age)==nil)
      record(p,key,"這碗湯",age)
      let row=try #require(p.getSavableData().first(where:{$0.key==key})?.perception.overrides["這碗湯"])
      #expect(row.count==1 && row.timestamp==t && row.learnedAt==nil)
    }
    #expect(p.shortSengenCorrection(for:key,timestamp:t+600)==nil)
    record(p,key,"這碗湯",600)
    #expect(p.exactCorrection(for:key,timestamp:t+600)=="這碗湯")
    #expect(p.shortSengenCorrection(for:key,timestamp:t+600)==nil)
  }

  @Test func exactThirtyMinuteBoundaryAndExpiredRestart() {
    for age in [1800.0,1800.001,1801,-1] {
      let p=LXAssembly.LXPerceptor()
      record(p,key,"這碗湯",0)
      record(p,key,"這碗湯",age)
      #expect((p.exactCorrection(for:key,timestamp:t+age) != nil)==(age==1800))
      #expect((p.shortSengenCorrection(for:key,timestamp:t+age) != nil)==(age != 1800))
    }
  }

  @Test func replacementResetsAndContextAndToneRemainIsolated() {
    let p=LXAssembly.LXPerceptor()
    record(p,key,"這碗湯",0)
    record(p,key,"這晚湯",300)
    #expect(p.shortSengenCorrection(for:key,timestamp:t+301)=="這晚湯")
    record(p,key,"這晚湯",600)
    #expect(p.exactCorrection(for:key,timestamp:t+600)==nil)
    record(p,v3,"權利",0)
    #expect(p.shortSengenCorrection(for:v3,timestamp:t+10)=="權利")
    #expect(p.shortSengenCorrection(for:"sengen-exact-v3:ㄑㄩㄢˊ\tㄌㄧˋ\n行政機關行使",timestamp:t+10)==nil)
    #expect(p.shortSengenCorrection(for:"sengen-exact-v2:ㄑㄩㄢˊ\tㄌㄧˋ",timestamp:t+10)==nil)
    #expect(p.shortSengenCorrection(for:"sengen-exact-v3:ㄑㄩㄢˊ\tㄌㄧˇ\n保障人民的",timestamp:t+10)==nil)
    record(p,key,"這晚湯",900)
    #expect(p.exactCorrection(for:key,timestamp:t+900)=="這晚湯")
  }

  @Test func oldCountOneAndTwoDataSurviveJSONRestart() throws {
    let old=LXAssembly.LXPerceptor()
    record(old,key,"這碗湯",0,active:false)
    record(old,v3,"權利",0,active:false)
    record(old,v3,"權利",1,active:false)
    let bytes=try JSONEncoder().encode(old.getSavableData())
    let rows=try JSONDecoder().decode([LXAssembly.LXPerceptor.KeyPerceptionPair].self,from:bytes)
    let restored=LXAssembly.LXPerceptor()
    restored.loadData(from:rows)
    #expect(restored.shortSengenCorrection(for:key,timestamp:t+599)=="這碗湯")
    #expect(restored.exactCorrection(for:v3,timestamp:t+599)=="權利")
    #expect(restored.shortSengenCorrection(for:v3,timestamp:t+599)==nil)
    #expect(!restored.recordLearnedUsage(key:key,timestamp:t+599))
    record(restored,key,"這碗湯",600)
    #expect(restored.exactCorrection(for:key,timestamp:t+600)=="這碗湯")
    #expect(restored.recordLearnedUsage(key:key,timestamp:t+601))
  }

  @Test func nativeLearnedRecallDoesNotInheritLegacyLifetime() throws {
    for reduced in [false,true] {
      let p=LXAssembly.LXPerceptor()
      p.reducedLifetime=reduced
      record(p,key,"這碗湯",0)
      record(p,key,"這碗湯",600)
      let later=t+31*86_400
      #expect(p.exactCorrection(for:key,timestamp:later)=="這碗湯")
      #expect(p.sengenFragmentCorrections(keys:[key],timestamp:later)[key]?.learned==true)
      #expect(p.exactCorrection(for:key,timestamp:t-1)==nil)
      #expect(p.exactCorrection(for:key,timestamp:.nan)==nil)
      let row=try #require(p.getSavableData().first(where:{$0.key==key})?.perception.overrides["這碗湯"])
      #expect(row.learnedAt==t+600 && row.lastUsedAt==nil)
      let saved=try JSONEncoder().encode(p.getSavableData())
      let restored=LXAssembly.LXPerceptor()
      restored.reducedLifetime=reduced
      restored.loadData(from:try JSONDecoder().decode([LXAssembly.LXPerceptor.KeyPerceptionPair].self,from:saved))
      #expect(restored.exactCorrection(for:key,timestamp:later)=="這碗湯")
      record(restored,key,"這碗湯",later-t)
      #expect(restored.exactCorrection(for:key,timestamp:later)=="這碗湯")
      record(restored,key,"這晚湯",later-t+1)
      #expect(restored.exactCorrection(for:key,timestamp:later+1)==nil)
      #expect(restored.shortSengenCorrection(for:key,timestamp:later+1)=="這晚湯")
      restored.bleachSpecifiedSuggestions(targets:[(key,"這晚湯")],saveCallback:{})
      #expect(restored.shortSengenCorrection(for:key,timestamp:later+2)==nil)
    }
  }

  @Test func learnedUsageRejectsInvalidAndBackwardTime() throws {
    let p=LXAssembly.LXPerceptor()
    record(p,key,"這碗湯",0)
    record(p,key,"這碗湯",600)
    #expect(p.recordLearnedUsage(key:key,timestamp:t+601))
    for time in [t+600,t-1,.nan,.infinity] {
      #expect(!p.recordLearnedUsage(key:key,timestamp:time))
    }
    let row=try #require(p.getSavableData().first(where:{$0.key==key})?.perception.overrides["這碗湯"])
    #expect(row.lastUsedAt==t+601)
    #expect(row.usageCount==1)
    #expect(p.recordLearnedUsage(key:key,timestamp:t+602))
    let next=try #require(p.getSavableData().first(where:{$0.key==key})?.perception.overrides["這碗湯"])
    #expect(next.lastUsedAt==t+602 && next.usageCount==2)
  }

  @Test func cancellationByNoCommitAndExplicitDeletion() {
    let p=LXAssembly.LXPerceptor()
    #expect(p.shortSengenCorrection(for:key,timestamp:t)==nil)
    // No write on query, auto output, or a cancelled composition.
    record(p,key,"這碗湯",0)
    for age in [1.0,100,599,600,1799] {
      _=p.shortSengenCorrection(for:key,timestamp:t+age)
      #expect(!p.recordLearnedUsage(key:key,timestamp:t+age))
      #expect(p.exactCorrection(for:key,timestamp:t+age)==nil)
    }
    p.bleachSpecifiedSuggestions(targets:[(key,"這碗湯")],saveCallback:{})
    #expect(p.shortSengenCorrection(for:key,timestamp:t+1)==nil)
    record(p,key,"這碗湯",600)
    #expect(p.exactCorrection(for:key,timestamp:t+600)==nil)
  }

  @Test func nativeLegacyMemoryGuardUsesReadingPrefixNotNewWinner() {
    let p=LXAssembly.LXPerceptor()
    let old="sengen-exact-v1:ㄓㄜˋ\tㄨㄢˇ\tㄊㄤ\n這晚湯"
    record(p,old,"1\t1\t碗",0)
    #expect(!p.hasNativeLegacyExactMemory(readings:["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],timestamp:t))
    record(p,old,"1\t1\t碗",1)
    #expect(p.hasNativeLegacyExactMemory(readings:["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],timestamp:t+1))
    #expect(!p.hasNativeLegacyExactMemory(readings:["ㄨㄢˇ","ㄊㄤ"],timestamp:t+1))
    p.bleachSpecifiedSuggestions(targets:[(old,"1\t1\t碗")],saveCallback:{})
    #expect(!p.hasNativeLegacyExactMemory(readings:["ㄓㄜˋ","ㄨㄢˇ","ㄊㄤ"],timestamp:t+1))
  }

  @Test func oldOptOutAndV1RemainLegacy() {
    let p=LXAssembly.LXPerceptor()
    record(p,key,"這碗湯",0,active:false)
    record(p,key,"這碗湯",1,active:false)
    #expect(p.exactCorrection(for:key,timestamp:t+1)=="這碗湯")
    let old="sengen-exact-v1:ㄓㄜˋ\tㄨㄢˇ\tㄊㄤ\n這晚湯"
    record(p,old,"1\t1\t碗",0)
    record(p,old,"1\t1\t碗",1)
    #expect(p.exactCorrection(for:old,timestamp:t+1)=="1\t1\t碗")
    #expect(p.shortSengenCorrection(for:old,timestamp:t+1)==nil)
  }
  @Test func boundedFragmentReadsRespectShortExpiryLongPromotionAndDeletion() {
    let p=LXAssembly.LXPerceptor()
    record(p,key,"這碗湯",0)
    record(p,v3,"權利",0)
    let wrong="sengen-exact-v3:ㄑㄩㄢˊ\tㄌㄧˋ\n行政機關行使"
    let first=p.sengenFragmentCorrections(keys:[key,v3,wrong],timestamp:t+599)
    #expect(first[key]?.surface=="這碗湯")
    #expect(first[key]?.learned==false)
    #expect(first[wrong]==nil)
    #expect(p.sengenFragmentCorrections(keys:[key],timestamp:t+600).isEmpty)
    record(p,key,"這碗湯",600)
    #expect(p.sengenFragmentCorrections(keys:[key],timestamp:t+601)[key]?.learned==true)
    p.bleachSpecifiedSuggestions(targets:[(key,"這碗湯")],saveCallback:{})
    #expect(p.sengenFragmentCorrections(keys:[key],timestamp:t+602).isEmpty)
  }

  @Test func decayingPendingReadIsOptInAndDoesNotPromote() throws {
    let p=LXAssembly.LXPerceptor()
    let single=try #require(SengenShortLongMemoryPolicy.shortChoiceKey(reading:"ㄧˇ"))
    record(p,key,"這碗湯",0)
    record(p,single,"已",0)
    for age in [0.0,599,600,900,1200,1500,1799,1800] {
      let hits=p.sengenFragmentCorrections(keys:[key,single],timestamp:t+age,includeDecay:true)
      let expected=SengenShortLongMemoryPolicy.temporaryWeight(first:t,now:t+age)
      if expected>0 {
        #expect(hits[key]?.weight==expected)
        #expect(hits[single]?.weight==expected)
        #expect(hits[key]?.learned==false)
        #expect(hits[key]?.shortEligible==(age<600))
        #expect(hits[single]?.shortEligible==(age<600))
      } else {#expect(hits.isEmpty)}
      #expect(p.exactCorrection(for:key,timestamp:t+age)==nil)
      #expect((p.shortSengenCorrection(for:key,timestamp:t+age) != nil)==(age<600))
    }
    #expect(p.sengenFragmentCorrections(keys:[key],timestamp:t+900).isEmpty)
  }

  @Test func internalHanRejectionSurvivesCommitAndReopenWithoutGlobalBias() throws {
    typealias R = YukibaLocalMemoryScope.Rejection
    let readings = ["ㄕˇ", "ㄩㄥˋ", "ㄓㄜˇ", "ㄗˋ", "ㄐㄧㄢˋ", "ㄏㄢˋ",
      "ㄏㄨㄟˋ", "ㄖㄨˋ", "ㄩˇ", "ㄌㄧㄠˋ"]
    let original = "使用者自建漢匯入語料", corrected = "使用者自建和匯入語料"
    let evidence = try #require(R.captureWithinComposition(readings: readings, original: original,
      corrected: corrected, wordStart: 5, wordLength: 1, manualStart: 5, manualLength: 1,
      manualSurface: "和", precedingContext: nil, verifiedWordSpan: false, wasExplicit: false))
    #expect(evidence.rejected == "使用者自建漢" && evidence.selected == "使用者自建和")
    let locator = InMemoryUserDataLocator()
    let url = URL(fileURLWithPath: "/pinned-t2-negative-memory.json")
    func open() throws -> LXAssembly.LXFacade {
      let lx = LXAssembly.LXFacade(isCHS: false, locator: locator, factory: FactoryDictionary())
      lx.setOptions {
        $0.fetchSuggestionsFromPerceptionOverrideModel = true
        $0.bypassUserPhrasesData = false
        $0.isCassetteEnabled = false
      }
      try #require(lx.loadNativeSengenMemory(fromLegacyURL: url))
      return lx
    }
    let lx = try open()
    #expect(lx.sengenNativeRejections(readings: readings, precedingContext: nil, timestamp: t).isEmpty)
    // Journal replay validates real clock skew; keep the fixture within that limit.
    let now = Date().timeIntervalSince1970 - 5
    let id = UUID()
    let capture = try #require(lx.beginSengenCommit(id: id, timestamp: now, legacyURL: url))
    let pairedKey=try #require(SengenShortLongMemoryPolicy.exactKey(readings:evidence.readings,precedingContext:nil))
    lx.recordSengenVerifiedManualCorrection(key:pairedKey,payload:evidence.selected,commitID:id,timestamp:now)
    let changed = lx.recordSengenVerifiedRejection(evidence, commitID: id, timestamp: now)
    #expect(changed)
    try #require(lx.finishSengenCommit(capture, changed: changed))
    let reopened = try open()
    let same = reopened.sengenNativeRejections(readings: readings, precedingContext: nil, timestamp: now+1)
    #expect(same.count == 1 && same[6]?.surface == "使用者自建漢" && same[6]?.weight == 1)
    let extended = reopened.sengenNativeRejections(readings: readings+["ㄅㄚ"], precedingContext: nil, timestamp: now+1)
    #expect(extended[6]?.surface == same[6]?.surface)
    #expect(reopened.sengenNativeRejections(readings: ["ㄏㄢˋ", "ㄗˋ"], precedingContext: nil,
      timestamp: now+1).isEmpty)
    #expect(reopened.sengenNativeRejections(readings: readings, precedingContext: "這份文件",
      timestamp: now+1).isEmpty)
    #expect(reopened.sengenNativeRejections(readings: readings, precedingContext: nil, timestamp: now+1800).isEmpty)
  }


  @Test func internalHanPositiveScopeSurvivesCommitAndReopen() throws {
    let readings = ["ㄕˇ", "ㄩㄥˋ", "ㄓㄜˇ", "ㄗˋ", "ㄐㄧㄢˋ", "ㄏㄢˋ",
      "ㄏㄨㄟˋ", "ㄖㄨˋ", "ㄩˇ", "ㄌㄧㄠˋ"]
    let scope = try #require(YukibaLocalMemoryScope.resolve(text: "使用者自建和匯入語料",
      readings: readings, start: 5, length: 1, lexicalSpans: [0..<3, 3..<5, 5..<6, 6..<8, 8..<10]))
    #expect(scope.start == 5 && scope.readings == Array(readings[5..<8]) && scope.surface == "和匯入")
    let key = try #require(scope.commitKey(precedingContext: nil, verified: true))
    #expect(key == "sengen-exact-v2:ㄏㄢˋ\tㄏㄨㄟˋ\tㄖㄨˋ")
    let locator = InMemoryUserDataLocator()
    let url = URL(fileURLWithPath: "/pinned-t2-positive-memory.json")
    func open() throws -> LXAssembly.LXFacade {
      let lx = LXAssembly.LXFacade(isCHS: false, locator: locator, factory: FactoryDictionary())
      lx.setOptions {
        $0.fetchSuggestionsFromPerceptionOverrideModel = true
        $0.bypassUserPhrasesData = false
        $0.isCassetteEnabled = false
      }
      try #require(lx.loadNativeSengenMemory(fromLegacyURL: url))
      return lx
    }
    let lx = try open()
    let now = Date().timeIntervalSince1970 - 5
    let id = UUID()
    let capture = try #require(lx.beginSengenCommit(id: id, timestamp: now, legacyURL: url))
    lx.recordSengenVerifiedManualCorrection(key: key, payload: scope.surface, commitID: id, timestamp: now)
    let written = lx.sengenConfirmationTicket(key: key, timestamp: now) != nil
    try #require(lx.finishSengenCommit(capture, changed: written))
    let reopened = try open()
    for age in [1.0, 600, 900] {
      let hits = reopened.sengenNativeMemoryFragments(readings: readings, precedingContext: nil,
        timestamp: now + age)
      let hit = try #require(hits.first(where: { $0.start == 5 && $0.end == 8 }))
      #expect(hit.surface == "和匯入" && hit.verifiedManual && !hit.learned && !hit.contextual)
      #expect((hit.confirmationKey == key) == (age < 600))
      let expectedWeight = age == 900 ? 7.0 / 15.0 : 1.0
      #expect(abs(hit.weight - expectedWeight) < 0.000001)
    }
    #expect(reopened.sengenNativeMemoryFragments(readings: readings, precedingContext: nil,
      timestamp: now + 1800).isEmpty)
    #expect(reopened.sengenNativeMemoryFragments(readings: ["ㄏㄢˋ", "ㄗˋ"], precedingContext: nil,
      timestamp: now + 1).isEmpty)
    #expect(reopened.sengenNativeShortChoices(readings: ["ㄏㄢˋ"], timestamp: now + 1).isEmpty)
  }

  @Test func standaloneHanShortChoiceDoesNotLeakIntoLongComposition() throws {
    let lx = LXAssembly.LXFacade(isCHS: false, locator: DisabledUserDataLocator(), factory: FactoryDictionary())
    lx.setOptions {
      $0.fetchSuggestionsFromPerceptionOverrideModel = true
      $0.bypassUserPhrasesData = false
      $0.isCassetteEnabled = false
    }
    let reading = "ㄏㄢˋ"
    let single = try #require(SengenShortLongMemoryPolicy.shortChoiceKey(reading: reading))
    record(lx.sengenPerceptor, single, "和", 0)
    let readings = ["ㄕˇ", "ㄩㄥˋ", "ㄓㄜˇ", "ㄗˋ", "ㄐㄧㄢˋ", reading,
      "ㄏㄨㄟˋ", "ㄖㄨˋ", "ㄩˇ", "ㄌㄧㄠˋ"]
    #expect(lx.sengenNativeShortChoices(readings: [reading], timestamp: t + 1) == [0: "和"])
    for age in [1.0, 900] {
      #expect(lx.sengenNativeShortChoices(readings: readings, timestamp: t + age).isEmpty)
      #expect(lx.sengenNativeMemoryFragments(readings: readings, precedingContext: nil,
        timestamp: t + age).isEmpty)
    }
    #expect(lx.sengenNativeMemoryFragments(readings: [reading], precedingContext: nil,
      timestamp: t + 900).first?.surface == "和")
  }

  @Test func shortChoiceNeverPromotesAndNewManualChoiceReplacesImmediately() throws {
    let p=LXAssembly.LXPerceptor()
    let k=try #require(SengenShortLongMemoryPolicy.shortChoiceKey(reading:"ㄧˇ"))
    record(p,k,"已",0)
    #expect(p.shortSengenCorrection(for:k,timestamp:t+1)=="已")
    record(p,k,"已",300)
    #expect(p.shortSengenCorrection(for:k,timestamp:t+600)==nil)
    record(p,k,"已",600)
    #expect(p.exactCorrection(for:k,timestamp:t+601)==nil)
    #expect(p.shortSengenCorrection(for:k,timestamp:t+601)=="已")
    record(p,k,"以",602)
    #expect(p.shortSengenCorrection(for:k,timestamp:t+603)=="以")
    #expect(p.exactCorrection(for:k,timestamp:t+603)==nil)
  }


  @Test func verifiedManualClockRollbackPreservesPendingAndLearnedMemory() throws {
    let p = LXAssembly.LXPerceptor()
    let first = UUID(), second = UUID()
    p.memorizePerception((key, "這碗湯"), timestamp: t, shortLongSengen: true,
      verifiedManualCommitID: first, saveCallback: {})
    let ticket = try #require(p.sengenConfirmationTicket(for: key, timestamp: t))
    for value in ["這碗湯", "這晚湯"] {
      p.memorizePerception((key, value), timestamp: t - 1, shortLongSengen: true,
        verifiedManualCommitID: UUID(), saveCallback: {})
      #expect(p.sengenConfirmationTicket(for: key, timestamp: t) == ticket)
    }
    #expect(p.confirmSengenMemory(ticket, key: key, surface: "這碗湯", commitID: second,
      timestamp: t + 2, kind: .manual, saveCallback: {}))
    #expect(p.recordLearnedUsage(key: key, timestamp: t + 20))
    for age in [1.0, 10.0] {
      p.memorizePerception((key, "這晚湯"), timestamp: t + age, shortLongSengen: true,
        verifiedManualCommitID: UUID(), saveCallback: {})
      let row = try #require(p.getSavableData().first(where: { $0.key == key })?.perception.overrides["這碗湯"])
      #expect(row.count == 2 && row.learnedAt == t + 2 && row.lastUsedAt == t + 20)
      #expect(p.exactCorrection(for: key, timestamp: t + 21) == "這碗湯")
    }
    // 時間正常的反選仍然允許更新，不形成永久硬鎖。
    p.memorizePerception((key, "這晚湯"), timestamp: t + 21, shortLongSengen: true,
      verifiedManualCommitID: UUID(), saveCallback: {})
    #expect(p.exactCorrection(for: key, timestamp: t + 21) == nil)
    #expect(p.shortSengenCorrection(for: key, timestamp: t + 21) == "這晚湯")
  }

  @Test func verifiedIndependentCommitPromotesOnlyOnce() throws {
    let p=LXAssembly.LXPerceptor(), first=UUID(), second=UUID()
    p.memorizePerception((key,"這碗湯"),timestamp:t,shortLongSengen:true,
      verifiedManualCommitID:first,saveCallback:{})
    let ticket=try #require(p.sengenConfirmationTicket(for:key,timestamp:t+1))
    #expect(!p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:first,
      timestamp:t+1,kind:.implicit,saveCallback:{}))
    #expect(p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:second,
      timestamp:t+2,kind:.implicit,saveCallback:{}))
    #expect(!p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:second,
      timestamp:t+2,kind:.implicit,saveCallback:{}))
    #expect(p.exactCorrection(for:key,timestamp:t+601)=="這碗湯")
    #expect(p.getSavableData().first?.perception.overrides["這碗湯"]?.count==2)
    let restored=LXAssembly.LXPerceptor()
    let bytes=try JSONEncoder().encode(p.getSavableData())
    restored.loadData(from:try JSONDecoder().decode([LXAssembly.LXPerceptor.KeyPerceptionPair].self,from:bytes))
    #expect(restored.exactCorrection(for:key,timestamp:t+601)=="這碗湯")
    #expect(!restored.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:second,
      timestamp:t+2,kind:.implicit,saveCallback:{}))
  }

  @Test func staleTicketCannotPromoteReplacementOrDeletedRecord() throws {
    let p=LXAssembly.LXPerceptor(), first=UUID(), second=UUID()
    p.memorizePerception((key,"這碗湯"),timestamp:t,shortLongSengen:true,
      verifiedManualCommitID:first,saveCallback:{})
    let ticket=try #require(p.sengenConfirmationTicket(for:key,timestamp:t+1))
    p.memorizePerception((key,"這晚湯"),timestamp:t+2,shortLongSengen:true,
      verifiedManualCommitID:second,saveCallback:{})
    #expect(!p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:UUID(),
      timestamp:t+3,kind:.implicit,saveCallback:{}))
    #expect(p.shortSengenCorrection(for:key,timestamp:t+3)=="這晚湯")
    p.bleachSpecifiedSuggestions(targets:[(key,"這晚湯")],saveCallback:{})
    p.memorizePerception((key,"這碗湯"),timestamp:t,shortLongSengen:true,
      verifiedManualCommitID:UUID(),saveCallback:{})
    #expect(!p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:UUID(),
      timestamp:t+4,kind:.implicit,saveCallback:{}))
    #expect(p.exactCorrection(for:key,timestamp:t+4)==nil)
  }

  @Test func controlledClockChecksNormalizedDecayAndConfirmation() {
    let policy = SengenShortLongMemoryPolicy.self
    let fixture = policy.ConfirmationTicket(key: key, surface: "這碗湯",
                                            first: t, firstCommitID: UUID())
    let next = UUID()
    let cases: [(Double, Double)] = [
      (-1, 0), (0, 1), (599.999, 1), (600, 1), (900, 7.0 / 15),
      (1200, 3.0 / 15), (1799.999, 0.000000154), (1800, 0), (1800.001, 0),
      (.infinity, 0), (.nan, 0),
    ]
    for (age, weight) in cases {
      let now = t + age
      #expect(abs(policy.temporaryWeight(first: t, now: now) - weight) < 0.000001)
      #expect(policy.canConfirm(fixture, key: key, surface: fixture.surface, commitID: next,
                               now: now, kind: .implicit) == (age >= 0 && age < 600))
      #expect(policy.canConfirm(fixture, key: key, surface: fixture.surface, commitID: next,
                               now: now, kind: .manual) == (age >= 0 && age <= 1800))
    }
  }

  @Test func extendedManualWindowDoesNotExtendBiasOrAllowImplicitPromotion() throws {
    let policy = SengenShortLongMemoryPolicy.self
    for days in [1, 3, 30] {
      let window = Double(days) * 86400
      for age in [1800.001, window, window + 1] {
        let p = LXAssembly.LXPerceptor()
        p.memorizePerception((key,"這碗湯"),timestamp:t,shortLongSengen:true,
          verifiedManualCommitID:UUID(),saveCallback:{})
        let ticket = try #require(p.sengenConfirmationTicket(for:key,timestamp:t,manualWindow:window))
        #expect(policy.temporaryWeight(first:t,now:t+age) == 0)
        #expect(p.sengenFragmentCorrections(keys:[key],timestamp:t+age,includeDecay:true).isEmpty)
        #expect(!p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:UUID(),
          timestamp:t+age,kind:.implicit,manualWindow:window,saveCallback:{}))
        #expect((p.sengenConfirmationTicket(for:key,timestamp:t+age,manualWindow:window) != nil) == (age <= window))
        #expect(p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:UUID(),
          timestamp:t+age,kind:.manual,manualWindow:window,saveCallback:{}) == (age <= window))
      }
    }
    let single = try #require(policy.shortChoiceKey(reading:"ㄨㄢˇ"))
    #expect(policy.pendingExpired(key:single,surface:"碗",verified:true,first:t,now:t+1800,manualWindow:259200))
    #expect(!policy.pendingExpired(key:key,surface:"這碗湯",verified:true,first:t,now:t+259200,manualWindow:259200))
    #expect(policy.pendingExpired(key:key,surface:"這碗湯",verified:true,first:t,now:t+259201,manualWindow:259200))
    #expect(policy.pendingExpired(key:key,surface:"這碗湯",verified:false,first:t,now:t+1801,manualWindow:259200))
    #expect(!policy.pendingExpired(key:key,surface:"這碗湯",verified:true,first:t,now:t-1,manualWindow:259200))
  }

  @Test func confirmationBoundaryAndLegacyPendingIsolation() throws {
    let legacy=LXAssembly.LXPerceptor()
    record(legacy,key,"這碗湯",0)
    #expect(legacy.sengenConfirmationTicket(for:key,timestamp:t+1)==nil)
    for age in [0.0,599.999,600,1800,1800.001] {
      for kind in [SengenShortLongMemoryPolicy.ConfirmationKind.manual,.implicit] {
        let p=LXAssembly.LXPerceptor()
        p.memorizePerception((key,"這碗湯"),timestamp:t,shortLongSengen:true,
          verifiedManualCommitID:UUID(),saveCallback:{})
        let ticket=try #require(p.sengenConfirmationTicket(for:key,timestamp:t))
        let promoted=p.confirmSengenMemory(ticket,key:key,surface:"這碗湯",commitID:UUID(),
          timestamp:t+age,kind:kind,saveCallback:{})
        let expected = kind == .manual ? age<=1800 : age<600
        #expect(promoted==expected)
      }
    }
  }
}
