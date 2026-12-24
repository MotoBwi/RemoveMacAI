import AppKit
import Observation
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
  case system, light, dark

  var id: String { rawValue }

  var title: String {
    switch self {
    case .system: return "System"
    case .light: return "Light"
    case .dark: return "Dark"
    }
  }

  var symbol: String {
    switch self {
    case .system: return "circle.lefthalf.filled"
    case .light: return "sun.max.fill"
    case .dark: return "moon.fill"
    }
  }

  @MainActor
  func apply() {
    guard let app = NSApp else { return }
    switch self {
    case .system: app.appearance = nil
    case .light: app.appearance = NSAppearance(named: .aqua)
    case .dark: app.appearance = NSAppearance(named: .darkAqua)
    }
  }
}

enum Page: Hashable {
  case overview, intelligence, group(TweakGroup), background, permissions, battery, storage, largeFiles, duplicates, ghostFiles, uninstall, changes, pro

  var title: String {
    switch self {
    case .overview: return "Overview"
    case .intelligence: return "Apple Intelligence"
    case .group(let g): return g.title
    case .background: return "Background Items"
    case .permissions: return "App Permissions"
    case .battery: return "Battery Limit"
    case .storage: return "Storage"
    case .largeFiles: return "Large Files"
    case .duplicates: return "Duplicates"
    case .ghostFiles: return "Ghost Files"
    case .uninstall: return "Uninstall Apps"
    case .changes: return "Undo"
    case .pro: return "RemoveMacAI Pro"
    }
  }

  var symbol: String {
    switch self {
    case .overview: return "gauge.with.dots.needle.33percent"
    case .intelligence: return "apple.intelligence"
    case .group(let g): return g.symbol
    case .background: return "gearshape.2"
    case .permissions: return "hand.raised"
    case .battery: return "battery.100.bolt"
    case .storage: return "internaldrive"
    case .largeFiles: return "doc.badge.ellipsis"
    case .duplicates: return "doc.on.doc"
    case .ghostFiles: return "questionmark.folder"
    case .uninstall: return "trash"
    case .changes: return "arrow.uturn.backward"
    case .pro: return "star.circle"
    }
  }
}

/// What the app is doing after Apply.
enum RunState: Equatable {
  case working(String)
  case approveProfile(remove: Bool)
  case finished(problems: [String], freed: Int64?)
}

@MainActor @Observable
final class AppModel {
  var page: Page? = .overview

  // What the Mac looks like now.
  var snapshot = Snapshot()
  var featureStates: [String: FeatureState] = [:]
  var modelBytes: [String: Int64] = [:]
  var modelsAvailable = true
  var loadingModels = true
  var journal = Engine.loadJournal()

  // What the person wants.
  var wanted: Set<String> = []
  /// Tweaks the person switched, so a partly applied one is only undone on request.
  var touched: Set<String> = []
  var aiOff = false
  var aiKept: Set<String> = []

  var background: [BackgroundItem] = []
  var backgroundOff: Set<String> = []
  var backgroundBusy = false

  var storage: [StorageItem] = []
  var storageChosen: Set<String> = []
  var scanning = false
  var scanned = false
  var cleaning = false
  var cleanMessage: String?
  var cleanProtected = false
  /// A clean-up that got space back with no problems, so the page can mention sponsoring.
  var cleanThanks = false

  var reviewing = false
  var run: RunState?
  private var cancelWait = false

  var showingWelcome = false
  var welcomePage = 0
  static let welcomeSeenKey = "WelcomeSeen"

  /// Everything past Apple Intelligence stays out of the way until it's asked for.
  var showMoreTools = false
  static let moreToolsKey = "ShowMoreTools"
  static let appearanceKey = "AppAppearance"

  var appearance: AppAppearance = AppAppearance(
    rawValue: UserDefaults.standard.string(forKey: AppModel.appearanceKey) ?? "system"
  ) ?? .system {
    didSet {
      UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
      appearance.apply()
    }
  }

  static weak var shared: AppModel?

  var updateReset: [Tweak] = []

