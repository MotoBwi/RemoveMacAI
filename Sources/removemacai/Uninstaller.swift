import AppKit
import Foundation

/// An app in Applications that the uninstaller can remove.
struct InstalledApp: Identifiable, Hashable {
  let path: String
  let name: String
  let bundleID: String
  var id: String { path }
}

/// The app itself, or something it left in a Library folder.
struct AppLeftover: Identifiable, Hashable {
  enum Kind: Hashable {
    case app
    case file
    /// A launch agent, which runs for the person who is logged in.
    case agent(label: String)
    /// A launch daemon, which runs for the whole Mac.
    case daemon(label: String)
  }

  let path: String
  let kind: Kind
  var bytes: Int64 = 0
  var id: String { path }

  /// Outside the home folder, so it may need an administrator to move.
  var outsideHome: Bool { !path.hasPrefix(Storage.home + "/") }
}

enum Uninstaller {
  static let home = Storage.home
  static let libraryFolder = "Library"

  /// Folders apps leave files in. `suffix` also matches names that end in
  /// ".<bundle id>" or start with "group.<bundle id>", the way group
  /// containers are named.
  static let userFolders: [(folder: String, suffix: Bool)] = [
    ("Library/Application Support", false),
    ("Library/Application Scripts", false),
    ("Library/Caches", false),
    ("Library/Containers", false),
    ("Library/Cookies", false),
    ("Library/Group Containers", true),
    ("Library/HTTPStorages", false),
    ("Library/Logs", false),
    ("Library/Preferences", false),
    ("Library/Preferences/ByHost", false),
    ("Library/Saved Application State", false),
    ("Library/WebKit", false),
  ]

  static let systemFolders = [
    "/Library/Application Support",
    "/Library/Caches",
    "/Library/Logs",
    "/Library/Preferences",
    "/Library/PrivilegedHelperTools",
  ]

