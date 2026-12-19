import Foundation

/// One read-only check reported by `removemacai doctor`.
struct DoctorCheck: Codable, Equatable {
  enum Status: String, Codable {
    case ok, warn, info
  }

  let id: String
  let title: String
  let status: Status
  let detail: String
  let fix: String?
}

/// Read-only health check for a Mac. Changes nothing and makes no network requests.
enum Doctor {
  struct Report: Codable, Equatable {
    let version: String
    let osVersion: String
    let checks: [DoctorCheck]

    var warnings: Int { checks.filter { $0.status == .warn }.count }
  }

  static func run() -> Report {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let patch = os.patchVersion > 0 ? ".\(os.patchVersion)" : ""
    let osVersion = "\(os.majorVersion).\(os.minorVersion)\(patch)"
    let snapshot = Snapshot()
    let journalEntries = readJournalEntries()
    let journaledIDs = Set(journalEntries.values.map(\.tweak))

    var checks: [DoctorCheck] = []
    checks.append(checkAppleIntelligence(profile: snapshot.profile))
    checks.append(checkUpdateDrift(journaled: journaledIDs, state: snapshot.state))
    if let kg = checkKnowledgeGraph(journaled: journalEntries[KnowledgeGraph.key] != nil) {
      checks.append(kg)
    }
    checks.append(checkLeftoverPermissions())
    checks.append(checkLeftoverBackgroundItems())
    checks.append(checkJournal())
    return Report(version: version, osVersion: osVersion, checks: checks)
  }

  static func checkAppleIntelligence(profile: Profile.Installed) -> DoctorCheck {
    if profile.retries {
      let keep = profile.kept.isEmpty ? "" : " --keep " + profile.kept.sorted().joined(separator: ",")
      return DoctorCheck(
        id: "apple-intelligence",
        title: "Apple Intelligence profile",
        status: .warn,
        detail: "Profile uses the old download block that can stall macOS updates.",
        fix: "removemacai off\(keep)")
    }
    if profile.stale {
      let keep = profile.kept.isEmpty ? "" : " --keep " + profile.kept.sorted().joined(separator: ",")
      return DoctorCheck(
        id: "apple-intelligence",
        title: "Apple Intelligence profile",
        status: .warn,
        detail: "Profile was created on an older macOS and misses newer features.",
        fix: "removemacai off\(keep)")
    }
    if profile.on && profile.ai {
      let leftoverSets = Catalog.setsToRemove(keeping: profile.kept)
      if Models.available(), let bytes = Models.total(leftoverSets), bytes > 0 {
        return DoctorCheck(
          id: "apple-intelligence",
          title: "Apple Intelligence",
          status: .warn,
          detail: "Off by profile, but \(Term.size(bytes)) of removed models remain on disk.",
          fix: "removemacai off" + (profile.kept.isEmpty ? "" : " --keep " + profile.kept.sorted().joined(separator: ",")))
      }
      let keptText = profile.kept.isEmpty ? "all features off" : "keeping \(profile.kept.count) feature(s)"
      return DoctorCheck(
        id: "apple-intelligence",
        title: "Apple Intelligence",
        status: .ok,
        detail: "Off by profile (\(keptText)).",
        fix: nil)
    }
    return DoctorCheck(
      id: "apple-intelligence",
      title: "Apple Intelligence",
      status: .info,
      detail: "Currently on.",
      fix: "removemacai off")
  }

  static func checkUpdateDrift(journaled: Set<String>, state: (Tweak) -> TweakState) -> DoctorCheck {
    let drifted = Pro.drifted(journaled: journaled, state: state)
    if drifted.isEmpty {
      return DoctorCheck(
        id: "update-drift",
        title: "Per-user settings",
        status: .ok,
        detail: "All recorded settings are still applied.",
        fix: nil)
    }
    let ids = drifted.map(\.id).joined(separator: " ")
    return DoctorCheck(
      id: "update-drift",
      title: "Per-user settings",
      status: .warn,
      detail: "\(drifted.count) recorded setting(s) are no longer applied: \(ids).",
      fix: "removemacai apply \(ids)")
  }

