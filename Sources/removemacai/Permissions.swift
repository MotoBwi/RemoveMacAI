import AppKit
import Foundation
import SQLite3

/// A kind of privacy permission macOS asks about, such as the camera.
struct PermissionKind: Identifiable, Hashable {
  let id: String
  let title: String
  let symbol: String
  /// The services macOS records it under.
  let services: [String]
  /// The anchor of its page in System Settings > Privacy & Security.
  let anchor: String

  /// The name tccutil takes for a service.
  static func tccutilName(_ service: String) -> String {
    service.hasPrefix("kTCCService") ? String(service.dropFirst("kTCCService".count)) : service
  }
}

/// One app's permission, as macOS recorded it.
struct PermissionGrant: Identifiable, Hashable {
  let service: String
  /// A bundle identifier, or a path for a program without one.
  let client: String
  let isPath: Bool
  /// Limited access, such as some photos, not all of them.
  let limited: Bool
  /// For Automation: the app it may control.
  let target: String?
  let modified: Date
  /// From the database for the whole Mac, which only an administrator can reset.
  let system: Bool
  /// False when the app is gone from this Mac and only its permission stayed.
  var installed = true

  var id: String { [service, client, target ?? ""].joined(separator: "|") }

  /// Whether it is one of Apple's own programs.
  var isApple: Bool {
    isPath
      ? client.hasPrefix("/System/") || (client.hasPrefix("/usr/") && !client.hasPrefix("/usr/local/"))
      : client.lowercased().hasPrefix("com.apple.")
  }

  /// tccutil resets by bundle identifier only, and only for an app macOS can find.
  var canReset: Bool { !isPath && installed }
}

struct PermissionsReport {
  var grants: [PermissionGrant] = []
  /// False when macOS kept the database out of reach, which Full Disk Access fixes.
  var userReadable = false
  var systemReadable = false

  var complete: Bool { userReadable && systemReadable }

  func grants(for kind: PermissionKind) -> [PermissionGrant] {
    grants.filter { kind.services.contains($0.service) }
  }
}

enum Permissions {
  static let kinds: [PermissionKind] = [
    PermissionKind(id: "camera", title: "Camera", symbol: "camera", services: ["kTCCServiceCamera"], anchor: "Privacy_Camera"),
    PermissionKind(id: "microphone", title: "Microphone", symbol: "mic", services: ["kTCCServiceMicrophone"], anchor: "Privacy_Microphone"),
    PermissionKind(id: "screen", title: "Screen & System Audio Recording", symbol: "rectangle.dashed.badge.record", services: ["kTCCServiceScreenCapture"], anchor: "Privacy_ScreenCapture"),
    PermissionKind(id: "full-disk", title: "Full Disk Access", symbol: "internaldrive", services: ["kTCCServiceSystemPolicyAllFiles"], anchor: "Privacy_AllFiles"),
    PermissionKind(id: "accessibility", title: "Accessibility", symbol: "accessibility", services: ["kTCCServiceAccessibility"], anchor: "Privacy_Accessibility"),
    PermissionKind(id: "input", title: "Input Monitoring", symbol: "keyboard", services: ["kTCCServiceListenEvent"], anchor: "Privacy_ListenEvent"),
    PermissionKind(id: "remote", title: "Remote Desktop", symbol: "display", services: ["kTCCServiceRemoteDesktop"], anchor: "Privacy_RemoteDesktop"),
    PermissionKind(id: "automation", title: "Automation", symbol: "gearshape.2", services: ["kTCCServiceAppleEvents"], anchor: "Privacy_Automation"),
    PermissionKind(id: "files", title: "Files and Folders", symbol: "folder", services: [
      "kTCCServiceSystemPolicyDesktopFolder", "kTCCServiceSystemPolicyDocumentsFolder",
      "kTCCServiceSystemPolicyDownloadsFolder", "kTCCServiceSystemPolicyNetworkVolumes",
      "kTCCServiceSystemPolicyRemovableVolumes",
    ], anchor: "Privacy_FilesAndFolders"),
    PermissionKind(id: "contacts", title: "Contacts", symbol: "person.crop.circle", services: ["kTCCServiceAddressBook"], anchor: "Privacy_Contacts"),
    PermissionKind(id: "calendars", title: "Calendars", symbol: "calendar", services: ["kTCCServiceCalendar"], anchor: "Privacy_Calendars"),
    PermissionKind(id: "reminders", title: "Reminders", symbol: "list.bullet", services: ["kTCCServiceReminders"], anchor: "Privacy_Reminders"),
    PermissionKind(id: "photos", title: "Photos", symbol: "photo", services: ["kTCCServicePhotos", "kTCCServicePhotosAdd"], anchor: "Privacy_Photos"),
    PermissionKind(id: "bluetooth", title: "Bluetooth", symbol: "dot.radiowaves.left.and.right", services: ["kTCCServiceBluetoothAlways"], anchor: "Privacy_Bluetooth"),
  ]

