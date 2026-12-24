// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

/// Deterministic initial memory window; no POS or model inference.
/// A manually selected multi-character word is stored as selected.
/// A single selected Han character gets at most one Han neighbor per side.
package enum YukibaLocalMemoryScope {
  package struct Scope:Equatable {
    package let readings:[String]
    package let surface:String
    package let start:Int

    /// Only a composition-prefix scope can share the committed left context.
    /// A seeded but unverified context must not silently become a global correction.
    package func commitKey(precedingContext:String?,verified:Bool)->String? {
      guard start==0,let precedingContext else {
        return SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:nil)
      }
      guard verified,!precedingContext.isEmpty,precedingContext.count<=24,
        precedingContext.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}) else {return nil}
      return SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:precedingContext)
    }
  }
  /// T1-C: transient evidence, never a global frequency adjustment.
  /// Initially only a directly selected multi-glyph prefix is eligible.
  package struct Rejection: Equatable, Sendable {
    package let key:String
    package let rejected:String
    package let selected:String
    package let readings:[String]
    package let context:String
    package var usesPairedPositiveScope=false
    package var isWholeLearnedEdit=false
    package static let storagePrefix = "sengen-reject-v1:"
    package static let capacity = 64

    /// Empty is reserved for a verified composition-internal prefix.
    /// No host suffix is inferred; the matching left text is in the surface.
    package static func lookupContext(_ context:String?)->String {
      guard let context,(2...24).contains(context.count),
        context.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}) else {return ""}
      return context
    }

    /// A separate namespace; never a positive confirmation key.
    package static func storageKey(readings:[String],context:String?)->String? {
      if readings.count == 1, context == "", let reading = readings.first,
        reading.utf8.count <= 32,
        SengenShortLongMemoryPolicy.shortChoiceKey(reading: reading) != nil {
        return storagePrefix + reading + "\n"
      }
      guard let context, readings.count != 1,
        (context.isEmpty ? readings.count>=2 : lookupContext(context)==context),
        readings.allSatisfy({$0.utf8.count<=32}),
        let exact=SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:context)
      else {return nil}
      return storagePrefix+String(exact.dropFirst("sengen-exact-v3:".count))
    }

    package static func validStored(key:String,surface:String)->Bool {
      guard key.hasPrefix(storagePrefix),surface.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}) else {return false}
      let parts=key.dropFirst(storagePrefix.count).split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
      guard parts.count==2 else {return false}
      let readings=parts[0].split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
      return surface.count==readings.count && storageKey(readings:readings,context:String(parts[1]))==key
    }

    package var storageKey:String? {Self.storageKey(readings:readings,context:context)}

    package static func weight(first:Double,now:Double)->Double {
      SengenShortLongMemoryPolicy.temporaryWeight(first:first,now:now)
    }

    /// Only the entire one-reading composition is eligible; never a word prefix.
    package static func captureIsolated(readings:[String],rejected:String,selected:String,
      wasExplicit:Bool)->Self? {
      guard !wasExplicit,readings.count==1,let reading=readings.first,
        YukibaLocalMemoryScope.isHan(rejected),YukibaLocalMemoryScope.isHan(selected),
        rejected != selected,storageKey(readings:readings,context:"") != nil,
        let key=SengenShortLongMemoryPolicy.shortChoiceKey(reading:reading)
      else {return nil}
      return .init(key:key,rejected:rejected,selected:selected,readings:readings,context:"")
    }

    package static func capture(readings:[String],rejected:String,selected:String,
      precedingContext:String?,start:Int,wasExplicit:Bool)->Self? {
      guard start==0,!wasExplicit,(2...32).contains(readings.count),
        rejected.count==readings.count,selected.count==readings.count,
        !rejected.unicodeScalars.elementsEqual(selected.unicodeScalars),
        rejected.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}),
        selected.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}),
        let context=precedingContext,!context.isEmpty,storageKey(readings:readings,context:context) != nil,
        let key=SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:context)
      else {return nil}
      return .init(key:key,rejected:rejected,selected:selected,readings:readings,context:context)
    }

    /// Reuse the positive local scope for a paired contextual-prefix edit.
    /// The persisted prefix representation can express this without a new
    /// key format or speculative context. Every non-target glyph must agree.
    package static func capturePairedPrefix(readings:[String],original:String,corrected:String,
      manualStart:Int,manualLength:Int,manualSurface:String,precedingContext:String?,
      lexicalSpans:[Range<Int>],explicitPositions:Set<Int>)->Self? {
      let old=Array(original),new=Array(corrected)
      guard (2...32).contains(readings.count),old.count==readings.count,new.count==readings.count,
        manualStart>=0,manualStart<readings.count,manualLength>0,
        manualLength<=readings.count-manualStart,manualSurface.count==manualLength else {return nil}
      let range=manualStart..<manualStart+manualLength
      guard String(new[range]).unicodeScalars.elementsEqual(manualSurface.unicodeScalars),
        !String(old[range]).unicodeScalars.elementsEqual(manualSurface.unicodeScalars),
        old.indices.allSatisfy({range.contains($0) || String(old[$0]).unicodeScalars.elementsEqual(String(new[$0]).unicodeScalars)}),
        let scope=YukibaLocalMemoryScope.resolve(text:corrected,readings:readings,start:manualStart,
          length:manualLength,lexicalSpans:lexicalSpans),scope.start==0,
        (0..<scope.readings.count).allSatisfy({!explicitPositions.contains($0)}) else {return nil}
      var evidence=capture(readings:scope.readings,rejected:String(old.prefix(scope.readings.count)),
        selected:scope.surface,precedingContext:precedingContext,start:0,wasExplicit:false)
      evidence?.usesPairedPositiveScope=true
      return evidence
    }

    /// Expand a single manual glyph only inside the first automatic word,
    /// and only when the corrected word is independently present in the
    /// existing lattice. Every other glyph must be unchanged.
    package static func captureSingleInPrefix(readings:[String],rejected:String,selected:String,
      selectedOffset:Int,manualGlyph:String,precedingContext:String?,
      verifiedWordSpan:Bool,wasExplicit:Bool)->Self? {
      let old=Array(rejected),new=Array(selected)
      guard verifiedWordSpan,(2...4).contains(readings.count),
        old.count==readings.count,new.count==readings.count,
        old.indices.contains(selectedOffset),YukibaLocalMemoryScope.isHan(manualGlyph),
        String(new[selectedOffset]).unicodeScalars.elementsEqual(manualGlyph.unicodeScalars),
        !String(old[selectedOffset]).unicodeScalars.elementsEqual(manualGlyph.unicodeScalars),
        old.indices.allSatisfy({$0==selectedOffset ||
          String(old[$0]).unicodeScalars.elementsEqual(String(new[$0]).unicodeScalars)})
      else {return nil}
      return capture(readings:readings,rejected:rejected,selected:selected,
        precedingContext:precedingContext,start:0,wasExplicit:wasExplicit)
    }

    /// Scope an actual corrected word at a nonzero reading coordinate.
    /// Record the entire preceding composition prefix, not its guessed
    /// semantic class. Both paths must agree on every preceding glyph.
    /// With no usable host suffix, require at least two internal left glyphs.
    package static func captureWithinComposition(readings:[String],original:String,corrected:String,
      wordStart:Int,wordLength:Int,manualStart:Int,manualLength:Int,manualSurface:String,
      precedingContext:String?,verifiedWordSpan:Bool,wasExplicit:Bool)->Self? {
      guard !wasExplicit,(2...32).contains(readings.count),original.count==readings.count,
        corrected.count==readings.count,wordStart>0,wordStart<readings.count,
        wordLength>0,wordLength<=readings.count-wordStart,manualStart>=wordStart,
        manualStart<wordStart+wordLength,manualLength>0,
        manualLength<=wordStart+wordLength-manualStart,
        manualSurface.count==manualLength else {return nil}
      let end=wordStart+wordLength
      let old=Array(original),new=Array(corrected),context=lookupContext(precedingContext)
      guard !context.isEmpty || wordStart>=2,
        (0..<end).allSatisfy({YukibaLocalMemoryScope.isHan(String(old[$0])) &&
          YukibaLocalMemoryScope.isHan(String(new[$0]))}),
        (0..<wordStart).allSatisfy({String(old[$0]).unicodeScalars.elementsEqual(String(new[$0]).unicodeScalars)}),
        String(new[manualStart..<manualStart+manualLength]).unicodeScalars.elementsEqual(manualSurface.unicodeScalars),
        !String(old[manualStart..<manualStart+manualLength]).unicodeScalars.elementsEqual(manualSurface.unicodeScalars)
      else {return nil}
      if manualStart != wordStart || manualLength != wordLength {
        guard manualLength==1,(2...4).contains(wordLength),verifiedWordSpan,
          (wordStart..<end).allSatisfy({$0==manualStart ||
            String(old[$0]).unicodeScalars.elementsEqual(String(new[$0]).unicodeScalars)})
        else {return nil}
      }
      let prefixReadings=Array(readings[..<end])
      guard storageKey(readings:prefixReadings,context:context) != nil,
        let key=SengenShortLongMemoryPolicy.exactKey(readings:prefixReadings,precedingContext:context)
      else {return nil}
      return .init(key:key,rejected:String(old[..<end]),selected:String(new[..<end]),
        readings:prefixReadings,context:context)
    }

    /// A manual correction of a witnessed whole-memory winner provides
    /// stronger evidence than a standalone shorter memory record.
    package static func captureWholeLearnedEdit(readings:[String],original:String,corrected:String,
      manualStart:Int,manualSurface:String,precedingContext:String?,
      learnedWinner:Bool=true) -> Self? {
      let old=Array(original), new=Array(corrected), context=lookupContext(precedingContext)
      guard (learnedWinner ? (3...32) : (2...8)).contains(readings.count),old.count==readings.count,new.count==readings.count,
        manualStart>=0,manualStart<readings.count,!manualSurface.isEmpty,
        manualSurface.count<=readings.count-manualStart else {return nil}
      let selectedRange=manualStart..<manualStart+manualSurface.count
      guard old.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}),
        new.allSatisfy({YukibaLocalMemoryScope.isHan(String($0))}),
        String(new[selectedRange]).unicodeScalars.elementsEqual(manualSurface.unicodeScalars),
        !String(old[selectedRange]).unicodeScalars.elementsEqual(manualSurface.unicodeScalars),
        old.indices.allSatisfy({selectedRange.contains($0) ||
          String(old[$0]).unicodeScalars.elementsEqual(String(new[$0]).unicodeScalars)}),
        storageKey(readings:readings,context:context) != nil,
        let key=SengenShortLongMemoryPolicy.exactKey(readings:readings,precedingContext:context)
      else {return nil}
      var evidence=Self(key:key,rejected:original,selected:corrected,readings:readings,context:context)
      evidence.isWholeLearnedEdit=learnedWinner
      return evidence
    }

    package func matches(readings:[String],surface:String,context:String?,verified:Bool)->Bool {
      verified && self.context==context && self.readings==readings &&
        selected.unicodeScalars.elementsEqual(surface.unicodeScalars)
    }
  }

  package static func isHan(_ value:String)->Bool {
    value.count==1 && value.unicodeScalars.allSatisfy {
      (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) ||
      (0x20000...0x323AF).contains($0.value)
    }
  }
  /// Reuse only a unique existing verified local ticket, never create alias rows.
  /// A full-composition companion from the same verified commit is not a
  /// second independent local observation. Independent tickets remain ambiguous.
  /// Enumerate the same bounded single-glyph scope shapes as resolve.
  package static func reusableConfirmationScope(text:String,readings:[String],anchor:Int,
    primary:Scope,precedingContext:String?,contextVerified:Bool,
    hasTicket:(Scope,String)->Bool,
    sameObservation:(String,String)->Bool = {_,_ in false})->Scope? {
    let chars=Array(text),n=readings.count
    guard (2...32).contains(n),chars.count==n,(0..<n).contains(anchor),
      primary.start>=0,primary.start<n,(2...5).contains(primary.readings.count),
      primary.readings.count<=n-primary.start,
      (primary.start..<primary.start+primary.readings.count).contains(anchor),
      Array(readings[primary.start..<primary.start+primary.readings.count])==primary.readings,
      String(chars[primary.start..<primary.start+primary.readings.count]).unicodeScalars.elementsEqual(primary.surface.unicodeScalars),
      let primaryKey=primary.commitKey(precedingContext:precedingContext,verified:contextVerified),
      !hasTicket(primary,primaryKey) else {return nil}
    var local:(scope:Scope,key:String)?
    var whole:(scope:Scope,key:String)?
    for lower in max(0,anchor-4)...anchor {
      for upper in (anchor+1)...min(n,lower+5) where upper-lower>=2 {
        let length=upper-lower
        // A five-glyph scope is possible only beside a four-glyph word.
        guard length<5 || lower==anchor || upper==anchor+1,
          precedingContext==nil || (lower==0)==(primary.start==0),
          (lower..<upper).allSatisfy({ i in
            !readings[i].isEmpty && !readings[i].hasPrefix("_") &&
            !readings[i].contains("\t") && !readings[i].contains("\n") && isHan(String(chars[i]))
          }) else {continue}
        let scope=Scope(readings:Array(readings[lower..<upper]),surface:String(chars[lower..<upper]),start:lower)
        guard scope != primary,
          let key=scope.commitKey(precedingContext:precedingContext,verified:contextVerified),
          key != primaryKey,hasTicket(scope,key) else {continue}
        if lower==0,upper==n {
          whole=(scope,key)
        } else {
          // Never choose between two proper local scopes, even if they
          // were independently staged in one composition.
          if local != nil {return nil}
          local=(scope,key)
        }
      }
    }
    if let local,let whole {
      return sameObservation(local.key,whole.key) ? local.scope : nil
    }
    return local?.scope ?? whole?.scope
  }

  package static func resolve(text:String,readings:[String],start:Int,length:Int,
    lexicalSpans:[Range<Int>]=[])->Scope? {
    let chars=Array(text)
    guard chars.count==readings.count,start>=0,length>0,length<=32,
      start<=chars.count,length<=chars.count-start else {return nil}
    func valid(_ i:Int)->Bool {
      !readings[i].isEmpty && !readings[i].hasPrefix("_") &&
      !readings[i].contains("\t") && !readings[i].contains("\n") &&
      isHan(String(chars[i]))
    }
    var lower=start,upper=start+length
    guard (lower..<upper).allSatisfy(valid) else {return nil}
    if length==1 {
      // Use verified multi-character neighbors rather than cutting a word
      // in half. A right neighbor wins equal spans (explicit heuristic).
      let spans=lexicalSpans.filter{$0.lowerBound>=0 && $0.upperBound<=chars.count &&
        (2...4).contains($0.count) && $0.allSatisfy(valid)}
      let right=spans.filter{$0.lowerBound==upper}.max(by:{$0.count<$1.count})
      let left=spans.filter{$0.upperBound==lower}.max(by:{$0.count<$1.count})
      if let own=spans.first(where:{$0.contains(start)}) {
        lower=own.lowerBound;upper=own.upperBound
      } else if let right, right.count >= (left?.count ?? 0) {upper=right.upperBound}
      else if let left {lower=left.lowerBound}
      else {
        if lower>0,valid(lower-1) {lower-=1}
        if upper<chars.count,valid(upper) {upper+=1}
      }
    }
    guard upper-lower>=2 else {return nil}
    return Scope(readings:Array(readings[lower..<upper]),surface:String(chars[lower..<upper]),start:lower)
  }
}
