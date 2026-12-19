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
        let warningCount = report.warnings
        HStack(spacing: 6) {
          Image(systemName: warningCount == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(warningCount == 0 ? .green : .orange)
          Text(warningCount == 0 ? "Health check passed" : "\(warningCount) issues found")
            .font(.caption)
            .foregroundStyle(.secondary)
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

  private func openMainWindow() {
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
