// SPDX-License-Identifier: LGPL-3.0-or-later
import Foundation

/// Deterministic initial memory window; no POS or model inference.
/// A manually selected multi-character word is stored as selected.
/// A single selected Han character gets at most one Han neighbor per side.
package enum YukibaLocalMemoryScope {
  package struct Scope:Equatable {
    package let readings:[String]
    package let surface:String
  }
  package static func isHan(_ value:String)->Bool {
    value.count==1 && value.unicodeScalars.allSatisfy {
      (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) ||
      (0x20000...0x323AF).contains($0.value)
    }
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
    return Scope(readings:Array(readings[lower..<upper]),surface:String(chars[lower..<upper]))
  }
}
