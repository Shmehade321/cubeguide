import CubeCore
import CubeScan
import CubeSession
import SceneKit
import SwiftUI
import UIKit

struct CubePreviewScreen: View {
  let draft: ManualDraft
  let showColorLabels: Bool
  @State private var pose = CubeOrientation.identity
  @State private var orbitResetToken = 0
  @State private var isOrbited = false
  @Environment(\.dismiss) private var dismiss

  private var canReset: Bool { pose != .identity || isOrbited }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button("Back to colors", systemImage: "chevron.left") { dismiss() }
          .fontWeight(.medium)
          .accessibilityIdentifier("preview.done")
        Spacer()
        Text("3D preview").font(.headline).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("Reset") {
          pose = .identity
          isOrbited = false
          orbitResetToken &+= 1
        }
        .font(.subheadline.weight(.medium))
        .disabled(!canReset)
        .accessibilityIdentifier("preview.topReset")
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .background(Color.appSurface)
      .overlay(alignment: .bottom) { Divider() }

      ScreenScaffold {
        VStack(spacing: 14) {
          Text("\(54 - draft.missingCount) entered stickers · \(draft.missingCount) unknown")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
          CubeSceneView(
            draft: draft, pose: pose, showColorLabels: showColorLabels,
            interactive: true, orbitResetToken: orbitResetToken,
            onOrbitChanged: { isOrbited = $0 }
          )
          .frame(height: 290)
          .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("3D preview of entered colors")
          .accessibilityValue("\(draft.missingCount) unknown stickers, marked with question marks")
          .accessibilityIdentifier("preview.cube")
          Text("Front: \(color(at: .front)) · Top: \(color(at: .up)) · Right: \(color(at: .right))")
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("preview.pose")
          Text("Drag the cube to orbit freely, or use the quick angles below.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .card()

        VStack(spacing: 12) {
          Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
              turn("Rotate left", symbol: "rotate.left", operation: .yawLeft, id: "preview.left")
              turn("Rotate right", symbol: "rotate.right", operation: .yawRight, id: "preview.right")
            }
            GridRow {
              turn("Show top", symbol: "arrow.down.circle", operation: .topToward, id: "preview.top")
              turn("Show bottom", symbol: "arrow.up.circle", operation: .bottomToward, id: "preview.bottom")
            }
          }
          Button {
            pose = .identity
            isOrbited = false
            orbitResetToken &+= 1
          } label: {
            Text("Reset view")
              .font(.subheadline.weight(.semibold))
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.bordered)
          .disabled(!canReset)
          .accessibilityIdentifier("preview.reset")
          Text("Rotate the preview to inspect other faces. Your entries stay the same. Question marks show stickers you haven't entered.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .card()
      }
    }
    .toolbar(.hidden, for: .navigationBar, .bottomBar)
  }

  private func color(at face: Face) -> String {
    draft.palette.colors[Int(pose.canonicalFace(at: face).rawValue)].title
  }

  private func turn(_ title: String, symbol: String, operation: Regrip, id: String) -> some View {
    Button {
      pose = pose.regripped(operation)
      isOrbited = false
      orbitResetToken &+= 1
    } label: {
      Label(title, systemImage: symbol)
        .font(.subheadline.weight(.medium))
        .frame(maxWidth: .infinity, minHeight: 44)
    }
    .buttonStyle(.bordered)
    .accessibilityIdentifier(id)
  }
}

/// Interactive drag-to-orbit gesture handler operating solely on a parent orbit node
/// so underlying CubeSceneModel body/sticker transforms stay mathematically invariant.
@MainActor
final class CubeOrbitController: NSObject, UIGestureRecognizerDelegate {
  let orbitNode: SCNNode
  let allowsVerticalOrbitStart: Bool
  private var yaw: Float = 0
  private var pitch: Float = 0
  private var startYaw: Float = 0
  private var startPitch: Float = 0
  weak var panGesture: UIPanGestureRecognizer?
  var onOrbitChanged: ((Bool) -> Void)?

