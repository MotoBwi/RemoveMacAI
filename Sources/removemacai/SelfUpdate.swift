import CryptoKit
import Foundation

/// Installs a new release over the running app. The download must match the
/// release's published checksum, and the app inside must be signed by the
/// same team as this one, notarized, and have the same bundle identifier.
enum SelfUpdate {
  enum Failure: LocalizedError {
    case notAnApp
    case homebrew
    case unsigned
    case noDownload
    case checksum
    case mount(String)
    case notInside
    case badSignature(String)
    case wrongApp(String)
    case wrongVersion(String)
    case replace(String)

    var errorDescription: String? {
      switch self {
      case .notAnApp: return String(localized: "This copy of RemoveMacAI isn't inside an app, so it can't replace itself.")
      case .homebrew: return String(localized: "RemoveMacAI was installed with Homebrew. Update it with: brew upgrade --cask removemacai")
      case .unsigned: return String(localized: "This copy of RemoveMacAI isn't signed with a Developer ID, so it can't check that an update is genuine.")
      case .noDownload: return String(localized: "The release has no DMG to download.")
      case .checksum: return String(localized: "The download doesn't match the release's checksum, so it wasn't installed.")
      case .mount(let why): return String(localized: "The DMG couldn't be opened: \(why)")
      case .notInside: return String(localized: "The DMG doesn't contain RemoveMacAI.app.")
      case .badSignature(let why): return String(localized: "The new app's signature didn't check out, so it wasn't installed: \(why)")
      case .wrongApp(let what): return String(localized: "The new app isn't RemoveMacAI from the same developer (\(what)), so it wasn't installed.")
      case .wrongVersion(let v): return String(localized: "The DMG holds version \(v), not the release's version, so it wasn't installed.")
      case .replace(let why): return String(localized: "The app couldn't be replaced: \(why)")
      }
    }
  }

  /// The app bundle the running program belongs to, following the Homebrew
  /// link to it, or nil for a bare binary.
  static func runningApp() -> URL? {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let resolved = Bundle.main.executableURL?.resolvingSymlinksInPath() ?? exe
    return appBundle(containing: resolved.path).map(URL.init(fileURLWithPath:))
  }

  /// /x/RemoveMacAI.app for /x/RemoveMacAI.app/Contents/MacOS/RemoveMacAI.
  static func appBundle(containing path: String) -> String? {
    var url = URL(fileURLWithPath: path)
    while url.path != "/" {
      if url.pathExtension == "app" { return url.path }
      url.deleteLastPathComponent()
    }
    return nil
  }

  static let caskrooms = ["/opt/homebrew/Caskroom/removemacai", "/usr/local/Caskroom/removemacai"]

  /// Homebrew keeps its own record of the version, so it should do the update.
  static func installedWithHomebrew(_ app: URL) -> Bool {
    app.path.hasPrefix("/Applications/") && caskrooms.contains { FileManager.default.fileExists(atPath: $0) }
  }

  /// The first word of a .sha256 file, as shasum writes it.
  static func checksum(fromFile text: String) -> String? {
    guard let first = text.split(whereSeparator: \.isWhitespace).first else { return nil }
    let hex = first.lowercased()
    return hex.count == 64 && hex.allSatisfy(\.isHexDigit) ? hex : nil
  }

