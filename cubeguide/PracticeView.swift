import CubeSession
import SwiftUI

struct PracticeView: View {
  let preferences: AppPreferences
  @Environment(\.dismiss) private var dismiss
  @State private var practice: PracticeSession?
  @State private var presentation = GuidePresentation()
  @State private var failed = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Text("Practice example—not your scanned cube")
          .font(.caption.weight(.semibold))
          .foregroundStyle(Color.accentColor)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("practice.banner")
        Spacer(minLength: 8)
        Button("Exit practice") {
          practice?.close()
          dismiss()
        }
        .font(.caption.weight(.bold))
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(minHeight: 44)
        .accessibilityIdentifier("practice.exit")
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 4)
      .frame(maxWidth: .infinity)
      .background(Color.appAccentSoft)
      .overlay(alignment: .bottom) { Divider() }

      if let practice {
        ContentView(controller: practice.controller, isPractice: true, presentation: presentation)
      } else if failed {
        ContentUnavailableView(
          "Couldn't open practice", systemImage: "exclamationmark.triangle",
          description: Text("Your real cube is unchanged. Exit and try again."))
      } else {
        ProgressView("Opening example…").frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task {
      do {
        let opened = try await PracticeSession.start(preferences: preferences, playback: presentation)
        guard !Task.isCancelled else { opened.close(); return }
        presentation.bind(opened.controller)
        practice = opened
      } catch {
        if !Task.isCancelled { failed = true }
      }
    }
    .onDisappear { practice?.close() }
  }
}
