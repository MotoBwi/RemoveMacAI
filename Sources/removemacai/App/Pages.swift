import AppKit
import SwiftUI

// MARK: - Overview

struct OverviewView: View {
  @Environment(AppModel.self) private var model
  @State private var graph: GraphInfo?
  @State private var graphLoads = 0
  @State private var doctorReport: Doctor.Report?
  @State private var runningDoctor = false

  var aiOff: Bool { model.currentAI != nil }
  var profileOld: Bool { model.snapshot.profile.retries || model.snapshot.profile.stale }
  var leftoverCount: Int {
    model.background.filter(\.isLeftover).count + model.permissionLeftovers.count
  }

  var privacyScore: Int {
    var score = 20
    if aiOff {
      score += model.currentAI?.isEmpty == true ? 35 : 22
    }
    let privacyTweaks = Tweaks.all.filter { $0.group == .privacy && model.state($0) != .unsupported && model.state($0) != .managed }
    if !privacyTweaks.isEmpty {
      let applied = privacyTweaks.filter { model.state($0) == .applied }.count
      score += Int(round(Double(applied) / Double(privacyTweaks.count) * 25.0))
    }
    if !profileOld { score += 5 }
    if model.updateReset.isEmpty { score += 5 }
    if leftoverCount == 0 { score += 5 }
    if graph?.stopped == true { score += 5 }
    return min(100, max(0, score))
  }

  var scoreLabel: LocalizedStringKey {
    if privacyScore >= 85 { return "Excellent protection" }
    if privacyScore >= 60 { return "Good protection" }
    return "Needs attention"
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        headerRow
        if model.snapshot.profile.retries { OldProfileNotice() }
        heroGrid
        systemHealthStrip
        storageSummaryCard
        if let graph { KnowledgeGraphHero(info: graph) }
        UpdatesQuestion()
        if !model.showMoreTools { moreTools }
        SafetyCard { model.openWelcome() }
          .padding(16)
          .frame(maxWidth: .infinity, alignment: .leading)
          .card()
      }
      .padding(24)
      .frame(maxWidth: 860)
      .frame(maxWidth: .infinity)
    }
    .navigationTitle("Overview")
    .task(id: model.graphRefresh) { await loadGraph() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      Task { await loadGraph() }
    }
  }

  var headerRow: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Overview").font(.title2.weight(.bold))
        Text(aiOff ? "Apple Intelligence is off" : "Apple Intelligence is on")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      Spacer()
      HStack(spacing: 6) {
        Image(systemName: privacyScore >= 80 && !profileOld ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
        Text(privacyScore >= 80 && !profileOld ? "Protected" : "Review")
          .font(.callout.weight(.semibold))
      }
      .foregroundStyle(privacyScore >= 80 && !profileOld ? Color.green : Color.orange)
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(Capsule().fill((privacyScore >= 80 && !profileOld ? Color.green : Color.orange).opacity(0.14)))
    }
  }

  var heroGrid: some View {
    HStack(spacing: 16) {
      privacyScoreCard
        .frame(maxWidth: .infinity)
      quickActionsCard
        .frame(maxWidth: .infinity)
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  var privacyScoreCard: some View {
    VStack(spacing: 12) {
      ZStack {
        Circle()
          .stroke(Color.secondary.opacity(0.16), lineWidth: 12)
        Circle()
          .trim(from: 0, to: CGFloat(privacyScore) / 100.0)
          .stroke(
            AngularGradient(
              colors: [.green, .teal, .indigo, .green],
              center: .center
            ),
            style: StrokeStyle(lineWidth: 12, lineCap: .round)
          )
          .rotationEffect(.degrees(-90))
          .animation(.easeOut(duration: 0.5), value: privacyScore)
        VStack(spacing: 2) {
          Text("\(privacyScore)")
            .font(.system(size: 42, weight: .bold, design: .rounded))
            .monospacedDigit()
          Text("Privacy Score")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      .frame(width: 132, height: 132)
      .padding(.top, 4)

      HStack(spacing: 6) {
        Image(systemName: privacyScore >= 80 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
          .foregroundStyle(privacyScore >= 80 ? .green : .orange)
        Text(scoreLabel)
          .font(.callout.weight(.medium))
          .foregroundStyle(privacyScore >= 80 ? Color.green : Color.orange)
      }
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .card()
  }

  var quickActionsCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Quick Actions", systemImage: "sparkles")
        .font(.headline)
      Grid(horizontalSpacing: 10, verticalSpacing: 10) {
        GridRow {
          quickTile(
            title: aiOff ? "Manage AI" : "Turn Off AI",
            symbol: "power"
          ) {
            if aiOff {
              model.page = .intelligence
            } else {
              model.chooseAppleIntelligence()
              model.reviewing = true
            }
          }
          quickTile(
            title: "Run Doctor",
            symbol: "stethoscope",
            busy: runningDoctor
          ) {
            runDoctorCheck()
          }
        }
        GridRow {
          quickTile(
            title: "Find Duplicates",
            symbol: "doc.on.doc"
          ) {
            model.setMoreTools(true)
            model.page = .duplicates
            if !model.duplicatesScanned && !model.scanningDuplicates { model.scanDuplicates() }
          }
          quickTile(
            title: "Clean Caches",
            symbol: "trash"
          ) {
            model.setMoreTools(true)
            model.page = .storage
            if !model.scanned && !model.scanning { model.scan() }
          }
        }
      }
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .card()
  }

  func quickTile(
    title: LocalizedStringKey,
    symbol: String,
    busy: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      VStack(spacing: 7) {
        if busy {
          ProgressView().controlSize(.small).frame(height: 20)
        } else {
          Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(.secondary)
            .frame(height: 20)
        }
        Text(title)
          .font(.callout.weight(.medium))
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, minHeight: 68)
      .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.09)))
      .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  var systemHealthStrip: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("System Health").font(.headline)
      HStack(spacing: 0) {
        healthItem(
          color: aiOff ? .green : .orange,
          text: aiOff ? (model.currentAI?.isEmpty == true ? "AI: Off" : "AI: Partial") : "AI: On"
        )
        Spacer()
        healthItem(
          color: profileOld ? .orange : (model.snapshot.profile.on ? .green : .secondary),
          text: profileOld ? "Profile: Old" : (model.snapshot.profile.on ? "Profile: Current" : "Profile: None")
        )
        Spacer()
        healthItem(
          color: model.updateReset.isEmpty ? .green : .orange,
          text: model.updateReset.isEmpty ? "Drift: None" : "Drift: \(model.updateReset.count)"
        )
        Spacer()
        let warningCount = doctorReport?.warnings ?? leftoverCount
        healthItem(
          color: warningCount == 0 ? .green : .orange,
          text: warningCount == 0 ? "Leftovers: None" : "Leftovers: \(warningCount)"
        )
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .card()
    }
  }

  func healthItem(color: Color, text: LocalizedStringKey) -> some View {
    HStack(spacing: 7) {
      Circle().fill(color).frame(width: 8, height: 8)
      Text(text).font(.callout.weight(.medium))
    }
  }

  var storageSummaryCard: some View {
    let storageBytes = model.storage.reduce(Int64(0)) { $0 + $1.bytes }
    let largeBytes = model.largeFiles.reduce(Int64(0)) { $0 + $1.bytes }
    let dupBytes = model.duplicateGroups.reduce(Int64(0)) { $0 + $1.wastedBytes }
    let ghostBytes = model.ghostFiles.reduce(Int64(0)) { $0 + $1.bytes }
    let totalBytes = storageBytes + largeBytes + dupBytes + ghostBytes
    let hasAnyScan = model.scanned || model.largeFilesScanned || model.duplicatesScanned || model.ghostFilesScanned

    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("Storage & Cleanup").font(.headline)
          if hasAnyScan {
            Text("\(UISize.of(totalBytes)) available to reclaim")
              .font(.title3.weight(.bold))
              .monospacedDigit()
          } else {
            Text("Scan caches, large files, duplicates, and ghost files.")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
        }
        Spacer()
        Button(hasAnyScan ? "Review…" : "Scan") {
          model.setMoreTools(true)
          model.page = .storage
          if !model.scanned && !model.scanning { model.scan() }
        }
        .buttonStyle(.borderedProminent)
      }

      GeometryReader { geo in
        let denom = max(Double(totalBytes), 1)
        HStack(spacing: 2) {
          if totalBytes > 0 {
            if storageBytes > 0 {
              RoundedRectangle(cornerRadius: 4).fill(Color.indigo)
                .frame(width: max(6, geo.size.width * CGFloat(Double(storageBytes) / denom)))
            }
            if largeBytes > 0 {
              RoundedRectangle(cornerRadius: 4).fill(Color.teal)
                .frame(width: max(6, geo.size.width * CGFloat(Double(largeBytes) / denom)))
            }
            if dupBytes > 0 {
              RoundedRectangle(cornerRadius: 4).fill(Color.orange)
                .frame(width: max(6, geo.size.width * CGFloat(Double(dupBytes) / denom)))
            }
            if ghostBytes > 0 {
              RoundedRectangle(cornerRadius: 4).fill(Color.purple)
                .frame(width: max(6, geo.size.width * CGFloat(Double(ghostBytes) / denom)))
            }
          } else {
            RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.18))
          }
        }
      }
      .frame(height: 12)
      .clipShape(RoundedRectangle(cornerRadius: 6))

      HStack(spacing: 16) {
        legendDot(color: .indigo, label: "Caches")
        legendDot(color: .teal, label: "Large Files")
        legendDot(color: .orange, label: "Duplicates")
        legendDot(color: .purple, label: "Ghost Files")
      }
    }
    .padding(20)
    .card()
  }

  func legendDot(color: Color, label: LocalizedStringKey) -> some View {
    HStack(spacing: 6) {
      Circle().fill(color).frame(width: 8, height: 8)
      Text(label).font(.caption).foregroundStyle(.secondary)
    }
  }

  func runDoctorCheck() {
    guard !runningDoctor else { return }
    runningDoctor = true
    Task.detached(priority: .userInitiated) {
      let report = Doctor.run()
      await MainActor.run {
        self.doctorReport = report
        self.runningDoctor = false
      }
    }
  }

  func loadGraph() async {
    graphLoads += 1
    let load = graphLoads
    let info = await GraphInfo.load()
    if load == graphLoads && info != graph { graph = info }
  }

  var moreTools: some View {
    HStack(alignment: .top, spacing: 14) {
      Image(systemName: "square.grid.2x2")
        .font(.title2).foregroundStyle(.tint).frame(width: 28)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text("More tools, if you want them").font(.headline)
        Text("Stop analytics and ads, quiet the pop-ups, change Finder and Dock settings, switch off other apps' background items and get disk space back. You don't need any of it to remove Apple Intelligence.")
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      Button("Show More Tools") { model.setMoreTools(true) }
    }
    .padding(16)
    .card()
  }
}