  static let userDatabase = Storage.home + "/Library/Application Support/com.apple.TCC/TCC.db"
  static let systemDatabase = "/Library/Application Support/com.apple.TCC/TCC.db"

  /// Every permission macOS granted, read from both databases. Reading them
  /// needs Full Disk Access; what can't be read is reported, not guessed.
  static func report() -> PermissionsReport {
    var report = PermissionsReport()
    if let rows = read(userDatabase, system: false) {
      report.userReadable = true
      report.grants += rows
    }
    if let rows = read(systemDatabase, system: true) {
      report.systemReadable = true
      report.grants += rows
    }
    let known = Set(kinds.flatMap(\.services))
    report.grants = report.grants.filter { known.contains($0.service) }
      .map { grant in
        var g = grant
        g.installed = appPath(grant).map { FileManager.default.fileExists(atPath: $0) } ?? false
        return g
      }
      .sorted { displayName($0).localizedStandardCompare(displayName($1)) == .orderedAscending }
    return report
  }

  /// Allowed and limited rows of one database, or nil when it can't be read.
  static func read(_ path: String, system: Bool) -> [PermissionGrant]? {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
    sqlite3_busy_timeout(db, 2_000)
    let sql = """
      SELECT service, client, client_type, auth_value, indirect_object_identifier, last_modified
      FROM access WHERE auth_value IN (2, 3)
      """
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
    defer { sqlite3_finalize(statement) }
    var rows: [PermissionGrant] = []
    while true {
      let step = sqlite3_step(statement)
      if step == SQLITE_DONE { return rows }
      guard step == SQLITE_ROW else { return nil }
      func text(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
      let target = text(4)
      rows.append(PermissionGrant(
        service: text(0), client: text(1), isPath: sqlite3_column_int(statement, 2) == 1,
        limited: sqlite3_column_int(statement, 3) == 3,
        target: target.isEmpty || target == "UNUSED" ? nil : target,
        modified: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 5))),
        system: system))
    }
  }

  /// The app's name as Finder shows it, or the program's file name.
  static func displayName(_ grant: PermissionGrant) -> String { name(of: grant.client, isPath: grant.isPath) }

  static func name(of client: String, isPath: Bool) -> String {
    if isPath { return (client as NSString).lastPathComponent }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: client) {
      return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
    return client
  }

  static func appPath(_ grant: PermissionGrant) -> String? {
    grant.isPath ? grant.client : NSWorkspace.shared.urlForApplication(withBundleIdentifier: grant.client)?.path
  }

  /// Takes the permission back, so the app has to ask again. Permissions for
  /// the whole Mac need an administrator.
  static func reset(_ grant: PermissionGrant) -> String? {
    guard grant.canReset else { return String(localized: "This one can only be changed in System Settings.") }
    let args = ["reset", PermissionKind.tccutilName(grant.service), grant.client]
    if grant.system {
      let command = (["/usr/bin/tccutil"] + args).map(Shell.quote).joined(separator: " ")
      let run = Shell.admin([command], prompt: String(localized: "RemoveMacAI needs your password to take back a permission for the whole Mac."))
      return run.ok ? nil : Shell.adminError(run)
    }
    let run = Shell.run("/usr/bin/tccutil", args)
    return run.ok ? nil : run.output.trimmed
  }

  /// Permissions of apps that are gone from this Mac. Only ones named by
  /// bundle identifier can be removed, and Apple's own programs are left alone.
  static func leftovers(in report: PermissionsReport) -> [PermissionGrant] {
    report.grants.filter { !$0.installed && !$0.isPath && !$0.isApple }
  }

  /// Where the stand-in apps go while their permissions are removed. tccutil
  /// only resets an app that Launch Services can find, and it ignores apps in
  /// temporary folders, so they go in ~/Applications for a moment.
  static var standInFolder: String { Storage.home + "/Applications" }

  static func standInPath(for client: String) -> String {
    let safe = client.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
    return standInFolder + "/RemoveMacAI Cleanup " + String(safe) + ".app"
  }

  static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

  /// An empty app that carries a gone app's bundle identifier.
  static func makeStandIn(for client: String, at path: String) -> Bool {
    let fm = FileManager.default
    let macOS = path + "/Contents/MacOS"
    guard (try? fm.createDirectory(atPath: macOS, withIntermediateDirectories: true)) != nil else { return false }
    let info: [String: Any] = [
      "CFBundleIdentifier": client, "CFBundleExecutable": "stand-in", "CFBundlePackageType": "APPL",
      "CFBundleName": "RemoveMacAI Cleanup", "LSUIElement": true,
    ]
    guard let plist = try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0),
      fm.createFile(atPath: path + "/Contents/Info.plist", contents: plist),
      fm.createFile(atPath: macOS + "/stand-in", contents: Data("#!/bin/sh\nexit 0\n".utf8), attributes: [.posixPermissions: 0o755])
    else { return false }
    _ = Shell.run("/usr/bin/codesign", ["--force", "-s", "-", path])
    return Shell.run(lsregister, ["-f", path]).ok
  }

  /// The commands that remove these permissions, in order.
  static func resetCommands(_ grants: [PermissionGrant]) -> [String] {
    grants.map { ["/usr/bin/tccutil", "reset", PermissionKind.tccutilName($0.service), $0.client].map(Shell.quote).joined(separator: " ") }
  }

  /// Removes the permissions that apps no longer on this Mac left behind.
  /// Returns how many are gone and, if any stayed, why.
  static func removeLeftovers(_ grants: [PermissionGrant]) -> (removed: Int, problem: String?) {
    let targets = grants.filter { !$0.installed && !$0.isPath && !$0.isApple }
    guard !targets.isEmpty else { return (0, nil) }
    let fm = FileManager.default
    try? fm.createDirectory(atPath: standInFolder, withIntermediateDirectories: true)
    var standIns: [String] = []
    var problem: String?
    for client in Set(targets.map(\.client)).sorted() {
      let path = standInPath(for: client)
      guard !fm.fileExists(atPath: path) else { continue }
      if makeStandIn(for: client, at: path) { standIns.append(path) } else { try? fm.removeItem(atPath: path) }
    }
    defer {
      for path in standIns {
        _ = Shell.run(lsregister, ["-u", path])
        try? fm.removeItem(atPath: path)
      }
    }
    Thread.sleep(forTimeInterval: 1)

    for grant in targets where !grant.system {
      let run = Shell.run("/usr/bin/tccutil", ["reset", PermissionKind.tccutilName(grant.service), grant.client])
      if !run.ok { problem = run.output.trimmed }
    }
    let system = targets.filter(\.system)
    if !system.isEmpty {
      // The administrator's Launch Services has to find the stand-ins too.
      let register = standIns.map { [lsregister, "-f", $0].map(Shell.quote).joined(separator: " ") }
      let unregister = standIns.map { [lsregister, "-u", $0].map(Shell.quote).joined(separator: " ") }
      let run = Shell.admin(register + resetCommands(system) + unregister,
        prompt: String(localized: "RemoveMacAI needs your password to remove permissions left by apps that are gone."))
      if !run.ok { problem = Shell.adminError(run) }
    }

    let after = Set(leftovers(in: report()).map(\.id))
    let removed = targets.filter { !after.contains($0.id) }.count
    if removed == targets.count { return (removed, nil) }
    return (removed, problem ?? String(localized: "macOS kept some of them. They can be removed in System Settings."))
  }

  static func openSettings(_ kind: PermissionKind) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(kind.anchor)") {
      NSWorkspace.shared.open(url)
    }
  }
}

