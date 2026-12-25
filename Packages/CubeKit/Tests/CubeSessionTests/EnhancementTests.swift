import CubeCore
import CubeScan
import CubeSolver3
import Foundation
import Testing

@testable import CubeSession

@Test("Direct 3D guide style plans one action per move without regrips and round-trips through archive")
func directGuideStyleAndArchive() throws {
  let cube = try CubeValidation.validate(try Facelets(notation: literalRight)).get()
  let plan = try Replay.verify(
    [Move(face: .right, turns: .counterclockwise)], for: cube, resourceVersion: "fixture"
  ).get()
  let progress = try GuideProgress(plan: plan, revision: 7, style: .direct)
  #expect(progress.actions.count == 1)
  let action = try #require(progress.pending)
  #expect(action.operation == .turn(Move(face: .right, turns: .counterclockwise)))
  #expect(action.demonstratedMove == Move(face: .right, turns: .counterclockwise))
  #expect(action.fromPose == .identity && action.toPose == .identity)
  let save = GuideSaveRequest(
    id: SaveID(revision: 7, sequence: 1), kind: .preparation, progress: progress,
    pendingPrepared: true)
  let bytes = try GuideArchive.encode(save, palette: CenterPalette.standardWestern)
  let restored = try GuideArchive.decode(bytes)
  #expect(restored.progress.style == .direct)
  #expect(restored.progress == progress)
}

