// SPDX-License-Identifier: MulanPSL-2.0
// Sengen legacy on-disk interchange: only local file URL/string keys and raw Data.
import Foundation

enum SengenBookmarkArchive {
  static let maxBytes = 16 * 1024 * 1024

  static func localURL(_ key: Any) -> URL? {
    let url: URL
    if let value = key as? URL {
      url = value
    } else if let value = key as? String {
      if value.hasPrefix("/") {
        url = URL(fileURLWithPath: value)
      } else if let parsed = URL(string: value), parsed.isFileURL {
        url = parsed
      } else { return nil }
    } else { return nil }
    guard url.isFileURL, url.path.hasPrefix("/"),
          url.host == nil || url.host == "" || url.host?.lowercased() == "localhost" else { return nil }
    return URL(fileURLWithPath: url.path).standardizedFileURL
  }

  static func normalize(_ raw: NSDictionary) -> [URL: Data]? {
    var result: [URL: Data] = [:]
    for (key, value) in raw {
      guard let url = localURL(key), let bytes = value as? Data, !bytes.isEmpty,
            result[url] == nil else { return nil }
      result[url] = bytes
    }
    return result
  }

  // Validate archived class descriptors before Foundation instantiates objects.
  // Some Foundation implementations trap on unexpected classes even with setErrorAndReturn.
  static func allowedArchive(_ bytes: Data) -> Bool {
    guard !bytes.isEmpty, bytes.count <= maxBytes,
          let plist = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil),
          let archive = plist as? [String: Any], archive["$archiver"] as? String == "NSKeyedArchiver",
          let objects = archive["$objects"] as? [Any], objects.count <= 100_000 else { return false }
    let allowed: Set<String> = ["NSDictionary", "NSMutableDictionary", "NSURL", "NSString",
                                "NSMutableString", "NSData", "NSMutableData", "NSObject"]
    for case let descriptor as [String: Any] in objects {
      if descriptor["$classname"] != nil || descriptor["$classes"] != nil {
        guard let name = descriptor["$classname"] as? String, allowed.contains(name),
              let classes = descriptor["$classes"] as? [String], !classes.isEmpty,
              classes.first == name, classes.allSatisfy({ allowed.contains($0) }) else { return false }
      }
    }
    return true
  }

  static func decode(_ bytes: Data) -> [URL: Data]? {
    guard allowedArchive(bytes) else { return nil }
    if #available(macOS 10.13, *) {
      do {
        let decoder = try NSKeyedUnarchiver(forReadingFrom: bytes)
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        let value = decoder.decodeObject(of: [NSDictionary.self, NSURL.self, NSString.self, NSData.self],
                                         forKey: NSKeyedArchiveRootObjectKey)
        decoder.finishDecoding()
        guard decoder.error == nil, let dictionary = value as? NSDictionary else { return nil }
        return normalize(dictionary)
      } catch { return nil }
    }
    return nil
  }

  static func encode(_ values: [URL: Data]) throws -> Data {
    guard #available(macOS 10.13, *) else { throw CocoaError(.featureUnsupported) }
    let bytes = try NSKeyedArchiver.archivedData(withRootObject: values, requiringSecureCoding: true)
    guard bytes.count <= maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
    return bytes
  }
}

// Keep the existing test/read compatibility entry point without unsafe fallback.
extension NSKeyedUnarchiver {
  static func unarchivedURLDataDictionaryCompat(from data: Data) -> [URL: Data]? {
    SengenBookmarkArchive.decode(data)
  }
}