extension Permissions {
  /// removemacai permissions [--json]
  static func command(json: Bool, cleanUp: Bool = false, yes: Bool = false) -> Bool {
    if cleanUp { return cleanUpCommand(yes: yes) }
    let report = report()
    if json {
      let rows = report.grants.map { g -> [String: Any] in
        var row: [String: Any] = [
          "permission": kinds.first { $0.services.contains(g.service) }?.id ?? g.service,
          "client": g.client, "name": displayName(g), "limited": g.limited,
          "modified": ISO8601DateFormatter().string(from: g.modified), "installed": g.installed,
        ]
        if let target = g.target { row["controls"] = target }
        return row
      }
      let doc: [String: Any] = ["complete": report.complete, "permissions": rows]
      let data = (try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])) ?? Data()
      print(String(decoding: data, as: UTF8.self))
      return report.complete
    }
    Commands.header()
    if !report.complete {
      print(Term.yellow("!") + " macOS keeps some permissions out of reach. Give your terminal Full Disk Access to see them all.")
      print()
    }
    for kind in kinds {
      let grants = report.grants(for: kind)
      guard !grants.isEmpty else { continue }
      print(Term.bold(kind.title))
      for g in grants {
        var note = g.limited ? "  limited" : ""
        if !g.installed { note += "  app not on this Mac" }
        if let target = g.target { note += "  controls " + name(of: target, isPath: target.hasPrefix("/")) }
        print("  " + Term.pad(displayName(g), 34) + Term.dim(g.client + note))
      }
      print()
    }
    let gone = leftovers(in: report).count
    if gone > 0 {
      print(Term.yellow("!") + " \(gone) permissions belong to apps that are gone. Remove them with: removemacai permissions --clean-up")
    }
    print(Term.dim("Take one back with: tccutil reset <Service> <bundle id>, or in System Settings > Privacy & Security."))
    return true
  }

  /// removemacai permissions --clean-up [--yes]
  static func cleanUpCommand(yes: Bool) -> Bool {
    Commands.header()
    let report = report()
    let gone = leftovers(in: report)
    if !report.complete {
      print(Term.yellow("!") + " macOS keeps some permissions out of reach. Give your terminal Full Disk Access to see them all.")
    }
    guard !gone.isEmpty else {
      print(Term.green("✓") + " No permissions are left by apps that are gone.")
      return true
    }
    print("Permissions left by apps that are gone:")
    for g in gone {
      let kind = kinds.first { $0.services.contains(g.service) }?.title ?? g.service
      print("  " + Term.pad(g.client, 40) + Term.dim(kind + (g.system ? "  whole Mac" : "")))
    }
    print()
    if !yes && !Term.ask("Remove these \(gone.count) permissions?") { print("Nothing changed."); return true }
    let result = removeLeftovers(gone)
    if let problem = result.problem {
      print(Term.yellow("!") + " Removed \(result.removed) of \(gone.count). \(problem)")
      return false
    }
    print(Term.green("✓") + " Removed \(result.removed) permissions left by apps that are gone.")
    return true
  }
}
