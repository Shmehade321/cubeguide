import CubeCore
import CubeScan
import CubeSession
import SceneKit
import SwiftUI

/// Displays the recorded solved result as an interactive 3D SceneKit cube (or static 2D under Reduce Motion);
/// never advances or confirms the physical cube on its own.
struct CompletionArtwork: View {
  let state: Facelets
  let palette: CenterPalette
  let pose: CubeOrientation
  let showColorLabels: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var revealed = false

  var body: some View {
    Group {
      if reduceMotion || CubeRendererPolicy.requiresStaticRenderer() {
        StaticCompletionCube(
          state: state, palette: palette, pose: pose, showColorLabels: showColorLabels)
      } else {
        CompletionSceneView(state: state, palette: palette, pose: pose, labels: showColorLabels)
          .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
          .accessibilityLabel("Expected solved cube")
          .accessibilityIdentifier("completion.renderedCube")
      }
    }
    .frame(height: 205)
    .opacity(reduceMotion || CubeRendererPolicy.requiresStaticRenderer() || revealed ? 1 : 0)
    .onAppear {
      if reduceMotion || CubeRendererPolicy.requiresStaticRenderer() { revealed = true }
      else { withAnimation(.easeOut(duration: 0.25)) { revealed = true } }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("completion.artwork")
    .accessibilityValue(visibleCenters)
  }

  private var visibleCenters: String {
    let viewed = pose.viewing(state)
    let colors = [22, 4, 13].map { palette.colors[Int(viewed[$0].rawValue)].title }
    return "Front \(colors[0]), top \(colors[1]), right \(colors[2])"
  }
}

struct StaticCompletionCube: View {
  let state: Facelets
  let palette: CenterPalette
  let pose: CubeOrientation
  let showColorLabels: Bool

  var body: some View {
    Canvas { context, size in
      let drawing = StaticCubeDrawing(state: state, pose: pose, palette: palette)
      for sticker in drawing.stickers {
        let points = sticker.corners.map { corner in
          let point = StaticCubeDrawing.project(corner)
          let scale = min(size.width / 6.5, size.height / 5.8)
          return CGPoint(
            x: size.width / 2 + point.x * scale,
            y: size.height / 2 + point.y * scale)
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        context.fill(path, with: .color(sticker.color.swatch))
        context.stroke(path, with: .color(.primary.opacity(0.65)), lineWidth: 1)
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
    .accessibilityLabel("Expected solved cube")
    .accessibilityIdentifier("completion.staticCube")
  }
}

private struct CompletionSceneView: UIViewRepresentable {
  let state: Facelets
  let palette: CenterPalette
  let pose: CubeOrientation
  let labels: Bool
  @Environment(\.colorScheme) private var colorScheme
  typealias Coordinator = CubeSceneView.Coordinator

  func makeCoordinator() -> Coordinator {
    let model = CubeSceneModel(draft: ManualDraft(palette: palette))
    model.display(state: state, palette: palette, pose: pose, labels: labels)
    return Coordinator(model: model)
  }

  func makeUIView(context: Context) -> SCNView {
    let model = context.coordinator.model ?? CubeSceneModel(draft: ManualDraft(palette: palette))
    model.display(state: state, palette: palette, pose: pose, labels: labels)
    context.coordinator.model = model
    let (view, orbit) = CubeSceneView.makeInteractiveView(
      model: model, interactive: true,
      allowsVerticalOrbitStart: false, colorScheme: colorScheme)
    context.coordinator.orbitController = orbit
    return view
  }

  func updateUIView(_ view: SCNView, context: Context) {
    context.coordinator.model?.display(state: state, palette: palette, pose: pose, labels: labels)
    let background = UIColor.sceneCanvas(for: colorScheme)
    view.backgroundColor = background
    view.scene?.background.contents = background
  }

  static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
    CubeSceneView.dismantleUIView(view, coordinator: coordinator)
  }
}
