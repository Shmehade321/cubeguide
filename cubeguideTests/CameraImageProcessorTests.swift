@preconcurrency import AVFoundation
import CubeCore
import CubeScan
import CubeSession
import Testing
import UIKit

@testable import cubeguide

@Test("Camera capture attempts accept one matching callback and reject stale callbacks")
@MainActor
func cameraCaptureAttemptGuardRejectsStaleCallbacks() throws {
  var guardState = CaptureAttemptGuard()
  let workflow = UUID()
  let firstID = ScanOperationID(workflow: workflow, revision: 1, sequence: 1)
  let secondID = ScanOperationID(workflow: workflow, revision: 2, sequence: 2)

  let firstToken = guardState.begin(firstID)
  guardState.invalidate()
  let staleAfterInvalidation = guardState.complete(firstID, token: firstToken)
  #expect(!staleAfterInvalidation)

  let secondToken = guardState.begin(secondID)
  let wrongID = guardState.complete(firstID, token: secondToken)
  let accepted = guardState.complete(secondID, token: secondToken)
  let duplicate = guardState.complete(secondID, token: secondToken)
  #expect(!wrongID)
  #expect(accepted)
  #expect(!duplicate)
}

@Test("Camera capture maps every interface orientation to an explicit sensor rotation")
func cameraCaptureRotation() {
  #expect(CaptureRotation.angle(for: .portrait) == 90)
  #expect(CaptureRotation.angle(for: .portraitUpsideDown) == 270)
  // UIInterfaceOrientation.landscapeRight (home button right) is the back camera's native 0°.
  #expect(CaptureRotation.angle(for: .landscapeRight) == 0)
  #expect(CaptureRotation.angle(for: .landscapeLeft) == 180)
  #expect(CaptureRotation.angle(for: .unknown) == 90)
}

@Test("Camera default crop is a complete bounded quadrilateral")
func cameraDefaultCrop() {
  let corners = CameraImageProcessor.defaultCorners()
  #expect(corners.count == 4)
  #expect(corners.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
}

@Test("Camera quality hints are advisory and identify dark flat frames")
@MainActor
func cameraQualityHints() {
  let assessment = CameraQuality.assess(Array(repeating: UInt8(2), count: 300))
  #expect(assessment.hints.contains { $0.contains("light") })
  #expect(assessment.hints.contains { $0.contains("edges") })
  #expect(assessment.hints.contains { $0.contains("steady") })
  #expect(CameraQuality.assess([0, 0, 0]).hints.count == 1)
}

@Test("Camera quality croppedRegion ignores bright glare outside the cube crop")
@MainActor
func cameraQualityCroppedRegionIgnoresBackgroundGlare() throws {
  let width = 100
  let height = 100
  var rgb = Array(repeating: UInt8(255), count: width * height * 3)
  // Fill the central 50%x50% cube region with alternating mid-tone sticker squares (zero glare).
  for y in 25..<75 {
    for x in 25..<75 {
      let idx = (y * width + x) * 3
      let bright = ((x / 10) + (y / 10)).isMultiple(of: 2)
      rgb[idx] = bright ? 180 : 60
      rgb[idx + 1] = bright ? 70 : 140
      rgb[idx + 2] = bright ? 60 : 190
    }
  }
  let fullAssessment = CameraQuality.assess(rgb)
  #expect(fullAssessment.hints.contains { $0.contains("glare") })

  let corners = try [
    ImagePoint(x: 0.25, y: 0.25),
    ImagePoint(x: 0.75, y: 0.25),
    ImagePoint(x: 0.75, y: 0.75),
    ImagePoint(x: 0.25, y: 0.75),
  ]
  let cropped = CameraQuality.croppedRegion(rgb: rgb, width: width, height: height, corners: corners)
  let croppedAssessment = CameraQuality.assess(cropped)
  #expect(!croppedAssessment.hints.contains { $0.contains("glare") })
  #expect(!croppedAssessment.hints.contains { $0.contains("direct light") })
}

