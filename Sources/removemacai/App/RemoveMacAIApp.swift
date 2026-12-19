import AppKit
import SwiftUI

struct RemoveMacAIApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate
  @State private var model = AppModel()
  @AppStorage(MenuBarGuardView.enabledKey) private var showMenuBarGuard = true

  var body: some Scene {
    Window("RemoveMacAI", id: "main") {
      ContentView()
        .environment(model)
        .frame(minWidth: 860, minHeight: 600)
        .tint(.indigo)
    }
    .defaultSize(width: 1000, height: 700)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandGroup(replacing: .appInfo) {
        Button("About RemoveMacAI") { AppDelegate.showAbout() }
        Button("Check for Updates…") { AppDelegate.checkForUpdates() }
        Toggle("Check for updates every week", isOn: $model.weeklyUpdates)
        Toggle("Show in Menu Bar", isOn: $showMenuBarGuard)
        Menu("Appearance") {
          ForEach(AppAppearance.allCases) { mode in
            Button {
              model.appearance = mode
            } label: {
              if model.appearance == mode {
                Label(L(mode.title), systemImage: "checkmark")
              } else {
                Text(L(mode.title))
              }
            }
          }
        }
      }
      CommandGroup(after: .appSettings) {
        Button("Install Command Line Tool…") { AppDelegate.installCommandLineTool() }
      }
      CommandGroup(after: .toolbar) {
        Button("Reload") { model.reload(resetChoices: true) }.keyboardShortcut("r")
      }
      CommandGroup(replacing: .help) {
        Button("How RemoveMacAI Works") { model.openWelcome() }
        Divider()
        Link("RemoveMacAI on GitHub", destination: URL(string: "https://github.com/MotoBwi/RemoveMacAI")!)
        Link("Report a Problem", destination: URL(string: "https://github.com/MotoBwi/RemoveMacAI/issues/new/choose")!)
      }
    }
    MenuBarExtra(
      "RemoveMacAI",
      systemImage: MenuBarGuardView.statusSymbol(aiOff: model.currentAI != nil, hasDrift: !model.updateReset.isEmpty),
      isInserted: $showMenuBarGuard
    ) {
      MenuBarGuardView()
        .environment(model)
        .tint(.indigo)
    }
    .menuBarExtraStyle(.window)
  }
}

