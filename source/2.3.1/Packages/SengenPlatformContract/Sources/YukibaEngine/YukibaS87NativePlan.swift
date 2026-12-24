// SPDX-License-Identifier: MulanPSL-2.0
// Pure boundary guard for the first visible S8.7 trial; no scoring or I/O.
public enum YukibaS87NativePlan {
  public struct Span: Sendable, Equatable {
    public let start:Int
    public let end:Int
    public let readings:[String]
    public let text:String
    public init(start:Int,end:Int,readings:[String],text:String) {
      self.start=start;self.end=end;self.readings=readings;self.text=text
    }
  }

  /// Return the unique replaced span, never a change in segmentation.
  /// Both paths must cover the same full reading vector.
  public static func replacementIndex(original:[Span],proposed:[Span],
    readings:[String])->Int? {
    guard (2...6).contains(readings.count),!original.isEmpty,
      original.count==proposed.count,original.count<=readings.count else {return nil}
    var cursor=0
    var change:Int?
    for i in original.indices {
      let a=original[i],b=proposed[i]
      guard a.start==cursor,a.end>cursor,a.end<=readings.count,
        b.start==a.start,b.end==a.end,a.readings==b.readings,
        a.readings==Array(readings[a.start..<a.end]),
        !a.text.isEmpty,!b.text.isEmpty,
        a.text.count==a.readings.count,b.text.count==b.readings.count
      else {return nil}
      if !a.text.unicodeScalars.elementsEqual(b.text.unicodeScalars) {
        guard change==nil else {return nil}
        change=i
      }
      cursor=a.end
    }
    return cursor==readings.count ? change : nil
  }
}
