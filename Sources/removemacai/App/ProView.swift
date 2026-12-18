import SwiftUI

struct ProView: View {
  @State private var state = Pro.load()
  @State private var problem: String?

  var body: some View {
    form.navigationTitle("RemoveMacAI Pro")
  }

  var form: some View {
    Form {
      Section {
        Text("Pro keeps your Mac the way you set it up. After a macOS update it puts back the settings the update reset, and every Sunday it moves files that rebuild themselves to the Trash.")
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Section("Keep It That Way") {
        Toggle("Put settings back after macOS updates", isOn: Binding(
          get: { state.watch },
          set: { on in change { Pro.setWatch(on) } }))
        Toggle("Clean up every Sunday", isOn: Binding(
          get: { !state.weeklyClean.isEmpty },
          set: { on in change { Pro.setWeeklyClean(on ? Pro.cleanable : []) } }))
        Text("The clean-up moves Xcode build data and device support, iPhone and iPad updates, and old macOS installers to the Trash. It never asks for your password.")
          .font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Section {
        Text("I make RemoveMacAI by myself in my spare time. If it was useful to you, you can sponsor it on GitHub.")
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Link("Sponsor on GitHub", destination: URL(string: "https://github.com/sponsors/omlahore")!)
      }
      if let problem {
        Section { Text(problem).foregroundStyle(.orange).textSelection(.enabled) }
      }
    }
    .formStyle(.grouped)
  }

  func change(_ body: () -> String?) {
    problem = body().map(localizedMessage)
    state = Pro.load()
  }

}
