import CubeCore
import CubeScan
import CubeSession
import SceneKit
import SwiftUI

/// The session remains the only authority for physical progress and persistence.
struct GuideFlowView: View {
  let controller: SessionController
  let presentation: GuidePresentation
  @State private var comparisonAfter = false
  @State private var reviewingStepIndex: Int?
  @State private var reviewAfter = false
  @State private var orbitResetToken = 0
  @State private var isOrbited = false
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var controlsLayout: AnyLayout {
    textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
  }

  private var showingAfter: Bool {
    comparisonAfter || controller.session.preview == .finished
      || (presentation.reduceMotion && presentation.staticPlayer?.showingAfter == true)
  }

  private var isSavingStep: Bool {
    [.preparingAction, .savingAcknowledgement].contains(controller.session.phase)
  }

  private var reviewedAction: GuideAction? {
    guard let index = reviewingStepIndex,
      controller.session.phase == .guide,
      let progress = controller.session.guideProgress
    else { return nil }
    return progress.completedAction(at: index)
  }

  var body: some View {
    ScreenScaffold {
      if let index = reviewingStepIndex,
        let progress = controller.session.guideProgress,
        let reviewed = reviewedAction
      {
        reviewProgressHeader(progress, reviewingIndex: index)
        reviewStageCard(reviewed)
        reviewControlsCard(progress, reviewingIndex: index)
      } else {
        if let progress = controller.session.guideProgress {
          progressHeader(progress)
        }
        if let action = controller.session.pendingAction {
          stageCard(action)
          controlsCard(action)
        } else if isSavingStep {
          ProgressView("Updating step…")
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .card()
        }
      }
      if controller.session.phase == .guide {
        Button {
          controller.send(.mismatch)
        } label: {
          Label("My cube looks different", systemImage: "arrow.triangle.2.circlepath")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier("guide.mismatch")
      }
    }
    .task(id: controller.session.pendingAction?.id) {
      comparisonAfter = false
      reviewingStepIndex = nil
      reviewAfter = false
      isOrbited = false
      orbitResetToken &+= 1
      presentation.setReduceMotion(reduceMotion || CubeRendererPolicy.requiresStaticRenderer())
      presentation.refreshLabels(differentiateWithoutColor: differentiate)
      presentation.prepare()
      triggerAutoPlayIfEligible()
    }
    .onChange(of: controller.session.aligned) { _, aligned in
      if aligned { triggerAutoPlayIfEligible() }
    }
    .onChange(of: controller.session.phase) { _, phase in
      comparisonAfter = false
      if phase != .guide {
        reviewingStepIndex = nil
        reviewAfter = false
        isOrbited = false
      }
      if phase == .guide { triggerAutoPlayIfEligible() }
    }
    .onChange(of: differentiate) { _, value in
      presentation.refreshLabels(differentiateWithoutColor: value)
    }
    .onChange(of: reduceMotion) { _, value in
      isOrbited = false
      presentation.setReduceMotion(value || CubeRendererPolicy.requiresStaticRenderer())
    }
    .onDisappear { presentation.stop() }
  }

  private func triggerAutoPlayIfEligible() {
    guard reviewingStepIndex == nil,
      controller.preferences.autoPlaySteps,
      !presentation.reduceMotion,
      controller.session.phase == .guide,
      controller.session.aligned,
      controller.session.preparationDurable,
      controller.session.preview == .idle
    else { return }
    _ = controller.send(.play)
  }

  private func progressHeader(_ progress: GuideProgress) -> some View {
    let total = max(1, progress.actions.count)
    let step = min(total, progress.acknowledgedActions + 1)
    let fraction = Double(progress.acknowledgedActions) / Double(total)
    let percent = Int((fraction * 100).rounded())

    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("Step \(step) of \(total)")
          .font(.headline.weight(.bold))
          .accessibilityIdentifier("guide.progress")
        Text("\(percent)%")
          .font(.caption.weight(.semibold))
          .padding(.horizontal, 8)
          .padding(.vertical, 2)
          .background(Color.appAccentSoft, in: Capsule())
          .foregroundStyle(Color.accentColor)
        Spacer()
        HStack(spacing: 4) {
          Image(systemName: "checkmark.seal.fill")
            .foregroundStyle(Color.appSuccess)
            .accessibilityHidden(true)
          Text("Solution verified")
            .accessibilityIdentifier("solve.verified")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      }
      ProgressView(value: fraction)
        .tint(Color.accentColor)
      Text("\(progress.plan.moves.count) moves in the verified solution.")
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("solve.moveCount")
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(Color.appBorder, lineWidth: 1)
    )
  }

