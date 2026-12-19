import CoreServices
import Foundation

/// What kind of file a large file is, by its extension.
enum LargeFileKind: String, CaseIterable, Identifiable {
  case video, installer, archive, diskImage, other

  var id: String { rawValue }

  var title: String {
    switch self {
    case .video: return "Videos"
    case .installer: return "Installers"
    case .archive: return "Archives"
    case .diskImage: return "Disk Images"
    case .other: return "Other Files"
    }
  }

  var symbol: String {
    switch self {
    case .video: return "film"
    case .installer: return "shippingbox"
    case .archive: return "doc.zipper"
    case .diskImage: return "externaldrive"
    case .other: return "doc"
    }
  }

  static let extensions: [LargeFileKind: Set<String>] = [
    .video: ["mp4", "mov", "m4v", "mkv", "avi", "wmv", "webm", "mpg", "mpeg", "flv", "mts", "m2ts", "3gp"],
    .installer: ["dmg", "pkg", "mpkg", "ipsw", "xip", "exe", "msi", "apk"],
    .archive: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "tbz", "txz"],
    .diskImage: ["iso", "img", "vmdk", "vdi", "qcow2", "vhd", "vhdx", "sparseimage", "sparsebundle", "utm", "pvm"],
  ]

  init(path: String) {
    let ext = (path as NSString).pathExtension.lowercased()
    self = LargeFileKind.extensions.first { $0.value.contains(ext) }?.key ?? .other
  }
}

/// One large file in the home folder.
struct LargeFile: Identifiable, Hashable {
  let path: String
  let bytes: Int64
  /// When it was last opened, as Spotlight recorded it, or else last changed.
  let lastUsed: Date?
  var kind: LargeFileKind { LargeFileKind(path: path) }
  var id: String { path }
  var name: String { (path as NSString).lastPathComponent }

  /// Not opened or changed for over a year.
  func isStale(now: Date = Date()) -> Bool {
    guard let lastUsed else { return false }
    return now.timeIntervalSince(lastUsed) > LargeFiles.staleAge
  }
}

/// Finds the biggest files in the home folder, so they can go to the Trash.
/// It reads only. Moving anything happens after the person picks it.
enum LargeFiles {
  static let sizes: [Int64] = [100, 500, 1_000, 5_000].map { $0 * 1_000_000 }
  static let defaultMinimum: Int64 = 100_000_000
  static let staleAge: TimeInterval = 365 * 24 * 3600
  /// The most files a scan lists, biggest first.
  static let limit = 300

  /// Folders at the top of the home folder that hold things the person did
  /// not put there as files: app data, apps, the Trash.
  static let skippedTopFolders: Set<String> = ["Library", "Applications", ".Trash"]

  /// Whether a folder or file is left out of the scan: hidden ones, the
  /// skipped top folders, and packages such as apps and photo libraries,
  /// whose insides must stay together.
  static func skipped(_ path: String, home: String, isPackage: Bool) -> Bool {
    if isPackage { return true }
    let name = (path as NSString).lastPathComponent
    if name.hasPrefix(".") { return true }
    let parent = (path as NSString).deletingLastPathComponent
    return parent == home && skippedTopFolders.contains(name)
  }

  static func scan(in home: String = Storage.home, minimum: Int64 = defaultMinimum) -> [LargeFile] {
    let keys: [URLResourceKey] = [
      .isRegularFileKey, .isPackageKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .contentModificationDateKey,
    ]
    // Paths come back with symbolic links resolved, such as /var as /private/var.
    let home = realPath(home)
    let root = URL(fileURLWithPath: home)
    guard let walker = FileManager.default.enumerator(
      at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
      errorHandler: { _, _ in true })
    else { return [] }
    var found: [(path: String, bytes: Int64, modified: Date?)] = []
    while let url = walker.nextObject() as? URL {
      guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
      if values.isSymbolicLink == true { continue }
      if skipped(url.path, home: home, isPackage: values.isPackage == true) {
        walker.skipDescendants()
        continue
      }
      guard values.isRegularFile == true else { continue }
      let bytes = Int64(values.totalFileAllocatedSize ?? 0)
      if bytes >= minimum { found.append((url.path, bytes, values.contentModificationDate)) }
    }
    return found.sorted { $0.bytes > $1.bytes }.prefix(limit).map {
      LargeFile(path: $0.path, bytes: $0.bytes, lastUsed: lastUsed($0.path) ?? $0.modified)
    }
  }

  static func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  /// When Spotlight saw the file opened last.
  static func lastUsed(_ path: String) -> Date? {
    guard let item = MDItemCreate(nil, path as CFString) else { return nil }
    return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
  }

  /// Moves files to the Trash. Returns the bytes moved and what went wrong.
  static func trash(_ files: [LargeFile]) -> (movedBytes: Int64, problems: [String]) {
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

extension LargeFiles {
  /// removemacai large-files [--min <MB>]
  static func command(minimumMB: Int?) -> Bool {
    let minimum = Int64(minimumMB ?? Int(defaultMinimum / 1_000_000)) * 1_000_000
    Commands.header()
    print(Term.dim("Looking for files of \(Term.size(minimum)) or more in your home folder…"))
    let files = scan(minimum: minimum)
    guard !files.isEmpty else {
      print(Term.green("✓") + " No file in your home folder is \(Term.size(minimum)) or more.")
      return true
    }
    let total = files.reduce(0) { $0 + $1.bytes }
    print()
    for file in files {
      let path = file.path.hasPrefix(Storage.home + "/") ? "~" + file.path.dropFirst(Storage.home.count) : file.path
      let note = file.isStale() ? "  not used for over a year" : ""
      print("  " + Term.pad(Term.size(file.bytes), 10) + Term.pad(file.kind.title, 14) + path + Term.dim(note))
    }
    print()
    print("\(files.count) files, \(Term.size(total)) in all. Move them to the Trash on the Large Files page of the app.")
    return true
  }
}