/// Asked once: most people never choose Check for Updates, so they never hear
/// about a new version. Off unless they say yes.
struct UpdatesQuestion: View {
  @Environment(AppModel.self) private var model
  @AppStorage("UpdatesAsked") private var asked = false

  var body: some View {
    if !asked && !model.weeklyUpdates {
      HStack(alignment: .top, spacing: 14) {
        Image(systemName: "arrow.down.circle")
          .font(.title2).foregroundStyle(.tint).frame(width: 28)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text("Hear about new versions?").font(.headline)
          Text("macOS updates switch things back on, and new versions of RemoveMacAI keep up with them. Once a week the app can ask GitHub for the latest version number. It sends nothing about your Mac.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 6) {
          Button("Check Every Week") {
            model.weeklyUpdates = true
            asked = true
          }
          .buttonStyle(.borderedProminent)
          Button("No Thanks") { asked = true }
            .buttonStyle(.link)
        }
      }
      .padding(16)
      .card()
    }
  }
}

/// The profile has the old download block, which holds up macOS updates.
struct OldProfileNotice: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Install the new profile before you update macOS", systemImage: "exclamationmark.triangle")
        .font(.headline)
      Text("The profile on this Mac is from an older version of RemoveMacAI. With it, a macOS update can look stuck for about 2 hours. Install the new one at least 3 hours before you update.")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 14) {
        Button("Install the New Profile…") { model.installNewProfile() }
          .buttonStyle(.borderedProminent)
        Link("Read more on GitHub", destination: URL(string: "https://github.com/MotoBwi/RemoveMacAI#readme")!)
          .font(.callout)
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }
}

/// Apple Intelligence's state, how much space it takes, and the main action.
struct StatusHero: View {
  @Environment(AppModel.self) private var model

  var off: Bool { model.currentAI != nil }
  var keepsSome: Bool { model.currentAI?.isEmpty == false }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 16) {
        ZStack {
          RoundedRectangle(cornerRadius: 12).fill((off ? Color.green : Color.orange).opacity(0.15))
          Image(systemName: off ? "checkmark.shield.fill" : "apple.intelligence")
            .font(.system(size: 24))
            .foregroundStyle(off ? Color.green : Color.orange)
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text(!off ? "Apple Intelligence is on" : keepsSome ? "Apple Intelligence is partly off" : "Apple Intelligence is off")
            .font(.title2.weight(.bold))
          Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      if !off && model.modelTotal > 0, let disk = DiskSize.total {
        ProgressView(value: Double(model.modelTotal), total: Double(max(disk, model.modelTotal)))
          .tint(.orange)
          .accessibilityLabel("\(UISize.of(model.modelTotal)) of models out of \(UISize.of(disk)) of storage")
      }
      HStack(spacing: 10) {
        if off {
          if model.leftoverBytes > 0 {
            Button("Delete the Leftover Models…") { model.deleteLeftoverModels() }
              .buttonStyle(.borderedProminent)
          }
          Button("Change What's Kept On") { model.page = .intelligence }
        } else {
          if model.showMoreTools {
            Button("Turn Off with Recommended Settings…") {
              model.choose(.recommended)
              model.reviewing = true
            }
            .buttonStyle(.borderedProminent)
          } else {
            Button("Turn Off Apple Intelligence…") {
              model.chooseAppleIntelligence()
              model.reviewing = true
            }
            .buttonStyle(.borderedProminent)
          }
          Button("Choose What to Turn Off") { model.page = .intelligence }
          Text("You'll see every change first.").font(.callout).foregroundStyle(.secondary)
        }
      }
      .controlSize(.large)
    }
    .padding(20)
    .card()
  }

  var subtitle: String {
    if model.loadingModels { return String(localized: "Checking how much space its models take…") }
    if off {
      let needed = model.modelTotal - model.leftoverBytes
      let keptModels = needed > 0 ? " " + String(localized: "The features you kept need \(UISize.of(needed)) of models.") : ""
      if model.leftoverBytes > 0 {
        let left = String(localized: "\(UISize.of(model.leftoverBytes)) of models are still on disk. macOS won't download more.")
        guard let kept = model.currentAI, !kept.isEmpty else { return left }
        return needed > 0
          ? String(localized: "Features kept on: \(kept.count). They need \(UISize.of(needed)) of models, and the other \(UISize.of(model.leftoverBytes)) can go.")
          : String(localized: "Features kept on: \(kept.count).") + " " + left
      }
      if let kept = model.currentAI, !kept.isEmpty {
        return (kept.count == 1
          ? String(localized: "1 feature is kept on. Everything else is off and its models are gone.")
          : String(localized: "\(kept.count) features are kept on. Everything else is off and its models are gone.")) + keptModels
      }
      return String(localized: "Its models are gone and macOS won't download them again.")
    }
    if model.modelTotal > 0 { return String(localized: "Its models take \(UISize.of(model.modelTotal)) on this Mac, whether you use them or not.") }
    return String(localized: "Its features are on. RemoveMacAI can turn off the ones you don't use.")
  }
}