  /// Third-party apps in Applications, including one level of subfolders.
  /// Apple's apps and RemoveMacAI itself are left out.
  static func apps() -> [InstalledApp] {
    var found: [String: InstalledApp] = [:]
    for root in ["/Applications", home + "/Applications"] {
      for path in Storage.children(root) {
        if path.hasSuffix(".app") {
          if let app = app(at: path) { found[app.path] = app }
        } else if isFolder(path) {
          for inner in Storage.children(path) where inner.hasSuffix(".app") {
            if let app = app(at: inner) { found[app.path] = app }
          }
        }
      }
    }
    return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  static func app(at path: String) -> InstalledApp? {
    guard let id = Bundle(path: path)?.bundleIdentifier, removable(bundleID: id) else { return nil }
    let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    return InstalledApp(path: path, name: name, bundleID: id)
  }

  static func removable(bundleID: String) -> Bool {
    let id = bundleID.lowercased()
    return !id.hasPrefix("com.apple.") && !id.hasPrefix("io.github.motobwi.removemacai")
  }

  static func isFolder(_ path: String) -> Bool {
    var folder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
  }

  /// Whether a file or folder name in a Library folder belongs to the app:
  /// its bundle identifier, a name that starts with the identifier and a dot,
  /// or exactly the app's name. Extensions are ignored.
  static func matches(_ entry: String, bundleID: String, name: String, suffix: Bool = false) -> Bool {
    let id = bundleID.lowercased()
    let appName = name.lowercased()
    var base = entry.lowercased()
    for ext in [".plist", ".savedstate", ".binarycookies"] where base.hasSuffix(ext) {
      base = String(base.dropLast(ext.count))
    }
    if base == id || base.hasPrefix(id + ".") { return true }
    if suffix && (base.hasSuffix("." + id) || base == "group." + id || base.hasPrefix("group." + id + ".")) { return true }
    return appName.count >= 3 && base == appName
  }

  /// Whether a launch agent, daemon, or privileged helper belongs to the app:
  /// its label starts with the app's bundle identifier, what it runs is inside
  /// the app, or (when no sibling app from the same vendor is installed) it
  /// shares the app's `com.vendor.` prefix.
  static func owns(
    label: String,
    program: String,
    app: InstalledApp,
    otherInstalled: Set<String> = []
  ) -> Bool {
    let id = app.bundleID.lowercased()
    let l = label.lowercased()
    if l == id || l.hasPrefix(id + ".") || program.hasPrefix(app.path + "/") { return true }
    if program.hasPrefix("/Library/PrivilegedHelperTools/"),
      let vendor = BackgroundItem.vendorPrefix(of: id),
      l.hasPrefix(vendor),
      !otherInstalled.contains(where: { $0.hasPrefix(vendor) })
    {
      return true
    }
    return false
  }

  /// The app and everything found that belongs to it, with sizes.
  static func leftovers(for app: InstalledApp) -> [AppLeftover] {
    var items = [AppLeftover(path: app.path, kind: .app, bytes: Storage.size(app.path))]
    var seen: Set<String> = [app.path]

    func add(_ path: String, _ kind: AppLeftover.Kind = .file) {
      guard !seen.contains(path), FileManager.default.fileExists(atPath: path) else { return }
      seen.insert(path)
      items.append(AppLeftover(path: path, kind: kind, bytes: Storage.size(path)))
    }

    for (folder, suffix) in userFolders {
      for path in Storage.children(home + "/" + folder)
      where matches((path as NSString).lastPathComponent, bundleID: app.bundleID, name: app.name, suffix: suffix) {
        add(path)
      }
    }
    // Some apps keep a vendor folder with one folder per product, as
    // Application Support/Google/Chrome does for com.google.Chrome.
    for folder in ["Library/Application Support", "Library/Caches"] {
      for path in vendorFolders(home + "/" + folder, app: app) { add(path) }
    }
    let otherInstalled = GhostFiles.installedBundleIDs().subtracting([app.bundleID.lowercased()])
    for folder in systemFolders {
      for path in Storage.children(folder) {
        let name = (path as NSString).lastPathComponent
        if matches(name, bundleID: app.bundleID, name: app.name)
          || (folder == "/Library/PrivilegedHelperTools"
            && owns(label: name, program: path, app: app, otherInstalled: otherInstalled))
        {
          add(path)
        }
      }
    }
    for item in BackgroundItems.scan()
    where owns(label: item.label, program: item.program, app: app, otherInstalled: otherInstalled) {
      add(item.plist, item.system ? .daemon(label: item.label) : .agent(label: item.label))
    }
    return [items[0]] + items.dropFirst().sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
  }

  /// <folder>/<vendor>/<product>, where the vendor is the second part of the
  /// bundle identifier and the product its last part or the app's name.
  static func vendorFolders(_ folder: String, app: InstalledApp) -> [String] {
    let parts = app.bundleID.lowercased().split(separator: ".").map(String.init)
    guard parts.count >= 3, let product = parts.last, parts[1].count >= 3 else { return [] }
    let vendor = parts[1]
    let names: Set<String> = [product, app.name.lowercased()]
    return Storage.children(folder)
      .filter { ($0 as NSString).lastPathComponent.lowercased() == vendor && isFolder($0) }
      .flatMap { Storage.children($0) }
      .filter { names.contains(($0 as NSString).lastPathComponent.lowercased()) }
  }

  struct Result {
    var problems: [String] = []
    /// Items macOS protects, which stayed where they were.
    var protected = 0
    var movedBytes: Int64 = 0
  }

  /// Quits the app, stops its background items and moves the chosen items to
  /// the Trash. Items only an administrator can move share one prompt.
  static func uninstall(_ app: InstalledApp, _ items: [AppLeftover]) -> Result {
    var result = Result()
    guard quit(app) else {
      result.problems.append(String(localized: "\(app.name) didn't quit, so nothing moved. Quit it and try again."))
      return result
    }

    var adminCommands: [String] = []
    for item in items {
      switch item.kind {
      case .agent(let label):
        Shell.run("/bin/launchctl", ["bootout", "gui/\(Engine.uid)/\(label)"])
      case .daemon(let label):
        adminCommands.append("/bin/launchctl bootout system/\(Shell.quote(label)) 2>/dev/null; true")
      case .app, .file:
        break
      }
    }

    var adminPaths: [String] = []
    for item in items {
      do {
        try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
        result.movedBytes += item.bytes
      } catch {
        guard FileManager.default.fileExists(atPath: item.path) else { continue }
        let owner = (try? FileManager.default.attributesOfItem(atPath: item.path)[.ownerAccountID] as? NSNumber)?.uint32Value
        guard let owner, owner != getuid() else {
          result.protected += 1
          continue
        }
        adminPaths.append(item.path)
      }
    }

    adminCommands += Storage.trashMoves(adminPaths, to: home + "/.Trash")
    if !adminCommands.isEmpty {
      let run = Shell.admin(adminCommands, prompt: String(localized: "RemoveMacAI needs your password to move items only an administrator can change."))
      if run.ok {
        result.movedBytes += items.filter { adminPaths.contains($0.path) }.reduce(0) { $0 + $1.bytes }
      } else {
        result.problems.append(Shell.adminError(run))
      }
    }
    return result
  }

  /// Asks the app to quit and waits up to ten seconds. True when it isn't running.
  static func quit(_ app: InstalledApp) -> Bool {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
    guard !running.isEmpty else { return true }
    running.forEach { $0.terminate() }
    for _ in 0..<40 {
      if running.allSatisfy(\.isTerminated) { return true }
      Thread.sleep(forTimeInterval: 0.25)
    }
    return running.allSatisfy(\.isTerminated)
  }

  /// Finds an app by its name, bundle identifier or path, ignoring case.
  static func find(_ query: String, in apps: [InstalledApp]) -> InstalledApp? {
    let q = query.lowercased().trimmingCharacters(in: .whitespaces)
    let plain = q.hasSuffix(".app") ? String(q.dropLast(4)) : q
    return apps.first { $0.path.lowercased() == q || $0.bundleID.lowercased() == q || $0.name.lowercased() == plain }
  }
}

extension Uninstaller {
  /// removemacai uninstall [<app>]: lists apps, or shows what an app left and
  /// moves it to the Trash.
  static func command(query: String?, dryRun: Bool, yes: Bool) -> Bool {
    Commands.header()
    let installed = apps()
    guard let query else {
      if installed.isEmpty {
        print("No apps to uninstall.")
        return true
      }
      print(Term.bold("Apps you can uninstall"))
      for app in installed { print("  " + Term.pad(app.name, 34) + Term.dim(app.bundleID)) }
      print()
      print(Term.dim("Uninstall one with: removemacai uninstall <name>"))
      return true
    }
    guard let app = find(query, in: installed) else {
      Term.fail("there is no app called \"\(query)\". See the list with: removemacai uninstall")
    }

    print(Term.dim("Looking for what \(app.name) left..."))
    let items = leftovers(for: app)
    if Term.color { print("\u{1B}[1A\u{1B}[K", terminator: "") }
    print(Term.bold("\(app.name) and what it left on this Mac"))
    for item in items {
      let path = item.path.hasPrefix(home + "/") ? "~" + item.path.dropFirst(home.count) : item.path
      var note = ""
      if case .agent = item.kind { note = "  background item" }
      if case .daemon = item.kind { note = "  background item, needs your password" }
      print("  " + Term.pad(Term.size(item.bytes), 9) + path + Term.dim(note))
    }
    let total = items.reduce(Int64(0)) { $0 + $1.bytes }
    print()
    if dryRun {
      print(Term.bold("Dry run, nothing moved.") + " It would move about \(Term.size(total)) to the Trash.")
      return true
    }
    if !yes {
      guard isatty(STDIN_FILENO) == 1 else { Term.fail("run it in a terminal, or add --yes") }
      guard Term.ask("Quit \(app.name) and move these \(items.count) items to the Trash?") else {
        print("Nothing moved.")
        return true
      }
    }
    let result = uninstall(app, items)
    for p in result.problems { print(Term.yellow("!") + " " + p) }
    if result.movedBytes > 0 || (result.problems.isEmpty && result.protected < items.count) {
      print(Term.green("✓") + " Moved to the Trash. Empty the Trash to free about \(Term.size(result.movedBytes)).")
    }
    if result.protected > 0 { print(Term.dim("  \(result.protected) item(s) macOS protects stayed where they were.")) }
    return result.problems.isEmpty
  }
}