@MainActor
@Test("Camera processing normalizes, bounds, and samples an upright RGB image")
func cameraImageProcessorProducesBoundedFace() throws {
  let format = UIGraphicsImageRendererFormat()
  format.scale = 1
  format.opaque = true
  let image = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1200), format: format)
    .image { context in
      UIColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1).setFill()
      context.fill(CGRect(x: 0, y: 0, width: 2400, height: 1200))
    }

  let result = try CameraImageProcessor.process(image, slot: .right)

  #expect(result.face.slot == .right)
  #expect(result.face.measurements.count == 9)
  #expect(result.face.metadata.width == 1920)
  #expect(result.face.metadata.height == 960)
  #expect(result.face.metadata.sourceOrientation == .up)
  #expect(result.face.metadata.sourceMirrored == false)
  #expect(result.face.metadata.pose.canonicalFace(at: .front) == .right)
  #expect(result.face.measurements.allSatisfy { $0.sampleCount == 1_600 })
  #expect(result.face.measurements.allSatisfy { $0.spread < 0.001 })
}

@MainActor
@Test("Camera processing records the true source orientation and mirroring")
func cameraImageProcessorRecordsSourceOrientation() throws {
  let format = UIGraphicsImageRendererFormat()
  format.scale = 1
  format.opaque = true
  let base = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 2400), format: format)
    .image { context in
      UIColor(red: 0.2, green: 0.7, blue: 0.2, alpha: 1).setFill()
      context.fill(CGRect(x: 0, y: 0, width: 1200, height: 2400))
    }
  let cgImage = try #require(base.cgImage)
  let cases: [(UIImage.Orientation, FrameOrientation, Bool)] = [
    (.up, .up, false),
    (.upMirrored, .up, true),
    (.down, .down, false),
    (.downMirrored, .down, true),
    (.left, .left, false),
    (.leftMirrored, .left, true),
    (.right, .right, false),
    (.rightMirrored, .right, true),
  ]
  for (orientation, expected, expectedMirrored) in cases {
    let source = UIImage(cgImage: cgImage, scale: 1, orientation: orientation)
    let result = try CameraImageProcessor.process(source, slot: .front)
    #expect(result.face.measurements.count == 9)
    #expect(result.face.metadata.sourceOrientation == expected)
    #expect(result.face.metadata.sourceMirrored == expectedMirrored)
  }
}

@MainActor
@Test("Camera processing keeps the photo's top row and left column as sticker row 0 and column 0")
func cameraImageProcessorPreservesImageOrientation() throws {
  let format = UIGraphicsImageRendererFormat()
  format.scale = 1
  format.opaque = true
  // Distinct bands: red encodes the image row, green encodes the image column.
  let levels: [CGFloat] = [0.9, 0.5, 0.1]
  let image = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 900), format: format)
    .image { context in
      for row in 0..<3 {
        for column in 0..<3 {
          UIColor(red: levels[row], green: levels[column], blue: 0.3, alpha: 1).setFill()
          context.fill(CGRect(x: column * 300, y: row * 300, width: 300, height: 300))
        }
      }
    }
  let measurements = try CameraImageProcessor.process(image, slot: .front).face.measurements
  for row in 0..<3 {
    for column in 0..<3 {
      let display = measurements[row * 3 + column].display
      #expect(abs(display.red - Double(levels[row])) < 0.08, "row \(row), column \(column)")
      #expect(abs(display.green - Double(levels[column])) < 0.08, "row \(row), column \(column)")
    }
  }
}

@MainActor
@Test("Camera default crop for a capture is the on-screen grid, square in image pixels")
func cameraViewfinderCrop() {
  let layout = ViewfinderLayout(preview: CGSize(width: 398, height: 360), gridSide: 276)
  let corners = CameraImageProcessor.corners(
    for: layout, imageSize: CGSize(width: 3024, height: 4032))
  #expect(corners.count == 4)
  let width = (corners[1].x - corners[0].x) * 3024
  let height = (corners[3].y - corners[0].y) * 4032
  #expect(abs(width - height) < 1e-6)
  #expect(
    CameraImageProcessor.corners(for: nil, imageSize: CGSize(width: 3024, height: 4032))
      == CameraImageProcessor.defaultCorners())
}

private final class TorchTestWorker: CameraSessionControlling, @unchecked Sendable {
  nonisolated let session = AVCaptureSession()
  private let lock = NSLock()
  private var pending: [(enabled: Bool, completion: @Sendable (Bool) -> Void)] = []

