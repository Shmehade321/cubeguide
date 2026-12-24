import CubeCore
import CubeScan
import CubeSession
import SceneKit
import SwiftUI
import UIKit

/// SceneKit 3D cube presentation of immutable input; never mutates session progress or drafts.
@MainActor
final class CubeSceneModel {
  let root = SCNNode()
  private(set) var bodies: [CubePosition: SCNNode] = [:]
  private(set) var stickers: [Int: SCNNode] = [:]
  private let pivot = SCNNode()
  private var highlights: [CubePosition: SCNNode] = [:]
  private var previewFinished = false
  private var displayedColors: [CubeColor?] = []
  private var displayedPose: CubeOrientation?
  private var displayedLabels: Bool?
  private var preview: (action: GuideAction, palette: CenterPalette, labels: Bool, rotation: CubeRotation)?

  /// Optional callback invoked when a new preview starts so interactive orbit views can snap back.
  var onBeginPreview: (@MainActor () -> Void)?

  /// Instance-scoped SceneKit geometry/materials prevent cross-SCNView Metal resource sharing
  /// crashes during rapid scene teardown/creation while still deduplicating within each cube.
  private let bodyGeometry: SCNBox = {
    let box = SCNBox(width: 0.93, height: 0.93, length: 0.93, chamferRadius: 0.085)
    let material = SCNMaterial()
    material.lightingModel = .physicallyBased
    material.diffuse.contents = UIColor(red: 0.075, green: 0.085, blue: 0.115, alpha: 1)
    material.roughness.contents = 0.52
    material.metalness.contents = 0.08
    box.materials = [material]
    return box
  }()

  private let overlay = CubeInstructionOverlay()
  private var stickerMaterials: [String: SCNMaterial] = [:]
  private var labelMaterials: [String: SCNMaterial] = [:]
  private static var labelTextures: [String: UIImage] = [:]

  init(draft: ManualDraft, pose: CubeOrientation = .identity, showColorLabels: Bool = true) {
    root.name = "cube"
    pivot.name = "pivot"
    for point in CubeGeometry.cubies {
      let body = SCNNode(geometry: bodyGeometry)
      body.name = "cubie.\(point.x).\(point.y).\(point.z)"
      bodies[point] = body
      root.addChildNode(body)
    }
    for placement in CubeGeometry.stickers {
      let geometry = SCNBox(width: 0.80, height: 0.80, length: 0.025, chamferRadius: 0.012)
      let sticker = SCNNode(geometry: geometry)
      sticker.name = "sticker.\(placement.index)"
      stickers[placement.index] = sticker
      bodies[placement.position]?.addChildNode(sticker)
    }
    display(draft: draft, pose: pose, showColorLabels: showColorLabels)
  }

  // Explicit nonisolated deinit avoids Swift 6.2's MainActor deinit back-deploy thunk nesting
  // bug on iOS 18.5 (libswift_Concurrency TaskLocal::StopLookupScope crash).
  nonisolated deinit {}

  func display(draft: ManualDraft, pose: CubeOrientation, showColorLabels: Bool) {
    display(colors: draft.cells, pose: pose, showColorLabels: showColorLabels)
  }

  func display(state: Facelets, palette: CenterPalette, pose: CubeOrientation, labels: Bool) {
    display(
      colors: state.faces.map { palette.colors[Int($0.rawValue)] },
      pose: pose, showColorLabels: labels)
  }

  private func display(colors: [CubeColor?], pose: CubeOrientation, showColorLabels: Bool) {
    for highlight in highlights.values where highlight.parent != nil {
      highlight.removeFromParentNode()
    }
    if preview == nil && displayedColors == colors && displayedPose == pose {
      setColorLabels(showColorLabels)
      return
    }
    displayedColors = colors
    displayedPose = pose
    displayedLabels = nil
    preview = nil
    previewFinished = false
    for (point, body) in bodies {
      root.addChildNode(body)
      body.simdOrientation = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
      body.simdPosition = vector(point.viewed(at: pose))
    }
    pivot.removeFromParentNode()
    pivot.simdPosition = .zero
    pivot.simdOrientation = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
    for source in CubeGeometry.stickers {
      guard let sticker = stickers[source.index] else { continue }
      let placed = source.viewed(at: pose)
      let normal = vector(CubeGeometry.axis(for: placed.normal))
      let top = vector(CubeGeometry.axis(for: placed.top))
      let right = simd_cross(top, normal)
      sticker.simdOrientation = simd_quatf(simd_float3x3(columns: (right, top, normal)))
      sticker.simdPosition = normal * 0.48
      sticker.geometry?.materials = [stickerMaterial(for: colors[source.index])]
    }
    setColorLabels(showColorLabels)
  }

  /// Refresh only glyphs, preserving an active pivot and every body/sticker transform.
  func setColorLabels(_ enabled: Bool) {
    if var current = preview {
      current.labels = enabled
      preview = current
    }
    guard displayedLabels != enabled else { return }
    displayedLabels = enabled
    for (index, sticker) in stickers {
      let color = displayedColors[index]
      let label: String?
      if let color { label = enabled ? String(color.title.prefix(1)) : nil }
      else { label = "?" }
      let lightInk = color.map(\.usesLightText) ?? true
      updateLabel(label, on: sticker, light: lightInk)
    }
  }

