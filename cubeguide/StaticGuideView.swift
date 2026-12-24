import CubeCore
import CubeScan
import CubeSession
import SwiftUI

/// Two discrete states and a fixed direction cue for Reduce Motion. No continuous render loop.
struct StaticGuideView: View {
  let action: GuideAction
  let palette: CenterPalette
  let after: Bool
  let showColorLabels: Bool
  @Environment(\.verticalSizeClass) private var verticalSizeClass

  var body: some View {
    let drawing = StaticCubeDrawing(
      state: after ? action.after : action.before,
      pose: after ? action.toPose : action.fromPose, palette: palette)
    let direction = GuideDirectionStroke(action: action)
    VStack(spacing: 8) {
      Text(after ? "Static expected after this action" : "Static before this action")
        .font(.subheadline)
        .foregroundStyle(.secondary)
      Canvas { context, size in
        for sticker in drawing.stickers {
          let points = sticker.corners.map { screen($0, size: size) }
          let shape = polygon(points)
          context.fill(shape, with: .color(sticker.color.swatch))
          let moving: Bool
          if direction.movingCubies == 26 {
            moving = true
          } else if let face = direction.viewedFace {
            moving = CubeGeometry.stickers[sticker.index].position.isOnLayer(face)
          } else {
            moving = false
          }
          context.stroke(
            shape, with: .color(moving ? Color.accentColor : Color.primary.opacity(0.65)),
            lineWidth: moving ? 2.5 : 1)
          if showColorLabels {
            let center = CGPoint(
              x: points.map(\.x).reduce(0, +) / 4,
              y: points.map(\.y).reduce(0, +) / 4)
            context.draw(
              Text(String(sticker.color.title.prefix(1)))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(sticker.color.labelForeground), at: center)
          }
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(after ? "Static expected-after cube" : "Static before cube")
      .accessibilityIdentifier("guide.staticCube")
      .frame(height: verticalSizeClass == .compact ? 120 : 180)

      GuideDirectionDiagram(action: action, palette: palette, after: after)
    }
    .foregroundStyle(.primary)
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