  nonisolated func start() async throws -> Bool { true }
  nonisolated func stop() {}
  nonisolated func setTorch(_ enabled: Bool, completion: @escaping @Sendable (Bool) -> Void) {
    lock.lock()
    pending.append((enabled, completion))
    lock.unlock()
  }
  nonisolated func capture(delegate: AVCapturePhotoCaptureDelegate, rotationAngle: CGFloat) {}

  func popNext() -> (enabled: Bool, completion: @Sendable (Bool) -> Void)? {
    lock.lock()
    defer { lock.unlock() }
    return pending.isEmpty ? nil : pending.removeFirst()
  }
}

@MainActor
private func waitUntil(
  timeout: Duration = .milliseconds(500),
  _ condition: @MainActor () -> Bool
) async {
  let deadline = ContinuousClock.now.advanced(by: timeout)
  while !condition() && ContinuousClock.now < deadline {
    try? await Task.sleep(for: .milliseconds(5))
  }
}

@MainActor
private func drainMainActor() async {
  // Enqueue two sequential MainActor hops so previously spawned unstructured
  // `Task { @MainActor in ... }` closures have completed before assertions run.
  await Task { @MainActor in }.value
  await Task { @MainActor in }.value
}

@MainActor
@Test("CameraCapture ignores stale torch completions after stop or interruption and honors current actual state")
func cameraCaptureIgnoresStaleTorchCompletions() async throws {
  let worker = TorchTestWorker()
  let capture = CameraCapture(sessionWorker: worker)

  // Stale completion after stop() must not restore isTorchOn.
  capture.toggleTorch()
  let first = try #require(worker.popNext())
  #expect(first.enabled)
  capture.stop()
  first.completion(true)
  await drainMainActor()
  #expect(!capture.isTorchOn)

  // Current completion reporting hardware lock failure keeps isTorchOn false.
  capture.toggleTorch()
  let failedLock = try #require(worker.popNext())
  #expect(failedLock.enabled)
  failedLock.completion(false)
  await drainMainActor()
  #expect(!capture.isTorchOn)

  // Current completion succeeding updates isTorchOn to true.
  capture.toggleTorch()
  let succeeded = try #require(worker.popNext())
  succeeded.completion(true)
  await waitUntil { capture.isTorchOn }
  #expect(capture.isTorchOn)

  // Turn off cleanly, then toggle on and synchronously interrupt before the completion arrives.
  capture.toggleTorch()
  let turnOff = try #require(worker.popNext())
  #expect(!turnOff.enabled)
  turnOff.completion(false)
  await waitUntil { !capture.isTorchOn }
  #expect(!capture.isTorchOn)

  capture.toggleTorch()
  let staleAfterInterrupt = try #require(worker.popNext())
  #expect(staleAfterInterrupt.enabled)
  NotificationCenter.default.post(
    name: AVCaptureSession.wasInterruptedNotification, object: worker.session)
  staleAfterInterrupt.completion(true)
  await drainMainActor()
  #expect(!capture.isTorchOn)
}

@MainActor
@Test("Camera quality croppedGrid preserves 1-pixel sharpness on high-resolution smooth ramps")
func cameraQualitySmoothRampDetectsSoftness() throws {
  let width = 1200
  let height = 1200
  var rgb = [UInt8](repeating: 0, count: width * height * 3)
  for y in 0..<height {
    let rowBase = y * width * 3
    for x in 0..<width {
      let v = UInt8((220 * x) / (width - 1))
      let idx = rowBase + x * 3
      rgb[idx] = v
      rgb[idx + 1] = v
      rgb[idx + 2] = v
    }
  }
  let corners = try [
    ImagePoint(x: 0.1, y: 0.1), ImagePoint(x: 0.9, y: 0.1),
    ImagePoint(x: 0.9, y: 0.9), ImagePoint(x: 0.1, y: 0.9),
  ]
  let cropped = CameraQuality.croppedGrid(rgb: rgb, width: width, height: height, corners: corners)
  let adjacent = try #require(cropped.adjacentChange)
  #expect(adjacent < 0.004)
  let assessment = CameraQuality.assess(
    cropped.rgb, width: cropped.width, height: cropped.height,
    adjacentChange: cropped.adjacentChange)
  #expect(assessment.hints.contains { $0.contains("soft") || $0.contains("Steady") })
}