  init() {
    reload(resetChoices: true)
    AppModel.shared = self
    if !UserDefaults.standard.bool(forKey: Self.welcomeSeenKey) { showingWelcome = true }
    showMoreTools = UserDefaults.standard.object(forKey: Self.moreToolsKey) as? Bool
      ?? (!journal.entries.isEmpty || !snapshot.profile.tweaks.isEmpty)
    appearance.apply()
  }

  func setMoreTools(_ on: Bool) {
    showMoreTools = on
    UserDefaults.standard.set(on, forKey: Self.moreToolsKey)
    if !on, let page, page != .overview, page != .intelligence, page != .changes, page != .pro { self.page = .overview }
  }

  var weeklyUpdates = Updates.weekly {
    didSet { Updates.setWeekly(weeklyUpdates) }
  }

  func openWelcome() {
    welcomePage = 0
    showingWelcome = true
  }

  func closeWelcome() {
    showingWelcome = false
    UserDefaults.standard.set(true, forKey: Self.welcomeSeenKey)
  }

  // MARK: reading

  var currentAI: Set<String>? { snapshot.profile.on && snapshot.profile.ai ? snapshot.profile.kept : nil }
  var targetAI: Set<String>? { aiOff ? aiKept : nil }

  /// Each tweak's state, read once per reload; the views ask for it on every redraw.
  var states: [String: TweakState] = [:]

  func reload(resetChoices: Bool) {
    journal = Engine.loadJournal()
    snapshot = Snapshot(knowledgeGraph: states[KnowledgeGraph.key] ?? .notApplied)
    states = Dictionary(uniqueKeysWithValues: Tweaks.all.map { ($0.id, snapshot.state($0)) })
    if resetChoices {
      wanted = Set(states.filter { $0.value == .applied }.map(\.key))
      touched = []
      aiOff = currentAI != nil
      aiKept = snapshot.profile.ai ? snapshot.profile.kept : []
    }
    loadBackground()
    loadModels()
    loadKnowledgeGraph()
  }

  private var graphReads = 0

  func loadKnowledgeGraph() {
    guard let tweak = Tweaks.tweak(KnowledgeGraph.key), tweak.supported else { return }
    let journaled = journal.entries[KnowledgeGraph.key] != nil
    graphReads += 1
    let read = graphReads
    Task {
      let state = await Task.detached { KnowledgeGraph.state(journaled: journaled) }.value
      guard read == graphReads else { return }
      snapshot.knowledgeGraph = state
      states[tweak.id] = state
      if !touched.contains(tweak.id) {
        if state == .applied { wanted.insert(tweak.id) } else { wanted.remove(tweak.id) }
      }
    }
  }

  func loadModels() {
    loadingModels = true
    Task.detached(priority: .userInitiated) {
      let available = Models.available()
      var bytes: [String: Int64] = [:]
      if available {
        for set in Catalog.availableModelSets { if let b = Models.bytes(set.name) { bytes[set.name] = b } }
      }
      let states = Dictionary(uniqueKeysWithValues: Catalog.availableFeatures.map { ($0.id, Settings.state($0)) })
      let sizes = bytes
      await MainActor.run {
        self.modelsAvailable = available
        self.modelBytes = sizes
        self.featureStates = states
        self.loadingModels = false
      }
    }
  }

  var modelTotal: Int64 { modelBytes.values.reduce(0, +) }

  /// Models on disk that no kept feature needs, so they can go.
  var leftoverBytes: Int64 {
    guard let kept = currentAI else { return 0 }
    return Catalog.setsToRemove(keeping: kept).reduce(0) { $0 + (modelBytes[$1] ?? 0) }
  }

  /// The size of these sets, or nil unless every one of them has a reading.
  func modelBytes(_ sets: [String]) -> Int64? { Models.total(sets, read: { self.modelBytes[$0] }) }

  func loadBackground() {
    Task.detached(priority: .userInitiated) {
      let items = BackgroundItems.scan()
      let labels = BackgroundItems.disabledLabels()
      let off = Set(items.filter { BackgroundItems.isDisabled($0, labels) }.map(\.id))
      await MainActor.run {
        self.background = items
        self.backgroundOff = off
      }
    }
  }

