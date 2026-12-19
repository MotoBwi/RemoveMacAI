import Foundation

/// Portable JSON snapshot of a user's RemoveMacAI choices.
struct SetupConfig: Codable, Equatable {
  static let currentSchema = 1

  var schemaVersion: Int = currentSchema
  var removeMacAIVersion: String
  var aiOff: Bool
  var aiKept: [String]
  var tweaks: [String]
  var disabledBackgroundItems: [String]
}

/// Exports and imports a user's RemoveMacAI setup (Apple Intelligence state,
/// tweaks, and disabled third-party background items) as JSON.
enum SetupBackup {
  static func capture(
    snapshot: Snapshot = Snapshot(),
    background: [BackgroundItem] = BackgroundItems.scan(),
    disabledLabels: (user: Set<String>, system: Set<String>) = BackgroundItems.disabledLabels()
  ) -> SetupConfig {
    let aiOff = snapshot.profile.on && snapshot.profile.ai
    let aiKept = aiOff ? snapshot.profile.kept.sorted() : []
    let tweaks = snapshot.appliedTweaks.sorted()
    let disabledItems = background
      .filter { BackgroundItems.isDisabled($0, disabledLabels) }
      .map(\.label)
      .sorted()
    return SetupConfig(
      removeMacAIVersion: version,
      aiOff: aiOff,
      aiKept: aiKept,
      tweaks: tweaks,
      disabledBackgroundItems: Array(Set(disabledItems)).sorted())
  }

  static func encode(_ config: SetupConfig) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(config)
  }

  static func decode(_ data: Data) throws -> SetupConfig {
    let config = try JSONDecoder().decode(SetupConfig.self, from: data)
    guard config.schemaVersion == SetupConfig.currentSchema else {
      throw Failure("unsupported setup schema version \(config.schemaVersion)")
    }
    return config
  }

  /// Resolves a SetupConfig into valid tweak IDs, kept AI features, and warnings for unknown names.
  static func resolve(_ config: SetupConfig) -> (tweaks: Set<String>, ai: Set<String>?, warnings: [String]) {
    var warnings: [String] = []
    var validTweaks = Set<String>()
    for id in config.tweaks {
      if Tweaks.tweak(id) != nil {
        validTweaks.insert(id)
      } else {
        warnings.append("Unknown tweak \"\(id)\" skipped.")
      }
    }
    var aiTarget: Set<String>?
    if config.aiOff {
      var validKept = Set<String>()
      let available = Set(Catalog.availableFeatures.map(\.id))
      for id in config.aiKept {
        if available.contains(id) {
          validKept.insert(id)
        } else {
          warnings.append("Unknown Apple Intelligence feature \"\(id)\" skipped.")
        }
      }
      aiTarget = validKept
    }
    return (validTweaks, aiTarget, warnings)
  }

  /// removemacai export-setup <file.json>
  static func exportCommand(path: String) -> Bool {
    let config = capture()
    do {
      let data = try encode(config)
      try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    } catch {
      Term.fail("could not write \(path): \(error)")
    }
    print(Term.green("✓") + " Wrote \(path)")
    print(Term.dim("  Apple Intelligence: \(config.aiOff ? (config.aiKept.isEmpty ? "off" : "off except \(config.aiKept.joined(separator: ", "))") : "unchanged")"))
    print(Term.dim("  Tweaks: \(config.tweaks.count)"))
    print(Term.dim("  Disabled background items: \(config.disabledBackgroundItems.count)"))
    return true
  }

  /// removemacai import-setup <file.json> [--dry-run] [--yes]
  static func importCommand(path: String, dryRun: Bool, yes: Bool) -> Bool {
    let data: Data
    do {
      data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
      Term.fail("could not read \(path): \(error)")
    }
    let config: SetupConfig
    do {
      config = try decode(data)
    } catch {
      Term.fail("could not parse \(path): \(error)")
    }

    let resolved = resolve(config)
    for warning in resolved.warnings {
      print(Term.yellow("!") + " " + warning)
    }

    let snapshot = Snapshot()
    let currentAI: Set<String>? = snapshot.profile.on && snapshot.profile.ai ? snapshot.profile.kept : nil
    let plan = Plan.make(
      wanted: snapshot.appliedTweaks.union(resolved.tweaks),
      ai: resolved.ai ?? currentAI,
      snapshot: snapshot)

    let allBackground = BackgroundItems.scan()
    let labels = BackgroundItems.disabledLabels()
    let targetLabels = Set(config.disabledBackgroundItems)
    let toDisable = allBackground.filter { targetLabels.contains($0.label) && !BackgroundItems.isDisabled($0, labels) }

    var ok = true
    if !plan.isEmpty {
      ok = TweakCommands.run(plan, dryRun: dryRun, yes: yes, verb: "Import")
    } else if toDisable.isEmpty {
      Commands.header()
      print(Term.green("Nothing to change.") + " This Mac already matches \(path).")
      return true
    }

    if !toDisable.isEmpty {
      if plan.isEmpty { Commands.header() }
      print(Term.bold("Background items to disable"))
      for item in toDisable {
        print("  " + Term.yellow("-") + " " + item.label)
      }
      print()
      if dryRun {
        print(Term.bold("Dry run, background items unchanged."))
        return ok
      }
      if !yes {
        guard isatty(STDIN_FILENO) == 1 else { Term.fail("run it in a terminal, or add --yes") }
        guard Term.ask("Disable these \(toDisable.count) background items?") else {
          print("Background items unchanged.")
          return ok
        }
      }
      let problems = BackgroundItems.set(toDisable, disabled: true)
      for p in problems { print(Term.yellow("!") + " " + p) }
      if problems.isEmpty {
        print(Term.green("✓") + " Disabled \(toDisable.count) background item(s).")
      } else {
        ok = false
      }
    }
    return ok
  }
}