// Inside an NSObject subclass `version` resolves to NSObject.version(), not this string.
private let appVersion = version

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    // A bare binary run from Terminal has no bundle, so it must ask to be a real app.
    NSApp.setActivationPolicy(.regular)
    AppModel.shared?.appearance.apply()
    NSApp.activate(ignoringOtherApps: true)
    // Started outside Launch Services (Homebrew, Terminal), SwiftUI never opens the window on its own.
    DispatchQueue.main.async {
      guard !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
      let reopen = NSAppleEventDescriptor(
        eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
        targetDescriptor: NSAppleEventDescriptor(processIdentifier: getpid()),
        returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
      _ = try? reopen.sendEvent(options: [.noReply], timeout: 1)
    }
    Pro.repairAgents()
    watchMainWindow()
    #if DEBUG
      if let dir = ProcessInfo.processInfo.environment["REMOVEMACAI_SNAPSHOTS"] { Snapshots.run(into: dir) }
    #endif
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    !MenuBarGuardView.isEnabled()
  }

  /// With the menu bar icon on, closing the window leaves the app only in the
  /// menu bar: its Dock icon goes away and comes back when a window opens again.
  private func watchMainWindow() {
    let center = NotificationCenter.default
    center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
      let closing = note.object as? NSWindow
      DispatchQueue.main.async { AppDelegate.updateDockIcon(ignoring: closing) }
    }
    center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
      guard let window = note.object as? NSWindow, AppDelegate.isMainWindow(window) else { return }
      AppDelegate.showInDock()
    }
  }

  static func isMainWindow(_ window: NSWindow) -> Bool {
    window.canBecomeMain && !(window is NSPanel)
  }

  /// The Dock icon is shown while a main window is open, or when there is no menu bar icon to come back to.
  static func shouldShowInDock(mainWindowOpen: Bool, menuBarIcon: Bool) -> Bool {
    mainWindowOpen || !menuBarIcon
  }

  static func updateDockIcon(ignoring closing: NSWindow? = nil) {
    let open = NSApp.windows.contains { $0 !== closing && $0.isVisible && isMainWindow($0) }
    if shouldShowInDock(mainWindowOpen: open, menuBarIcon: MenuBarGuardView.isEnabled()) {
      showInDock()
    } else if NSApp.activationPolicy() != .accessory {
      NSApp.setActivationPolicy(.accessory)
    }
  }

  static func showInDock() {
    guard NSApp.activationPolicy() != .regular else { return }
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }

  /// Asks GitHub for the latest release, only when chosen from the menu.
  static func checkForUpdates() {
    Task { @MainActor in
      let alert = NSAlert()
      switch await Updates.latest() {
      case .success(let release) where Updates.isNewer(release.version, than: appVersion):
        alert.messageText = String(localized: "RemoveMacAI \(release.version) is available.")
        let app = SelfUpdate.runningApp()
        let canInstall = app != nil && release.dmg != nil && release.checksum != nil
        alert.informativeText = canInstall
          ? String(localized: "You have \(appVersion). RemoveMacAI downloads the new version, checks it is signed by the same developer and notarized by Apple, then restarts. Your settings and changes stay.")
          : String(localized: "You have \(appVersion). Download the new version from GitHub and replace this app with it.")
        alert.addButton(withTitle: canInstall ? String(localized: "Install and Restart") : String(localized: "Download"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        if canInstall { alert.addButton(withTitle: String(localized: "Release Notes")) }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
          if canInstall, let app { installUpdate(release, app: app) } else { NSWorkspace.shared.open(release.page) }
        case .alertThirdButtonReturn:
          NSWorkspace.shared.open(release.page)
        default:
          break
        }
        return
      case .success:
        alert.messageText = String(localized: "RemoveMacAI is up to date.")
        alert.informativeText = String(localized: "You have \(appVersion), the latest version.")
      case .failure(let error):
        alert.messageText = String(localized: "RemoveMacAI couldn't check for updates.")
        alert.informativeText = error.localizedDescription
      }
      alert.runModal()
    }
  }

  /// Downloads and installs the release with a small progress window, then
  /// restarts the app. A failure leaves the current app as it is.
  static func installUpdate(_ release: Updates.Release, app: URL) {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
    panel.title = String(localized: "Updating RemoveMacAI")
    let spinner = NSProgressIndicator(frame: NSRect(x: 20, y: 36, width: 20, height: 20))
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.startAnimation(nil)
    let label = NSTextField(labelWithString: String(localized: "Downloading RemoveMacAI \(release.version)…"))
    label.frame = NSRect(x: 50, y: 36, width: 290, height: 20)
    panel.contentView?.addSubview(spinner)
    panel.contentView?.addSubview(label)
    panel.center()
    panel.makeKeyAndOrderFront(nil)
    Task.detached {
      do {
        try await SelfUpdate.update(to: release, app: app) { text in
          DispatchQueue.main.async { label.stringValue = text }
        }
        await MainActor.run {
          panel.close()
          SelfUpdate.relaunch(app)
          NSApp.terminate(nil)
        }
      } catch {
        let reason = error.localizedDescription
        await MainActor.run {
          panel.close()
          message(String(localized: "RemoveMacAI couldn't update."), reason)
        }
      }
    }
  }

  /// Links the app's binary into /usr/local/bin, so the app from the zip gets
  /// the removemacai command the installer and Homebrew give. Asks first, and
  /// never replaces a file there that isn't a link.
  static func installCommandLineTool() {
    guard let binary = Bundle.main.executablePath else { return }
    let path = CommandLineTool.path
    let fm = FileManager.default
    if let existing = try? fm.destinationOfSymbolicLink(atPath: path) {
      if existing == binary {
        return message(String(localized: "The removemacai command is already installed."),
          String(localized: "Open Terminal and run removemacai status."))
      }
    } else if fm.fileExists(atPath: path) {
      return message(String(localized: "Something else is already at \(path)."),
        String(localized: "RemoveMacAI left it as it is. Remove it first, then try again."))
    }
    let confirm = NSAlert()
    confirm.messageText = String(localized: "Install the removemacai command?")
    confirm.informativeText = String(localized: "This links \(path) to this app, so you can run removemacai in Terminal. If you move or delete the app, the command stops working. macOS asks for your password.")
    confirm.addButton(withTitle: String(localized: "Install"))
    confirm.addButton(withTitle: String(localized: "Cancel"))
    guard confirm.runModal() == .alertFirstButtonReturn else { return }
    let result = CommandLineTool.link(
      to: binary, prompt: String(localized: "RemoveMacAI needs your password to install the removemacai command."))
    if result.ok {
      message(String(localized: "The removemacai command is installed."),
        String(localized: "Open a new Terminal window and run removemacai status."))
    } else {
      message(String(localized: "The removemacai command wasn't installed."), localizedMessage(Shell.adminError(result)))
    }
  }

  private static func message(_ title: String, _ text: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    alert.runModal()
  }

  static func showAbout() {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style,
    ]
    let credits = NSMutableAttributedString(
      string: String(localized: "Debloats macOS and can undo every change.") + "\n\n" + String(localized: "Made by Bapan Sardar") + "\n",
      attributes: attributes)
    let profile = URL(string: "https://github.com/MotoBwi")!
    var link = attributes
    link[.link] = profile
    credits.append(NSAttributedString(string: (profile.host ?? "") + profile.path, attributes: link))
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationName: "RemoveMacAI",
      .applicationVersion: appVersion,
      .version: "",
      .credits: credits,
    ])
  }
}