  func state(_ tweak: Tweak) -> TweakState { states[tweak.id] ?? snapshot.state(tweak) }

  func isOn(_ tweak: Tweak) -> Bool { wanted.contains(tweak.id) }

  func toggle(_ tweak: Tweak, _ on: Bool) {
    guard wanted.contains(tweak.id) != on else { return }
    touched.insert(tweak.id)
    if on { wanted.insert(tweak.id) } else { wanted.remove(tweak.id) }
  }

  /// Drops any choice made for the tweak, so it stays as it is on the Mac.
  func leave(_ tweak: Tweak) {
    wanted.remove(tweak.id)
    touched.remove(tweak.id)
  }

  /// Whether leaving the tweak unwanted undoes it.
  func undoes(_ tweak: Tweak) -> Bool {
    let s = state(tweak)
    guard !wanted.contains(tweak.id), s != .notApplied, s != .managed, s != .unsupported else { return false }
    return s != .partial || touched.contains(tweak.id)
  }

  func choose(_ preset: Preset) {
    wanted.formUnion(Tweaks.preset(preset).map(\.id))
    aiOff = true
  }

  func chooseAppleIntelligence() {
    aiOff = true
    aiKept = []
  }

  var appliedCount: Int { states.values.filter { $0 == .applied }.count }
  /// Changes when the knowledge graph views should count again.
  var graphRefresh: [String] { [String(appliedCount), String(describing: states[KnowledgeGraph.key]), String(run == nil)] }
  var availableCount: Int { Tweaks.all.filter { let s = state($0); return s != .unsupported && s != .managed }.count }

  /// Tweaks whose wanted state differs from the Mac.
  var pendingTweaks: [(tweak: Tweak, apply: Bool)] {
    Tweaks.all.compactMap { t in
      let s = state(t)
      guard s != .managed && s != .unsupported else { return nil }
      if wanted.contains(t.id) && s != .applied { return (t, true) }
      if undoes(t) { return (t, false) }
      return nil
    }
  }

  var aiPending: Bool { targetAI != currentAI }
  var pendingCount: Int { pendingTweaks.count + (aiPending ? 1 : 0) }

  func pending(in group: TweakGroup) -> Int { pendingTweaks.filter { $0.tweak.group == group }.count }

  /// Switches on in a group, out of the ones that can change, for the sidebar.
  func switchedOn(in group: TweakGroup) -> (on: Int, total: Int) {
    let tweaks = Tweaks.all.filter { $0.group == group && state($0) != .unsupported && state($0) != .managed }
    return (tweaks.filter { wanted.contains($0.id) }.count, tweaks.count)
  }

  func checkUpdateReset() { updateReset = Pro.resetByUpdate(state: state) }

  func putBackUpdateReset() {
    updateReset.forEach { toggle($0, true) }
    updateReset = []
    DispatchQueue.main.async { self.reviewing = true }
  }

  func discard() { reload(resetChoices: true) }

  func installNewProfile() {
    if pendingCount == 0 { apply() } else { reviewing = true }
  }

  func plan() -> Plan { Plan.make(wanted: wanted, ai: targetAI, undo: touched, snapshot: snapshot) }

  // MARK: applying

