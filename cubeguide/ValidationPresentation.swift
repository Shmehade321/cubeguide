import CubeCore
import CubeScan
import SwiftUI

func validationMessage(_ issue: ValidationIssue, palette: CenterPalette?) -> String {
  func name(_ face: Face) -> String {
    palette?.colors[Int(face.rawValue)].title ?? face.title
  }
  switch issue {
  case .colorCount(let face, let actual):
    return "\(name(face)) appears \(actual) times; it needs 9 stickers."
  case .center(let face, _): return "Check the center assigned to \(face.title)."
  case .cornerIdentity:
    return "A corner has an impossible color combination. Check the three stickers of each corner."
  case .duplicateCorner: return "Two corners describe the same piece. Check the corner colors."
  case .edgeIdentity:
    return "An edge has an impossible color combination. Check the two stickers of each edge."
  case .duplicateEdge: return "Two edges describe the same piece. Check the edge colors."
  case .cornerOrientation:
    return
      "The corner orientations are inconsistent. Check each corner's three stickers and whether any face was entered rotated."
  case .edgeOrientation:
    return
      "The edge orientations are inconsistent. Check each edge's two stickers and whether any face was entered rotated."
  case .permutationParity:
    return
      "The arrangement of edges and corners is inconsistent. Double-check opposite faces and face orientations."
  }
}

/// Returns human-readable count mismatches across all six colors when any color count is off.
func colorCountSummary(for facelets: Facelets, palette: CenterPalette?) -> [String] {
  CubeValidation.colorCounts(in: facelets).compactMap { entry in
    guard entry.count != 9 else { return nil }
    let name = palette?.colors[Int(entry.face.rawValue)].title ?? entry.face.title
    let delta = entry.count - 9
    if delta > 0 {
      return "\(name): \(entry.count)/9 (\(delta) extra)"
    } else {
      return "\(name): \(entry.count)/9 (\(-delta) missing)"
    }
  }
}

struct CalculationView: View {
  let cancel: () -> Void
  @State private var started = ContinuousClock.now

  var body: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 12) {
          ProgressView()
            .controlSize(.regular)
            .tint(Color.accentColor)
          VStack(alignment: .leading, spacing: 2) {
            Text("Calculating…").font(.title3.bold())
            TimelineView(.periodic(from: .now, by: 1)) { _ in
              Text("\(max(0, started.duration(to: .now).components.seconds)) seconds elapsed")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
          }
        }
        Text("The verified offline solver is searching. Your entered colors stay safely saved on this iPhone.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
        CTAButton("Cancel", identifier: "solve.cancel", kind: .secondary, action: cancel)
      }
      .card()
    }
  }
}