  static func checkKnowledgeGraph(journaled: Bool) -> DoctorCheck? {
    guard Tweaks.tweak(KnowledgeGraph.key)?.supported == true else { return nil }
    let access = KnowledgeGraph.access()
    guard access != .missing else { return nil }
    if access == .denied {
      return DoctorCheck(
        id: "knowledge-graph",
        title: "Personal knowledge graph",
        status: .info,
        detail: "Needs Full Disk Access to inspect.",
        fix: nil)
    }
    if KnowledgeGraph.state(journaled: journaled) == .applied {
      return DoctorCheck(
        id: "knowledge-graph",
        title: "Personal knowledge graph",
        status: .ok,
        detail: "Stopped and empty.",
        fix: nil)
    }
    if let scan = KnowledgeGraph.scan(), !scan.isEmpty {
      return DoctorCheck(
        id: "knowledge-graph",
        title: "Personal knowledge graph",
        status: .warn,
        detail: "\(scan.people) people, \(scan.interactions) interactions, \(scan.facts) facts recorded.",
        fix: "removemacai apply knowledge-graph")
    }
    return DoctorCheck(
      id: "knowledge-graph",
      title: "Personal knowledge graph",
      status: .ok,
      detail: "Empty for now.",
      fix: nil)
  }

  static func checkLeftoverPermissions() -> DoctorCheck {
    let report = Permissions.report()
    let gone = Permissions.leftovers(in: report)
    if !gone.isEmpty {
      return DoctorCheck(
        id: "leftover-permissions",
        title: "App permissions",
        status: .warn,
        detail: "\(gone.count) permission(s) left behind by apps that are gone.",
        fix: "removemacai permissions --clean-up")
    }
    if !report.complete {
      return DoctorCheck(
        id: "leftover-permissions",
        title: "App permissions",
        status: .info,
        detail: "Some TCC databases need Full Disk Access to inspect.",
        fix: nil)
    }
    return DoctorCheck(
      id: "leftover-permissions",
      title: "App permissions",
      status: .ok,
      detail: "No leftover permissions from uninstalled apps.",
      fix: nil)
  }

  static func checkLeftoverBackgroundItems() -> DoctorCheck {
    let leftovers = BackgroundItems.scan().filter(\.isLeftover)
    if leftovers.isEmpty {
      return DoctorCheck(
        id: "leftover-background-items",
        title: "Background items",
        status: .ok,
        detail: "No leftover background items found.",
        fix: nil)
    }
    return DoctorCheck(
      id: "leftover-background-items",
      title: "Background items",
      status: .warn,
      detail: "\(leftovers.count) leftover background item(s) point to missing files.",
      fix: "removemacai background")
  }

  static func checkJournal(url: URL = Engine.journalURL) -> DoctorCheck {
    guard FileManager.default.fileExists(atPath: url.path) else {
      return DoctorCheck(
        id: "journal",
        title: "Undo journal",
        status: .ok,
        detail: "No local changes recorded yet.",
        fix: nil)
    }
    guard let data = try? Data(contentsOf: url) else {
      return DoctorCheck(
        id: "journal",
        title: "Undo journal",
        status: .warn,
        detail: "Journal exists at \(url.path) but cannot be read.",
        fix: nil)
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let journal = try? decoder.decode(Engine.Journal.self, from: data) else {
      return DoctorCheck(
        id: "journal",
        title: "Undo journal",
        status: .warn,
        detail: "Journal at \(url.path) is corrupted and cannot be parsed.",
        fix: nil)
    }
    return DoctorCheck(
      id: "journal",
      title: "Undo journal",
      status: .ok,
      detail: "Readable (\(journal.entries.count) recorded entries).",
      fix: nil)
  }

  private static func readJournalEntries(url: URL = Engine.journalURL) -> [String: Engine.Journal.Entry] {
    guard let data = try? Data(contentsOf: url) else { return [:] }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return (try? decoder.decode(Engine.Journal.self, from: data))?.entries ?? [:]
  }
}

extension Doctor {
  /// removemacai doctor [--json]
  static func command(json: Bool) -> Bool {
    let report = run()
    if json {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      if let data = try? encoder.encode(report) {
        print(String(decoding: data, as: UTF8.self))
      }
      return true
    }
    Commands.header()
    for check in report.checks {
      let icon: String
      switch check.status {
      case .ok: icon = Term.green("✓")
      case .warn: icon = Term.yellow("!")
      case .info: icon = Term.dim("·")
      }
      print("\(icon) " + Term.pad(check.title, 28) + check.detail)
      if let fix = check.fix {
        print("  " + Term.pad("", 28) + Term.dim("Fix: \(fix)"))
      }
    }
    print()
    if report.warnings == 0 {
      print(Term.green("No issues found."))
    } else {
      print(Term.yellow("\(report.warnings) issue(s) found."))
    }
    return true
  }
}