  static func sha256(_ file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// The TeamIdentifier codesign prints, or nil for an ad hoc or unsigned app.
  static func teamID(fromCodesign output: String) -> String? {
    for line in output.split(separator: "\n") where line.hasPrefix("TeamIdentifier=") {
      let id = String(line.dropFirst("TeamIdentifier=".count)).trimmed
      return id.isEmpty || id == "not set" ? nil : id
    }
    return nil
  }

  static func teamID(of app: URL) -> String? {
    teamID(fromCodesign: Shell.run("/usr/bin/codesign", ["-dv", app.path]).output)
  }

  /// Downloads the release's DMG and checksum, then installs it.
  static func update(to release: Updates.Release, app: URL, status: (String) -> Void) async throws {
    if installedWithHomebrew(app) { throw Failure.homebrew }
    guard teamID(of: app) != nil else { throw Failure.unsigned }
    guard let dmgURL = release.dmg, let sumURL = release.checksum else { throw Failure.noDownload }
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("removemacai-update-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: work) }

    status(String(localized: "Downloading RemoveMacAI \(release.version)…"))
    let dmg = work.appendingPathComponent(dmgURL.lastPathComponent)
    let (downloaded, response) = try await URLSession.shared.download(from: dmgURL)
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw Updates.UpdateError.status(http.statusCode) }
    try FileManager.default.moveItem(at: downloaded, to: dmg)

    let (data, _) = try await URLSession.shared.data(from: sumURL)
    guard let expected = checksum(fromFile: String(decoding: data, as: UTF8.self)), try sha256(dmg) == expected else {
      throw Failure.checksum
    }
    status(String(localized: "Checking and installing…"))
    try install(dmg: dmg, over: app, expectedVersion: release.version)
  }

  /// Opens the DMG, checks the app inside and puts it in place of `app`.
  static func install(dmg: URL, over app: URL, expectedVersion: String?) throws {
    let mount = FileManager.default.temporaryDirectory.appendingPathComponent("removemacai-mount-\(UUID().uuidString)")
    let attach = Shell.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
    guard attach.ok else { throw Failure.mount(attach.output.trimmed) }
    defer {
      Shell.run("/usr/bin/hdiutil", ["detach", "-force", mount.path])
      try? FileManager.default.removeItem(at: mount)
    }
    let new = mount.appendingPathComponent("RemoveMacAI.app")
    guard FileManager.default.fileExists(atPath: new.path) else { throw Failure.notInside }
    try check(new, against: app, expectedVersion: expectedVersion)
    try replace(app, with: new)
  }

  /// The new app must pass codesign and Gatekeeper, come from the same team
  /// and carry the same bundle identifier.
  static func check(_ new: URL, against app: URL, expectedVersion: String?) throws {
    let verify = Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path])
    guard verify.ok else { throw Failure.badSignature(verify.output.trimmed) }
    let gatekeeper = Shell.run("/usr/sbin/spctl", ["--assess", "--type", "execute", new.path])
    guard gatekeeper.ok else { throw Failure.badSignature(gatekeeper.output.trimmed) }
    guard let current = teamID(of: app) else { throw Failure.unsigned }
    let team = teamID(of: new)
    guard let team, team == current else { throw Failure.wrongApp(team ?? "no team") }
    let newID = Bundle(url: new)?.bundleIdentifier
    guard let newID, newID == Bundle(url: app)?.bundleIdentifier else { throw Failure.wrongApp(newID ?? "no bundle id") }
    if let expectedVersion {
      let v = Bundle(url: new)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
      guard v == expectedVersion else { throw Failure.wrongVersion(v) }
    }
  }

  /// Copies the new app next to the old one, moves the old one to the Trash
  /// and puts the new one in its place. A folder the person can't write to
  /// asks for a password.
  static func replace(_ app: URL, with new: URL) throws {
    let folder = app.deletingLastPathComponent()
    let staged = folder.appendingPathComponent(".\(app.deletingPathExtension().lastPathComponent)-update-\(UUID().uuidString).app")
    if FileManager.default.isWritableFile(atPath: folder.path) && FileManager.default.isWritableFile(atPath: app.path) {
      let copy = Shell.run("/usr/bin/ditto", [new.path, staged.path])
      guard copy.ok else { throw Failure.replace(copy.output.trimmed) }
      do {
        try FileManager.default.trashItem(at: app, resultingItemURL: nil)
      } catch {
        try? FileManager.default.removeItem(at: staged)
        throw Failure.replace(error.localizedDescription)
      }
      do {
        try FileManager.default.moveItem(at: staged, to: app)
      } catch {
        throw Failure.replace(error.localizedDescription + " " + String(localized: "The new app is at \(staged.path) and the old one is in the Trash."))
      }
      return
    }
    let commands = [
      "/usr/bin/ditto \(Shell.quote(new.path)) \(Shell.quote(staged.path))",
    ] + Storage.trashMoves([app.path], to: Storage.home + "/.Trash") + [
      "/bin/mv \(Shell.quote(staged.path)) \(Shell.quote(app.path))",
    ]
    let run = Shell.admin([commands.joined(separator: " && ")], prompt: String(localized: "RemoveMacAI needs your password to replace itself with the new version."))
    guard run.ok else { throw Failure.replace(Shell.adminError(run)) }
  }

  /// Opens the app again once this process has quit.
  static func relaunch(_ app: URL) {
    let pid = ProcessInfo.processInfo.processIdentifier
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \(Shell.quote(app.path))"]
    try? process.run()
  }
}

extension SelfUpdate {
  /// removemacai update [--yes] [--dmg <file>] [--app <path>]
  static func command(yes: Bool, dmg: String?, appPath: String?) async -> Bool {
    Commands.header()
    guard let app = appPath.map({ URL(fileURLWithPath: $0) }) ?? runningApp() else { Term.fail(Failure.notAnApp.localizedDescription) }
    if let dmg {
      do {
        try install(dmg: URL(fileURLWithPath: dmg), over: app, expectedVersion: nil)
        print(Term.green("✓") + " Installed \(dmg) over \(app.path). The old app is in the Trash.")
        return true
      } catch {
        Term.fail(error.localizedDescription)
      }
    }
    switch await Updates.latest() {
    case .failure(let error):
      Term.fail(String(localized: "RemoveMacAI couldn't check for updates.") + " " + error.localizedDescription)
    case .success(let release):
      guard Updates.isNewer(release.version, than: version) else {
        print("RemoveMacAI is up to date (\(version)).")
        return true
      }
      print("RemoveMacAI \(release.version) is available. You have \(version).")
      if !yes {
        guard isatty(STDIN_FILENO) == 1 else { Term.fail("run it in a terminal, or add --yes") }
        guard Term.ask("Download and install it?") else { return true }
      }
      do {
        try await update(to: release, app: app) { print(Term.dim($0)) }
        print(Term.green("✓") + " Updated to \(release.version). The old app is in the Trash.")
        return true
      } catch {
        Term.fail(error.localizedDescription)
      }
    }
  }
}
