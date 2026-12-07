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