/// One line in place of the big status card once there's nothing left to do.
struct QuietStatus: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        dot
        Text("Apple Intelligence is off").font(.callout.weight(.medium))
        Text("Its models are gone and macOS won't download them again.").font(.callout).foregroundStyle(.secondary)
          .fixedSize()
        Spacer(minLength: 8)
        change
      }
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        dot
        VStack(alignment: .leading, spacing: 2) {
          Text("Apple Intelligence is off").font(.callout.weight(.medium))
          Text("Its models are gone and macOS won't download them again.").font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        change
      }
    }
    .padding(.horizontal, 4)
  }

  var dot: some View {
    Circle().fill(Color.green).frame(width: 8, height: 8).accessibilityHidden(true)
  }

  var change: some View {
    Button("Change What's Kept On") { model.page = .intelligence }.buttonStyle(.link).fixedSize()
  }
}

struct StatTile: View {
  let title: LocalizedStringKey
  let value: String
  let link: LocalizedStringKey
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        Text(value).font(.title2.weight(.bold)).monospacedDigit()
        Text(link).font(.callout).foregroundStyle(.tint)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

enum DiskSize {
  /// The capacity of the startup disk.
  static var total: Int64? {
    let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey])
    return values?.volumeTotalCapacity.map(Int64.init)
  }
}

extension View {
  /// A grouped-box background that matches System Settings.
  func card() -> some View {
    background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5))
  }
}

// MARK: - Apple Intelligence

