import AppKit
import Foundation

/// A file or folder left in ~/Library by an app that is no longer installed.
struct GhostFile: Identifiable, Hashable {
  let path: String
  let bundleID: String
  let folder: String
  let bytes: Int64

  var id: String { path }
  var name: String { (path as NSString).lastPathComponent }
}

/// Scans user Library folders for data left behind by uninstalled third-party apps.
/// Only entries named like reverse-DNS bundle identifiers are checked, so shared
/// vendor folders and plain names are never flagged.
enum GhostFiles {
  static let libraryFolders = [
    "Library/Application Support",
    "Library/Caches",
    "Library/Containers",
    "Library/HTTPStorages",
    "Library/Logs",
    "Library/Preferences",
    "Library/Saved Application State",
    "Library/WebKit",
  ]

  static let extensions = [".plist", ".savedstate", ".binarycookies"]

  /// Extracts a reverse-DNS bundle identifier from an entry name, or nil for
  /// plain folder names, Apple identifiers, RemoveMacAI, or shared group IDs.
  static func bundleID(from entry: String) -> String? {
    var base = entry.lowercased()
    for ext in extensions where base.hasSuffix(ext) {
      base = String(base.dropLast(ext.count))
    }
    guard !base.isEmpty else { return nil }
    if base.hasPrefix("com.apple.")
      || base.hasPrefix("io.github.motobwi.removemacai")
      || base.hasPrefix("group.")
      || base.hasPrefix("systemgroup.")
    {
      return nil
    }
    let parts = base.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count >= 3 else { return nil }
    guard parts.allSatisfy({ part in
      !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }) else {
      return nil
    }
    return base
  }

  /// True when a candidate bundle ID belongs to an installed app or a helper under it.
  static func belongsToInstalled(_ id: String, installed: Set<String>) -> Bool {
    if installed.contains(id) { return true }
    return installed.contains { appID in
      id.hasPrefix(appID + ".")
    }
  }

  /// Bundle IDs of apps installed in standard Applications folders.
  static func installedBundleIDs() -> Set<String> {
    var ids = Set<String>()
    let roots = [
      "/Applications",
      Storage.home + "/Applications",
      "/System/Applications",
      "/System/Applications/Utilities",
    ]
    for root in roots {
      collectBundleIDs(in: root, depth: 0, into: &ids)
    }
    return ids
  }

  private static func collectBundleIDs(in folder: String, depth: Int, into ids: inout Set<String>) {
    guard depth <= 2 else { return }
    for path in Storage.children(folder) {
      if path.hasSuffix(".app") {
        if let id = Bundle(path: path)?.bundleIdentifier?.lowercased() {
          ids.insert(id)
        }
      } else if depth < 2 && Uninstaller.isFolder(path) {
        collectBundleIDs(in: path, depth: depth + 1, into: &ids)
      }
    }
  }

  /// Scans ~/Library for orphaned reverse-DNS app data.
  static func scan(
    in home: String = Storage.home,
    installed: Set<String>? = nil,
    isKnownInstalled: ((String) -> Bool)? = nil
  ) -> [GhostFile] {
    let installedIDs = installed ?? installedBundleIDs()
    let lookup: (String) -> Bool = isKnownInstalled ?? { id in
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
    }
    let fm = FileManager.default
    var found: [GhostFile] = []
    var seen = Set<String>()

    for relative in libraryFolders {
      let dir = home + "/" + relative
      let folderName = (relative as NSString).lastPathComponent
      for path in Storage.children(dir) {
        guard !seen.contains(path) else { continue }
        seen.insert(path)
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isSymbolicLinkKey])
        if values?.isSymbolicLink == true { continue }
        guard let id = bundleID(from: (path as NSString).lastPathComponent) else { continue }
        if belongsToInstalled(id, installed: installedIDs) || lookup(id) { continue }
        guard fm.fileExists(atPath: path) else { continue }
        let bytes = Storage.size(path)
        guard bytes > 0 else { continue }
        found.append(GhostFile(path: path, bundleID: id, folder: folderName, bytes: bytes))
      }
    }

    return found.sorted {
      $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path.localizedStandardCompare($1.path) == .orderedAscending
    }
  }

  /// Moves selected ghost files to the Trash.
  static func trash(_ files: [GhostFile]) -> (movedBytes: Int64, problems: [String]) {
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

extension GhostFiles {
  /// removemacai ghosts [--clean-up] [--dry-run] [--yes]
  static func command(cleanUp: Bool, dryRun: Bool, yes: Bool) -> Bool {
    Commands.header()
    print(Term.dim("Looking for data left behind by uninstalled apps…"))
    let files = scan()
    if Term.color { print("\u{1B}[1A\u{1B}[K", terminator: "") }
    guard !files.isEmpty else {
      print(Term.green("✓") + " No leftover files from uninstalled apps were found.")
      return true
    }
    let total = files.reduce(Int64(0)) { $0 + $1.bytes }
    print(Term.bold("Leftover files from uninstalled apps"))
    for file in files {
      let path = file.path.hasPrefix(Storage.home + "/") ? "~" + file.path.dropFirst(Storage.home.count) : file.path
      print("  " + Term.pad(Term.size(file.bytes), 10) + Term.pad(file.folder, 24) + path)
    }
    print()
    print("\(files.count) items, \(Term.size(total)) in all.")
    guard cleanUp else {
      print(Term.dim("Move them to the Trash with: removemacai ghosts --clean-up"))
      return true
    }
    if dryRun {
      print(Term.bold("Dry run, nothing moved.") + " It would move about \(Term.size(total)) to the Trash.")
      return true
    }
    if !yes {
      guard isatty(STDIN_FILENO) == 1 else { Term.fail("run it in a terminal, or add --yes") }
      guard Term.ask("Move these \(files.count) items to the Trash?") else {
        print("Nothing moved.")
        return true
      }
    }
    let result = trash(files)
    for problem in result.problems { print(Term.yellow("!") + " " + problem) }
    if result.movedBytes > 0 {
      print(Term.green("✓") + " Moved to the Trash. Empty the Trash to free about \(Term.size(result.movedBytes)).")
    }
    return result.problems.isEmpty
  }
}
