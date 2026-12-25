import CubeCore
import CubeScan
import CubeSession
import SwiftUI
import UIKit

struct ScanFlowView: View {
  @Bindable var controller: SessionController
  @Bindable var camera: CameraCapture
  @State private var choosingCenter = false
  @State private var choosingReviewCenter: Face?
  @State private var choosingManualCenters = false
  @State private var editingSticker: StickerCell?
  @State private var selectedReviewFace: Face = .front
  @State private var reviewBrush: CubeColor = .white
  @State private var focusIndicator: CGPoint?
  @State private var focusIndicatorTask: Task<Void, Never>?
  @State private var cropCorners = CameraImageProcessor.defaultCorners().map {
    CGPoint(x: $0.x, y: $0.y)
  }
  @State private var cropError: String?
  @State private var isReprocessing = false
  @State private var cropTask: Task<Void, Never>?
  @State private var acceptError: String?
  @Environment(\.openURL) private var openURL
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

  private struct StickerCell: Hashable {
    let face: Face
    let index: Int
  }

  private static let reviewPolicy = try? ScanPolicyResource.load()

  private var workflow: ScanWorkflow? { controller.scanWorkflow }
  private var showLabels: Bool {
    controller.preferences.colorLabelsEnabled(differentiateWithoutColor: differentiate)
  }