@Test("Completed-step inspection is strictly read-only and never rewinds acknowledged progress")
func completedStepReviewIsReadOnly() throws {
  let guide = try durableGuide()
  let initialProgress = try #require(guide.guideProgress)
  #expect(!initialProgress.hasCompletedSteps)
  #expect(initialProgress.completedAction(at: 0) == nil)
  #expect(initialProgress.completedAction(at: -1) == nil)

  let firstAction = try #require(guide.pendingAction)
  let ack = apply(guide, .acknowledge(firstAction.id)).session
  let ackSaved = apply(ack, .persisted(try #require(ack.pendingSave).id)).session
  let step2 = apply(ackSaved, .persisted(try #require(ackSaved.pendingSave).id)).session
  let progress = try #require(step2.guideProgress)
  #expect(step2.phase == .guide && progress.acknowledgedActions == 1 && step2.aligned)
  #expect(progress.hasCompletedSteps)
  #expect(progress.completedAction(at: 0) == firstAction)
  // Pending and future steps are excluded from completed-step review.
  #expect(progress.completedAction(at: 1) == nil)
  #expect(progress.completedAction(at: progress.actions.count) == nil)
  // Reviewing completed steps never mutates acknowledged progress or alignment.
  #expect(step2.guideProgress?.acknowledgedActions == 1)
  #expect(step2.aligned)

  let completed = try finishedGuide()
  let finalProgress = try #require(completed.guideProgress)
  #expect(finalProgress.hasCompletedSteps)
  #expect(finalProgress.completedAction(at: finalProgress.actions.count - 1) == finalProgress.actions.last)
  #expect(finalProgress.completedAction(at: finalProgress.actions.count) == nil)
}

@Test("Diagnostics store enforces 20-record cap, lease check, size trimming, persists across reopen, and clears on delete")
func diagnosticsBoundedLifecycle() async throws {
  let directory = try storeDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = SessionStore(directory: directory)
  let lease = await store.currentLease()
  for index in 1...25 {
    try await store.appendDiagnostic(
      DiagnosticRecord(category: .solver, code: "code_\(index)", summary: "Event \(index)"),
      lease: lease)
  }
  let loaded = try await store.loadDiagnostics()
  #expect(loaded.count == DiagnosticsArchive.maximumRecords)
  #expect(loaded.first?.code == "code_6")
  #expect(loaded.last?.code == "code_25")

  let reopened = SessionStore(directory: directory)
  #expect(try await reopened.loadDiagnostics() == loaded)

  // Trimming loop catches ArchiveError.sizeLimit and drops oldest records until it fits.
  let compact = try DiagnosticsArchive.encode(loaded, maximumBytes: 600)
  let decodedCompact = try DiagnosticsArchive.decode(compact)
  #expect(decodedCompact.count < loaded.count)
  #expect(decodedCompact.last?.code == "code_25")

  _ = try await store.delete(lease: lease)
  await #expect(throws: SessionStoreError.staleLease) {
    try await store.appendDiagnostic(
      DiagnosticRecord(category: .storage, code: "after_delete", summary: "Must fail"),
      lease: lease)
  }
  #expect(try await reopened.loadDiagnostics().isEmpty)
  #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
}

@Test("Legacy 5-field AppPreferences JSON decodes cleanly with new guidance defaults")
func legacyPreferencesBackwardsCompatibility() throws {
  let legacyJSON = """
    {"narration":false,"effects":true,"haptics":false,"speed":"fast","showColorLabels":false}
    """
  let decoded = try JSONDecoder().decode(AppPreferences.self, from: Data(legacyJSON.utf8))
  #expect(!decoded.narration && decoded.effects && !decoded.haptics)
  #expect(decoded.speed == .fast && !decoded.showColorLabels)
  #expect(!decoded.frontOnlyRegrips && decoded.showMoveNotation && decoded.autoPlaySteps)
  #expect(decoded.guideStyle == .direct)
}

@Test("ScanDraft confirmingAll clears flagged stickers and swappingOrAssigningCenter swaps cleanly")
func scanDraftConfirmAll() throws {
  var draft = ScanDraft(revision: 1)
  let palette = CenterPalette.standardWestern
  let samples = [
    try LabColor(lightness: 95, a: 0, b: 0),
    try LabColor(lightness: 50, a: 72, b: 50),
    try LabColor(lightness: 52, a: -55, b: 36),
    try LabColor(lightness: 88, a: -4, b: 82),
    try LabColor(lightness: 65, a: 45, b: 68),
    try LabColor(lightness: 38, a: 18, b: -68),
  ]
  let display = try DisplaySRGB(red: 0.5, green: 0.5, blue: 0.5)
  for slot in ScanDraft.captureOrder {
    let idx = Int(slot.rawValue)
    let measurement = try ColorMeasurement(
      median: samples[idx], display: display, spread: 2.0, sampleCount: 1600)
    let tops: [Face] = [.back, .up, .up, .front, .up, .up]
    let pose = try CubeOrientation(front: slot, top: tops[idx])
    let meta = try CaptureMetadata(
      width: 640, height: 640, sourceOrientation: .up, sourceMirrored: false,
      corners: [
        try ImagePoint(x: 0.1, y: 0.1), try ImagePoint(x: 0.9, y: 0.1),
        try ImagePoint(x: 0.9, y: 0.9), try ImagePoint(x: 0.1, y: 0.9),
      ],
      pose: pose, samplingVersion: "test-v1")
    let face = try ScanFace(
      slot: slot, measurements: Array(repeating: measurement, count: 9),
      metadata: meta, centerName: palette.colors[idx])
    draft = try draft.accepting(face)
  }
  let strictPolicy = try ScanPolicy(
    version: "strict-test", maximumSpread: 0, minimumMargin: 1_000_000,
    maximumDistance: 0, minimumCenterSeparation: 0)
  let classified = try draft.classify(using: strictPolicy)
  #expect(classified.needsReview)

  let confirmed = try draft.confirmingAll(using: classified)
  #expect(confirmed.revision == draft.revision + 1)
  let reclassified = try confirmed.classify(using: strictPolicy)
  #expect(!reclassified.needsReview)
  #expect(try reclassified.canonicalFacelets() == .solved)

  // Swapping centers between .front (green) and .up (white) succeeds atomically.
  let swapped = try confirmed.swappingOrAssigningCenter(.white, to: .front)
  #expect(swapped.faces[Int(Face.front.rawValue)]?.centerName == .white)
  #expect(swapped.faces[Int(Face.up.rawValue)]?.centerName == .green)
}