  init(orbitNode: SCNNode, allowsVerticalOrbitStart: Bool = true) {
    self.orbitNode = orbitNode
    self.allowsVerticalOrbitStart = allowsVerticalOrbitStart
    super.init()
  }

  nonisolated deinit {}

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard !allowsVerticalOrbitStart, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
      return true
    }
    let velocity = pan.velocity(in: pan.view)
    // Inside scrollable screens, let predominantly vertical swipes scroll the ScrollView cleanly
    // while horizontal or diagonal drags initiate free 3D orbit (both yaw and pitch).
    return abs(velocity.x) >= abs(velocity.y)
  }

  @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
    switch gesture.state {
    case .began:
      startYaw = yaw
      startPitch = pitch
    case .changed:
      let translation = gesture.translation(in: gesture.view)
      yaw = startYaw + Float(translation.x) * 0.011
      pitch = max(-1.05, min(1.05, startPitch + Float(translation.y) * 0.011))
      applyOrientation(animated: false)
      onOrbitChanged?(abs(yaw) > 0.02 || abs(pitch) > 0.02)
    default:
      break
    }
  }

  func reset(animated: Bool, notify: Bool = true) {
    startYaw = 0
    startPitch = 0
    panGesture?.setTranslation(.zero, in: panGesture?.view)
    guard abs(yaw) > 0.001 || abs(pitch) > 0.001 else {
      if notify { onOrbitChanged?(false) }
      return
    }
    yaw = 0
    pitch = 0
    applyOrientation(animated: animated)
    if notify { onOrbitChanged?(false) }
  }

  private func applyOrientation(animated: Bool) {
    // Pitch around the camera-right axis so vertical drags tilt naturally toward/away from viewer.
    let cameraRight = simd_normalize(SIMD3<Float>(6.20, 0, -4.55))
    let orientation = simd_quatf(angle: pitch, axis: cameraRight)
      * simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
    if animated {
      SCNTransaction.begin()
      SCNTransaction.animationDuration = 0.25
      SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      orbitNode.simdOrientation = orientation
      SCNTransaction.commit()
    } else {
      orbitNode.simdOrientation = orientation
    }
  }
}

/// Unified SceneKit 3D surface supporting interactive drag-to-orbit on all iOS 18.0+ runtimes.
struct CubeSceneView: UIViewRepresentable {
  let draft: ManualDraft
  let pose: CubeOrientation
  let showColorLabels: Bool
  var interactive: Bool = true
  var allowsVerticalOrbitStart: Bool = true
  var orbitResetToken: Int = 0
  var onOrbitChanged: ((Bool) -> Void)? = nil
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @MainActor
  final class Coordinator {
    var model: CubeSceneModel?
    var orbitController: CubeOrbitController?
    var lastResetToken: Int = 0
    init(model: CubeSceneModel) { self.model = model }
    nonisolated deinit {}
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(model: CubeSceneModel(draft: draft, pose: pose, showColorLabels: showColorLabels))
  }

  func makeUIView(context: Context) -> SCNView {
    let model =
      context.coordinator.model
      ?? CubeSceneModel(draft: draft, pose: pose, showColorLabels: showColorLabels)
    context.coordinator.model = model
    let (view, orbit) = Self.makeInteractiveView(
      model: model, interactive: interactive,
      allowsVerticalOrbitStart: allowsVerticalOrbitStart,
      colorScheme: colorScheme, onOrbitChanged: onOrbitChanged)
    context.coordinator.orbitController = orbit
    context.coordinator.lastResetToken = orbitResetToken
    return view
  }

  static func makeView(model: CubeSceneModel) -> SCNView {
    makeInteractiveView(model: model, interactive: false).0
  }

