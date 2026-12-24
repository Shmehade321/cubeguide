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

@Test("Step back rewinds one acknowledged step from guide and expectedSolved and rejects at step zero")
func stepBackLifecycle() throws {
  let guide = try durableGuide()
  #expect(apply(guide, .stepBack).disposition == .rejected(.unavailableEvent))
  let firstAction = try #require(guide.pendingAction)
  let ack = apply(guide, .acknowledge(firstAction.id)).session
  let ackSaved = apply(ack, .persisted(try #require(ack.pendingSave).id)).session
  let step2 = apply(ackSaved, .persisted(try #require(ackSaved.pendingSave).id)).session
  #expect(step2.phase == .guide && step2.guideProgress?.acknowledgedActions == 1)

  let rewinding = apply(step2, .stepBack)
  #expect(rewinding.disposition == .accepted)
  #expect(rewinding.session.phase == .preparingAction)
  #expect(rewinding.session.aligned)
  let backSave = try #require(rewinding.session.pendingSave)
  #expect(backSave.progress.acknowledgedActions == 0)
  let rewound = apply(rewinding.session, .persisted(backSave.id)).session
  #expect(rewound.phase == .guide && rewound.guideProgress?.acknowledgedActions == 0)
  #expect(rewound.aligned)

  // Also allow stepping back from expectedSolved to review the final move,
  // and recover cleanly if that save fails instead of deadlocking in .storageError.
  let completed = try finishedGuide()
  let count = try #require(completed.guideProgress?.actions.count)
  let fromSolved = apply(completed, .stepBack)
  #expect(fromSolved.disposition == .accepted)
  let solvedBackSave = try #require(fromSolved.session.pendingSave)
  #expect(solvedBackSave.progress.acknowledgedActions == count - 1)
  let failedBack = apply(fromSolved.session, .persistFailed(solvedBackSave.id))
  #expect(failedBack.session.phase == .storageError)
  let returnedToSolved = apply(failedBack.session, .compare(.before))
  #expect(returnedToSolved.disposition == .accepted)
  #expect(returnedToSolved.session.phase == .expectedSolved)
  let retriedBack = apply(failedBack.session, .stepBack)
  #expect(retriedBack.disposition == .accepted)
  #expect(retriedBack.session.pendingSave?.progress.acknowledgedActions == count - 1)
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