  func beginPreview(_ action: GuideAction, palette: CenterPalette, showColorLabels: Bool) {
    onBeginPreview?()
    display(state: action.before, palette: palette, pose: action.fromPose, labels: showColorLabels)
    let rotation: CubeRotation
    switch action.operation {
    case .turn(let move):
      rotation = CubeRotation(axis: action.fromPose.viewFace(for: move.face), turns: move.turns)
    case .regrip(let operation):
      rotation = CubeRotation(regrip: operation)
    }
    root.addChildNode(pivot)
    for (point, body) in bodies {
      let selected: Bool
      if case .turn(let move) = action.operation { selected = point.isOnLayer(move.face) }
      else { selected = true }
      // The pivot is identity and shares the root's coordinates at preparation.
      if selected { pivot.addChildNode(body) }
    }
    preview = (action, palette, showColorLabels, rotation)
    showInstruction(action)
  }

  /// Cubic ease-in-out curve that starts and finishes smoothly while passing through exact 0.5 at midpoint.
  nonisolated static func easeInOut(_ progress: Double) -> Double {
    let t = min(1, max(0, progress))
    return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
  }

  func samplePreview(progress: Double) {
    guard let current = preview, !previewFinished, progress.isFinite else { return }
    if progress >= 1 {
      display(
        state: current.action.after, palette: current.palette,
        pose: current.action.toPose, labels: current.labels)
      // Retain the immutable before-state until acknowledgement/replacement or cancellation.
      preview = current
      previewFinished = true
      showInstruction(current.action)
    } else {
      let eased = Float(Self.easeInOut(progress))
      let angle = eased * Float(current.rotation.signedQuarterTurns) * .pi / 2
      pivot.simdOrientation = simd_quatf(
        angle: angle, axis: vector(CubeGeometry.axis(for: current.rotation.axis)))
    }
  }

  func cancelPreview() {
    guard let current = preview else { return }
    display(
      state: current.action.before, palette: current.palette,
      pose: current.action.fromPose, labels: current.labels)
    showInstruction(current.action)
  }

  private func showInstruction(_ action: GuideAction) {
    for (point, body) in bodies {
      let selected: Bool
      if case .turn(let move) = action.operation { selected = point.isOnLayer(move.face) }
      else { selected = true }
      guard selected else { continue }
      let highlight = highlights[point] ?? overlay.highlight()
      highlights[point] = highlight
      body.addChildNode(highlight)
    }
  }

  private func updateLabel(_ text: String?, on sticker: SCNNode, light: Bool) {
    for child in sticker.childNodes { child.removeFromParentNode() }
    guard let text else { return }
    let plane = SCNPlane(width: 0.54, height: 0.54)
    plane.materials = [labelMaterial(for: text, light: light)]
    let label = SCNNode(geometry: plane)
    label.name = "label.\(text)"
    label.simdPosition = SIMD3(0, 0, 0.016)
    sticker.addChildNode(label)
  }

  private func stickerMaterial(for color: CubeColor?) -> SCNMaterial {
    let key = color?.rawValue ?? "unknown"
    if let cached = stickerMaterials[key] { return cached }
    let tint = color.map { UIColor($0.swatch) } ?? UIColor(white: 0.30, alpha: 1)
    let material = SCNMaterial()
    material.lightingModel = .physicallyBased
    material.diffuse.contents = tint
    material.roughness.contents = 0.38
    material.metalness.contents = 0.02
    stickerMaterials[key] = material
    return material
  }

  private func labelMaterial(for text: String, light: Bool) -> SCNMaterial {
    let key = "\(text)-\(light ? "L" : "D")"
    if let cached = labelMaterials[key] { return cached }
    let material = SCNMaterial()
    material.lightingModel = .constant
    material.diffuse.contents = Self.texture(for: text, light: light)
    material.isDoubleSided = false
    material.writesToDepthBuffer = false
    labelMaterials[key] = material
    return material
  }

  private static func texture(for text: String, light: Bool) -> UIImage {
    let key = "\(text)-\(light ? "L" : "D")"
    if let cached = labelTextures[key] { return cached }
    let size = CGSize(width: 128, height: 128)
    let renderer = UIGraphicsImageRenderer(size: size)
    let image = renderer.image { _ in
      let attributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 76, weight: .bold),
        .foregroundColor: light ? UIColor.white : UIColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1),
      ]
      let attributed = NSAttributedString(string: text, attributes: attributes)
      let bounds = attributed.size()
      let origin = CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2)
      attributed.draw(at: origin)
    }
    labelTextures[key] = image
    return image
  }

  private func vector(_ point: CubePosition) -> SIMD3<Float> {
    SIMD3(Float(point.x), Float(point.y), Float(point.z))
  }
}
