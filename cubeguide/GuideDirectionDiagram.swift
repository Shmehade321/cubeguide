import CubeCore
import CubeScan
import CubeSession
import SwiftUI

/// Shared direction schematic, separate from stickers in either motion mode.
struct GuideDirectionDiagram: View {
  let action: GuideAction
  let palette: CenterPalette
  let after: Bool

  var body: some View {
    let drawing = StaticCubeDrawing(
      state: after ? action.after : action.before,
      pose: after ? action.toPose : action.fromPose, palette: palette)
    let direction = GuideDirectionStroke(action: action)
    HStack(spacing: 12) {
      Canvas { context, size in
        // A separate neutral schematic keeps every comparison sticker readable.
        for sticker in drawing.stickers {
          let shape = polygon(sticker.corners.map { screen($0, size: size, inset: 8) })
          context.stroke(shape, with: .color(.secondary.opacity(0.65)), lineWidth: 0.7)
        }
        let points = direction.points.map { screen($0, size: size, inset: 8) }
        var path = Path()
        if let first = points.first { path.move(to: first) }
        for point in points.dropFirst() { path.addLine(to: point) }
        context.stroke(
          path, with: .color(Color(uiColor: .systemBackground)),
          style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        context.stroke(
          path, with: .color(Color.accentColor),
          style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        if points.count >= 2 {
          let end = points[points.count - 1], previous = points[points.count - 2]
          let dx = end.x - previous.x, dy = end.y - previous.y
          let length = max(0.001, hypot(dx, dy))
          let x = dx / length, y = dy / length
          let head = polygon([
            end,
            CGPoint(x: end.x - 8 * x + 4 * y, y: end.y - 8 * y - 4 * x),
            CGPoint(x: end.x - 8 * x - 4 * y, y: end.y - 8 * y + 4 * x),
          ])
          context.stroke(head, with: .color(Color(uiColor: .systemBackground)), lineWidth: 2)
          context.fill(head, with: .color(Color.accentColor))
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibilityArrowLabel(direction))
      .accessibilityIdentifier("guide.directionDiagram")
      .frame(width: 96, height: 68)
      Text(layerSummary(direction))
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.leading)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(Color.appSurfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
  }

  private func accessibilityArrowLabel(_ direction: GuideDirectionStroke) -> String {
    guard direction.movingCubies == 9, let face = direction.viewedFace else {
      return "Whole-cube direction arrow"
    }
    return "\(face.layerName.capitalized)-layer direction arrow"
  }

  private func layerSummary(_ direction: GuideDirectionStroke) -> String {
    guard direction.movingCubies == 9, let face = direction.viewedFace else {
      return "Move the whole cube; keep all layers together"
    }
    return "Move only the \(face.layerName) layer"
  }

  private func screen(_ point: SIMD3<Float>, size: CGSize, inset: CGFloat = 0) -> CGPoint {
    let projected = StaticCubeDrawing.project(point)
    let scale = min((size.width - 2 * inset) / 6.5, (size.height - 2 * inset) / 5.8)
    return CGPoint(
      x: size.width / 2 + projected.x * scale,
      y: size.height / 2 + projected.y * scale)
  }

  private func polygon(_ points: [CGPoint]) -> Path {
    var path = Path()
    guard let first = points.first else { return path }
    path.move(to: first)
    for point in points.dropFirst() { path.addLine(to: point) }
    path.closeSubpath()
    return path
  }
}

private extension Face {
  var layerName: String {
    switch self {
    case .up: "top"
    case .right: "right"
    case .front: "front"
    case .down: "bottom"
    case .left: "left"
    case .back: "back"
    }
  }
}
