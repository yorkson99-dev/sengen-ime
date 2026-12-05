// SPDX-License-Identifier: MulanPSL-2.0
import Foundation
import Testing
@testable import SengenPlatformContract

private let uni = ["甲":40,"乙":80,"丙":40,"丁":40,"𠀀":8]
private let bi = ["甲乙":40,"乙丙":40,"乙丁":40,"𠀀𠀀":1]
private let tri = ["甲乙丙":40]

@Test func s86CompactExhaustiveSyntheticScores() throws {
  let ref = try #require(YukibaS7FictionModel(unigrams:uni,bigrams:bi,trigrams:tri))
  let packed = try #require(YukibaS86CompactGlyphModel(unigrams:uni,bigrams:bi,trigrams:tri))
  let pairs = Dictionary(uniqueKeysWithValues: bi.map {
    let scalars = $0.key.unicodeScalars.map(String.init)
    return (YukibaS1WordPair(previous:scalars[0],current:scalars[1]),$0.value)
  })
  let back = try #require(YukibaS1CountModel(unigramCounts:uni,bigramCounts:pairs))
  let context: [String?] = [nil,"甲","乙","丙","丁","𠀀","戊"]
  for p in context {
    for c in context.compactMap({$0}) {
      #expect(packed.signedDelta(previous:p,current:c).bitPattern == back.signedDelta(previous:p,current:c).bitPattern)
      for o in context {
        #expect(packed.gain(older:o,previous:p,current:c).bitPattern == ref.gain(older:o,previous:p,current:c).bitPattern)
        if let p, let o {
          #expect(packed.supportsTrigramContext(older:o,previous:p) == ref.supportsTrigramContext(older:o,previous:p))
        }
      }
    }
  }
  #expect(packed.knownWordCount==5)
  #expect(packed.knownPairCount==4)
  #expect(packed.knownTrigramCount==1)
  #expect(packed.payloadBytes==(5+4+1+3+1)*12)
}

@Test func s86CompactCanonicalCompatibilityAndSupplementaryPlane() throws {
  let compatibility = "\u{2F800}"
  let unified = compatibility.precomposedStringWithCanonicalMapping
  #expect(compatibility == unified)
  let u = [unified:8,"甲":8,"乙":8]
  let b = [compatibility+"甲":3,"甲乙":3]
  let t = [compatibility+"甲乙":3]
  let ref = try #require(YukibaS7FictionModel(unigrams:u,bigrams:b,trigrams:t))
  let packed = try #require(YukibaS86CompactGlyphModel(unigrams:u,bigrams:b,trigrams:t))
  for o in [compatibility,unified] {
    #expect(packed.supportsTrigramContext(older:o,previous:"甲"))
    #expect(packed.gain(older:o,previous:"甲",current:"乙").bitPattern == ref.gain(older:o,previous:"甲",current:"乙").bitPattern)
  }
  #expect(packed.gain(older:nil,previous:nil,current:"甲")==0)
}

@Test func s86CompactRejectsInvalidCounts() {
  #expect(YukibaS86CompactGlyphModel(unigrams:[:],bigrams:[:])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["A":4],bigrams:[:])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["甲":0],bigrams:[:])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["甲":2_000_000,"乙":1],bigrams:[:])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["甲":4,"乙":4],bigrams:["甲乙":5])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["甲":4,"乙":4,"丙":4],bigrams:["甲乙":3,"丙乙":3])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["甲":4,"乙":4],bigrams:["甲戊":1])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["甲":4,"乙":4],bigrams:["甲乙":4],trigrams:["甲乙甲":4])==nil)
  #expect(YukibaS86CompactGlyphModel(unigrams:["甲":4,"乙":4],bigrams:["甲乙":4,"乙甲":4],trigrams:["甲乙甲":2])==nil)
}

@Test func s86CompactSamePathsAndProtection() throws {
  let old = try #require(YukibaS7FictionModel(unigrams:uni,bigrams:bi,trigrams:tri))
  let new = try #require(YukibaS86CompactGlyphModel(unigrams:uni,bigrams:bi,trigrams:tri))
  for compressed in [false,true] {
    let a = try #require(YukibaS7DualDecoder(fiction:old,fictionWeight:0.5,compactContext:compressed))
    let b = try #require(YukibaS7DualDecoder(compactLocal:nil,compactFiction:new,fictionWeight:0.5,compactContext:compressed))
    for manual in [false,true] {
      for origin in [YukibaLexiconOrigin.factory,.userDictionary,.legacyMerged] {
        for prefix in ["甲","甲。","𠀀"] {
          let keys=["ㄧˇ","ㄧˇ","ㄧˇ"]
          let input=YukibaReadingInput(generation:8,syllables:keys,containsManualSelection:manual)!
          let specs:[(Int,Int,String,Double)]=[(0,1,prefix,0),(1,2,"乙",0),(2,3,"丁",0),(2,3,"丙",-0.01),(0,2,prefix+"乙",-0.02)]
          let edges=specs.enumerated().map { i,s in
            YukibaCandidateEdge(id:"e\(i)",start:s.0,end:s.1,syllables:Array(keys[s.0..<s.1]),
              text:s.2,lexicalScore:s.3,origin:origin)!
          }
          let grid=YukibaCandidateLattice(input:input,edges:edges)!
          let x=a.analyze(grid),y=b.analyze(grid)
          #expect(x?.path==y?.path)
          #expect(x?.reason==y?.reason)
          #expect(x?.states==y?.states)
          #expect(x?.transitions==y?.transitions)
        }
      }
    }
  }
}

@Test func s86CompactGeneratedStreamParity() throws {
  var state:UInt64=9
  let alphabet=["甲","乙","丙","丁","戊","己","庚","辛","𠀀","𠀁"]
  let contexts:[String?]=[nil]+(alphabet+["龍"]).map(Optional.some)
  for _ in 0..<12 {
    var stream=[String]()
    for _ in 0..<1000 {
      state=state &* 6364136223846793005 &+ 1442695040888963407
      stream.append(alphabet[Int((state>>32)%UInt64(alphabet.count))])
    }
    var u=[String:Int](),b=[String:Int](),t=[String:Int](),totals=[String:Int]()
    for i in stream.indices {
      u[stream[i],default:0]+=1
      if i>0 {b[stream[i-1]+stream[i],default:0]+=1}
      if i>1 {
        let p=stream[i-2]+stream[i-1]
        t[p+stream[i],default:0]+=1;totals[p,default:0]+=1
      }
    }
    t=t.filter{(totals[String($0.key.unicodeScalars.prefix(2))] ?? 0)>=3}
    let old=try #require(YukibaS7FictionModel(unigrams:u,bigrams:b,trigrams:t))
    let packed=try #require(YukibaS86CompactGlyphModel(unigrams:u,bigrams:b,trigrams:t))
    for p in contexts {
      for c in contexts.compactMap({$0}) {
        for o in contexts {
          #expect(packed.gain(older:o,previous:p,current:c).bitPattern == old.gain(older:o,previous:p,current:c).bitPattern)
        }
      }
    }
  }
}
