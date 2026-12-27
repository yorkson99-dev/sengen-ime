// SPDX-License-Identifier: MulanPSL-2.0
// S8.7-B: conservative rule-led experiment. Never an IME write permission.
enum YukibaS87RuleSelection {
  static func relation(_ measure:String, head:String)->YukibaS87ClassifierRelation {
    guard YukibaS0Lexicon.partsOfSpeech(for:measure).contains(.classifier),
      YukibaS0Lexicon.partsOfSpeech(for:head).contains(.noun) else { return .unknown }
    return YukibaS87ClassifierCompatibility.relation(
      classifier:YukibaS87ClassifierCompatibility.family(for:measure,pos:.classifier),
      head:head,pos:.noun)
  }

  /// Only witnessed, adjacent DET [NUM] CLF N spans on the actual baseline.
  /// No target strings or guessed readings are passed into rescue.
  static func incompatibleFrames(_ edges:[YukibaCandidateEdge])->[YukibaS8Rescue.Span:String] {
    var frames=[YukibaS8Rescue.Span:String]()
    guard edges.count>=3 else { return frames }
    for i in 1..<(edges.count-1) {
      let before=edges[i-1], measure=edges[i], head=edges[i+1]
      let direct=YukibaS0Lexicon.partsOfSpeech(for:before.text).contains(.determiner)
      let numeral=i>=2 && YukibaS0Lexicon.partsOfSpeech(for:before.text).contains(.numeral) &&
        YukibaS0Lexicon.partsOfSpeech(for:edges[i-2].text).contains(.determiner)
      guard direct || numeral, relation(measure.text,head:head.text) == .incompatible else { continue }
      frames[.init(start:measure.start,end:measure.end)]=head.text
    }
    return frames
  }