  static func makeInteractiveView(
    model: CubeSceneModel, interactive: Bool, allowsVerticalOrbitStart: Bool = true,
    colorScheme: ColorScheme = .light,
    onOrbitChanged: ((Bool) -> Void)? = nil
  ) -> (SCNView, CubeOrbitController) {
    let view = SCNView(frame: .zero)
    view.antialiasingMode = .multisampling4X
    view.autoenablesDefaultLighting = false
    view.allowsCameraControl = false
    view.isUserInteractionEnabled = interactive

    let scene = SCNScene()
    let background = UIColor.sceneCanvas(for: colorScheme)
    view.backgroundColor = background
    scene.background.contents = background

    let orbitNode = SCNNode()
    orbitNode.name = "orbit"
    model.root.removeFromParentNode()
    orbitNode.addChildNode(model.root)
    scene.rootNode.addChildNode(orbitNode)

    let cameraNode = SCNNode()
    cameraNode.name = "camera"
    let camera = SCNCamera()
    camera.fieldOfView = 38
    camera.zNear = 0.1
    camera.zFar = 100
    cameraNode.camera = camera
    cameraNode.simdPosition = SIMD3(4.55, 3.55, 6.20)
    cameraNode.look(at: SCNVector3Zero)
    scene.rootNode.addChildNode(cameraNode)
    view.pointOfView = cameraNode

    let ambient = SCNNode()
    ambient.name = "light.ambient"
    let ambientLight = SCNLight()
    ambientLight.type = .ambient
    ambientLight.intensity = 420
    ambientLight.color = UIColor.white
    ambient.light = ambientLight
    scene.rootNode.addChildNode(ambient)

    let key = SCNNode()
    key.name = "light.key"
    let keyLight = SCNLight()
    keyLight.type = .directional
    keyLight.intensity = 860
    keyLight.color = UIColor.white
    key.light = keyLight
    key.simdPosition = SIMD3(-2.6, 4.8, 4.2)
    key.look(at: SCNVector3Zero)
    scene.rootNode.addChildNode(key)

    let fill = SCNNode()
    fill.name = "light.fill"
    let fillLight = SCNLight()
    fillLight.type = .directional
    fillLight.intensity = 420
    fillLight.color = UIColor.white
    fill.light = fillLight
    fill.simdPosition = SIMD3(4.2, 1.5, 2.2)
    fill.look(at: SCNVector3Zero)
    scene.rootNode.addChildNode(fill)

    let rim = SCNNode()
    rim.name = "light.rim"
    let rimLight = SCNLight()
    rimLight.type = .directional
    rimLight.intensity = 240
    rimLight.color = UIColor(red: 0.86, green: 0.89, blue: 1.0, alpha: 1)
    rim.light = rimLight
    rim.simdPosition = SIMD3(0, -2.5, -3.8)
    rim.look(at: SCNVector3Zero)
    scene.rootNode.addChildNode(rim)

    view.scene = scene

    let orbit = CubeOrbitController(
      orbitNode: orbitNode, allowsVerticalOrbitStart: allowsVerticalOrbitStart)
    orbit.onOrbitChanged = onOrbitChanged
    if interactive {
      let pan = UIPanGestureRecognizer(target: orbit, action: #selector(CubeOrbitController.handlePan(_:)))
      pan.maximumNumberOfTouches = 1
      pan.delegate = orbit
      orbit.panGesture = pan
      view.addGestureRecognizer(pan)
    }
    return (view, orbit)
  }

  func updateUIView(_ view: SCNView, context: Context) {
    context.coordinator.model?.display(draft: draft, pose: pose, showColorLabels: showColorLabels)
    context.coordinator.orbitController?.onOrbitChanged = onOrbitChanged
    if context.coordinator.lastResetToken != orbitResetToken {
      context.coordinator.lastResetToken = orbitResetToken
      context.coordinator.orbitController?.reset(animated: !reduceMotion, notify: false)
    }
    let background = UIColor.sceneCanvas(for: colorScheme)
    view.backgroundColor = background
    view.scene?.background.contents = background
  }

  static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
    view.isPlaying = false
    view.delegate = nil
    view.gestureRecognizers?.forEach { view.removeGestureRecognizer($0) }
    coordinator.orbitController?.onOrbitChanged = nil
    coordinator.orbitController = nil
    coordinator.model?.onBeginPreview = nil
    coordinator.model?.root.removeFromParentNode()
    coordinator.model = nil
    view.pointOfView = nil
    view.scene?.rootNode.childNodes.forEach { $0.removeFromParentNode() }
    view.scene = nil
    view.isHidden = true
  }
}