  func apply() {
    let plan = plan()
    reviewing = false
    run = .working("Changing settings")
    cancelWait = false
    Task.detached(priority: .userInitiated) {
      var problems = Engine.runLocal(plan)
      var freed: Int64? = nil
      if let target = plan.profile {
        await MainActor.run { self.run = .approveProfile(remove: target.isEmpty) }
        if !target.isEmpty {
          do { try Profile.present(target) } catch { problems.append(String(localized: "Could not write the profile: \(String(describing: error))")) }
          try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        await MainActor.run { Commands.openProfileSettings() }
        let approved = await self.waitFor { target.isEmpty ? !Profile.installed().on : Profile.matches(target) }
        if !approved {
          problems.append(
            target.isEmpty
              ? String(localized: "The profile is still installed. Remove RemoveMacAI in System Settings > General > Device Management.")
              : String(localized: "The profile wasn't approved, so the locked settings and Apple Intelligence didn't change."))
        }
      }
      // Models only go once the profile blocks their download.
      if !plan.models.isEmpty && Profile.installed().ai {
        await MainActor.run { self.run = .working("Deleting Apple Intelligence models") }
        let result = Self.deleteModels(plan.models)
        problems += result.problems
        freed = result.freed
      }
      let outcome = RunState.finished(problems: problems, freed: freed)
      await MainActor.run {
        self.run = outcome
        self.reload(resetChoices: true)
      }
    }
  }

  nonisolated static func deleteModels(_ sets: [String]) -> (problems: [String], freed: Int64?) {
    guard Models.available() else { return ([String(localized: "Apple's asset service didn't answer, so the models stay for now.")], nil) }
    var problems: [String] = []
    var removing = sets
    do {
      let split = try Models.matching(sets)
      removing = split.matched
      problems += split.skipped.map { String(localized: "\(L(Catalog.modelSet($0.0)?.title ?? $0.0)) stayed: \(L($0.1))") }
    } catch { return (["\(error)"], nil) }
    let before = Models.total(removing)
    do {
      let result = try Commands.removeModels(removing, before: before)
      problems += result.failures.map { "\(L(Catalog.modelSet($0.0)?.title ?? $0.0)): \(L($0.1))" }
      if !result.verified { problems.append(String(localized: "Removal couldn't be confirmed yet. Check again in a minute.")) }
      return (problems, result.deletedBytes)
    } catch {
      return (problems + ["\(error)"], nil)
    }
  }

  /// Polls until the condition holds, Cancel is pressed, or ten minutes pass.
  nonisolated func waitFor(_ condition: @escaping () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(600)
    while Date() < deadline {
      if condition() { return true }
      if await MainActor.run(body: { self.cancelWait }) { return false }
      try? await Task.sleep(nanoseconds: 700_000_000)
    }
    return false
  }

  func cancel() { cancelWait = true }

  /// Deletes models left on disk while Apple Intelligence is already off.
  func deleteLeftoverModels() {
    guard let kept = currentAI else { return }
    run = .working("Deleting Apple Intelligence models")
    Task.detached(priority: .userInitiated) {
      let sets = Catalog.setsToRemove(keeping: kept).filter { Models.present($0) }
      let result = Self.deleteModels(sets)
      let outcome = RunState.finished(problems: result.problems, freed: result.freed)
      await MainActor.run {
        self.run = outcome
        self.reload(resetChoices: false)
      }
    }
  }

  func dismissRun() { run = nil }

  // MARK: undo

  var undoingID: String?

  func undoItem(_ id: String) {
    guard undoingID == nil else { return }
    undoingID = id
    Task.detached(priority: .userInitiated) {
      let problems = Engine.revertItem(id)
      await MainActor.run {
        self.undoingID = nil
        self.reload(resetChoices: true)
        if !problems.isEmpty { self.run = .finished(problems: problems, freed: nil) }
      }
    }
  }

  func undoEverything() {
    run = .working("Undoing changes")
    cancelWait = false
    Task.detached(priority: .userInitiated) {
      var problems = Engine.revertAll()
      if Profile.installed().on {
        await MainActor.run {
          self.run = .approveProfile(remove: true)
          Commands.openProfileSettings()
        }
        if !(await self.waitFor { !Profile.installed().on }) {
          problems.append(String(localized: "The profile is still installed. Remove RemoveMacAI in System Settings > General > Device Management."))
        }
      }
      let outcome = RunState.finished(problems: problems, freed: nil)
      await MainActor.run {
        self.run = outcome
        self.reload(resetChoices: true)
      }
    }
  }

  // MARK: background items

  func trashBackground(_ item: BackgroundItem) {
    backgroundBusy = true
    Task.detached(priority: .userInitiated) {
      let problems = BackgroundItems.trash([item])
      await MainActor.run {
        self.backgroundBusy = false
        self.loadBackground()
        self.journal = Engine.loadJournal()
        if !problems.isEmpty { self.run = .finished(problems: problems, freed: nil) }
      }
    }
  }

  func setBackground(_ item: BackgroundItem, off: Bool) {
    backgroundBusy = true
    Task.detached(priority: .userInitiated) {
      let problems = BackgroundItems.set([item], disabled: off)
      await MainActor.run {
        self.backgroundBusy = false
        self.loadBackground()
        self.journal = Engine.loadJournal()
        if !problems.isEmpty { self.run = .finished(problems: problems, freed: nil) }
      }
    }
  }

  // MARK: storage

  func scan() {
    scanning = true
    cleanMessage = nil
    cleanProtected = false
    cleanThanks = false
    Task.detached(priority: .userInitiated) {
      let items = Storage.scan()
      await MainActor.run {
        self.storage = items
        self.storageChosen = Set(items.filter { ["derived-data", "installers", "ios-firmware", "simulators"].contains($0.id) }.map(\.id))
        self.scanning = false
        self.scanned = true
      }
    }
  }

  var chosenBytes: Int64 { storage.filter { storageChosen.contains($0.id) }.reduce(0) { $0 + $1.bytes } }

  func clean() {
    let chosen = storage.filter { storageChosen.contains($0.id) }
    cleaning = true
    Task.detached(priority: .userInitiated) {
      let result = Storage.clean(chosen)
      let items = Storage.scan()
      let trashedIDs = chosen.filter { !$0.permanent }.map(\.id)
      let trashedTotal = chosen.filter { !$0.permanent }.reduce(Int64(0)) { $0 + $1.bytes }
      let left = items.filter { trashedIDs.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
      var parts: [String] = []
      if !trashedIDs.isEmpty { parts.append(String(localized: "Moved \(UISize.of(max(0, trashedTotal - left))) to the Trash. Empty the Trash to free the space.")) }
      let permanent = chosen.filter(\.permanent)
      if !permanent.isEmpty && result.problems.isEmpty {
        parts.append(String(localized: "Deleted \(permanent.map { L($0.title) }.joined(separator: L(" and ")))."))
      }
      var message = parts.joined(separator: " ")
      if result.protected > 0 {
        message += " " + (result.protected == 1
          ? String(localized: "1 item macOS protects stayed where it was.")
          : String(localized: "\(result.protected) items macOS protects stayed where they were."))
      }
      if !result.problems.isEmpty { message += "\n" + result.problems.joined(separator: "\n") }
      let finalMessage = message
      let thanks = result.problems.isEmpty && (trashedTotal - left > 0 || !permanent.isEmpty)
      await MainActor.run {
        self.cleaning = false
        self.storage = items
        self.storageChosen = []
        self.cleanMessage = finalMessage
        self.cleanProtected = result.protected > 0
        self.cleanThanks = thanks
      }
    }
  }

  // MARK: large files

  var largeFiles: [LargeFile] = []
  var largeFilesChosen: Set<String> = []
  var largeFilesMinimum: Int64 = LargeFiles.defaultMinimum
  var scanningLargeFiles = false
  var largeFilesScanned = false
  var trashingLargeFiles = false
  var largeFilesMessage: String?

  func scanLargeFiles() {
    scanningLargeFiles = true
    largeFilesMessage = nil
    let minimum = largeFilesMinimum
    Task.detached(priority: .userInitiated) {
      let files = LargeFiles.scan(minimum: minimum)
      await MainActor.run {
        guard self.largeFilesMinimum == minimum else { return }
        self.largeFiles = files
        self.largeFilesChosen = self.largeFilesChosen.intersection(Set(files.map(\.id)))
        self.scanningLargeFiles = false
        self.largeFilesScanned = true
      }
    }
  }

  var chosenLargeFiles: [LargeFile] { largeFiles.filter { largeFilesChosen.contains($0.id) } }

  func trashChosenLargeFiles() {
    let chosen = chosenLargeFiles
    guard !chosen.isEmpty else { return }
    trashingLargeFiles = true
    Task.detached(priority: .userInitiated) {
      let result = LargeFiles.trash(chosen)
      await MainActor.run {
        let moved = Set(chosen.map(\.id))
        self.largeFiles.removeAll { moved.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path) }
        self.largeFilesChosen = []
        self.trashingLargeFiles = false
        var message = String(localized: "Moved \(UISize.of(result.movedBytes)) to the Trash. Empty the Trash to free the space.")
        if !result.problems.isEmpty { message += "\n" + result.problems.joined(separator: "\n") }
        self.largeFilesMessage = message
      }
    }
  }

  // MARK: duplicate files

  var duplicateGroups: [DuplicateGroup] = []
  var duplicatesChosen: Set<String> = []
  var duplicatesMinimum: Int64 = DuplicateFiles.defaultMinimum
  var scanningDuplicates = false
  var duplicatesScanned = false
  var trashingDuplicates = false
  var duplicatesMessage: String?

  func scanDuplicates() {
    scanningDuplicates = true
    duplicatesMessage = nil
    let minimum = duplicatesMinimum
    Task.detached(priority: .userInitiated) {
      let groups = DuplicateFiles.scan(minimum: minimum)
      await MainActor.run {
        guard self.duplicatesMinimum == minimum else { return }
        let removableIDs = Set(groups.flatMap { $0.files.dropFirst().map(\.id) })
        self.duplicateGroups = groups
        self.duplicatesChosen = self.duplicatesChosen.intersection(removableIDs)
        self.scanningDuplicates = false
        self.duplicatesScanned = true
      }
    }
  }

  var chosenDuplicates: [DuplicateFile] {
    duplicateGroups.flatMap { $0.files.dropFirst() }.filter { duplicatesChosen.contains($0.id) }
  }

  func trashChosenDuplicates() {
    let chosen = chosenDuplicates
    guard !chosen.isEmpty else { return }
    trashingDuplicates = true
    Task.detached(priority: .userInitiated) {
      let result = DuplicateFiles.trash(chosen)
      await MainActor.run {
        let moved = Set(chosen.map(\.id))
        self.duplicateGroups = self.duplicateGroups.compactMap { group in
          let remaining = group.files.filter { !(moved.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path)) }
          return remaining.count >= 2 ? DuplicateGroup(id: group.id, bytes: group.bytes, files: remaining) : nil
        }
        self.duplicatesChosen = []
        self.trashingDuplicates = false
        var message = String(localized: "Moved \(UISize.of(result.movedBytes)) to the Trash. Empty the Trash to free the space.")
        if !result.problems.isEmpty { message += "\n" + result.problems.joined(separator: "\n") }
        self.duplicatesMessage = message
      }
    }
  }