  /// Uncalibrated rule and glyph scores are NEVER added. The existing strict
  /// lane remains first choice. This exception requires one same-span change,
  /// a known incompatible -> compatible nominal frame and exact rule replay.
  /// A neutral statistical model is not a veto; contrary evidence still is.
  static func compare(lattice:YukibaCandidateLattice,baseline:YukibaDecodedPath,
    protectedRaw:Bool,ruleDecoder:YukibaS1Decoder?,glyphDecoder:YukibaS7DualDecoder?,
    rules:YukibaS1Analysis?,glyph:YukibaS7DualAnalysis?,otherwise:YukibaS8Agreement
  )->YukibaS8Agreement {
    guard !protectedRaw,!lattice.input.containsManualSelection,
      !lattice.edges.contains(where:{$0.origin == .userDictionary || $0.origin == .legacyMerged}),
      otherwise.proposal==nil,
      let rd=ruleDecoder,rd.classifierRetentionBonus>0,let rules,
      baseline.isComplete(on:lattice),rules.path.isComplete(on:lattice),
      YukibaR2Decoder().decode(lattice)==baseline,
      let rb=rd.scoreExistingPath(baseline,on:lattice),
      let rc=rd.scoreExistingPath(rules.path,on:lattice),
      rc.path.edgeIDs==rules.path.edgeIDs,
      abs(rc.trace.total-rules.path.score)<=1e-9,
      abs(rb.trace.lexical-baseline.score)<=1e-9
    else { return otherwise }
    let map=Dictionary(uniqueKeysWithValues:lattice.edges.map{($0.id,$0)})
    let old=baseline.edgeIDs.compactMap{map[$0]}, new=rules.path.edgeIDs.compactMap{map[$0]}
    guard old.count==baseline.edgeIDs.count,new.count==rules.path.edgeIDs.count,
      old.count==new.count else { return otherwise }
    let changes=old.indices.filter{old[$0].id != new[$0].id}
    guard changes.count==1,let i=changes.first,
      old[i].start==new[i].start,old[i].end==new[i].end,
      old[i].syllables==new[i].syllables,old[i].text != new[i].text,
      rc.chosenPOS.count==new.count
    else { return otherwise }
    var classifierEvidence=false
    if i>0,i+1<new.count,
      let head=incompatibleFrames(old)[.init(start:old[i].start,end:old[i].end)],
      relation(new[i].text,head:head) == .compatible,
      rc.chosenPOS[i] == .classifier,rc.chosenPOS[i+1] == .noun,
      (rc.chosenPOS[i-1] == .determiner ||
        (i>=2 && rc.chosenPOS[i-1] == .numeral && rc.chosenPOS[i-2] == .determiner)) {
      classifierEvidence=true
    }
    // Same-span semantic correction applies to either side of an adjacent
    // relation (e.g. verb or object), not to a particular word or sentence.
    var semanticEvidence=0.0
    if i>0 {
      semanticEvidence=max(semanticEvidence,rd.semanticCorrectionEvidence(
        oldLeft:old[i-1].text,oldRight:old[i].text,newLeft:new[i-1].text,newRight:new[i].text))
    }
    if i+1<old.count {
      semanticEvidence=max(semanticEvidence,rd.semanticCorrectionEvidence(
        oldLeft:old[i].text,oldRight:old[i+1].text,newLeft:new[i].text,newRight:new[i+1].text))
    }
    let loss=rb.trace.lexical-rc.trace.lexical
    let ruleDelta=rc.trace.total-rb.trace.total
    let syntaxDelta=rc.trace.syntaxCompletion-rb.trace.syntaxCompletion
    let posDelta=rc.trace.posTransition-rb.trace.posTransition
    let semanticDelta=rc.trace.semanticSelection-rb.trace.semanticSelection
    guard [loss,ruleDelta,syntaxDelta,posDelta,semanticDelta].allSatisfy(\.isFinite),
      loss>=(-1e-9),loss<=1.5,ruleDelta>0.1 else { return otherwise }
    let classifierPass=classifierEvidence && syntaxDelta>=rd.classifierRetentionBonus-1e-9 && loss<=syntaxDelta
    let semanticPass=semanticEvidence>0 && semanticDelta>=semanticEvidence-1e-9 && loss<=semanticDelta
    guard classifierPass || semanticPass else { return otherwise }
    var glyphDelta:Double?
    if let gd=glyphDecoder {
      guard let glyph, glyph.reason=="adopted" || glyph.reason=="weakOrLoss",
        glyph.path.isComplete(on:lattice),
        (glyph.reason=="weakOrLoss" && glyph.path==baseline) ||
          (glyph.reason=="adopted" && glyph.path.edgeIDs==rules.path.edgeIDs),
        let gb=gd.scoreExistingPath(baseline,on:lattice),
        let gc=gd.scoreExistingPath(rules.path,on:lattice),
        abs(gb.lexical-rb.trace.lexical)<=1e-9,abs(gc.lexical-rc.trace.lexical)<=1e-9,
        glyph.reason=="weakOrLoss" || abs(gc.lexical+gc.gain-glyph.path.score)<=1e-9,
        // Compare statistical evidence itself, not a second lexical charge.
        gc.gain-gb.gain>=(-0.1)
      else { return otherwise }
      glyphDelta=(gc.lexical+gc.gain)-(gb.lexical+gb.gain)
      guard glyphDelta?.isFinite==true else { return otherwise }
    } else if glyph != nil { return otherwise }
    guard let proposal=YukibaDecodedPath(generation:lattice.input.generation,
      edgeIDs:rules.path.edgeIDs,text:rules.path.text,score:rc.trace.lexical)
    else { return otherwise }
    return .init(reason:classifierPass ? .classifierRuleLed : .semanticRuleLed,proposal:proposal,lexicalLoss:loss,
      ruleDelta:ruleDelta,glyphDelta:glyphDelta,posDelta:posDelta,syntaxDelta:syntaxDelta,
      semanticDelta:semanticDelta,textChanged:true,boundariesChanged:false)
  }
}
