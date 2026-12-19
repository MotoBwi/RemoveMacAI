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
        if !state.weeklyClean.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(Pro.cleanableItems, id: \.id) { item in
              Toggle(L(item.title), isOn: Binding(
                get: { state.weeklyClean.contains(item.id) },
                set: { on in
                  var selected = Set(state.weeklyClean)
                  if on { selected.insert(item.id) } else { selected.remove(item.id) }
                  change { Pro.setWeeklyClean(Pro.cleanable.filter(selected.contains)) }
                }))
                .toggleStyle(.checkbox)
            }
          }
          .padding(.leading, 18)
          .padding(.vertical, 2)
        }
        Text("The clean-up moves Xcode build data and device support, iPhone and iPad updates, and old macOS installers to the Trash. It never asks for your password.")
          .font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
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