struct IntelligenceView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var model = model
    Form {
      Section {
        Toggle(isOn: $model.aiOff) {
          VStack(alignment: .leading, spacing: 3) {
            Text("Turn off Apple Intelligence").font(.headline)
            Text("Switches off the features below, deletes their models and stops macOS downloading them again. Turn it back on any time and macOS re-downloads what it needs.")
              .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
        }
        .toggleStyle(.switch)
      } footer: {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Footer("macOS asks you to install a configuration profile for this, and Undo puts everything back. This part builds on pared by 4evy, which first mapped Apple's asset service and model sets.")
          InfoButton(title: Explain.profile.0, text: Explain.profile.1)
        }
      }

      Section {
        let featureCount = Catalog.availableFeatures.count
        let keptCount = Catalog.availableFeatures.filter { model.aiKept.contains($0.id) }.count
        if model.aiOff, keptCount > 0, keptCount * 2 >= featureCount {
          Label("\(keptCount) of \(featureCount) features are switched on here, so they stay on with their models. Switch off the ones you don't use.", systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Catalog.availableFeatures, id: \.id) { feature in
          Toggle(isOn: Binding(
            get: { model.aiKept.contains(feature.id) },
            set: { if $0 { model.aiKept.insert(feature.id) } else { model.aiKept.remove(feature.id) } }
          )) {
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(L(feature.title))
                Text(L(stateText(feature.id))).font(.caption).foregroundStyle(.secondary)
              }
              if let blurb = FeatureBlurbs.text[feature.id] {
                Text(L(blurb)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          .disabled(!model.aiOff)
        }
      } header: {
        HStack {
          Text("Keep anything you use")
          Spacer()
          if model.aiOff { Text("Switch on to keep").font(.caption).foregroundStyle(.secondary).textCase(nil) }
        }
      } footer: {
        Footer("A kept feature keeps the models it needs, so less space comes back.")
      }

      Section {
        if model.loadingModels {
          HStack { ProgressView().controlSize(.small); Text("Asking Apple's asset service…").foregroundStyle(.secondary) }
        } else if !model.modelsAvailable {
          Text("Apple's asset service didn't answer, so the sizes are unknown.").foregroundStyle(.secondary)
        } else {
          ForEach(Catalog.availableModelSets, id: \.name) { set in
            LabeledContent(L(set.title)) {
              let bytes = model.modelBytes[set.name] ?? 0
              Text(bytes > 0 ? UISize.of(bytes) : L("None")).foregroundStyle(bytes > 0 ? .primary : .secondary)
            }
          }
          LabeledContent("Total") { Text(UISize.of(model.modelTotal)).fontWeight(.semibold) }
          if let kept = model.currentAI, model.leftoverBytes > 0 {
            HStack {
              Text(kept.isEmpty
                ? "Apple Intelligence is off, but these models are still on disk."
                : "The features you kept don't need \(UISize.of(model.leftoverBytes)) of these models.")
                .foregroundStyle(.secondary)
              Spacer()
              Button("Delete Models") { model.deleteLeftoverModels() }
            }
          }
        }
      } header: {
        HStack(spacing: 6) {
          Text("Models on disk")
          InfoButton(title: Explain.models.0, text: Explain.models.1)
        }
      } footer: {
        Footer("macOS deletes the files on its own schedule, so Storage settings can count them for a while after removal.")
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Apple Intelligence")
  }

  func stateText(_ id: String) -> String {
    switch model.featureStates[id] {
    case .lockedOff?: return "· Off, kept off by the profile"
    case .off?: return "· Off"
    case .on?: return "· On"
    default: return model.loadingModels ? "· Checking…" : ""
    }
  }
}

// MARK: - Tweak groups

struct TweakGroupView: View {
  @Environment(AppModel.self) private var model
  let group: TweakGroup

  var tweaks: [Tweak] { Tweaks.all.filter { $0.group == group } }
  var graphTweak: Tweak? { tweaks.first { $0.id == KnowledgeGraph.key && $0.supported } }

  var body: some View {
    Form {
      if let graphTweak {
        Section { KnowledgeGraphPrivacyRow(tweak: graphTweak) }
      }
      Section {
        ForEach(tweaks.filter { $0.id != graphTweak?.id }) { TweakRow(tweak: $0) }
      } header: {
        Text(L(group.summary)).font(.body).foregroundStyle(.secondary).textCase(nil)
      } footer: {
        if tweaks.contains(where: \.inProfile) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Footer("Settings with a lock are kept in place by the RemoveMacAI profile, which you install in System Settings.")
            InfoButton(title: Explain.locked.0, text: Explain.locked.1)
          }
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(L(group.title))
    .toolbar {
      ToolbarItem {
        Menu {
          Button("Select All") { for t in tweaks where t.supported { model.toggle(t, true) } }
          Button("Select Recommended") {
            for t in tweaks {
              let recommended = t.presets.contains(.recommended)
              if model.state(t) == .partial && !recommended {
                model.leave(t)
              } else {
                model.toggle(t, recommended || model.state(t) == .applied)
              }
            }
          }
          Button("Deselect All") { for t in tweaks { model.toggle(t, false) } }
        } label: {
          Label("Select", systemImage: "checklist")
        }
      }
    }
  }
}

struct TweakRow: View {
  @Environment(AppModel.self) private var model
  let tweak: Tweak

  var body: some View {
    let state = model.state(tweak)
    let wanted = model.isOn(tweak)
    Toggle(isOn: Binding(get: { wanted }, set: { model.toggle(tweak, $0) })) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(L(tweak.title))
          if tweak.inProfile {
            Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.tertiary)
              .help("Kept in place by the RemoveMacAI profile")
          }
          if let note = pendingNote(state: state, wanted: wanted, undoes: model.undoes(tweak)) {
            Text(L(note)).font(.caption.weight(.medium)).foregroundStyle(.tint)
          }
        }
        Text(L(tweak.detail)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let caveat = tweak.caveat {
          Label(L(caveat), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
        }
        if state == .managed {
          Text("Managed by another profile on this Mac.").font(.caption).foregroundStyle(.secondary)
        } else if state == .unsupported {
          Text("Needs macOS \(tweak.since.0).\(tweak.since.1) or newer.").font(.caption).foregroundStyle(.secondary)
        } else if state == .partial {
          Text("Partly applied. It stays as it is unless you switch it.").font(.caption).foregroundStyle(.secondary)
        }
      }
      .padding(.vertical, 2)
    }
    .toggleStyle(.switch)
    .disabled(state == .managed || state == .unsupported)
  }

  func pendingNote(state: TweakState, wanted: Bool, undoes: Bool) -> String? {
    if wanted && state != .applied { return "Applies on review" }
    if undoes { return "Undoes on review" }
    return nil
  }
}

// MARK: - Background items

struct BackgroundView: View {
  @Environment(AppModel.self) private var model
  @State private var trashing: BackgroundItem?

  var body: some View {
    Form {
      Section {
        if model.background.isEmpty {
          Text("No background items from other apps.").foregroundStyle(.secondary)
        }
        ForEach(model.background) { item in
          HStack(spacing: 10) {
            Toggle(isOn: Binding(
              get: { !model.backgroundOff.contains(item.id) },
              set: { model.setBackground(item, off: !$0) }
            )) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(item.owner)
                  if item.system {
                    Text("All users").font(.caption2.weight(.medium)).padding(.horizontal, 5).padding(.vertical, 1)
                      .background(Capsule().fill(.quaternary))
                  }
                }
                Text(item.label).font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(item.program).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                  .lineLimit(1).truncationMode(.middle)
                if item.isLeftover {
                  Label("What it runs is gone, so it's left over from a deleted app.", systemImage: "questionmark.folder").font(.caption).foregroundStyle(.secondary)
                } else if item.warning != nil {
                  Label(String(localized: "Not an updater. Turning it off can stop \(item.owner) working."), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
              }
            }
            .toggleStyle(.switch)
            if item.isLeftover {
              Button { trashing = item } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .help("Move to Trash")
            }
          }
          .disabled(model.backgroundBusy)
        }
      } header: {
        Text("Updaters, helpers and agents other apps installed. They run whether or not their app is open. Switching one off takes effect at once. Updaters are safe to switch off; a helper can be what makes its app work, such as a VPN or Docker.")
          .font(.body).foregroundStyle(.secondary).textCase(nil)
      } footer: {
        Footer("Items marked All users ask for your password. Apple's own background services are protected by System Integrity Protection, so RemoveMacAI leaves them alone.")
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Background Items")
    .confirmationDialog(
      "Move this leftover background item to the Trash?",
      isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
      presenting: trashing
    ) { item in
      Button("Move to Trash") { model.trashBackground(item) }
    } message: { item in
      Text(String(localized: "\(item.label) runs something that is no longer on this Mac. It goes to the Trash, so you can drag it back to restore it. Items marked All users ask for your password."))
    }
    .toolbar {
      ToolbarItem {
        Button { model.loadBackground() } label: { Label("Reload", systemImage: "arrow.clockwise") }
      }
    }
  }
}

// MARK: - Storage

struct StorageView: View {
  @Environment(AppModel.self) private var model
  @State private var confirming = false

  /// Selected items that are deleted right away instead of going to the Trash.
  var permanentChosen: [String] {
    model.storage.filter { model.storageChosen.contains($0.id) && $0.permanent }.map(\.title)
  }

  var body: some View {
    Form {
      if !model.scanned {
        Section {
          HStack(spacing: 14) {
            Image(systemName: "internaldrive").font(.title).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
              Text("Find space you can get back").font(.headline)
              Text("Looks for old installers, aerial videos, Xcode leftovers, app caches and Time Machine snapshots. Nothing moves until you choose.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if model.scanning { ProgressView().controlSize(.small) } else { Button("Scan") { model.scan() } }
          }
          .padding(.vertical, 4)
        }
      } else {
        Section {
          if model.storage.isEmpty {
            Text("Nothing to clean up.").foregroundStyle(.secondary)
          }
          ForEach(model.storage) { item in
            HStack(alignment: .top, spacing: 10) {
              Toggle("", isOn: Binding(
                get: { model.storageChosen.contains(item.id) },
                set: { if $0 { model.storageChosen.insert(item.id) } else { model.storageChosen.remove(item.id) } }
              ))
              .toggleStyle(.checkbox)
              .labelsHidden()
              VStack(alignment: .leading, spacing: 3) {
                Text(L(item.title))
                Text(L(item.detail)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let caveat = item.caveat {
                  Label(localizedMessage(caveat), systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
              }
              Spacer()
              Text(item.kind == .snapshots
                ? (item.count == 1 ? L("1 snapshot") : String(localized: "\(item.count) snapshots"))
                : UISize.of(item.bytes))
                .monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
          }
        } header: {
          HStack {
            Text("Files go to the Trash, so they aren't gone until you empty it. Simulators and snapshots are deleted right away.").textCase(nil)
            Spacer()
            if model.scanning { ProgressView().controlSize(.small) } else { Button("Scan Again") { model.scan() }.buttonStyle(.link) }
          }
        }
        Section {
          HStack {
            if let message = model.cleanMessage {
              VStack(alignment: .leading, spacing: 4) {
                Text(message).foregroundStyle(.secondary)
              }
            } else {
              Text(model.storageChosen.isEmpty ? "Nothing selected" : "Selected: \(UISize.of(model.chosenBytes))").monospacedDigit()
            }
            Spacer()
            if model.cleaning { ProgressView().controlSize(.small) }
            Button(permanentChosen.isEmpty ? "Move to Trash…" : "Remove…") { confirming = true }
              .buttonStyle(.borderedProminent)
              .disabled(model.storageChosen.isEmpty || model.cleaning)
          }
          if model.cleanProtected {
            HStack {
              Text("macOS kept some files out of reach. Full Disk Access can let RemoveMacAI move them.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
              Spacer()
              Button("Open Full Disk Access Settings") { Commands.openFullDiskAccessSettings() }
            }
          }
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Storage")
    .confirmationDialog(
      permanentChosen.isEmpty ? "Move the selected items to the Trash?" : "Remove the selected items?",
      isPresented: $confirming
    ) {
      Button(permanentChosen.isEmpty ? "Move to Trash" : "Remove") { model.clean() }
    } message: {
      Text(String(localized: "About \(UISize.of(model.chosenBytes)). Items only an administrator can move ask for your password.")
        + (permanentChosen.isEmpty ? "" : " " + String(localized: "\(permanentChosen.map(L).joined(separator: L(" and "))) are deleted right away, not moved to the Trash.")))
    }
  }
}

// MARK: - Battery Limit

struct BatteryView: View {
  @State private var battery: BatteryStatus? = BatteryLimit.status()
  @State private var activeConfig: BatteryLimit.Config? = BatteryLimit.loadConfig()
  @State private var runtimeState: BatteryLimit.RuntimeState = BatteryLimit.loadState()
  @State private var limitValue: Double = Double(BatteryLimit.loadConfig()?.limit ?? BatteryLimit.defaultLimit)
  @State private var gapValue: Int = BatteryLimit.loadConfig()?.gap ?? BatteryLimit.defaultGap
  @State private var busy = false
  @State private var message: String?

  var isEnabled: Bool { activeConfig?.enabled == true && BatteryLimit.isDaemonInstalled }

  var body: some View {
    Form {
      Section {
        if let battery {
          HStack(spacing: 16) {
            Image(systemName: battery.isCharging ? "battery.100.bolt" : (battery.externalConnected ? "powerplug.fill" : "battery.75"))
              .font(.system(size: 32))
              .foregroundStyle(runtimeState.chargingPaused && isEnabled ? .orange : (battery.isCharging ? .green : .secondary))
              .frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
              Text("\(battery.percent)%")
                .font(.title.weight(.bold))
                .monospacedDigit()
              Text(statusLine(battery))
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if battery.designCapacity > 0 {
              VStack(alignment: .trailing, spacing: 2) {
                Text("Health: \(battery.healthPercent)%")
                  .font(.callout.weight(.semibold))
                  .monospacedDigit()
                Text("\(battery.maxCapacity) / \(battery.designCapacity) mAh")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .monospacedDigit()
              }
            }
          }
          .padding(.vertical, 4)
        } else {
          Text("No battery detected on this Mac.")
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("Current Battery")
      }

      if battery != nil {
        Section {
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Text("Charge limit")
              Spacer()
              Text("\(Int(limitValue))%")
                .font(.headline)
                .monospacedDigit()
            }
            Slider(value: $limitValue, in: Double(BatteryLimit.minLimit)...Double(BatteryLimit.maxLimit), step: 5)
            Text("Stops charging at \(Int(limitValue))% and resumes below \(max(BatteryLimit.minLimit - 10, Int(limitValue) - gapValue))%.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .padding(.vertical, 2)

          Picker("Resume charging gap", selection: $gapValue) {
            Text("3% below limit").tag(3)
            Text("5% below limit").tag(5)
            Text("10% below limit").tag(10)
          }

          HStack {
            if let err = runtimeState.lastError, isEnabled {
              Text(err)
                .font(.caption)
                .foregroundStyle(.orange)
                .textSelection(.enabled)
            } else if let key = runtimeState.smcKey, isEnabled {
              if key == "PowerUIAgent" {
                Text(verbatim: "Active via macOS PowerUIAgent")
                  .font(.caption)
                  .foregroundStyle(.green)
              } else {
                Text("Active via AppleSMC (\(key))")
                  .font(.caption)
                  .foregroundStyle(.green)
              }
            } else if isEnabled {
              Text("Limit daemon installed")
                .font(.caption)
                .foregroundStyle(.green)
            } else {
              Text("Hardware limit is off")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            if isEnabled {
              Button("Turn Off & Restore") { turnOff() }
                .disabled(busy)
            }
            Button(isEnabled ? "Update Limit" : "Enable Limit") { applyLimit() }
              .buttonStyle(.borderedProminent)
              .disabled(busy)
          }
          .padding(.top, 4)
        } header: {
          Text("Hardware Charge Limit")
        } footer: {
          Footer("Runs a lightweight background check every 60 seconds using AppleSMC. macOS asks for your password once to install or remove it, and turning it off restores normal charging.")
        }

        if let message {
          Section {
            Text(message)
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Battery Limit")
    .toolbar {
      ToolbarItem {
        Button { refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
      }
    }
    .task {
      refresh()
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 15_000_000_000)
        refresh()
      }
    }
  }

  func statusLine(_ b: BatteryStatus) -> String {
    if isEnabled && runtimeState.chargingPaused && b.externalConnected {
      return L("Charging paused at limit (running on AC power)")
    }
    if b.isCharging { return L("Charging") }
    if b.externalConnected { return L("Connected to power") }
    return L("On battery")
  }

  func refresh() {
    battery = BatteryLimit.status()
    activeConfig = BatteryLimit.loadConfig()
    runtimeState = BatteryLimit.loadState()
  }

  func applyLimit() {
    let target = Int(limitValue)
    let gap = gapValue
    busy = true
    message = nil
    Task.detached(priority: .userInitiated) {
      let problem = BatteryLimit.enable(limit: target, gap: gap)
      await MainActor.run {
        self.busy = false
        self.refresh()
        self.message = problem ?? String(localized: "Charge limit set to \(target)%.")
      }
    }
  }

  func turnOff() {
    busy = true
    message = nil
    Task.detached(priority: .userInitiated) {
      let problem = BatteryLimit.disable()
      await MainActor.run {
        self.busy = false
        self.refresh()
        self.message = problem ?? String(localized: "Battery charge limit turned off. Normal charging restored.")
      }
    }
  }
}

// MARK: - App permissions

struct PermissionsView: View {
  @Environment(AppModel.self) private var model
  @State private var confirming: PermissionGrant?
  @State private var confirmingLeftovers = false

  func shown(_ kind: PermissionKind) -> [PermissionGrant] {
    model.permissions.grants(for: kind).filter { model.showApplePermissions || !$0.isApple }
  }

  var body: some View {
    @Bindable var model = model
    Form {
      Section {
        HStack(alignment: .top, spacing: 14) {
          Image(systemName: "hand.raised").font(.title).foregroundStyle(.tint)
          VStack(alignment: .leading, spacing: 3) {
            Text("Which apps may use what").font(.headline)
            Text("Apps you allowed to use the camera, microphone, screen, your files and more. Taking a permission back makes the app ask again next time.")
              .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          if model.loadingPermissions { ProgressView().controlSize(.small) } else { Button("Refresh") { model.loadPermissions() } }
        }
        .padding(.vertical, 4)
        Toggle("Show Apple's apps", isOn: $model.showApplePermissions)
        if let message = model.permissionMessage {
          Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }

      if model.permissionsLoaded && !model.permissionLeftovers.isEmpty {
        Section {
          HStack(spacing: 12) {
            Image(systemName: "questionmark.app.dashed").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
              Text("\(model.permissionLeftovers.count) permissions left by apps that are gone").font(.headline)
              Text("These apps are no longer on this Mac, but macOS still keeps what they were allowed to do.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Remove All…") { confirmingLeftovers = true }.disabled(model.loadingPermissions)
          }
          .padding(.vertical, 4)
        }
      }

      if model.permissionsLoaded && !model.permissions.complete {
        Section {
          HStack {
            Label("macOS keeps some permissions out of reach. Full Disk Access lets RemoveMacAI read them all.", systemImage: "exclamationmark.triangle")
              .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open Full Disk Access Settings") { Commands.openFullDiskAccessSettings() }
          }
        }
      }

      let kinds = Permissions.kinds.filter { !shown($0).isEmpty }
      if model.permissionsLoaded && kinds.isEmpty {
        Section { Text("No app has been given one of these permissions.").foregroundStyle(.secondary) }
      }
      ForEach(kinds) { kind in
        Section {
          ForEach(shown(kind)) { grant in row(grant) }
        } header: {
          HStack {
            Label(L(kind.title), systemImage: kind.symbol).textCase(nil)
            Spacer()
            Button("Open in Settings") { Permissions.openSettings(kind) }.buttonStyle(.link).textCase(nil)
          }
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("App Permissions")
    .task { if !model.permissionsLoaded { model.loadPermissions() } }
    .confirmationDialog(
      "Remove \(model.permissionLeftovers.count) permissions left by apps that are gone?",
      isPresented: $confirmingLeftovers
    ) {
      Button("Remove All", role: .destructive) { model.removePermissionLeftovers() }
    } message: {
      Text(model.permissionLeftovers.contains(where: \.system)
        ? "If one of these apps comes back, it has to ask again. Some are for the whole Mac, so macOS asks for your password."
        : "If one of these apps comes back, it has to ask again.")
    }
    .confirmationDialog(
      "Take back this permission from \(confirming.map(Permissions.displayName) ?? "")?",
      isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
      presenting: confirming
    ) { grant in
      Button("Take Back") { model.takeBack(grant) }
    } message: { grant in
      Text(grant.system
        ? "The app has to ask again next time. This one is for the whole Mac, so macOS asks for your password."
        : "The app has to ask again next time.")
    }
  }

  func row(_ grant: PermissionGrant) -> some View {
    HStack(spacing: 10) {
      Group {
        if let path = Permissions.appPath(grant), FileManager.default.fileExists(atPath: path) {
          Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
        } else {
          Image(systemName: "questionmark.app.dashed").resizable().foregroundStyle(.tertiary)
        }
      }
      .frame(width: 22, height: 22)
      VStack(alignment: .leading, spacing: 1) {
        Text(Permissions.displayName(grant))
        HStack(spacing: 6) {
          if Permissions.displayName(grant) != grant.client {
            Text(grant.client).lineLimit(1).truncationMode(.middle)
          }
          if grant.limited { Text("Limited") }
          if let target = grant.target { Text("Controls \(Permissions.name(of: target, isPath: target.hasPrefix("/")))") }
          if !grant.installed { Text("App not on this Mac").foregroundStyle(.orange) }
        }
        .font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      if grant.canReset {
        Button("Take Back…") { confirming = grant }
          .disabled(model.loadingPermissions)
      }
    }
    .padding(.vertical, 2)
  }
}

// MARK: - Uninstall apps

struct LargeFilesView: View {
  @Environment(AppModel.self) private var model
  @State private var kind: LargeFileKind?
  @State private var onlyStale = false
  @State private var confirming = false

  var shown: [LargeFile] {
    model.largeFiles.filter { (kind == nil || $0.kind == kind) && (!onlyStale || $0.isStale()) }
  }

  var body: some View {
    @Bindable var model = model
    Form {
      Section {
        HStack(alignment: .top, spacing: 14) {
          Image(systemName: "doc.badge.ellipsis").font(.title).foregroundStyle(.tint)
          VStack(alignment: .leading, spacing: 3) {
            Text("The biggest files in your home folder").font(.headline)
            Text("Old videos, installers, archives and disk images often take the most space. Library, apps, hidden folders and photo libraries are left out, and files go to the Trash only after you pick them.")
              .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          if model.scanningLargeFiles { ProgressView().controlSize(.small) } else { Button("Scan Again") { model.scanLargeFiles() } }
        }
        .padding(.vertical, 4)
        Picker("At least", selection: $model.largeFilesMinimum) {
          ForEach(LargeFiles.sizes, id: \.self) { Text(UISize.of($0)).tag($0) }
        }
        .onChange(of: model.largeFilesMinimum) { model.scanLargeFiles() }
        Picker("Kind", selection: $kind) {
          Text("All Kinds").tag(LargeFileKind?.none)
          ForEach(LargeFileKind.allCases) { Label(L($0.title), systemImage: $0.symbol).tag(LargeFileKind?.some($0)) }
        }
        Toggle("Only files not used for over a year", isOn: $onlyStale)
      }

      Section {
        if model.scanningLargeFiles && model.largeFiles.isEmpty {
          HStack {
            ProgressView().controlSize(.small)
            Text("Looking through your home folder…").foregroundStyle(.secondary)
          }
        } else if model.largeFilesScanned && shown.isEmpty {
          Text("No file matches.").foregroundStyle(.secondary)
        }
        ForEach(shown) { file in row(file) }
      } header: {
        if !shown.isEmpty {
          Text("\(shown.count) files, \(UISize.of(shown.reduce(0) { $0 + $1.bytes })) in all").textCase(nil)
        }
      }

      Section {
        HStack {
          if let message = model.largeFilesMessage {
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          } else {
            Text(model.largeFilesChosen.isEmpty
              ? "Nothing selected"
              : "Selected: \(UISize.of(model.chosenLargeFiles.reduce(0) { $0 + $1.bytes }))").monospacedDigit()
          }
          Spacer()
          if model.trashingLargeFiles { ProgressView().controlSize(.small) }
          Button("Move to Trash…") { confirming = true }
            .buttonStyle(.borderedProminent)
            .disabled(model.largeFilesChosen.isEmpty || model.trashingLargeFiles)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Large Files")
    .task { if !model.largeFilesScanned && !model.scanningLargeFiles { model.scanLargeFiles() } }
    .confirmationDialog("Move \(model.chosenLargeFiles.count) files to the Trash?", isPresented: $confirming) {
      Button("Move to Trash", role: .destructive) { model.trashChosenLargeFiles() }
    } message: {
      Text("That is \(UISize.of(model.chosenLargeFiles.reduce(0) { $0 + $1.bytes })). You can put them back from the Trash until you empty it.")
    }
  }

  func row(_ file: LargeFile) -> some View {
    HStack(spacing: 10) {
      Toggle("", isOn: Binding(
        get: { model.largeFilesChosen.contains(file.id) },
        set: { if $0 { model.largeFilesChosen.insert(file.id) } else { model.largeFilesChosen.remove(file.id) } }
      ))
      .toggleStyle(.checkbox)
      .labelsHidden()
      Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 24, height: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(file.name).lineLimit(1).truncationMode(.middle)
        HStack(spacing: 6) {
          Text(shortPath((file.path as NSString).deletingLastPathComponent))
            .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
          if file.isStale() {
            Text("Not used for over a year").font(.caption).foregroundStyle(.orange)
          } else if let used = file.lastUsed {
            Text("Used \(used.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      Spacer()
      Text(UISize.of(file.bytes)).monospacedDigit().foregroundStyle(.secondary)
      Button {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
      } label: {
        Image(systemName: "magnifyingglass")
      }
      .buttonStyle(.borderless)
      .help("Show in Finder")
    }
    .padding(.vertical, 2)
  }

  func shortPath(_ path: String) -> String {
    path.hasPrefix(Storage.home + "/") ? "~" + path.dropFirst(Storage.home.count) : path
  }
}

struct DuplicatesView: View {
  @Environment(AppModel.self) private var model
  @State private var confirming = false

  var totalWasted: Int64 {
    model.duplicateGroups.reduce(0) { $0 + $1.wastedBytes }
  }

  var body: some View {
    @Bindable var model = model
    Form {
      Section {
        HStack(alignment: .top, spacing: 14) {
          Image(systemName: "doc.on.doc").font(.title).foregroundStyle(.tint)
          VStack(alignment: .leading, spacing: 3) {
            Text("Exact duplicate files in your home folder").font(.headline)
            Text("Matches files by size and SHA-256 content hash. Library, apps, hidden folders and photo libraries are left out. One copy in each group always stays.")
              .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          if model.scanningDuplicates { ProgressView().controlSize(.small) } else { Button("Scan Again") { model.scanDuplicates() } }
        }
        .padding(.vertical, 4)
        Picker("At least", selection: $model.duplicatesMinimum) {
          ForEach(DuplicateFiles.sizes, id: \.self) { Text(UISize.of($0)).tag($0) }
        }
        .onChange(of: model.duplicatesMinimum) { model.scanDuplicates() }
      }

      if model.scanningDuplicates && model.duplicateGroups.isEmpty {
        Section {
          HStack {
            ProgressView().controlSize(.small)
            Text("Checking for duplicate files…").foregroundStyle(.secondary)
          }
        }
      } else if model.duplicatesScanned && model.duplicateGroups.isEmpty {
        Section {
          Text("No duplicate files found.").foregroundStyle(.secondary)
        }
      }

      ForEach(model.duplicateGroups) { group in
        Section {
          ForEach(Array(group.files.enumerated()), id: \.element.id) { index, file in
            fileRow(file, keep: index == 0)
          }
        } header: {
          HStack(spacing: 8) {
            Text("\(group.files.count) copies, \(UISize.of(group.bytes)) each").textCase(nil)
            if group.hasDifferentNames {
              Text(verbatim: "Renamed")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.orange.opacity(0.14)))
                .textCase(nil)
            }
            Spacer()
            Text(verbatim: "SHA-256: \(group.shortHash)")
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
              .textCase(nil)
            Text("Extra: \(UISize.of(group.wastedBytes))").font(.caption).foregroundStyle(.secondary).textCase(nil)
          }
        }
      }

      if model.duplicatesScanned || !model.duplicateGroups.isEmpty {
        Section {
          HStack {
            if let message = model.duplicatesMessage {
              Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
              Text(model.duplicatesChosen.isEmpty
                ? "Nothing selected"
                : "Selected: \(UISize.of(model.chosenDuplicates.reduce(0) { $0 + $1.bytes }))").monospacedDigit()
            }
            Spacer()
            if model.trashingDuplicates { ProgressView().controlSize(.small) }
            Button("Move to Trash…") { confirming = true }
              .buttonStyle(.borderedProminent)
              .disabled(model.duplicatesChosen.isEmpty || model.trashingDuplicates)
          }
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Duplicates")
    .task { if !model.duplicatesScanned && !model.scanningDuplicates { model.scanDuplicates() } }
    .confirmationDialog("Move \(model.chosenDuplicates.count) copies to the Trash?", isPresented: $confirming) {
      Button("Move to Trash", role: .destructive) { model.trashChosenDuplicates() }
    } message: {
      Text("That is \(UISize.of(model.chosenDuplicates.reduce(0) { $0 + $1.bytes })). You can put them back from the Trash until you empty it.")
    }
  }

  func fileRow(_ file: DuplicateFile, keep: Bool) -> some View {
    HStack(spacing: 10) {
      if keep {
        Image(systemName: "checkmark.shield").foregroundStyle(.green).frame(width: 18)
      } else {
        Toggle("", isOn: Binding(
          get: { model.duplicatesChosen.contains(file.id) },
          set: { if $0 { model.duplicatesChosen.insert(file.id) } else { model.duplicatesChosen.remove(file.id) } }
        ))
        .toggleStyle(.checkbox)
        .labelsHidden()
      }
      Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 22, height: 22)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(file.name).lineLimit(1).truncationMode(.middle)
          if keep {
            Text("Keep").font(.caption2.weight(.medium)).foregroundStyle(.green)
              .padding(.horizontal, 5).padding(.vertical, 1)
              .background(Capsule().fill(Color.green.opacity(0.14)))
          }
        }
        Text(shortPath((file.path as NSString).deletingLastPathComponent))
          .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      }
      Spacer()
      Button {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
      } label: {
        Image(systemName: "magnifyingglass")
      }
      .buttonStyle(.borderless)
      .help("Show in Finder")
    }
    .padding(.vertical, 2)
  }

  func shortPath(_ path: String) -> String {
    path.hasPrefix(Storage.home + "/") ? "~" + path.dropFirst(Storage.home.count) : path
  }
}

struct GhostFilesView: View {
  @Environment(AppModel.self) private var model
  @State private var folder: String?
  @State private var confirming = false

  var folders: [String] {
    Array(Set(model.ghostFiles.map(\.folder))).sorted()
  }

  var shown: [GhostFile] {
    model.ghostFiles.filter { folder == nil || $0.folder == folder }
  }

  var body: some View {
    Form {
      Section {
        HStack(alignment: .top, spacing: 14) {
          Image(systemName: "questionmark.folder").font(.title).foregroundStyle(.tint)
          VStack(alignment: .leading, spacing: 3) {
            Text("Data left behind by uninstalled apps").font(.headline)
            Text("Looks inside your Library for files named after apps that are no longer installed. Apple files, RemoveMacAI, and shared folders are skipped, and nothing moves until you pick it.")
              .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          if model.scanningGhostFiles { ProgressView().controlSize(.small) } else { Button("Scan Again") { model.scanGhostFiles() } }
        }
        .padding(.vertical, 4)
        if !folders.isEmpty {
          Picker("Folder", selection: $folder) {
            Text("All Folders").tag(String?.none)
            ForEach(folders, id: \.self) { Text(L($0)).tag(String?.some($0)) }
          }
        }
      }

      Section {
        if model.scanningGhostFiles && model.ghostFiles.isEmpty {
          HStack {
            ProgressView().controlSize(.small)
            Text("Looking through Library…").foregroundStyle(.secondary)
          }
        } else if model.ghostFilesScanned && shown.isEmpty {
          Text("No leftover files found.").foregroundStyle(.secondary)
        }
        ForEach(shown) { file in row(file) }
      } header: {
        if !shown.isEmpty {
          Text("\(shown.count) items, \(UISize.of(shown.reduce(0) { $0 + $1.bytes })) in all").textCase(nil)
        }
      }

      Section {
        HStack {
          if let message = model.ghostFilesMessage {
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          } else {
            Text(model.ghostFilesChosen.isEmpty
              ? "Nothing selected"
              : "Selected: \(UISize.of(model.chosenGhostFiles.reduce(0) { $0 + $1.bytes }))").monospacedDigit()
          }
          Spacer()
          if model.trashingGhostFiles { ProgressView().controlSize(.small) }
          Button("Move to Trash…") { confirming = true }
            .buttonStyle(.borderedProminent)
            .disabled(model.ghostFilesChosen.isEmpty || model.trashingGhostFiles)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Ghost Files")
    .task { if !model.ghostFilesScanned && !model.scanningGhostFiles { model.scanGhostFiles() } }
    .confirmationDialog("Move \(model.chosenGhostFiles.count) items to the Trash?", isPresented: $confirming) {
      Button("Move to Trash", role: .destructive) { model.trashChosenGhostFiles() }
    } message: {
      Text("That is \(UISize.of(model.chosenGhostFiles.reduce(0) { $0 + $1.bytes })). You can put them back from the Trash until you empty it.")
    }
  }

  func row(_ file: GhostFile) -> some View {
    HStack(spacing: 10) {
      Toggle("", isOn: Binding(
        get: { model.ghostFilesChosen.contains(file.id) },
        set: { if $0 { model.ghostFilesChosen.insert(file.id) } else { model.ghostFilesChosen.remove(file.id) } }
      ))
      .toggleStyle(.checkbox)
      .labelsHidden()
      VStack(alignment: .leading, spacing: 2) {
        Text(file.bundleID).lineLimit(1).truncationMode(.middle)
        Text(shortPath(file.path))
          .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      }
      Spacer()
      Text(UISize.of(file.bytes)).monospacedDigit().foregroundStyle(.secondary)
      Button {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
      } label: {
        Image(systemName: "magnifyingglass")
      }
      .buttonStyle(.borderless)
      .help("Show in Finder")
    }
    .padding(.vertical, 2)
  }

  func shortPath(_ path: String) -> String {
    path.hasPrefix(Storage.home + "/") ? "~" + path.dropFirst(Storage.home.count) : path
  }
}

struct UninstallView: View {
  @Environment(AppModel.self) private var model
  @State private var search = ""
  @State private var confirming = false

  var shown: [InstalledApp] {
    let q = search.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return model.installedApps }
    return model.installedApps.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.bundleID.localizedCaseInsensitiveContains(q) }
  }

  var body: some View {
    Form {
      Section {
        TextField("Search apps", text: $search)
          .textFieldStyle(.roundedBorder)
        if model.loadingApps && model.installedApps.isEmpty {
          ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        } else if shown.isEmpty {
          Text("No apps to uninstall.").foregroundStyle(.secondary)
        } else {
          ScrollView {
            LazyVStack(spacing: 2) {
              ForEach(shown) { app in
                Button { model.chooseApp(app) } label: {
                  HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                      .resizable().frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                      Text(app.name)
                      Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                  }
                  .padding(.vertical, 4)
                  .padding(.horizontal, 8)
                  .contentShape(Rectangle())
                  .background(
                    RoundedRectangle(cornerRadius: 6)
                      .fill(model.uninstallTarget == app ? Color.accentColor.opacity(0.18) : .clear))
                }
                .buttonStyle(.plain)
              }
            }
          }
          .frame(height: 260)
        }
      } header: {
        HStack {
          Text("Removes an app together with the settings, caches and background items it left in Library. Everything goes to the Trash.").textCase(nil)
          Spacer()
          if model.loadingApps { ProgressView().controlSize(.small) } else { Button("Refresh") { model.loadApps() }.buttonStyle(.link) }
        }
      }

      if let app = model.uninstallTarget {
        Section {
          if model.findingLeftovers {
            HStack {
              ProgressView().controlSize(.small)
              Text("Looking for what \(app.name) left…").foregroundStyle(.secondary)
            }
          } else if model.leftovers.isEmpty {
            Text("Nothing of \(app.name) is left on this Mac.").foregroundStyle(.secondary)
          }
          ForEach(model.leftovers) { item in
            HStack(alignment: .top, spacing: 10) {
              Toggle("", isOn: Binding(
                get: { model.leftoversChosen.contains(item.id) },
                set: { if $0 { model.leftoversChosen.insert(item.id) } else { model.leftoversChosen.remove(item.id) } }
              ))
              .toggleStyle(.checkbox)
              .labelsHidden()
              VStack(alignment: .leading, spacing: 2) {
                Text(title(item))
                Text(shortPath(item.path)).font(.caption.monospaced()).foregroundStyle(.secondary)
                  .lineLimit(1).truncationMode(.middle)
              }
              Spacer()
              Text(UISize.of(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
          }
        } header: {
          Text("\(app.name) and what it left").textCase(nil)
        }
        Section {
          HStack {
            if let message = model.uninstallMessage, !message.isEmpty {
              Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
              Text(model.leftoversChosen.isEmpty ? "Nothing selected" : "Selected: \(UISize.of(model.chosenLeftoverBytes))").monospacedDigit()
            }
            Spacer()
            if model.uninstalling { ProgressView().controlSize(.small) }
            Button("Uninstall…") { confirming = true }
              .buttonStyle(.borderedProminent)
              .disabled(model.leftoversChosen.isEmpty || model.uninstalling || model.findingLeftovers)
          }
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Uninstall Apps")
    .task { if model.installedApps.isEmpty { model.loadApps() } }
    .confirmationDialog("Uninstall \(model.uninstallTarget?.name ?? "")?", isPresented: $confirming) {
      Button("Move to Trash", role: .destructive) { model.uninstallChosen() }
    } message: {
      Text("RemoveMacAI quits the app first, then moves about \(UISize.of(model.chosenLeftoverBytes)) to the Trash. Items only an administrator can move ask for your password.")
    }
  }

  func title(_ item: AppLeftover) -> String {
    switch item.kind {
    case .app: return L("The app")
    case .agent, .daemon: return L("Background item")
    case .file:
      let parts = item.path.split(separator: "/").map(String.init)
      let library = parts.firstIndex(of: Uninstaller.libraryFolder)
      guard let i = library, i + 1 < parts.count else { return L("Data") }
      return L(parts[i + 1])
    }
  }

  func shortPath(_ path: String) -> String {
    path.hasPrefix(Storage.home + "/") ? "~" + path.dropFirst(Storage.home.count) : path
  }
}

// MARK: - Undo

struct ChangesView: View {
  @Environment(AppModel.self) private var model
  @State private var confirming = false

  var body: some View {
    Form {
      Section("Profile") {
        if model.snapshot.profile.on {
          LabeledContent("RemoveMacAI profile", value: L("Installed"))
          if model.currentAI != nil { Label("Apple Intelligence off", systemImage: "apple.intelligence") }
          ForEach(model.snapshot.profile.tweaks.sorted(), id: \.self) { id in
            Label(Tweaks.tweak(id).map { L($0.title) } ?? id, systemImage: "lock.fill")
          }
        } else {
          Text("Not installed.").foregroundStyle(.secondary)
        }
      }
      Section("Other changes") {
        let rows = groupedEntries
        if rows.isEmpty {
          Text("None.").foregroundStyle(.secondary)
        }
        ForEach(rows) { row in
          HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              Text(title(row.id))
              ForEach(row.keys, id: \.self) { key in
                Text(key).font(.caption.monospaced()).foregroundStyle(.tertiary)
              }
            }
            Spacer()
            Text(row.date, style: .date).foregroundStyle(.secondary)
            if Engine.canRevert(row.id) {
              if model.undoingID == row.id {
                ProgressView().controlSize(.small)
              } else {
                Button(L("Undo")) { model.undoItem(row.id) }
                  .disabled(model.undoingID != nil)
              }
            }
          }
          .padding(.vertical, 2)
        }
      }
      Section {
        HStack {
          Text("Puts every setting back as it was before RemoveMacAI changed it, and removes the profile.")
            .foregroundStyle(.secondary)
          Spacer()
          Button("Undo Everything…", role: .destructive) { confirming = true }
            .disabled((!model.snapshot.profile.on && model.journal.entries.isEmpty) || model.undoingID != nil)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Undo")
    .confirmationDialog("Undo everything RemoveMacAI changed?", isPresented: $confirming) {
      Button("Undo Everything", role: .destructive) { model.undoEverything() }
    } message: {
      Text("macOS asks you to remove the profile in System Settings. Deleted models download again when a feature needs them, and files in the Trash stay there.")
    }
  }

  private struct EntryGroup: Identifiable {
    let id: String
    let keys: [String]
    let date: Date
  }

  private var groupedEntries: [EntryGroup] {
    Dictionary(grouping: model.journal.entries, by: { $0.value.tweak })
      .map { id, items in
        EntryGroup(
          id: id,
          keys: items.map(\.key).sorted(),
          date: items.map(\.value.date).max() ?? .distantPast)
      }
      .sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
  }

  func title(_ id: String) -> String {
    if let t = Tweaks.tweak(id) { return L(t.title) }
    if let item = model.background.first(where: { $0.id == id }) { return String(localized: "Background item: \(item.owner)") }
    return id
  }
}

struct Footer: View {
  let text: LocalizedStringKey
  init(_ text: LocalizedStringKey) { self.text = text }

  var body: some View {
    Text(text)
      .font(.callout)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// What each Apple Intelligence feature does, in a line, so people know what
/// they keep or lose.
enum FeatureBlurbs {
  static let text: [String: String] = [
    "siri": "The voice assistant. Keep it and basic Siri still works without the big models.",
    "chatgpt": "Lets Siri and Writing Tools hand requests to ChatGPT.",
    "writing-tools": "Rewrites, proofreads and summarizes text you select.",
    "genmoji": "Makes new emoji from a description.",
    "image-playground": "Generates pictures from a prompt.",
    "mail": "Summarizes emails and suggests replies in Mail.",
    "notification-summaries": "Condenses a stack of notifications into one line.",
    "messages-summaries": "Summarizes long conversations in Messages.",
    "safari-summaries": "Summarizes web pages in Safari.",
    "notes-summaries": "Summarizes recordings and transcripts in Notes.",
    "inline-predictions": "Suggests the rest of a word or sentence as you type.",
    "spatial-photos": "Turns flat photos into 3D spatial scenes.",
    "photos-clean-up": "Removes objects from photos in Photos.",
    "xcode-completion": "Predicts code as you type in Xcode.",
  ]
}
