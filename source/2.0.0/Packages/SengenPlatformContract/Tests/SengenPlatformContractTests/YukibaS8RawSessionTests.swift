// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

private func s8Input(_ n:Int,_ g:UInt64,manual:Bool=false)->YukibaReadingInput {
  YukibaReadingInput(generation:g,syllables:Array(["ㄧˇ","ㄨㄛˇ","ㄊㄚ"].prefix(n)),containsManualSelection:manual)!
}
private func s8Supply(_ keys:[String])->[YukibaLexicalHit]? {
  [YukibaLexicalHit(text:String(repeating:"甲",count:keys.count),syllables:keys,score:-1,origin:.factory)!]
}
@Test func s8RawAppendDeleteMatchesFresh() throws {
  var cache=YukibaS8RawSession()
  for (i,n) in [1,2,3,2,1].enumerated() {
    let input=s8Input(n,UInt64(i+1))
    let got=cache.inspect(input:input,cursor:n,revision:1,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
    let fresh=try #require(YukibaS8Inspector.inspect(input:input,mode:.experimentalShadow,lookup:s8Supply))
    let result=try #require(got.inspection)
    #expect(result.baselineLattice==fresh.baselineLattice)
    #expect(result.lattice==fresh.lattice)
    #expect(result.retention==fresh.retention)
    #expect(result.baseline==fresh.baseline)
    #expect(got.queried+got.reused==n*(n+1)/2)
    if i>0 { #expect(got.reused>0) }
    if i>=3 { #expect(got.queried==0) }
  }
}
@Test func s8RawRevisionAndSkippedGenerationInvalidate() {
  var cache=YukibaS8RawSession()
  _=cache.inspect(input:s8Input(1,1),cursor:1,revision:1,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
  let changed=cache.inspect(input:s8Input(2,2),cursor:2,revision:2,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
  #expect(changed.reused==0)
  let skipped=cache.inspect(input:s8Input(3,4),cursor:3,revision:2,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
  #expect(skipped.reused==0)
  let stale=cache.inspect(input:s8Input(2,3),cursor:2,revision:2,mode:.experimentalShadow,reuseAllowed:true){_ in
    Issue.record("stale request queried"); return nil
  }
  #expect(stale.inspection==nil)
  let valid=cache.inspect(input:s8Input(2,5),cursor:2,revision:2,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
  #expect(valid.queried==0)
}
@Test func s8RawManualCursorAndDisabledReset() {
  var cache=YukibaS8RawSession()
  for kind in 0..<3 {
    _=cache.inspect(input:s8Input(1,1),cursor:1,revision:1,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
    let blocked=cache.inspect(input:s8Input(2,2,manual:kind==0),cursor:kind==1 ? 1:2,revision:1,
      mode:kind==2 ? .homaOnly:.experimentalShadow,reuseAllowed:true){_ in
      Issue.record("blocked request queried"); return nil
    }
    #expect(blocked.inspection==nil)
    let fresh=cache.inspect(input:s8Input(2,3),cursor:2,revision:1,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
    #expect(fresh.reused==0)
    cache.reset()
  }
}
@Test func s8RawUnresolvedAndPersonalNeverPersist() {
  for origin in [YukibaLexiconOrigin.legacyMerged,.userDictionary] {
    var cache=YukibaS8RawSession()
    let first=cache.inspect(input:s8Input(1,1),cursor:1,revision:1,mode:.experimentalShadow,reuseAllowed:true){keys in
      [YukibaLexicalHit(text:"甲",syllables:keys,score:-1,origin:origin)!]
    }
    #expect(first.inspection?.protectedOrUnresolved==true)
    let next=cache.inspect(input:s8Input(2,2),cursor:2,revision:1,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
    #expect(next.reused==0)
  }
}
@Test func s8RawFailureResetsAndNoReuseModeRebuilds() {
  var cache=YukibaS8RawSession()
  _=cache.inspect(input:s8Input(1,1),cursor:1,revision:1,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
  let failed=cache.inspect(input:s8Input(2,2),cursor:2,revision:1,mode:.experimentalShadow,reuseAllowed:true){_ in nil}
  #expect(failed.inspection==nil)
  let fresh=cache.inspect(input:s8Input(2,3),cursor:2,revision:1,mode:.experimentalShadow,reuseAllowed:true,lookup:s8Supply)
  #expect(fresh.reused==0)
  let uncached=cache.inspect(input:s8Input(3,4),cursor:3,revision:1,mode:.experimentalShadow,reuseAllowed:false,lookup:s8Supply)
  #expect(uncached.reused==0)
  #expect(uncached.queried==6)
}
