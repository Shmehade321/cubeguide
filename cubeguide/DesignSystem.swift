import CubeScan
import SwiftUI
import UIKit

/// Native Apple-craft visual language: adaptive neutral surfaces with an understated
/// Ink/Indigo accent so the six physical cube colors remain the visual hero.
extension Color {
  static let appCanvas = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.043, green: 0.051, blue: 0.071, alpha: 1)
        : UIColor(red: 0.961, green: 0.965, blue: 0.973, alpha: 1)
    })

  static let appSurface = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.086, green: 0.098, blue: 0.133, alpha: 1)
        : UIColor.white
    })

  static let appSurfaceSubtle = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.129, green: 0.149, blue: 0.204, alpha: 1)
        : UIColor(red: 0.933, green: 0.941, blue: 0.961, alpha: 1)
    })

  static let appBorder = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor.white.withAlphaComponent(0.09)
        : UIColor(red: 0.059, green: 0.090, blue: 0.165, alpha: 0.08)
    })

  static let appAccentSoft = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.388, green: 0.400, blue: 0.945, alpha: 0.18)
        : UIColor(red: 0.216, green: 0.188, blue: 0.639, alpha: 0.10)
    })

  /// High-contrast foreground ink for text/icons placed directly on `Color.accentColor`
  /// (9.94:1 Light on #3730A3, 5.99:1 Dark on #818CF8 — both exceed WCAG AA 4.5:1).
  static let appAccentInk = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.059, green: 0.090, blue: 0.165, alpha: 1)
        : UIColor.white
    })

  static let appSuccess = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.290, green: 0.871, blue: 0.502, alpha: 1)
        : UIColor(red: 0.082, green: 0.502, blue: 0.239, alpha: 1)
    })

  static let appWarning = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1)
        : UIColor(red: 0.573, green: 0.251, blue: 0.055, alpha: 1)
    })

  /// High-contrast foreground ink for text/icons placed directly on top of `appWarning`.
  static let appWarningInk = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.059, green: 0.090, blue: 0.165, alpha: 1)
        : UIColor.white
    })
}

extension UIColor {
  static func sceneCanvas(for colorScheme: ColorScheme) -> UIColor {
    colorScheme == .dark
      ? UIColor(red: 0.095, green: 0.110, blue: 0.150, alpha: 1)
      : UIColor(red: 0.945, green: 0.953, blue: 0.969, alpha: 1)
  }
}

/// High-contrast WCAG-safe cube sticker colors (≥ 4.5:1 label ink contrast on all six faces).
extension CubeColor {
  var title: String { rawValue.capitalized }

  var usesLightText: Bool {
    switch self {
    case .red, .blue, .green: true
    case .white, .yellow, .orange: false
    }
  }

  var labelForeground: Color {
    usesLightText ? .white : Color(red: 0.059, green: 0.090, blue: 0.165)
  }

  var swatch: Color {
    let rgb: (Double, Double, Double)
    switch self {
    case .white: rgb = (248, 250, 252)
    case .yellow: rgb = (250, 204, 21)
    case .red: rgb = (185, 28, 28)
    case .orange: rgb = (234, 88, 12)
    case .blue: rgb = (29, 78, 216)
    case .green: rgb = (21, 128, 61)
    }
    return Color(.sRGB, red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255, opacity: 1)
  }
}

/// Elevated adaptive card with subtle hairline border and soft shadow.
struct CardStyle: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme

  func body(content: Content) -> some View {
    content
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .stroke(Color.appBorder, lineWidth: 1)
      )
      .shadow(
        color: colorScheme == .dark ? .clear : Color.black.opacity(0.045),
        radius: 10, x: 0, y: 3)
  }
}

/// Full-width call to action using refined native button styles.
struct CTAButton: View {
  enum Kind { case primary, secondary }
  let title: String
  let symbol: String?
  let identifier: String?
  let kind: Kind
  let role: ButtonRole?
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isEnabled) private var isEnabled

  init(
    _ title: String, symbol: String? = nil, identifier: String? = nil,
    kind: Kind, role: ButtonRole? = nil, action: @escaping () -> Void
  ) {
    self.title = title
    self.symbol = symbol
    self.identifier = identifier
    self.kind = kind
    self.role = role
    self.action = action
  }

  var body: some View {
    Group {
      if kind == .primary {
        button.buttonStyle(.borderedProminent)
      } else {
        button.buttonStyle(.bordered)
      }
    }
    .controlSize(.large)
    .buttonBorderShape(.roundedRectangle(radius: 14))
    .modifier(OptionalIdentifier(identifier))
  }

  private var buttonLabel: some View {
    HStack(spacing: 8) {
      if let symbol {
        Image(systemName: symbol)
          .fontWeight(.semibold)
          .accessibilityHidden(true)
      }
      Text(title)
        .fontWeight(.semibold)
        .lineLimit(textSize.isAccessibilitySize ? nil : 1)
        .minimumScaleFactor(textSize.isAccessibilitySize ? 1.0 : 0.85)
    }
    .frame(maxWidth: .infinity, minHeight: 50)
  }

  private var button: some View {
    Button(role: role, action: action) {
      if kind == .primary && role != .destructive && isEnabled {
        buttonLabel.foregroundStyle(Color.appAccentInk)
      } else {
        buttonLabel
      }
    }
  }
}

private struct OptionalIdentifier: ViewModifier {
  let identifier: String?
  init(_ identifier: String?) { self.identifier = identifier }
  func body(content: Content) -> some View {
    if let identifier {
      content.accessibilityIdentifier(identifier)
    } else {
      content
    }
  }
}

/// A tappable menu row inside a card (44-point target, tinted icon tile, optional subtitle, chevron).
struct MenuRow: View {
  let title: String
  let subtitle: String?
  let symbol: String
  let identifier: String
  let role: ButtonRole?
  let action: () -> Void

  init(
    _ title: String, subtitle: String? = nil, symbol: String, identifier: String,
    role: ButtonRole? = nil, action: @escaping () -> Void
  ) {
    self.title = title
    self.subtitle = subtitle
    self.symbol = symbol
    self.identifier = identifier
    self.role = role
    self.action = action
  }

  var body: some View {
    Button(role: role, action: action) {
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(role == .destructive ? Color.red.opacity(0.12) : Color.appAccentSoft)
          Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(role == .destructive ? Color.red : Color.accentColor)
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.body.weight(.medium))
            .foregroundStyle(role == .destructive ? Color.red : Color.primary)
          if let subtitle {
            Text(subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        Spacer()
        Image(systemName: "chevron.right")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(identifier)
  }
}

/// Scrollable screen scaffold with adaptive canvas background and consistent rhythm.
struct ScreenScaffold<Content: View>: View {
  let content: Content
  init(@ViewBuilder content: () -> Content) { self.content = content() }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        content
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.top, 12)
      .padding(.bottom, 28)
    }
    .background(Color.appCanvas.ignoresSafeArea())
  }
}

extension View {
  func card() -> some View { modifier(CardStyle()) }
}