  private func reviewProgressHeader(_ progress: GuideProgress, reviewingIndex: Int) -> some View {
    let total = max(1, progress.actions.count)
    let activeStep = min(total, progress.acknowledgedActions + 1)
    let fraction = Double(progress.acknowledgedActions) / Double(total)

    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("Step \(reviewingIndex + 1) of \(total)")
          .font(.headline.weight(.bold))
          .accessibilityIdentifier("guide.progress")
        Text("Read-only")
          .font(.caption.weight(.semibold))
          .padding(.horizontal, 8)
          .padding(.vertical, 2)
          .background(Color.appWarning.opacity(0.16), in: Capsule())
          .foregroundStyle(Color.appWarning)
        Spacer()
      }
      ProgressView(value: fraction)
        .tint(Color.accentColor)
      Text("Reviewing completed step · Your cube stays at Step \(activeStep).")
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("guide.reviewBanner")
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(Color.appBorder, lineWidth: 1)
    )
  }

  private func stageCard(_ action: GuideAction) -> some View {
    let info = PhraseCatalog.instruction(for: action)
    return VStack(spacing: 10) {
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(info.headline)
            .font(.headline.weight(.bold))
            .fixedSize(horizontal: false, vertical: true)
          Text(info.detail)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        if controller.preferences.showMoveNotation {
          Text(info.notation)
            .font(.system(.callout, design: .monospaced).weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.appAccentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("Notation \(info.notation)")
            .accessibilityIdentifier("guide.notation")
        }
      }

      if !presentation.reduceMotion {
        Text(showingAfter ? "Expected after this action" : presentation.previewDescription)
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("guide.previewState")
      }

      if presentation.reduceMotion, let palette = controller.palette {
        StaticGuideView(
          action: action, palette: palette, after: showingAfter,
          showColorLabels: controller.preferences.colorLabelsEnabled(
            differentiateWithoutColor: differentiate))
      } else if let scene = presentation.scene {
        ZStack(alignment: .topTrailing) {
          GuideSceneSurface(
            model: scene,
            showColorLabels: controller.preferences.colorLabelsEnabled(
              differentiateWithoutColor: differentiate),
            orbitResetToken: orbitResetToken,
            onOrbitChanged: { isOrbited = $0 }
          )
          .id(ObjectIdentifier(scene))
          .frame(height: 224)
          .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
          .accessibilityLabel("Cube demonstration")
          .accessibilityIdentifier("guide.animatedCube")

          if isOrbited {
            Button("Reset angle") {
              orbitResetToken &+= 1
              isOrbited = false
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(8)
            .accessibilityIdentifier("guide.resetAngle")
          }
        }
        if let palette = controller.palette {
          GuideDirectionDiagram(action: action, palette: palette, after: showingAfter)
        }
      }

      Text(anchors(action, after: showingAfter))
        .font(.caption.weight(.medium))
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .card()
  }

  private func reviewStageCard(_ action: GuideAction) -> some View {
    let info = PhraseCatalog.instruction(for: action)
    let showLabels = controller.preferences.colorLabelsEnabled(
      differentiateWithoutColor: differentiate)
    return VStack(spacing: 10) {
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(info.headline)
            .font(.headline.weight(.bold))
            .fixedSize(horizontal: false, vertical: true)
          Text(info.detail)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        if controller.preferences.showMoveNotation {
          Text(info.notation)
            .font(.system(.callout, design: .monospaced).weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.appAccentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("Notation \(info.notation)")
            .accessibilityIdentifier("guide.notation")
        }
      }

      if !presentation.reduceMotion {
        Text(reviewAfter ? "Expected after this step" : "Before this step")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("guide.previewState")
      }

      if let palette = controller.palette {
        if presentation.reduceMotion {
          StaticGuideView(
            action: action, palette: palette, after: reviewAfter,
            showColorLabels: showLabels)
        } else {
          let reviewDraft = ManualDraft(
            facelets: reviewAfter ? action.after : action.before,
            palette: palette)
          let reviewPose = reviewAfter ? action.toPose : action.fromPose
          ZStack(alignment: .topTrailing) {
            CubeSceneView(
              draft: reviewDraft, pose: reviewPose, showColorLabels: showLabels,
              interactive: true, allowsVerticalOrbitStart: false,
              orbitResetToken: orbitResetToken,
              onOrbitChanged: { isOrbited = $0 }
            )
            .frame(height: 224)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityLabel("Completed step preview")
            .accessibilityIdentifier("guide.reviewCube")

            if isOrbited {
              Button("Reset angle") {
                orbitResetToken &+= 1
                isOrbited = false
              }
              .font(.caption.weight(.semibold))
              .padding(.horizontal, 12)
              .frame(minHeight: 44)
              .background(.ultraThinMaterial, in: Capsule())
              .padding(8)
              .accessibilityIdentifier("guide.resetAngle")
            }
          }
          GuideDirectionDiagram(action: action, palette: palette, after: reviewAfter)
        }
      }

      Text(anchors(action, after: reviewAfter))
        .font(.caption.weight(.medium))
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .card()
  }

  private func reviewControlsCard(_ progress: GuideProgress, reviewingIndex: Int) -> some View {
    let activeStep = min(max(1, progress.actions.count), progress.acknowledgedActions + 1)
    return VStack(spacing: 10) {
      Text("Browsing a completed step does not change your saved progress. If your physical cube looks different, start a fresh scan below.")
        .font(.footnote)
        .foregroundStyle(.secondary)

      controlsLayout {
        Button("Show before") {
          reviewAfter = false
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .buttonStyle(.bordered)
        .accessibilityIdentifier("guide.reviewBefore")

        Button("Show expected after") {
          reviewAfter = true
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .buttonStyle(.bordered)
        .accessibilityIdentifier("guide.reviewAfter")
      }

      controlsLayout {
        Button {
          HapticFeedback.selection(enabled: controller.preferences.haptics)
          reviewingStepIndex = max(0, reviewingIndex - 1)
          reviewAfter = false
          orbitResetToken &+= 1
          isOrbited = false
        } label: {
          Label("Previous", systemImage: "chevron.backward")
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(reviewingIndex == 0)
        .accessibilityIdentifier("guide.reviewPrevious")

        Button {
          HapticFeedback.selection(enabled: controller.preferences.haptics)
          if reviewingIndex + 1 < progress.acknowledgedActions {
            reviewingStepIndex = reviewingIndex + 1
          } else {
            reviewingStepIndex = nil
          }
          reviewAfter = false
          orbitResetToken &+= 1
          isOrbited = false
        } label: {
          Label("Next", systemImage: "chevron.forward")
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("guide.reviewNext")
      }

      CTAButton(
        "Return to Step \(activeStep)", symbol: "arrow.uturn.forward",
        identifier: "guide.returnToCurrent", kind: .primary
      ) {
        HapticFeedback.selection(enabled: controller.preferences.haptics)
        reviewingStepIndex = nil
        reviewAfter = false
        orbitResetToken &+= 1
        isOrbited = false
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  private func controlsCard(_ action: GuideAction) -> some View {
    VStack(spacing: 10) {
      if [.resumeCheck, .storageError].contains(controller.session.phase) {
        Text(
          "Compare your physical cube before continuing. If a regrip was interrupted, return to the pictured holding position."
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        controlsLayout {
          Button("Show before") {
            comparisonAfter = false
            presentation.showComparison(after: false)
          }
          .frame(maxWidth: .infinity, minHeight: 44)
          .buttonStyle(.bordered)
          .accessibilityIdentifier("guide.showBefore")

          Button("Show expected after") {
            comparisonAfter = true
            presentation.showComparison(after: true)
          }
          .frame(maxWidth: .infinity, minHeight: 44)
          .buttonStyle(.bordered)
          .accessibilityIdentifier("guide.showAfter")
        }
        CTAButton("Matches before", identifier: "guide.matchesBefore", kind: .primary) {
          controller.send(.compare(.before))
        }
        CTAButton("Matches after", identifier: "guide.matchesAfter", kind: .secondary) {
          controller.send(.compare(.after))
        }
        .disabled(!controller.session.preparationDurable)
        Button("Not sure—start again") { controller.send(.compare(.uncertain)) }
          .frame(maxWidth: .infinity, minHeight: 44)
          .buttonStyle(.bordered)
          .accessibilityIdentifier("guide.uncertain")
      } else if !controller.session.aligned {
        Text("Hold your cube with the front and top colors matching above.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
        CTAButton(
          "I'm holding it like this", symbol: "hand.thumbsup.fill", identifier: "guide.align",
          kind: .primary
        ) {
          controller.send(.confirmAlignment)
        }
        .disabled(isSavingStep)
      } else {
        controlsLayout {
          if let progress = controller.session.guideProgress, progress.hasCompletedSteps {
            Button {
              HapticFeedback.selection(enabled: controller.preferences.haptics)
              if controller.session.preview == .playing {
                _ = controller.send(.pause)
              }
              reviewAfter = false
              orbitResetToken &+= 1
              isOrbited = false
              reviewingStepIndex = progress.acknowledgedActions - 1
            } label: {
              Label("Back", systemImage: "chevron.backward")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(isSavingStep)
            .accessibilityLabel("Review previous step")
            .accessibilityIdentifier("guide.back")
          }

          Button {
            orbitResetToken &+= 1
            isOrbited = false
            controller.send(.play)
          } label: {
            Label(
              controller.session.preview == .paused ? "Continue" : "Play",
              systemImage: "play.fill"
            )
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.bordered)
          .accessibilityLabel(controller.session.preview == .paused ? "Continue preview" : "Play")
          .accessibilityIdentifier("guide.play")
          .disabled(isSavingStep || controller.session.preview == .playing)

          Button {
            controller.send(.pause)
          } label: {
            Label("Pause", systemImage: "pause.fill")
              .font(.subheadline.weight(.medium))
              .lineLimit(1)
              .minimumScaleFactor(0.8)
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.bordered)
          .accessibilityLabel("Pause")
          .accessibilityIdentifier("guide.pause")
          .disabled(isSavingStep || controller.session.preview != .playing)

          Button {
            orbitResetToken &+= 1
            isOrbited = false
            controller.send(.replay)
          } label: {
            Label("Replay", systemImage: "arrow.counterclockwise")
              .font(.subheadline.weight(.medium))
              .lineLimit(1)
              .minimumScaleFactor(0.8)
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.bordered)
          .disabled(isSavingStep)
          .accessibilityLabel("Replay")
          .accessibilityIdentifier("guide.replay")
        }

        CTAButton(
          acknowledgement(action),
          symbol: isSavingStep ? nil : "checkmark",
          identifier: "guide.acknowledge",
          kind: .primary
        ) {
          switch controller.send(.acknowledge(action.id)) {
          case .accepted:
            HapticFeedback.light(
              enabled: controller.preferences.haptics,
              effectsEnabled: controller.preferences.effects)
          case .rejected:
            HapticFeedback.warning(
              enabled: controller.preferences.haptics,
              effectsEnabled: controller.preferences.effects)
          case .ignored:
            break
          }
        }
        .disabled(isSavingStep)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  private func anchors(_ action: GuideAction, after: Bool) -> String {
    guard let palette = controller.palette else { return "" }
    let pose = after ? action.toPose : action.fromPose
    func color(_ face: Face) -> String {
      palette.colors[Int(pose.canonicalFace(at: face).rawValue)].title
    }
    return "Front: \(color(.front)) · Top: \(color(.up)) · Right: \(color(.right))"
  }

  private func acknowledgement(_ action: GuideAction) -> String {
    if case .regrip = action.operation { return "I'm holding it like this" }
    return "I did this move"
  }
}

/// Interactive SceneKit surface for guided moves; SwiftUI updates never reset an active preview.
struct GuideSceneSurface: UIViewRepresentable {
  let model: CubeSceneModel
  let showColorLabels: Bool
  var orbitResetToken: Int = 0
  var onOrbitChanged: ((Bool) -> Void)? = nil
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @MainActor
  final class Coordinator {
    weak var model: CubeSceneModel?
    var orbitController: CubeOrbitController?
    var lastResetToken: Int = 0
    var reduceMotion: Bool = false
    nonisolated deinit {}
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> SCNView {
    let (view, orbit) = CubeSceneView.makeInteractiveView(
      model: model, interactive: true, allowsVerticalOrbitStart: false,
      colorScheme: colorScheme, onOrbitChanged: onOrbitChanged)
    context.coordinator.model = model
    context.coordinator.orbitController = orbit
    context.coordinator.lastResetToken = orbitResetToken
    context.coordinator.reduceMotion = reduceMotion
    let coordinator = context.coordinator
    model.onBeginPreview = { [weak orbit, weak coordinator] in
      orbit?.reset(animated: !(coordinator?.reduceMotion ?? false))
    }
    return view
  }

  func updateUIView(_ view: SCNView, context: Context) {
    model.setColorLabels(showColorLabels)
    context.coordinator.reduceMotion = reduceMotion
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
    view.pointOfView = nil
    view.scene?.rootNode.childNodes.forEach { $0.removeFromParentNode() }
    view.scene = nil
    view.isHidden = true
  }
}

/// Read-only sheet allowing users on `.expectedSolved` to inspect the final step and every earlier
/// acknowledged step without mutating `acknowledgedActions` or persisted progress.
struct CompletedStepsReviewSheet: View {
  let progress: GuideProgress
  let palette: CenterPalette
  let preferences: AppPreferences
  @State private var index: Int
  @State private var showingAfter = false
  @State private var orbitResetToken = 0
  @State private var isOrbited = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(progress: GuideProgress, palette: CenterPalette, preferences: AppPreferences) {
    self.progress = progress
    self.palette = palette
    self.preferences = preferences
    _index = State(initialValue: max(0, progress.acknowledgedActions - 1))
  }

  private var controlsLayout: AnyLayout {
    textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
  }

  private var useStaticRenderer: Bool {
    reduceMotion || CubeRendererPolicy.requiresStaticRenderer()
  }

  var body: some View {
    NavigationStack {
      ScreenScaffold {
        if let action = progress.completedAction(at: index) {
          headerCard
          stageCard(action)
          controlsCard
        }
      }
      .navigationTitle("Completed steps")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .accessibilityIdentifier("completion.reviewDone")
        }
      }
      .onChange(of: reduceMotion) { _, _ in isOrbited = false }
    }
  }

  private var headerCard: some View {
    let total = max(1, progress.actions.count)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("Step \(index + 1) of \(total)")
          .font(.headline.weight(.bold))
          .accessibilityIdentifier("completion.reviewProgress")
        Text("Read-only")
          .font(.caption.weight(.semibold))
          .padding(.horizontal, 8)
          .padding(.vertical, 2)
          .background(Color.appWarning.opacity(0.16), in: Capsule())
          .foregroundStyle(Color.appWarning)
        Spacer()
      }
      Text("Reviewing completed steps does not change your saved progress.")
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("completion.reviewBanner")
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .stroke(Color.appBorder, lineWidth: 1)
    )
  }

  private func stageCard(_ action: GuideAction) -> some View {
    let info = PhraseCatalog.instruction(for: action)
    let showLabels = preferences.colorLabelsEnabled(differentiateWithoutColor: differentiate)
    return VStack(spacing: 10) {
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(info.headline)
            .font(.headline.weight(.bold))
            .fixedSize(horizontal: false, vertical: true)
          Text(info.detail)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        if preferences.showMoveNotation {
          Text(info.notation)
            .font(.system(.callout, design: .monospaced).weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.appAccentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("Notation \(info.notation)")
        }
      }

      if !useStaticRenderer {
        Text(showingAfter ? "Expected after this step" : "Before this step")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      if useStaticRenderer {
        StaticGuideView(
          action: action, palette: palette, after: showingAfter, showColorLabels: showLabels)
      } else {
        let reviewDraft = ManualDraft(
          facelets: showingAfter ? action.after : action.before, palette: palette)
        let reviewPose = showingAfter ? action.toPose : action.fromPose
        ZStack(alignment: .topTrailing) {
          CubeSceneView(
            draft: reviewDraft, pose: reviewPose, showColorLabels: showLabels,
            interactive: true, allowsVerticalOrbitStart: false,
            orbitResetToken: orbitResetToken,
            onOrbitChanged: { isOrbited = $0 }
          )
          .frame(height: 224)
          .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
          .accessibilityLabel("Completed step preview")

          if isOrbited {
            Button("Reset angle") {
              orbitResetToken &+= 1
              isOrbited = false
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(8)
          }
        }
        GuideDirectionDiagram(action: action, palette: palette, after: showingAfter)
      }

      Text(anchors(action))
        .font(.caption.weight(.medium))
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .card()
  }

  private var controlsCard: some View {
    let lastIndex = max(0, progress.acknowledgedActions - 1)
    return VStack(spacing: 10) {
      controlsLayout {
        Button("Show before") { showingAfter = false }
          .frame(maxWidth: .infinity, minHeight: 44)
          .buttonStyle(.bordered)
          .accessibilityIdentifier("completion.reviewBefore")

        Button("Show expected after") { showingAfter = true }
          .frame(maxWidth: .infinity, minHeight: 44)
          .buttonStyle(.bordered)
          .accessibilityIdentifier("completion.reviewAfter")
      }

      controlsLayout {
        Button {
          HapticFeedback.selection(enabled: preferences.haptics)
          index = max(0, index - 1)
          showingAfter = false
          orbitResetToken &+= 1
          isOrbited = false
        } label: {
          Label("Previous", systemImage: "chevron.backward")
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(index == 0)
        .accessibilityIdentifier("completion.reviewPrevious")

        Button {
          HapticFeedback.selection(enabled: preferences.haptics)
          index = min(lastIndex, index + 1)
          showingAfter = false
          orbitResetToken &+= 1
          isOrbited = false
        } label: {
          Label("Next", systemImage: "chevron.forward")
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(index >= lastIndex)
        .accessibilityIdentifier("completion.reviewNext")
      }

      CTAButton("Back to completion check", identifier: "completion.reviewClose", kind: .primary) {
        dismiss()
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  private func anchors(_ action: GuideAction) -> String {
    let pose = showingAfter ? action.toPose : action.fromPose
    func color(_ face: Face) -> String {
      palette.colors[Int(pose.canonicalFace(at: face).rawValue)].title
    }
    return "Front: \(color(.front)) · Top: \(color(.up)) · Right: \(color(.right))"
  }
}