  var body: some View {
    ScreenScaffold {
      switch workflow?.phase {
      case .scanning:
        scanningStage
      case .freezing:
        VStack(spacing: 12) {
          ProgressView().controlSize(.large).tint(Color.accentColor)
          Text("Freezing this face…").font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .card()
      case .faceReview:
        faceReviewStage
      case .saving where controller.pendingScan.map({ $0.draft.nextSlot == nil }) == true:
        editingReview(saving: true)
      case .saving:
        VStack(spacing: 12) {
          ProgressView().controlSize(.large).tint(Color.accentColor)
          Text("Saving scan…").font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .card()
      case .storageError:
        VStack(alignment: .leading, spacing: 12) {
          Text("Couldn't save this scan").font(.title3.bold())
          CTAButton("Try again", kind: .primary) { controller.sendScan(.retrySave) }
        }
        .card()
      case .pausedCapture:
        pausedStage
      case .editing:
        editingReview(saving: false)
      default:
        VStack(spacing: 12) {
          ProgressView().controlSize(.large).tint(Color.accentColor)
          Text("Preparing camera…").font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .card()
      }

      scanFooterActions
    }
    .confirmationDialog("Choose center color", isPresented: $choosingCenter) {
      ForEach(CubeColor.allCases, id: \.rawValue) { color in
        Button(color.title) { controller.sendScan(.editReview(.center(color))) }
      }
      Button("Cancel", role: .cancel) {}
    }
    .confirmationDialog(
      "Choose center color",
      isPresented: Binding(
        get: { choosingReviewCenter != nil }, set: { if !$0 { choosingReviewCenter = nil } })
    ) {
      ForEach(CubeColor.allCases, id: \.rawValue) { color in
        Button(color.title) {
          if let face = choosingReviewCenter {
            let result = controller.sendScan(.swapOrAssignCenter(face, color))
            if case .rejected = result {
              HapticFeedback.warning(
                enabled: controller.preferences.haptics,
                effectsEnabled: controller.preferences.effects)
            }
          }
          choosingReviewCenter = nil
        }
      }
      Button("Cancel", role: .cancel) { choosingReviewCenter = nil }
    }
    .confirmationDialog(
      "Confirm sticker color",
      isPresented: Binding(
        get: { editingSticker != nil }, set: { if !$0 { editingSticker = nil } })
    ) {
      ForEach(CubeColor.allCases, id: \.rawValue) { color in
        Button(color.title) {
          if let cell = editingSticker {
            if workflow?.phase == .faceReview {
              controller.sendScan(
                .editReview(
                  .sticker(row: cell.index / 3, column: cell.index % 3, color: color)))
            } else {
              controller.sendScan(
                .correct(
                  cell.face,
                  .sticker(row: cell.index / 3, column: cell.index % 3, color: color)))
            }
          }
          editingSticker = nil
        }
      }
      Button("Cancel", role: .cancel) { editingSticker = nil }
    }
    .sheet(isPresented: $choosingManualCenters) {
      NavigationStack {
        CenterAssignmentView(initial: controller.pendingScan?.draft.confirmedCenters) { palette in
          choosingManualCenters = false
          controller.switchScanToManual(confirmedCenters: palette, confirmed: true)
        }
        .navigationTitle("Manual entry")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { choosingManualCenters = false }
          }
        }
      }
    }
    .onChange(of: workflow?.review?.slot) { _, slot in
      guard slot != nil else { return }
      resetReview()
    }
    .onAppear { if workflow?.review != nil { resetReview() } }
    .onChange(of: workflow?.review) { _, _ in acceptError = nil }
    .onDisappear {
      cropTask?.cancel()
      focusIndicatorTask?.cancel()
    }
  }

  private var scanningStage: some View {
    VStack(spacing: 14) {
      captureProgress

      VStack(spacing: 12) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text("Scan the \(workflow?.target?.title ?? "next") face")
              .font(.title3.bold())
              .foregroundStyle(.white)
            if let target = workflow?.target {
              Label("Keep \(target.topNeighbor.title) at the top", systemImage: "arrow.up")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
                .accessibilityIdentifier("scan.topNeighbor")
            }
          }
          Spacer()
          if camera.hasTorch {
            Button {
              camera.toggleTorch()
            } label: {
              Image(systemName: camera.isTorchOn ? "bolt.fill" : "bolt.slash")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(camera.isTorchOn ? Color.black : Color.white)
                .frame(width: 44, height: 44)
                .background(
                  camera.isTorchOn ? Color.yellow : Color.white.opacity(0.16),
                  in: Circle())
            }
            .accessibilityLabel(camera.isTorchOn ? "Turn flashlight off" : "Turn flashlight on")
            .accessibilityIdentifier("scan.torch")
          }
        }

        CameraPreview(session: camera.session) { devicePoint, viewPoint in
          camera.focus(at: devicePoint)
          HapticFeedback.selection(enabled: controller.preferences.haptics)
          focusIndicator = viewPoint
          focusIndicatorTask?.cancel()
          focusIndicatorTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            focusIndicator = nil
          }
        }
        .frame(height: 340)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
          GeometryReader { proxy in
            let side = Self.gridSide(for: proxy.size)
            ZStack {
              viewfinderGrid
                .frame(width: side, height: side)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                .onAppear { recordViewfinder(proxy.size) }
                .onChange(of: proxy.size) { _, size in recordViewfinder(size) }

              if let focusIndicator {
                RoundedRectangle(cornerRadius: 8)
                  .stroke(Color.yellow, lineWidth: 2)
                  .frame(width: 54, height: 54)
                  .position(focusIndicator)
              }
            }
          }
          .allowsHitTesting(false)
        }
        .accessibilityHidden(true)

        if let target = workflow?.target {
          HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
              .font(.callout)
              .foregroundStyle(Color.indigo)
              .frame(width: 30, height: 30)
              .background(Color.indigo.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
            Text(rotationHint(for: target))
              .font(.caption)
              .foregroundStyle(.white.opacity(0.88))
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }

        CTAButton(
          "Capture face", symbol: "camera.circle.fill", identifier: "scan.capture", kind: .primary
        ) {
          let result = controller.sendScan(.capture)
          if result == .accepted {
            HapticFeedback.light(
              enabled: controller.preferences.haptics,
              effectsEnabled: controller.preferences.effects)
          } else if case .rejected = result {
            HapticFeedback.warning(
              enabled: controller.preferences.haptics,
              effectsEnabled: controller.preferences.effects)
          }
        }
        .disabled(!controller.isCameraReady)
      }
      .padding(14)
      .background(
        Color(red: 0.055, green: 0.067, blue: 0.098),
        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
  }

  private var faceReviewStage: some View {
    VStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 10) {
        Text("Review this face").font(.title3.bold())
        if let image = camera.frozenImage {
          CropEditor(
            image: image,
            corners: $cropCorners,
            quarterTurns: Int(workflow?.review?.correctionTurns ?? 0)
          ) { updateCrop() }
          .aspectRatio(1, contentMode: .fit)
          .frame(maxWidth: .infinity)
          .accessibilityIdentifier("scan.cropEditor")
        }
        Text("Drag the four yellow handles to the face corners. Tap any tile below to adjust.")
          .font(.caption)
          .foregroundStyle(.secondary)
        if isReprocessing { ProgressView("Updating color readings…").font(.caption) }
        if let cropError {
          Label(cropError, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(Color.appWarning)
        }
        ForEach(camera.qualityHints, id: \.self) { hint in
          Label(hint, systemImage: "light.max")
            .font(.caption)
            .foregroundStyle(Color.appWarning)
            .accessibilityIdentifier("scan.qualityHint")
        }
      }
      .card()

      VStack(spacing: 12) {
        faceReviewGrid
        HStack(spacing: 10) {
          Button {
            choosingCenter = true
          } label: {
            Label(
              workflow?.review?.centerName?.title ?? "Choose center",
              systemImage: "paintpalette"
            )
            .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("scan.center")

          Button {
            controller.sendScan(.editReview(.rotate(.clockwise)))
          } label: {
            Label("Rotate 90°", systemImage: "rotate.right")
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("scan.rotatePreview")
        }
      }
      .card()

      VStack(spacing: 10) {
        CTAButton("Use this face", symbol: "checkmark", identifier: "scan.acceptFace", kind: .primary) {
          acceptError = nil
          if case .rejected(let reason) = controller.sendScan(.accept) {
            acceptError =
              reason == .observation(.duplicateCenter)
              ? "Another face already uses this center color. Choose this face's own center color, or recapture the other face."
              : "This face couldn't be used. Check its center color, or retake it."
            HapticFeedback.warning(
              enabled: controller.preferences.haptics,
              effectsEnabled: controller.preferences.effects)
          }
        }
        .disabled(workflow?.review?.centerName == nil || isReprocessing)

        if let acceptError {
          Label(acceptError, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(Color.appWarning)
            .accessibilityIdentifier("scan.acceptError")
        }

        CTAButton("Retake", symbol: "camera.rotate", identifier: "scan.retake", kind: .secondary) {
          controller.sendScan(.retake)
        }
      }
    }
  }

  private var pausedStage: some View {
    VStack(alignment: .leading, spacing: 12) {
      if workflow?.pauseReason == .permissionDenied {
        Text("Camera access is off").font(.title3.bold())
        Text("Allow camera access in Settings, or enter the cube colors manually.")
          .foregroundStyle(.secondary)
        CTAButton(
          "Open Settings", symbol: "gear", identifier: "scan.openSettings", kind: .primary
        ) {
          if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
      } else {
        Text("Scanning paused").font(.title3.bold())
        Text(pauseExplanation).foregroundStyle(.secondary)
        CTAButton(
          "Continue with unchanged cube", symbol: "play.fill", identifier: "scan.resume",
          kind: .primary
        ) {
          controller.sendScan(.resume(confirmedUnchanged: true))
        }
      }
    }
    .card()
  }

  @ViewBuilder
  private var scanFooterActions: some View {
    VStack(spacing: 8) {
      if controller.pendingScan != nil, workflow?.phase != .freezing,
        workflow?.phase != .faceReview
      {
        Button("Enter colors manually") {
          if let palette = controller.pendingScan?.draft.confirmedCenters {
            controller.switchScanToManual(confirmedCenters: palette, confirmed: true)
          } else {
            choosingManualCenters = true
          }
        }
        .font(.subheadline.weight(.medium))
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityIdentifier("scan.manualFallback")
      }
      Button("Cancel scanning", role: .cancel) { controller.sendScan(.cancel) }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityIdentifier("scan.cancel")
    }
  }

  private func rotationHint(for target: Face) -> String {
    switch target {
    case .front: "Hold your chosen front face straight toward the camera with Up on top."
    case .right: "Turn the whole cube left so the Right face faces the camera (keep Up on top)."
    case .back: "Turn the whole cube left again to show the Back face (keep Up on top)."
    case .left: "Turn the whole cube left once more to show the Left face (keep Up on top)."
    case .up: "Return to Front, then tilt the top face toward you (Back is at the top edge)."
    case .down: "Return to Front, then tilt the bottom face toward you (Front is at the top edge)."
    }
  }

  private static func gridSide(for size: CGSize) -> CGFloat {
    max(1, min(size.width, size.height) - 72)
  }

  private func recordViewfinder(_ size: CGSize) {
    camera.viewfinder = ViewfinderLayout(preview: size, gridSide: Self.gridSide(for: size))
  }

  private func resetReview() {
    cropTask?.cancel()
    cropTask = nil
    isReprocessing = false
    let corners = workflow?.review?.metadata.corners ?? CameraImageProcessor.defaultCorners()
    cropCorners = corners.map { CGPoint(x: $0.x, y: $0.y) }
    cropError = nil
    acceptError = nil
  }

  private var pauseExplanation: String {
    switch workflow?.pauseReason {
    case .thermal: "The phone needs to cool down. Keep every cube layer unchanged before continuing."
    case .orientationChanged: "The phone orientation changed during capture. Keep every cube layer unchanged before continuing."
    case .cameraUnavailable: "The camera stopped unexpectedly. Keep every cube layer unchanged before continuing."
    case .captureFailed, .invalidObservation: "That picture could not be read. Keep every cube layer unchanged and try again."
    default: "Confirm that no cube layer has turned since the last accepted face."
    }
  }

  private var captureProgress: some View {
    HStack(spacing: 6) {
      ForEach(Array(ScanDraft.captureOrder.enumerated()), id: \.element.rawValue) { index, face in
        let done = index < (controller.pendingScan?.draft.acceptedCount ?? 0)
        let active = face == workflow?.target
        HStack(spacing: 3) {
          if done {
            Image(systemName: "checkmark")
              .font(.system(size: 10, weight: .bold))
          }
          Text(face.code).font(.caption.bold())
        }
        .frame(maxWidth: .infinity, minHeight: 34)
        .foregroundStyle(
          active ? Color.appAccentInk : (done ? Color.appSuccess : Color.secondary))
        .background(
          active
            ? Color.accentColor
            : (done ? Color.appSuccess.opacity(0.14) : Color.appSurface),
          in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(active ? Color.clear : Color.appBorder, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
          done ? "\(face.title) captured" : active ? "\(face.title), current face" : "\(face.title), not captured")
      }
    }
    .accessibilityIdentifier("scan.progress")
  }

  private var viewfinderGrid: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.92), lineWidth: 2.5)
      HStack(spacing: 0) {
        Spacer(); Divider().overlay(.white.opacity(0.6)); Spacer()
        Divider().overlay(.white.opacity(0.6)); Spacer()
      }
      VStack(spacing: 0) {
        Spacer(); Divider().overlay(.white.opacity(0.6)); Spacer()
        Divider().overlay(.white.opacity(0.6)); Spacer()
      }
    }
  }

  private var faceReviewGrid: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
      ForEach(0..<9, id: \.self) { index in
        let override = workflow?.review?.manualOverrides[index]
        let color = index == 4 ? workflow?.review?.centerName : override ?? provisionalColor(at: index)
        Button {
          guard let face = workflow?.review?.slot else { return }
          if index == 4 { choosingCenter = true }
          else { editingSticker = StickerCell(face: face, index: index) }
        } label: {
          VStack(spacing: 4) {
            Circle()
              .fill(measuredColor(at: index))
              .overlay(Circle().stroke(.primary.opacity(0.35), lineWidth: 1))
              .frame(width: 28, height: 28)
            Text(color?.title ?? "Unknown")
              .font(.caption.bold())
              .lineLimit(1)
            Text(index == 4 ? "Center" : override == nil ? "Auto" : "Edited")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, minHeight: 74)
          .background(Color.appSurfaceSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
          "Row \(index / 3 + 1), column \(index % 3 + 1), \(color?.title ?? "unknown"), tap to change")
        .accessibilityIdentifier("scan.reviewSticker.\(index)")
      }
    }
  }

  private func measuredColor(at index: Int) -> Color {
    guard let display = workflow?.review?.measurements[index].display else { return .gray }
    return Color(.sRGB, red: display.red, green: display.green, blue: display.blue, opacity: 1)
  }

  private func provisionalColor(at index: Int) -> CubeColor? {
    guard let measurement = workflow?.review?.measurements[index].median else { return nil }
    var centers: [(CubeColor, LabColor)] = controller.pendingScan?.draft.faces.compactMap { face in
      guard let face, let color = face.centerName else { return nil }
      return (color, face.measurements[4].median)
    } ?? []
    if let review = workflow?.review, let color = review.centerName {
      centers.removeAll { $0.0 == color }
      centers.append((color, review.measurements[4].median))
    }
    return centers.min {
      labDistance(measurement, $0.1) < labDistance(measurement, $1.1)
    }?.0
  }

  private func labDistance(_ first: LabColor, _ second: LabColor) -> Double {
    hypot(hypot(first.lightness - second.lightness, first.a - second.a), first.b - second.b)
  }

  private func updateCrop() {
    guard let slot = workflow?.review?.slot else { return }
    cropTask?.cancel()
    let requestedCorners = cropCorners
    isReprocessing = true
    cropError = nil
    cropTask = Task {
      do {
        let points = try requestedCorners.map {
          try ImagePoint(x: Double($0.x), y: Double($0.y))
        }
        let face = try await camera.reprocess(slot: slot, corners: points)
        try Task.checkCancellation()
        guard requestedCorners == cropCorners else { return }
        guard controller.sendScan(.updateReviewObservation(face)) == .accepted else {
          throw ScanError.invalidCrop
        }
      } catch is CancellationError {
      } catch {
        cropError = "Those corners do not form a readable face. Move them inside the image and try again."
        HapticFeedback.warning(
          enabled: controller.preferences.haptics,
          effectsEnabled: controller.preferences.effects)
      }
      if requestedCorners == cropCorners {
        isReprocessing = false
        cropTask = nil
      }
    }
  }

  private var classification: ScanClassification? {
    guard let draft = controller.pendingScan?.draft, let policy = Self.reviewPolicy else { return nil }
    return try? draft.classify(using: policy)
  }

  @ViewBuilder
  private func editingReview(saving: Bool) -> some View {
    let current = classification
    let related = relatedCells(current)
    let remaining = current?.stickers.filter(\.needsReview).count ?? 0
    let autoCount = 54 - remaining
    let hasValidationIssues = controller.scanValidationIssues != nil
    let allClear = current != nil && remaining == 0 && !hasValidationIssues

    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Review all six faces").font(.title3.bold())
        Spacer()
        if current == nil {
          Text("Unavailable")
            .font(.caption.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.appWarning.opacity(0.16), in: Capsule())
            .foregroundStyle(Color.appWarning)
        } else {
          Text(
            hasValidationIssues
              ? "Check colors"
              : (remaining == 0 ? "All 54 clear" : "\(remaining) to check")
          )
          .font(.caption.weight(.bold))
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(
            allClear ? Color.appSuccess.opacity(0.16) : Color.appWarning.opacity(0.16),
            in: Capsule()
          )
          .foregroundStyle(allClear ? Color.appSuccess : Color.appWarning)
        }
      }
      HStack(spacing: 10) {
        Text(
          current == nil
            ? "Could not classify this scan. Assign centers manually or retake any face."
            : (hasValidationIssues
              ? "Review the highlighted faces below so every color appears nine times."
              : (remaining == 0
                ? "All six faces are confirmed. Tap below to solve your cube."
                : "\(autoCount) of 54 stickers classified automatically. Tap amber badges to paint or confirm."))
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Spacer(minLength: 4)
        if remaining > 0, let current {
          Button("Confirm All") {
            HapticFeedback.selection(enabled: controller.preferences.haptics)
            controller.sendScan(.confirmAll(current))
          }
          .font(.caption.weight(.bold))
          .buttonStyle(.bordered)
          .controlSize(.small)
          .frame(minHeight: 44)
          .disabled(saving)
          .accessibilityIdentifier("scan.confirmAll")
        }
      }
    }
    .card()

    // 6 visual mini face cards
    HStack(spacing: 6) {
      ForEach(ScanDraft.captureOrder, id: \.rawValue) { face in
        let base = Int(face.rawValue) * 9
        let faceFlagged = (0..<9).filter {
          (current?.stickers[base + $0].needsReview ?? false) || related.contains(base + $0)
        }.count
        let active = selectedReviewFace == face
        Button {
          selectedReviewFace = face
          HapticFeedback.selection(enabled: controller.preferences.haptics)
        } label: {
          VStack(spacing: 4) {
            LazyVGrid(
              columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2
            ) {
              ForEach(0..<9, id: \.self) { idx in
                let sticker = current?.stickers[base + idx]
                RoundedRectangle(cornerRadius: 2)
                  .fill(sticker?.color.swatch ?? Color.appSurfaceSubtle)
                  .aspectRatio(1, contentMode: .fit)
              }
            }
            .frame(width: 34, height: 34)
            Text(face.code).font(.caption2.bold())
          }
          .frame(maxWidth: .infinity, minHeight: 54)
          .padding(.vertical, 6)
          .background(
            active ? Color.appAccentSoft : Color.appSurface,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .stroke(active ? Color.accentColor : Color.appBorder, lineWidth: active ? 2 : 1))
          .overlay(alignment: .topTrailing) {
            if faceFlagged > 0 {
              Text("\(faceFlagged)")
                .font(.caption2.weight(.bold))
                .minimumScaleFactor(0.7)
                .foregroundStyle(Color.appWarningInk)
                .frame(width: 18, height: 18)
                .background(Color.appWarning, in: Circle())
                .offset(x: 4, y: -4)
            }
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(face.title) face, \(faceFlagged) stickers to review")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("scan.faceTab.\(face.code)")
      }
    }

    scanFace(selectedReviewFace, classification: current, related: related)
      .disabled(saving)

    if let classification = current {
      CTAButton(
        "Accept reviewed scan", symbol: "checkmark.shield.fill",
        identifier: "scan.acceptReviewed", kind: .primary
      ) {
        let result = controller.acceptReviewedScan(classification, confirmed: true)
        if case .rejected = result {
          HapticFeedback.warning(
            enabled: controller.preferences.haptics,
            effectsEnabled: controller.preferences.effects)
        }
      }
      .disabled(remaining != 0 || saving)

      if let issues = controller.scanValidationIssues {
        VStack(alignment: .leading, spacing: 6) {
          Label("These colors can't be a real cube", systemImage: "exclamationmark.triangle.fill")
            .font(.headline)
            .foregroundStyle(Color.appWarning)
          ForEach(Array(issues.items.enumerated()), id: \.offset) { _, issue in
            Text(validationMessage(issue, palette: classification.palette))
              .font(.subheadline)
          }
          Text(
            "Check the highlighted stickers and each face's orientation, or recapture a face. No colors were changed automatically."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("scan.validationIssues")
      }
    }
  }

  private func stickerLabel(
    _ face: Face, index: Int, sticker: ClassifiedSticker?, flagged: Bool
  ) -> String {
    let color = sticker?.color.title ?? "unknown"
    let state: String
    if index == 4 {
      state = "center"
    } else if sticker?.needsReview == true {
      state = "needs review"
    } else if sticker?.source == .manual {
      state = "confirmed"
    } else {
      state = "auto classified"
    }
    let check = flagged ? ", check this sticker" : ""
    return "\(face.title) face, row \(index / 3 + 1), column \(index % 3 + 1), \(color), \(state)\(check)"
  }

  /// Stickers related to the current legality diagnostic; a mark is not a guessed repair.
  private func relatedCells(_ classification: ScanClassification?) -> Set<Int> {
    guard controller.scanValidationIssues != nil,
      let faces = try? classification?.canonicalFacelets()
    else { return [] }
    return Set(CubeValidation.reviewCells(in: faces))
  }

  @ViewBuilder
  private func scanFace(
    _ face: Face, classification: ScanClassification?, related: Set<Int>
  ) -> some View {
    let base = Int(face.rawValue) * 9
    VStack(spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("\(face.title) face").font(.headline.weight(.bold))
          Text("Tap any tile to paint with \(reviewBrush.title)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button {
          controller.sendScan(.correct(face, .rotate(.clockwise)))
        } label: {
          Image(systemName: "rotate.right")
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Rotate \(face.title) face clockwise")
        .accessibilityIdentifier("scan.rotate.\(face.code)")

        Button("Recapture") { controller.sendScan(.recapture(face)) }
          .font(.caption.weight(.semibold))
          .buttonStyle(.bordered)
          .controlSize(.small)
          .accessibilityIdentifier("scan.recapture.\(face.code)")
      }

      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
        ForEach(0..<9, id: \.self) { index in
          let sticker = classification?.stickers[base + index]
          let needsCheck = (sticker?.needsReview ?? false) || related.contains(base + index)
          let swatchColor = sticker?.color ?? .white
          Button {
            if index == 4 {
              choosingReviewCenter = face
            } else {
              HapticFeedback.selection(enabled: controller.preferences.haptics)
              controller.sendScan(
                .correct(
                  face, .sticker(row: index / 3, column: index % 3, color: reviewBrush)))
            }
          } label: {
            ZStack {
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(swatchColor.swatch)
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                  needsCheck ? Color.appWarning : Color.primary.opacity(0.18),
                  lineWidth: needsCheck ? 3 : 1.2)
              VStack(spacing: 2) {
                Text(showLabels ? String(swatchColor.title.prefix(1)) : "")
                  .font(.title3.weight(.bold))
                  .foregroundStyle(swatchColor.labelForeground)
                if index == 4 {
                  Text("CENTER")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(swatchColor.labelForeground.opacity(0.8))
                }
              }
            }
            .aspectRatio(1, contentMode: .fit)
              .overlay(alignment: .topTrailing) {
                if needsCheck {
                  Image(systemName: "questionmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.appWarningInk, Color.appWarning)
                    .padding(4)
                    .accessibilityHidden(true)
                }
              }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
              stickerLabel(face, index: index, sticker: sticker, flagged: needsCheck))
            .accessibilityIdentifier("scan.sticker.\(face.code).\(index)")
          }
        }
        .frame(maxWidth: 240)

        // Compact brush palette bar
        HStack(spacing: 6) {
          ForEach(CubeColor.allCases, id: \.rawValue) { color in
            let selected = reviewBrush == color
            Button {
              reviewBrush = color
              HapticFeedback.selection(enabled: controller.preferences.haptics)
            } label: {
              Text(String(color.title.prefix(1)))
                .font(.caption.weight(.bold))
                .foregroundStyle(color.labelForeground)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(color.swatch, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: selected ? 3 : 1)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(color.title) paint brush")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("scan.brush.\(color.rawValue)")
          }
        }
      }
      .card()
    }
  }

  private struct CropEditor: View {
    private static let space = "cropEditor"
    let image: UIImage
    @Binding var corners: [CGPoint]
    let quarterTurns: Int
    let commit: () -> Void

    var body: some View {
      GeometryReader { proxy in editor(in: proxy.size) }
    }

    private func editor(in size: CGSize) -> some View {
      let rect = fittedRect(in: size)
      let swapped = quarterTurns % 2 == 1
      let unrotW = swapped ? rect.height : rect.width
      let unrotH = swapped ? rect.width : rect.height
      return ZStack(alignment: .topLeading) {
        Image(uiImage: image).resizable()
          .frame(width: unrotW, height: unrotH)
          .rotationEffect(.degrees(Double(quarterTurns % 4) * 90))
          .position(x: rect.midX, y: rect.midY)
        outline(in: rect)
        ForEach(corners.indices, id: \.self) { index in handle(index, in: rect) }
      }
      .coordinateSpace(.named(Self.space))
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func outline(in rect: CGRect) -> some View {
      Path { path in
        guard corners.count == 4 else { return }
        path.move(to: displayPoint(corners[0], in: rect))
        for corner in corners.dropFirst() { path.addLine(to: displayPoint(corner, in: rect)) }
        path.closeSubpath()
      }
      .stroke(.yellow, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
    }

    private func handle(_ index: Int, in rect: CGRect) -> some View {
      ZStack {
        Circle().fill(.yellow).overlay(Circle().stroke(.black, lineWidth: 2))
          .frame(width: 32, height: 32)
      }
      .frame(width: 44, height: 44)
      .contentShape(Rectangle())
      .gesture(drag(index, in: rect))
      .accessibilityLabel("\(cornerName(index)) crop corner")
      .accessibilityHint("Drag to the matching corner of the cube face")
      .accessibilityAction(named: "Move left") { moveDisplayCorner(index, dx: -0.02, dy: 0) }
      .accessibilityAction(named: "Move right") { moveDisplayCorner(index, dx: 0.02, dy: 0) }
      .accessibilityAction(named: "Move up") { moveDisplayCorner(index, dx: 0, dy: -0.02) }
      .accessibilityAction(named: "Move down") { moveDisplayCorner(index, dx: 0, dy: 0.02) }
      .position(displayPoint(corners[index], in: rect))
    }

  private func drag(_ index: Int, in rect: CGRect) -> some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
      .onChanged { value in corners[index] = imageNormalized(fromDisplay: value.location, in: rect) }
      .onEnded { _ in commit() }
  }

  private func fittedRect(in available: CGSize) -> CGRect {
    let swapped = quarterTurns % 2 == 1
    let w = swapped ? image.size.height : image.size.width
    let h = swapped ? image.size.width : image.size.height
    let scale = min(available.width / max(1, w), available.height / max(1, h))
    let size = CGSize(width: w * scale, height: h * scale)
    return CGRect(
      x: (available.width - size.width) / 2, y: (available.height - size.height) / 2,
      width: size.width, height: size.height)
  }

  /// Maps normalized image-space point to rotated display-space point inside `rect`.
  private func displayPoint(_ normalized: CGPoint, in rect: CGRect) -> CGPoint {
    let rotated = rotateNormalized(normalized, clockwiseTurns: quarterTurns)
    return CGPoint(
      x: rect.minX + rotated.x * rect.width,
      y: rect.minY + rotated.y * rect.height)
  }

  /// Inverse maps display-space drag location back to unrotated normalized image coordinates.
  private func imageNormalized(fromDisplay point: CGPoint, in rect: CGRect) -> CGPoint {
    let displayNorm = CGPoint(
      x: min(1, max(0, (point.x - rect.minX) / max(1, rect.width))),
      y: min(1, max(0, (point.y - rect.minY) / max(1, rect.height))))
    return rotateNormalized(displayNorm, clockwiseTurns: (4 - (quarterTurns % 4)) % 4)
  }

  private func rotateNormalized(_ p: CGPoint, clockwiseTurns: Int) -> CGPoint {
    switch clockwiseTurns % 4 {
    case 1: CGPoint(x: 1 - p.y, y: p.x)
    case 2: CGPoint(x: 1 - p.x, y: 1 - p.y)
    case 3: CGPoint(x: p.y, y: 1 - p.x)
    default: p
    }
  }

  private func cornerName(_ index: Int) -> String {
    let visualIndex = (index + (quarterTurns % 4)) % 4
    return ["Top left", "Top right", "Bottom right", "Bottom left"][visualIndex]
  }

  private func moveDisplayCorner(_ index: Int, dx: CGFloat, dy: CGFloat) {
    let display = rotateNormalized(corners[index], clockwiseTurns: quarterTurns)
    let moved = CGPoint(
      x: min(1, max(0, display.x + dx)),
      y: min(1, max(0, display.y + dy)))
    corners[index] = rotateNormalized(moved, clockwiseTurns: (4 - (quarterTurns % 4)) % 4)
    commit()
  }
}
