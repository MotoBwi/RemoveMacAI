import AppKit
import SwiftUI

/// Lightweight menu bar companion showing Apple Intelligence status,
/// update drift alerts, and quick actions without keeping the main window open.
struct MenuBarGuardView: View {
  static let enabledKey = "ShowMenuBarGuard"

  @Environment(AppModel.self) private var model
  @Environment(\.openWindow) private var openWindow
  @State private var doctorReport: Doctor.Report?
  @State private var checkingDoctor = false

  var aiOff: Bool { model.currentAI != nil }
  var hasDrift: Bool { !model.updateReset.isEmpty }

  static func isEnabled() -> Bool {
    if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
    return UserDefaults.standard.bool(forKey: enabledKey)
  }

  static func statusSymbol(aiOff: Bool, hasDrift: Bool) -> String {
    if hasDrift { return "exclamationmark.shield.fill" }
    return aiOff ? "checkmark.shield.fill" : "shield"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Image(systemName: Self.statusSymbol(aiOff: aiOff, hasDrift: hasDrift))
          .font(.title2)
          .foregroundStyle(hasDrift ? .orange : (aiOff ? .green : .secondary))
        VStack(alignment: .leading, spacing: 2) {
          Text("RemoveMacAI").font(.headline)
          Text(statusSubtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }

      if hasDrift {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          Text("\(model.updateReset.count) settings reset after update")
            .font(.caption.weight(.medium))
          Spacer()
          Button("Review") {
            openMainWindow()
            model.putBackUpdateReset()
          }
          .buttonStyle(.link)
          .font(.caption)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
      }

      if let report = doctorReport {
        let problems = report.checks.filter { $0.status == .warn }
        if problems.isEmpty {
          HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text("Health check passed").font(.caption).foregroundStyle(.secondary)
          }
        } else {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(problems, id: \.id) { check in
              Button { open(check) } label: {
                HStack(alignment: .top, spacing: 6) {
                  Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                  VStack(alignment: .leading, spacing: 1) {
                    Text(L(check.title)).font(.caption.weight(.semibold))
                    Text(L(check.detail)).font(.caption).foregroundStyle(.secondary)
                      .fixedSize(horizontal: false, vertical: true)
                  }
                  Spacer(minLength: 0)
                  Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(6)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.10)))
              }
              .buttonStyle(.plain)
              .help("Open the page that fixes this")
            }
          }
        }
      }

      Divider()

      VStack(spacing: 4) {
        menuButton("Open RemoveMacAI", systemImage: "macwindow") {
          openMainWindow()
        }
        menuButton("Run Health Check", systemImage: "stethoscope", busy: checkingDoctor) {
          runDoctor()
        }
        menuButton("Check for Updates…", systemImage: "arrow.down.circle") {
          AppDelegate.checkForUpdates()
        }
      }

      Divider()

      VStack(spacing: 4) {
        menuButton("Hide Menu Bar Icon", systemImage: "eye.slash") {
          UserDefaults.standard.set(false, forKey: Self.enabledKey)
          // Without the menu bar icon the app needs its window and Dock icon to stay reachable.
          if !NSApp.windows.contains(where: { $0.isVisible && AppDelegate.isMainWindow($0) }) { openMainWindow() }
        }
        menuButton("Quit RemoveMacAI", systemImage: "power") {
          NSApp.terminate(nil)
        }
      }
    }
    .padding(14)
    .frame(width: 260)
  }

  private var statusSubtitle: String {
    if !aiOff {
      return model.modelTotal > 0
        ? String(localized: "Apple Intelligence is on (\(UISize.of(model.modelTotal)))")
        : L("Apple Intelligence is on")
    }
    if model.currentAI?.isEmpty == false {
      return L("Apple Intelligence is partly off")
    }
    return L("Apple Intelligence is off")
  }

  /// The page of the main window that shows and fixes what a check found.
  static func page(for checkID: String) -> Page {
    switch checkID {
    case "apple-intelligence": return .intelligence
    case "knowledge-graph": return .group(.privacy)
    case "leftover-background-items": return .background
    case "leftover-permissions": return .permissions
    default: return .changes
    }
  }

  private func open(_ check: DoctorCheck) {
    let page = Self.page(for: check.id)
    if page != .intelligence && page != .changes && !model.showMoreTools { model.setMoreTools(true) }
    model.page = page
    openMainWindow()
  }

  private func openMainWindow() {
    AppDelegate.showInDock()
    openWindow(id: "main")
    NSApp.activate(ignoringOtherApps: true)
  }

  private func runDoctor() {
    guard !checkingDoctor else { return }
    checkingDoctor = true
    Task.detached(priority: .userInitiated) {
      let report = Doctor.run()
      await MainActor.run {
        self.doctorReport = report
        self.checkingDoctor = false
      }
    }
  }

  private func menuButton(
    _ title: LocalizedStringKey,
    systemImage: String,
    busy: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if busy {
          ProgressView().controlSize(.small).frame(width: 16, height: 16)
        } else {
          Image(systemName: systemImage).frame(width: 16)
        }
        Text(title)
        Spacer()
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
