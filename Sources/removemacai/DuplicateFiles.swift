import CryptoKit
import Foundation

/// One copy inside a group of identical files.
struct DuplicateFile: Identifiable, Hashable {
  let path: String
  let bytes: Int64
  var id: String { path }
  var name: String { (path as NSString).lastPathComponent }
}

/// Two or more files in the home folder with identical content.
struct DuplicateGroup: Identifiable, Hashable {
  let id: String
  let bytes: Int64
  let files: [DuplicateFile]

  var wastedBytes: Int64 { bytes * Int64(max(0, files.count - 1)) }
  var hasDifferentNames: Bool { Set(files.map(\.name)).count > 1 }
  var shortHash: String { String(id.prefix(12)) }
}

/// Finds exact duplicate files in the home folder using a 3-stage check:
/// exact file size, first 64 KB SHA-256, then full SHA-256.
enum DuplicateFiles {
  static let sizes: [Int64] = [1_000, 100_000, 1_000_000, 10_000_000, 50_000_000, 100_000_000]
  static let defaultMinimum: Int64 = 10_000_000
  static let partialBytes = 65_536
  static let limit = 200

  static func scan(in home: String = Storage.home, minimum: Int64 = defaultMinimum) -> [DuplicateGroup] {
    let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey]
    let realHome = LargeFiles.realPath(home)
    let root = URL(fileURLWithPath: realHome)
    guard let walker = FileManager.default.enumerator(
      at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
      errorHandler: { _, _ in true })
    else { return [] }

    // Stage 1: group by exact file size.
    var bySize: [Int64: [String]] = [:]
    while let url = walker.nextObject() as? URL {
      guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
      if values.isSymbolicLink == true { continue }
      if LargeFiles.skipped(url.path, home: realHome, isPackage: values.isPackage == true) {
        walker.skipDescendants()
        continue
      }
      guard values.isRegularFile == true, let size = values.fileSize else { continue }
      let bytes = Int64(size)
      if bytes > 0 && bytes >= minimum { bySize[bytes, default: []].append(url.path) }
    }

    // Stage 2: partial SHA-256 (first 64 KB).
    var groups: [DuplicateGroup] = []
    for (size, paths) in bySize where paths.count >= 2 {
      var byPartial: [String: [String]] = [:]
      for path in paths {
        guard let hash = sha256(path: path, maxBytes: partialBytes) else { continue }
        byPartial[hash, default: []].append(path)
      }

      // Stage 3: full SHA-256.
      for (_, partialPaths) in byPartial where partialPaths.count >= 2 {
        var byFull: [String: [String]] = [:]
        for path in partialPaths {
          guard let hash = sha256(path: path, maxBytes: nil) else { continue }
          byFull[hash, default: []].append(path)
        }
        for (hash, fullPaths) in byFull where fullPaths.count >= 2 {
          let ordered = fullPaths.sorted {
            $0.count != $1.count ? $0.count < $1.count : $0.localizedStandardCompare($1) == .orderedAscending
          }
          groups.append(DuplicateGroup(
            id: hash,
            bytes: size,
            files: ordered.map { DuplicateFile(path: $0, bytes: size) }))
        }
      }
    }

    return groups
      .sorted { $0.wastedBytes != $1.wastedBytes ? $0.wastedBytes > $1.wastedBytes : $0.id < $1.id }
      .prefix(limit)
      .map { $0 }
  }

  static func sha256(path: String, maxBytes: Int?) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
    defer { try? handle.close() }
    var hasher = SHA256()
    var remaining = maxBytes
    while true {
      let chunkSize = remaining.map { min($0, 1 << 20) } ?? (1 << 20)
      if chunkSize <= 0 { break }
      guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
      hasher.update(data: chunk)
      if let r = remaining { remaining = r - chunk.count }
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  static func trash(_ files: [DuplicateFile]) -> (movedBytes: Int64, problems: [String]) {
    var moved: Int64 = 0
    var problems: [String] = []
    for file in files {
      do {
        try FileManager.default.trashItem(at: URL(fileURLWithPath: file.path), resultingItemURL: nil)
        moved += file.bytes
      } catch {
        problems.append(file.name + ": " + error.localizedDescription)
      }
    }
    return (moved, problems)
  }
}

extension DuplicateFiles {
  /// removemacai duplicates [--min <MB>]
  static func command(minimumMB: Int?) -> Bool {
    let minimum = Int64(minimumMB ?? Int(defaultMinimum / 1_000_000)) * 1_000_000
    Commands.header()
    print(Term.dim("Looking for duplicate files of \(Term.size(minimum)) or more in your home folder…"))
    let groups = scan(minimum: minimum)
    guard !groups.isEmpty else {
      print(Term.green("✓") + " No duplicate files of \(Term.size(minimum)) or more were found.")
      return true
    }
    let wasted = groups.reduce(Int64(0)) { $0 + $1.wastedBytes }
    print()
    for group in groups {
      let tag = group.hasDifferentNames ? "  [renamed]" : ""
      print(Term.bold(Term.size(group.bytes)) + Term.dim("  \(group.files.count) copies  SHA-256 \(group.shortHash)\(tag)"))
      for file in group.files {
        let path = file.path.hasPrefix(Storage.home + "/") ? "~" + file.path.dropFirst(Storage.home.count) : file.path
        print("  " + path)
      }
      print()
    }
    print("\(groups.count) group(s), about \(Term.size(wasted)) in extra copies. Move extra copies to the Trash on the Duplicates page of the app.")
    return true
  }
}
