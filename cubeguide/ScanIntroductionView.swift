import SwiftUI

struct ScanIntroductionView: View {
  let start: () -> Void
  let enterManually: () -> Void
  let cancel: () -> Void

  var body: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 6) {
        Text("Scan your cube")
          .font(.largeTitle.bold())
          .accessibilityAddTraits(.isHeader)
        Text("Show all six faces without turning any layer.")
          .font(.title3)
          .foregroundStyle(.secondary)
      }
      .padding(.top, 4)

      VStack(spacing: 12) {
        introStep(
          number: 1, title: "Hold the whole cube", symbol: "camera.viewfinder",
          detail: "Fit one complete face inside the grid and keep the named neighbor at the top.",
          identifier: "scan.intro.wholeCube")
        introStep(
          number: 2, title: "Show all six faces", symbol: "rotate.3d",
          detail: "Rotate the whole cube between pictures. Do not turn any layer.",
          identifier: "scan.intro.sixFaces")
        introStep(
          number: 3, title: "Review every color", symbol: "square.grid.3x3.fill",
          detail: "Clear stickers classify automatically. Tap any flagged tile to confirm or paint it.",
          identifier: "scan.intro.review")
      }

      HStack(spacing: 10) {
        Image(systemName: "hand.raised.fill")
          .foregroundStyle(Color.accentColor)
          .accessibilityHidden(true)
        Text("Camera access is requested only after you start. Photos are never stored.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 4)

      VStack(spacing: 10) {
        CTAButton(
          "Start scanning", symbol: "camera", identifier: "scan.start", kind: .primary,
          action: start
        )
        CTAButton(
          "Enter colors manually", symbol: "square.grid.3x3", identifier: "scan.manualFallback",
          kind: .secondary, action: enterManually
        )
        Button("Not now", action: cancel)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 44)
          .accessibilityIdentifier("scan.cancelIntro")
      }
    }
  }

  private func introStep(
    number: Int, title: String, symbol: String, detail: String, identifier: String
  ) -> some View {
    HStack(alignment: .top, spacing: 14) {
      ZStack {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(Color.appAccentSoft)
        Image(systemName: symbol)
          .font(.system(size: 26, weight: .semibold))
          .foregroundStyle(Color.accentColor)
      }
      .frame(width: 58, height: 58)
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 4) {
        Text("\(number). \(title)")
          .font(.headline)
        Text(detail)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .card()
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(identifier)
  }
}
