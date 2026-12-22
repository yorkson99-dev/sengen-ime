// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import TrieKit

// Product assembly owns routing; Chihane does not own functional assets.
enum SengenFactoryAssetSnapshot {
  case combined(VanguardTrie.TextMapTrie?)
  case split(language: VanguardTrie.TextMapTrie?, functional: VanguardTrie.TextMapTrie?)

  /// Legacy direct access is language-only in split mode. Assigning here
  /// explicitly restores combined mode and discards the split snapshot.
  var trie: VanguardTrie.TextMapTrie? {
    get {
      switch self {
      case let .combined(trie): return trie
      case let .split(language, _): return language
      }
    }
  }

  var functionalTrie: VanguardTrie.TextMapTrie? {
    if case let .split(_, functional) = self { return functional }
    return nil
  }

  var isComplete: Bool {
    switch self {
    case let .combined(trie): return trie != nil
    case let .split(language, functional): return language != nil && functional != nil
    }
  }

  func trie(for entryType: VanguardTrie.Trie.EntryType) -> VanguardTrie.TextMapTrie? {
    switch self {
    case let .combined(trie): return trie
    case let .split(language, functional):
      // These are raw type IDs, not a bit mask; see TrieProtocol.filterMatches.
      switch entryType.rawValue {
      case 4, 8, 9, 10: return functional
      default: return language
      }
    }
  }

  func tries(for filterType: VanguardTrie.Trie.EntryType) -> [VanguardTrie.TextMapTrie] {
    if filterType.isEmpty || filterType == .revLookup { return allTries }
    return [trie(for: filterType)].compactMap { $0 }
  }

  var allTries: [VanguardTrie.TextMapTrie] {
    switch self {
    case let .combined(trie): return [trie].compactMap { $0 }
    case let .split(language, functional): return [language, functional].compactMap { $0 }
    }
  }

  func reverseLookup(for value: String) -> [String]? {
    let parts = allTries.compactMap { $0.reverseLookup(for: value) }
    guard !parts.isEmpty else { return nil }
    if parts.count == 1 { return parts[0] }
    // The frozen T0 producer uses scalar-sorted keys. Preserve that order
    // for reverse lookup when the same character exists in both assets.
    return Array(Set(parts.flatMap { $0 })).sorted {
      $0.utf8.lexicographicallyPrecedes($1.utf8)
    }
  }

}
