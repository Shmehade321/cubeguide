import Foundation

enum CubeRendererPolicy {
  /// The unified SceneKit 3D renderer runs reliably across all supported iOS 18.0+ runtimes
  /// without RealityKit's CoreRE ARView teardown crash. Reduce Motion still selects the static
  /// before/after renderer independently via accessibility settings.
  nonisolated static func requiresStaticRenderer(
    _ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
  ) -> Bool {
    version.majorVersion < 18
  }
}