  // MARK: ghost files

  var ghostFiles: [GhostFile] = []
  var ghostFilesChosen: Set<String> = []
  var scanningGhostFiles = false
  var ghostFilesScanned = false
  var trashingGhostFiles = false
  var ghostFilesMessage: String?

  func scanGhostFiles() {
    scanningGhostFiles = true
    ghostFilesMessage = nil
    Task.detached(priority: .userInitiated) {
      let files = GhostFiles.scan()
      await MainActor.run {
        self.ghostFiles = files
        self.ghostFilesChosen = self.ghostFilesChosen.intersection(Set(files.map(\.id)))
        self.scanningGhostFiles = false
        self.ghostFilesScanned = true
      }
    }
  }

  var chosenGhostFiles: [GhostFile] { ghostFiles.filter { ghostFilesChosen.contains($0.id) } }

  func trashChosenGhostFiles() {
    let chosen = chosenGhostFiles
    guard !chosen.isEmpty else { return }
    trashingGhostFiles = true
    Task.detached(priority: .userInitiated) {
      let result = GhostFiles.trash(chosen)
      await MainActor.run {
        let moved = Set(chosen.map(\.id))
        self.ghostFiles.removeAll { moved.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path) }
        self.ghostFilesChosen = []
        self.trashingGhostFiles = false
        var message = String(localized: "Moved \(UISize.of(result.movedBytes)) to the Trash. Empty the Trash to free the space.")
        if !result.problems.isEmpty { message += "\n" + result.problems.joined(separator: "\n") }
        self.ghostFilesMessage = message
      }
    }
  }

  // MARK: uninstall

  var installedApps: [InstalledApp] = []
  var loadingApps = false
  var uninstallTarget: InstalledApp?
  var leftovers: [AppLeftover] = []
  var leftoversChosen: Set<String> = []
  var findingLeftovers = false
  var uninstalling = false
  var uninstallMessage: String?

  func loadApps() {
    loadingApps = true
    Task.detached(priority: .userInitiated) {
      let apps = Uninstaller.apps()
      await MainActor.run {
        self.installedApps = apps
        self.loadingApps = false
        if let target = self.uninstallTarget, !apps.contains(target) { self.uninstallTarget = nil }
      }
    }
  }

  func chooseApp(_ app: InstalledApp) {
    uninstallTarget = app
    leftovers = []
    leftoversChosen = []
    uninstallMessage = nil
    findingLeftovers = true
    Task.detached(priority: .userInitiated) {
      let items = Uninstaller.leftovers(for: app)
      await MainActor.run {
        guard self.uninstallTarget == app else { return }
        self.leftovers = items
        self.leftoversChosen = Set(items.map(\.id))
        self.findingLeftovers = false
      }
    }
  }

  var chosenLeftoverBytes: Int64 { leftovers.filter { leftoversChosen.contains($0.id) }.reduce(0) { $0 + $1.bytes } }

  func uninstallChosen() {
    guard let app = uninstallTarget else { return }
    let chosen = leftovers.filter { leftoversChosen.contains($0.id) }
    uninstalling = true
    Task.detached(priority: .userInitiated) {
      let result = Uninstaller.uninstall(app, chosen)
      let apps = Uninstaller.apps()
      var message = result.movedBytes > 0
        ? String(localized: "Moved \(UISize.of(result.movedBytes)) to the Trash. Empty the Trash to free the space.")
        : ""
      if result.protected > 0 {
        message += " " + (result.protected == 1
          ? String(localized: "1 item macOS protects stayed where it was.")
          : String(localized: "\(result.protected) items macOS protects stayed where they were."))
      }
      if !result.problems.isEmpty { message += "\n" + result.problems.joined(separator: "\n") }
      let finalMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
      let left = apps.contains(app) ? Uninstaller.leftovers(for: app) : []
      await MainActor.run {
        self.uninstalling = false
        self.installedApps = apps
        self.leftovers = left
        self.leftoversChosen = []
        self.uninstallMessage = finalMessage
      }
    }
  }

  // MARK: permissions

  var permissions = PermissionsReport()
  var loadingPermissions = false
  var permissionsLoaded = false
  var permissionMessage: String?
  var showApplePermissions = false

  func loadPermissions() {
    loadingPermissions = true
    Task.detached(priority: .userInitiated) {
      let report = Permissions.report()
      await MainActor.run {
        self.permissions = report
        self.loadingPermissions = false
        self.permissionsLoaded = true
      }
    }
  }

  func takeBack(_ grant: PermissionGrant) {
    permissionMessage = nil
    loadingPermissions = true
    Task.detached(priority: .userInitiated) {
      let problem = Permissions.reset(grant)
      let report = Permissions.report()
      let name = Permissions.displayName(grant)
      await MainActor.run {
        self.permissions = report
        self.loadingPermissions = false
        self.permissionMessage = problem ?? String(localized: "\(name) has to ask again before it can use this.")
      }
    }
  }

  /// Permissions that apps no longer on this Mac left behind.
  var permissionLeftovers: [PermissionGrant] { Permissions.leftovers(in: permissions) }

  func removePermissionLeftovers() {
    let gone = permissionLeftovers
    guard !gone.isEmpty else { return }
    permissionMessage = nil
    loadingPermissions = true
    Task.detached(priority: .userInitiated) {
      let result = Permissions.removeLeftovers(gone)
      let report = Permissions.report()
      await MainActor.run {
        self.permissions = report
        self.loadingPermissions = false
        if let problem = result.problem {
          self.permissionMessage = String(localized: "Removed \(result.removed) of \(gone.count). \(problem)")
        } else {
          self.permissionMessage = String(localized: "Removed \(result.removed) permissions left by apps that are gone.")
        }
      }
    }
  }
}
