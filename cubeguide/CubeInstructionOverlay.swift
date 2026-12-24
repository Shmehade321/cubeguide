import SceneKit
import UIKit

/// Presentation geometry only. Highlight rails follow the selected cubies in SceneKit.
@MainActor
enum CubeInstructionOverlay {
  private static let accentColor = UIColor(red: 0.39, green: 0.40, blue: 0.95, alpha: 1)
  private static let emissionColor = UIColor(red: 0.39, green: 0.40, blue: 0.95, alpha: 0.45)

  private static let railMaterial: SCNMaterial = {
    let material = SCNMaterial()
    material.lightingModel = .constant
    material.diffuse.contents = accentColor
    material.emission.contents = emissionColor
    return material
  }()

  private static let xRail: SCNBox = {
    let box = SCNBox(width: 0.98, height: 0.032, length: 0.032, chamferRadius: 0.008)
    box.materials = [railMaterial]
    return box
  }()

  private static let yRail: SCNBox = {
    let box = SCNBox(width: 0.032, height: 0.98, length: 0.032, chamferRadius: 0.008)
    box.materials = [railMaterial]
    return box
  }()

  private static let zRail: SCNBox = {
    let box = SCNBox(width: 0.032, height: 0.032, length: 0.98, chamferRadius: 0.008)
    box.materials = [railMaterial]
    return box
  }()

  static func highlight() -> SCNNode {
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
