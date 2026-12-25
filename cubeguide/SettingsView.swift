import CubeSession
import SwiftUI

struct SettingsView: View {
  let controller: SessionController
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
  @State private var confirmingDelete = false

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Toggle("Narration", isOn: preference(\.narration))
            .accessibilityIdentifier("settings.narration")
          Toggle("Sound effects", isOn: preference(\.effects))
            .accessibilityIdentifier("settings.effects")
          Toggle("Haptics", isOn: preference(\.haptics))
            .accessibilityIdentifier("settings.haptics")
        } header: {
          Text("Sound and feedback")
        } footer: {
          Text("Spoken narration runs offline on your iPhone and automatically steps aside when VoiceOver is active.")
        }
        .disabled(!controller.canSavePreferences)

        Section {
          Picker("Speed", selection: preference(\.speed)) {
            Text("Slow").tag(GuideSpeed.slow)
            Text("Normal").tag(GuideSpeed.normal)
            Text("Fast").tag(GuideSpeed.fast)
          }
          .accessibilityIdentifier("settings.speed")

          Toggle("Beginner front-only regrips", isOn: preference(\.frontOnlyRegrips))
            .accessibilityIdentifier("settings.frontOnlyRegrips")

          Toggle("Show move notation", isOn: preference(\.showMoveNotation))
            .accessibilityIdentifier("settings.notation")

          Toggle("Auto-play step animations", isOn: preference(\.autoPlaySteps))
            .accessibilityIdentifier("settings.autoPlay")

          Toggle(
            "Show color labels",
            isOn: Binding(
              get: { controller.preferences.colorLabelsEnabled(differentiateWithoutColor: differentiate) },
              set: { value in
                var next = controller.preferences
                next.showColorLabels = value
                controller.savePreferences(next)
              }
            )
          )
          .disabled(differentiate)
          .accessibilityIdentifier("settings.labels")

          if differentiate {
            Text("Color labels stay on while Differentiate Without Color is enabled.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        } header: {
          Text("Guidance")
        } footer: {
          Text("Direct 3D moves are shorter (~20 steps). Turn on Beginner front-only regrips to rotate every move to the front face before turning. Applies to newly generated solutions.")
        }
        .disabled(!controller.canSavePreferences)

        if controller.preferencesStatus == .saving {
          ProgressView("Saving settings…")
        } else if !controller.canSavePreferences {
          Text("Settings can be changed once the current operation finishes.")
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("settings.unavailable")
        }
        if controller.preferencesStatus == .failed {
          Section {
            Text("The settings save couldn't be confirmed. Retry to apply your change.")
            Button("Retry save") { controller.retryPreferences() }
              .disabled(!controller.canSavePreferences)
              .accessibilityIdentifier("settings.retry")
          }
        }

        Section {
          HStack {
            Text("Recorded events")
            Spacer()
            Text("\(controller.diagnostics.count) of \(DiagnosticsArchive.maximumRecords)")
              .foregroundStyle(.secondary)
          }
          .accessibilityIdentifier("settings.diagnosticsCount")
          Button("Delete local data", role: .destructive) { confirmingDelete = true }
            .accessibilityIdentifier("settings.delete")
        } header: {
          Text("Local data")
        } footer: {
          Text("Removes saved colors, guidance, and local diagnostics and resets all preferences on this iPhone.")
        }
      }
      .navigationTitle("Settings")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }.accessibilityIdentifier("settings.done")
        }
      }
      .alert("Delete all local data?", isPresented: $confirmingDelete) {
        Button("Cancel", role: .cancel) {}
        Button("Delete local data", role: .destructive) {
          if controller.send(.deleteLocalData(confirmed: true)) == .accepted { dismiss() }
        }
        .accessibilityIdentifier("settings.delete.confirm")
      } message: {
        Text("Your saved cube, guide, and local diagnostics will be removed and settings reset to their defaults. This cannot be undone.")
      }
    }
  }

  private func preference<Value>(_ key: WritableKeyPath<AppPreferences, Value>) -> Binding<Value> {
    Binding(
      get: { controller.preferences[keyPath: key] },
      set: { value in
        var next = controller.preferences
        next[keyPath: key] = value
        controller.savePreferences(next)
      })
  }
}
