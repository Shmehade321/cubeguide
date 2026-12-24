import SceneKit
import UIKit

/// Presentation geometry only. Highlight rails follow the selected cubies in SceneKit.
/// Kept instance-scoped per `CubeSceneModel` so `SCNGeometry` and `SCNMaterial` are never
/// shared across independent `SCNScene` / `SCNView` Metal contexts.
@MainActor
final class CubeInstructionOverlay {
  private static let accentColor = UIColor(red: 0.39, green: 0.40, blue: 0.95, alpha: 1)
  private static let emissionColor = UIColor(red: 0.39, green: 0.40, blue: 0.95, alpha: 0.45)

  private let xRail: SCNBox
  private let yRail: SCNBox
  private let zRail: SCNBox

  init() {
    let railMaterial = SCNMaterial()
    railMaterial.lightingModel = .constant
    railMaterial.diffuse.contents = Self.accentColor
    railMaterial.emission.contents = Self.emissionColor

    let x = SCNBox(width: 0.98, height: 0.032, length: 0.032, chamferRadius: 0.008)
    x.materials = [railMaterial]
    let y = SCNBox(width: 0.032, height: 0.98, length: 0.032, chamferRadius: 0.008)
    y.materials = [railMaterial]
    let z = SCNBox(width: 0.032, height: 0.032, length: 0.98, chamferRadius: 0.008)
    z.materials = [railMaterial]

    self.xRail = x
    self.yRail = y
    self.zRail = z
  }

  func highlight() -> SCNNode {
    let result = SCNNode()
    result.name = "instruction.highlight"
    let edge: Float = 0.49
    for a: Float in [-edge, edge] {
      for b: Float in [-edge, edge] {
        let nx = SCNNode(geometry: xRail)
        nx.simdPosition = SIMD3(0, a, b)
        result.addChildNode(nx)

        let ny = SCNNode(geometry: yRail)
        ny.simdPosition = SIMD3(a, 0, b)
        result.addChildNode(ny)

        let nz = SCNNode(geometry: zRail)
        nz.simdPosition = SIMD3(a, b, 0)
        result.addChildNode(nz)
      }
    }
    return result
  }
}
