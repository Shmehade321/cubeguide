import CubeScan
import Testing

@testable import cubeguide

@Test("R02/R03: installed scan policy uses calibrated CIELAB auto-classification thresholds")
func bundledScanPolicy() throws {
  let policy = try ScanPolicyResource.load()
  #expect(policy.version == "calibrated-cielab-v1")
  #expect(policy.maximumSpread == 18.0)
  #expect(policy.maximumDistance == 26.0)
  #expect(policy.minimumMargin == 8.0)
  #expect(policy.minimumCenterSeparation == 12.0)
}
