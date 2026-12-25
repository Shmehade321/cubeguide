import Combine
import CubeCore
import CubeScan
import CubeSession
import CubeSolver3
import SwiftUI
import UIKit

struct ContentView: View {
  @State private var controller: SessionController
  @State private var presentation: GuidePresentation?
  @State private var camera: CameraCapture?
  private let isPractice: Bool
  @State private var showingPractice = false
  @State private var replacingAfterRecovery = false
  @State private var replacing = false
  @State private var replacingWithScan = false
  @State private var deleting = false
  @State private var reviewingInput = false
  @State private var showingHelp = false
  @State private var showingSettings = false
  @State private var showingScanIntroduction = false
  @State private var discardingScan = false
  @State private var thermalNotice = false
  @State private var scanStartErrorMessage: String?
  @State private var choosingFallbackManualCenters = false
  @State private var awaitingCompletionFeedback = false
  @State private var reviewingCompletedSteps = false
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase

  init() {
    let presentation = GuidePresentation()
    let camera = CameraCapture()
    let controller = AppDependencies().makeSessionController(playback: presentation, camera: camera)
    presentation.bind(controller)
    _controller = State(initialValue: controller)
    _presentation = State(initialValue: presentation)
    _camera = State(initialValue: camera)
    isPractice = false
  }

  init(controller: SessionController, isPractice: Bool, presentation: GuidePresentation? = nil) {
    _presentation = State(initialValue: presentation)
    _controller = State(initialValue: controller)
    _camera = State(initialValue: nil)
    self.isPractice = isPractice
  }

  private var isActivelyScanning: Bool {
    controller.scanWorkflow != nil && controller.scanWorkflow?.phase != .home
  }

  // Decomposed into separately checked properties so Swift 6.2 type-checks rapidly.
  var body: some View {
    presentedContent
      .task { await controller.load() }
      .onChange(of: scenePhase) { _, phase in scenePhaseChanged(phase) }
      .onChange(of: controller.scanWorkflow?.phase) { _, _ in updateIdleTimer() }
      .onChange(of: controller.session.preview) { _, _ in updateIdleTimer() }
      .onChange(of: controller.session.phase) { _, new in sessionPhaseChanged(new) }
      .onReceive(thermalStateChanges) { _ in thermalStateChanged() }
      .onReceive(orientationChanges) { _ in orientationChanged() }
      .onReceive(memoryWarnings) { _ in memoryWarningReceived() }
      .onAppear { appeared() }
      .onDisappear { disappeared() }
  }

  private var presentedContent: some View {
    NavigationStack { navigationContent }
      .fullScreenCover(isPresented: $showingPractice) {
        PracticeView(preferences: controller.preferences)
      }
      .sheet(isPresented: $showingHelp) { HelpView() }
      .sheet(isPresented: $showingSettings) { SettingsView(controller: controller) }
      .sheet(isPresented: $reviewingCompletedSteps) {
        if let progress = controller.session.guideProgress, let palette = controller.palette {
          CompletedStepsReviewSheet(
            progress: progress, palette: palette, preferences: controller.preferences)
        }
      }
  }

  private var navigationContent: some View {
    titledContent
      .alert("Replace your saved cube?", isPresented: $replacing) {
        manualReplacementActions
      } message: {
        Text(
          "Your current cube and guide will no longer be active. Start again only if you want to enter a different cube."
        )
      }
      .alert("Replace your saved cube?", isPresented: $replacingWithScan) {
        scanReplacementActions
      } message: {
        Text("Your current cube and guide stay saved until you confirm and start the new scan.")
      }
      .alert("Delete all local data?", isPresented: $deleting) {
        deletionActions
      } message: {
        Text(
          "This removes your saved colors, guide, and local diagnostics and resets all preferences on this device."
        )
      }
      .alert("Your iPhone is too warm", isPresented: $thermalNotice) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(
          "Solving stopped so the iPhone can cool down. Your colors are saved. When it has cooled, tap Solve to try again."
        )
      }
      .alert(
        "Couldn't start camera scan",
        isPresented: Binding(
          get: { scanStartErrorMessage != nil },
          set: { if !$0 { scanStartErrorMessage = nil } })
      ) {
        Button("Enter colors manually") {
          scanStartErrorMessage = nil
          reviewingInput = false
          controller.send(.startManual(replacing: controller.session.hasWork))
        }
        Button("OK", role: .cancel) { scanStartErrorMessage = nil }
      } message: {
        Text(scanStartErrorMessage ?? "The camera scan could not start. You can enter colors manually instead.")
      }
  }

  private var titledContent: some View {
    root
      .navigationTitle(navigationTitle)
      .navigationBarTitleDisplayMode(titleDisplayMode)
      .toolbar(showingScanIntroduction ? .hidden : .visible, for: .navigationBar)
      .toolbar { toolbarItems }
  }

  @ViewBuilder private var root: some View {
    if controller.loadStatus == .idle || controller.loadStatus == .loading {
      ProgressView("Opening saved cube…")
    } else if controller.loadStatus == .failed {
      failure("Couldn't open your saved cube") { Task { await controller.load() } }
    } else if controller.session.phase == .deleting || controller.session.phase == .deletionError {
      sessionContent
    } else if controller.manualFallbackStatus == .saving {
      ProgressView("Saving manual entry…")
    } else if controller.manualFallbackStatus == .failed {
      failure("Couldn't save manual entry") { controller.retryManualFallback() }
    } else if showingScanIntroduction {
      scanIntroduction
    } else {
      scanOrSessionContent
    }
  }

  private var scanIntroduction: some View {
    ScanIntroductionView(
      start: {
        showingScanIntroduction = false
        Task { await beginScan(purpose: .newCube, replacing: controller.session.hasWork) }
      },
      enterManually: {
        showingScanIntroduction = false
        reviewingInput = false
        controller.send(.startManual(replacing: controller.session.hasWork))
      },
      cancel: { showingScanIntroduction = false }
    )
  }

  private func beginScan(purpose: ScanPurpose, replacing: Bool) async {
    guard !controller.isStartingScan else { return }
    let result = await controller.startScan(purpose: purpose, replacing: replacing)
    if case .rejected(let reason) = result, reason != .replacementRequired {
      controller.recordDiagnostic(
        category: .camera, code: "scan_start_rejected",
        summary: "Could not start \(purpose) scan (\(reason))")
      scanStartErrorMessage =
        "The camera scan couldn't start right now. You can retry or enter your cube colors manually."
    }
  }

  @ViewBuilder private var scanOrSessionContent: some View {
    if controller.discardStatus == .saving {
      ProgressView("Discarding scan…")
    } else if controller.discardStatus == .failed {
      failure("Couldn't discard the scan") { controller.retryDraftDiscard() }
    } else if let workflow = controller.scanWorkflow, workflow.phase != .home, let camera {
      ScanFlowView(controller: controller, camera: camera)
    } else if controller.scanWorkflow != nil, camera != nil {
      parkedScan
    } else if let savedScan = controller.pendingScan {
      ScreenScaffold {
        VStack(alignment: .leading, spacing: 12) {
          Text("Camera unavailable for saved scan").font(.title3.bold())
          Text(
            "You can continue with manual color entry using your saved colors, or discard this scan."
          )
          .foregroundStyle(.secondary)
          CTAButton("Enter colors manually", symbol: "square.grid.3x3", kind: .primary) {
            if let centers = savedScan.draft.confirmedCenters {
              controller.switchScanToManual(confirmedCenters: centers, confirmed: true)
            } else {
              choosingFallbackManualCenters = true
            }
          }
          CTAButton("Discard scan", kind: .secondary, role: .destructive) {
            controller.discardDraft(confirmed: true)
          }
        }
        .card()
      }
      .sheet(isPresented: $choosingFallbackManualCenters) {
        NavigationStack {
          CenterAssignmentView(initial: savedScan.draft.confirmedCenters) { palette in
            choosingFallbackManualCenters = false
            controller.switchScanToManual(confirmedCenters: palette, confirmed: true)
          }
          .navigationTitle("Manual entry")
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Cancel") { choosingFallbackManualCenters = false }
            }
          }
        }
      }
    } else {
      sessionContent
    }
  }

  private var navigationTitle: LocalizedStringKey {
    if isPractice { return "Practice" }
    if isActivelyScanning { return "Scan cube" }
    if controller.session.phase == .home { return "CubeGuide" }
    return controller.session.plan == nil ? "Enter colors" : "Your cube"
  }

  private var titleDisplayMode: NavigationBarItem.TitleDisplayMode {
    controller.session.phase == .home && !showingScanIntroduction && !isActivelyScanning
      ? .large : .inline
  }

  @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
    if controller.loadStatus == .ready,
      controller.session.phase != .home || isActivelyScanning
    {
      ToolbarItemGroup(placement: .topBarTrailing) {
        if !isPractice {
          Button("Settings", systemImage: "gearshape") {
            controller.pauseForAuxiliaryNavigation()
            showingSettings = true
          }
          .accessibilityIdentifier("navigation.settings")
        }
        Button("Help", systemImage: "questionmark.circle", action: openHelp)
          .accessibilityIdentifier("navigation.help")
      }
      ToolbarItem(placement: .topBarLeading) {
        Button("Home", action: goHome)
          .accessibilityIdentifier("editor.home")
          .disabled(homeDisabled)
      }
    }
  }

  private var homeDisabled: Bool {
    if controller.scanWorkflow?.phase == .home { return true }
    switch controller.session.phase {
    case .deleting, .deletionError, .manualStartError, .draftStorageError,
      .completionStorageError, .recoveryStorageError:
      return true
    default:
      return false
    }
  }

  @ViewBuilder private var manualReplacementActions: some View {
    Button("Keep current", role: .cancel) {}.accessibilityIdentifier("replacement.keep")
    Button("Replace current", role: .destructive) {
      reviewingInput = false
      controller.send(.startManual(replacing: true))
    }
    .accessibilityIdentifier("replacement.confirm")
  }

  @ViewBuilder private var scanReplacementActions: some View {
    Button("Keep current", role: .cancel) {}.accessibilityIdentifier("scanReplacement.keep")
    Button("Replace current", role: .destructive) {
      if controller.session.phase != .home { controller.send(.cancel) }
      showingScanIntroduction = true
    }
    .accessibilityIdentifier("scanReplacement.confirm")
  }

  @ViewBuilder private var deletionActions: some View {
    Button("Cancel", role: .cancel) {}
    Button("Delete local data", role: .destructive) {
      controller.send(.deleteLocalData(confirmed: true))
    }
    .accessibilityIdentifier("delete.confirm")
  }

  private var thermalStateChanges:
    Publishers.ReceiveOn<NotificationCenter.Publisher, DispatchQueue>
  {
    NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
      .receive(on: DispatchQueue.main)
  }

  private var orientationChanges: NotificationCenter.Publisher {
    NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)
  }

  private var memoryWarnings: NotificationCenter.Publisher {
    NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
  }

  private func scenePhaseChanged(_ phase: ScenePhase) {
    switch phase {
    case .background:
      controller.send(.background)
    case .inactive:
      if controller.session.preview == .playing { controller.send(.pause) }
    default:
      break
    }
    updateIdleTimer()
  }

  private func sessionPhaseChanged(_ new: SessionPhase) {
    if new != .expectedSolved {
      reviewingCompletedSteps = false
    }
    if new == .savingCompletion {
      awaitingCompletionFeedback = true
    } else if awaitingCompletionFeedback {
      awaitingCompletionFeedback = false
      if new == .completed {
        HapticFeedback.success(
          enabled: controller.preferences.haptics,
          effectsEnabled: controller.preferences.effects)
      }
    }
    if new == .solveError, let failure = controller.session.solveFailure {
      controller.recordDiagnostic(
        category: .solver, code: "solve_error", summary: "Solver ended with \(failure)")
    } else if [.storageError, .draftStorageError, .manualStartError, .completionStorageError,
      .recoveryStorageError].contains(new)
    {
      controller.recordDiagnostic(
        category: .storage, code: new.rawValue, summary: "Storage write entered \(new.rawValue)")
    }
  }

  private func thermalStateChanged() {
    let state = ProcessInfo.processInfo.thermalState
    guard state == .serious || state == .critical else { return }
    if controller.scanWorkflow != nil {
      controller.sendScan(.interrupt(.thermal))
    } else {
      let wasSolving = controller.session.phase == .solving
      controller.send(.background)
      if wasSolving && controller.session.phase == .offer { thermalNotice = true }
    }
    updateIdleTimer()
  }

  private func orientationChanged() {
    if controller.scanWorkflow?.phase == .freezing,
      UIDevice.current.orientation.isValidInterfaceOrientation
    {
      controller.sendScan(.interrupt(.orientationChanged))
    }
  }

  private func memoryWarningReceived() {
    if controller.scanWorkflow != nil {
      controller.sendScan(.interrupt(.cameraUnavailable))
    } else if controller.session.preview == .playing {
      controller.send(.pause)
    }
    updateIdleTimer()
  }

  private func appeared() {
    UIDevice.current.beginGeneratingDeviceOrientationNotifications()
    updateIdleTimer()
  }

  private func disappeared() {
    UIDevice.current.endGeneratingDeviceOrientationNotifications()
    UIApplication.shared.isIdleTimerDisabled = false
  }

  private func updateIdleTimer() {
    UIApplication.shared.isIdleTimerDisabled = scenePhase == .active
      && IdleTimerPolicy.shouldDisable(
        scanPhase: controller.scanWorkflow?.phase, preview: controller.session.preview)
  }

  @ViewBuilder private var sessionContent: some View {
    switch controller.session.phase {
    case .home:
      homeContent
    case .editing, .savingDraft:
      if let draft = controller.session.draft {
        ManualEditorView(
          draft: draft,
          showColorLabels: controller.preferences.colorLabelsEnabled(
            differentiateWithoutColor: differentiate),
          saving: controller.session.phase == .savingDraft,
          reviewCells: reviewingInput ? relatedCells : [],
          hapticsEnabled: controller.preferences.haptics,
          validate: { controller.send(.validateDraft) }
        ) {
          controller.send(.editDraft($0))
        }
      } else {
        CenterAssignmentView(initial: nil) { controller.send(.editDraft(.centers($0))) }
      }
    case .invalid:
      invalidContent
    case .alreadySolved:
      alreadySolvedContent
    case .offer:
      offerContent
    case .solving:
      CalculationView { controller.send(.cancel) }
    case .solveError:
      solveErrorContent
    case .preparingAction, .guide, .resumeCheck, .savingAcknowledgement, .storageError:
      if let presentation {
        GuideFlowView(controller: controller, presentation: presentation)
      } else {
        ContentUnavailableView("Guide unavailable", systemImage: "cube")
      }
    case .recovery:
      recoveryContent
    case .savingRecovery: ProgressView("Pausing your saved guide…")
    case .recoveryStorageError:
      failure("Couldn't save recovery") { controller.send(.retryRecoverySave) }
    case .expectedSolved:
      expectedSolvedContent
    case .savingCompletion: ProgressView("Saving completion…")
    case .completionStorageError:
      failure("Couldn't save completion") { controller.send(.retryCompletionSave) }
    case .completed:
      completedContent
    case .startingManual: ProgressView("Starting your cube…")
    case .deleting: ProgressView("Deleting saved cube…")
    case .draftStorageError:
      failure("Couldn't save your colors") { controller.send(.retryDraftSave) }
    case .manualStartError:
      failure("Couldn't start a new cube") { controller.send(.retryManualStart) }
    case .deletionError:
      failure("Couldn't delete your saved cube") { controller.send(.retryDeletion) }
    }
  }

  @ViewBuilder private var homeContent: some View {
    if isPractice {
      ScreenScaffold {
        VStack(alignment: .leading, spacing: 14) {
          Text("Practice paused").font(.title3.bold())
          Text("Your example stays here until you exit practice.")
            .foregroundStyle(.secondary)
          if controller.session.hasWork {
            CTAButton(
              "Resume example", symbol: "play.fill", identifier: "practice.resume", kind: .primary
            ) {
              controller.send(.resume)
            }
          }
        }
        .card()
      }
    } else {
      ScreenScaffold {
        homeHeroCard
        homeMenuCard
      }
    }
  }

  private var homeHeroDraft: (draft: ManualDraft, pose: CubeOrientation) {
    if let progress = controller.session.guideProgress, let palette = controller.palette {
      return (Self.previewDraft(from: progress.state, palette: palette), progress.pose)
    }
    if let draft = controller.session.draft {
      return (draft, .identity)
    }
    if let cube = controller.session.confirmedCube, let palette = controller.palette {
      return (Self.previewDraft(from: cube.facelets, palette: palette), .identity)
    }
    if let example = try? PracticeExample.draft() {
      return (example, .identity)
    }
    return (ManualDraft(palette: CenterPalette.standardWestern), .identity)
  }

  private static func previewDraft(from state: Facelets, palette: CenterPalette) -> ManualDraft {
    var populated = ManualDraft(palette: palette)
    let faces = state.faces
    for face in Face.allCases {
      let base = Int(face.rawValue) * 9
      for row in 0..<3 {
        for col in 0..<3 where !(row == 1 && col == 1) {
          let color = palette.colors[Int(faces[base + row * 3 + col].rawValue)]
          if let next = try? populated.setting(face: face, row: row, column: col, color: color) {
            populated = next
          }
        }
      }
    }
    return populated
  }

  private var homeHeroCard: some View {
    let preview = homeHeroDraft
    return VStack(alignment: .leading, spacing: 14) {
      if controller.session.hasWork {
        if let progress = controller.session.guideProgress {
          let total = max(1, progress.actions.count)
          let pct = Int((Double(progress.acknowledgedActions) / Double(total) * 100).rounded())
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(progress.isComplete ? "READY TO CONFIRM" : "IN PROGRESS")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.accentColor)
              Text(
                progress.isComplete
                  ? "Solve complete"
                  : "Step \(progress.acknowledgedActions + 1) of \(total)"
              )
              .font(.title3.bold())
            }
            Spacer()
            Text("\(pct)%")
              .font(.caption.weight(.bold))
              .padding(.horizontal, 10)
              .padding(.vertical, 4)
              .background(Color.appAccentSoft, in: Capsule())
              .foregroundStyle(Color.accentColor)
          }
          ProgressView(value: Double(progress.acknowledgedActions), total: Double(total))
            .tint(Color.accentColor)
        } else {
          VStack(alignment: .leading, spacing: 2) {
            Text("SAVED CUBE")
              .font(.caption2.weight(.bold))
              .foregroundStyle(Color.accentColor)
            Text("Continue where you left off").font(.title3.bold())
          }
        }
      }

      CubeSceneView(
        draft: preview.draft, pose: preview.pose,
        showColorLabels: false, interactive: true, allowsVerticalOrbitStart: false
      )
      .frame(height: 168)
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .accessibilityHidden(true)

      if !controller.session.hasWork {
        VStack(alignment: .leading, spacing: 4) {
          Text("Start with your cube").font(.title2.bold())
          Text(
            "Scan all six faces or paint them manually. Your cube stays completely offline on this iPhone."
          )
          .font(.subheadline)
          .foregroundStyle(.secondary)
        }
      }

      if controller.session.hasWork {
        CTAButton(
          "Resume saved cube", symbol: "play.fill", identifier: "home.resume", kind: .primary
        ) {
          controller.send(.resume)
        }
        let secondaryLayout =
          textSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(spacing: 10))
          : AnyLayout(HStackLayout(spacing: 10))
        secondaryLayout {
          CTAButton(
            "Scan cube", symbol: "camera.viewfinder", identifier: "home.scan", kind: .secondary
          ) {
            replacingWithScan = true
          }
          CTAButton(
            "Enter colors", symbol: "square.grid.3x3", identifier: "home.enterColors",
            kind: .secondary
          ) {
            replacing = true
          }
        }
      } else {
        CTAButton(
          "Scan cube", symbol: "camera.viewfinder", identifier: "home.scan", kind: .primary
        ) {
          showingScanIntroduction = true
        }
        CTAButton(
          "Enter colors", symbol: "square.grid.3x3", identifier: "home.enterColors",
          kind: .secondary
        ) {
          reviewingInput = false
          controller.send(.startManual(replacing: false))
        }
      }
    }
    .card()
  }

  private var homeMenuCard: some View {
    VStack(spacing: 0) {
      MenuRow(
        "Practice with an example",
        subtitle: "Try a quick guided solve",
        symbol: "cube",
        identifier: "home.practice"
      ) {
        controller.pauseForAuxiliaryNavigation()
        showingPractice = true
      }
      Divider().padding(.leading, 46)
      MenuRow(
        "Settings",
        subtitle: "Narration, guidance mode & speed",
        symbol: "gearshape",
        identifier: "home.settings"
      ) {
        controller.pauseForAuxiliaryNavigation()
        showingSettings = true
      }
      Divider().padding(.leading, 46)
      MenuRow(
        "Help",
        subtitle: "Scanning, turns & offline privacy",
        symbol: "questionmark.circle",
        identifier: "home.help",
        action: openHelp
      )
      if controller.session.hasWork {
        Divider().padding(.leading, 46)
        MenuRow(
          "Delete local data",
          symbol: "exclamationmark.triangle",
          identifier: "home.delete",
          role: .destructive
        ) {
          deleting = true
        }
      }
    }
    .card()
  }

  private var invalidContent: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(Color.appWarning)
            .accessibilityHidden(true)
          Text("Check your entered colors")
        }
        .font(.title3.bold())
        ForEach(
          Array((controller.session.validationIssues?.items ?? []).enumerated()), id: \.offset
        ) { _, issue in
          Text(validationMessage(issue, palette: controller.palette))
            .font(.subheadline.weight(.medium))
        }
        if let draft = controller.session.draft, let faces = try? draft.canonicalFacelets() {
          let mismatches = colorCountSummary(for: faces, palette: controller.palette)
          if !mismatches.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
              ForEach(mismatches, id: \.self) { line in
                Text("• \(line)").font(.caption).foregroundStyle(.secondary)
              }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appSurfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
          }
        }
        Text(
          "Compare your entries with the physical cube. No colors have been changed automatically."
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        Text(
          relatedCells.isEmpty
            ? "This check cannot identify a specific faulty sticker. Review all entered faces."
            : "Choose Edit colors to see related stickers marked. A mark does not mean that sticker is wrong; compare all faces for missing or extra colors."
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        CTAButton("Edit colors", symbol: "paintbrush.fill", identifier: "validation.edit", kind: .primary) {
          reviewingInput = true
          controller.send(.edit)
        }
      }
      .card()
    }
  }

  private var alreadySolvedContent: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 14) {
        completionArtwork
        HStack(spacing: 8) {
          Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(Color.appSuccess)
            .accessibilityHidden(true)
          Text("Your entered colors are solved")
        }
        .font(.title3.bold())
        Text("This checks the colors you entered. Compare them with your physical cube.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
        CTAButton("Done", symbol: "checkmark", identifier: "completion.save", kind: .primary, action: confirmCompletion)
        CTAButton("Edit colors", identifier: "validation.edit", kind: .secondary) {
          controller.send(.edit)
        }
      }
      .card()
    }
  }

  private var offerContent: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 8) {
          Image(systemName: "checkmark.seal.fill")
            .foregroundStyle(Color.appSuccess)
            .accessibilityHidden(true)
          Text("Ready to solve?")
        }
        .font(.title3.bold())
        Text(
          "Your entered colors describe a valid scrambled cube. Check that they match your physical cube before generating steps."
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        CTAButton("Solve", symbol: "sparkles", identifier: "solve.consent", kind: .primary) {
          controller.send(.consent(true))
        }
        CTAButton("Not now", identifier: "solve.decline", kind: .secondary) {
          controller.send(.consent(false))
        }
        CTAButton("Edit colors", identifier: "validation.edit", kind: .secondary) {
          controller.send(.edit)
        }
      }
      .card()
    }
  }

  private var solveErrorContent: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(Color.appWarning)
            .accessibilityHidden(true)
          Text(
            controller.session.solveFailure == .timedOut
              ? "Calculation timed out" : "Couldn't prepare a solution")
        }
        .font(.title3.bold())
        if controller.session.solveFailure == .timedOut && !controller.session.usedExtendedAttempt {
          Text("You can allow one longer attempt, up to 60 seconds.")
            .foregroundStyle(.secondary)
          CTAButton("Try longer", identifier: "solve.retryLonger", kind: .primary) {
            controller.send(.retryLonger)
          }
        } else if case .resourceFailure = controller.session.solveFailure {
          Text(
            "The bundled solver resources couldn't be read. Close and restart the app. No download is required."
          )
          .foregroundStyle(.secondary)
        } else {
          Text("Your colors are saved. Check your entries or return Home.")
            .foregroundStyle(.secondary)
        }
        CTAButton("Edit colors", identifier: "validation.edit", kind: .secondary) {
          controller.send(.edit)
        }
      }
      .card()
    }
  }

  private var recoveryContent: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "questionmark.circle.fill")
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)
          Text("Let's check your cube")
        }
        .font(.title3.bold())
        Text(
          "Your saved guide is paused. Enter every face again if your cube no longer matches it. Starting over replaces the saved guide only after you confirm."
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        CTAButton("Enter colors again", identifier: "recovery.manual", kind: .primary) {
          replacingAfterRecovery = true
        }
        if canScan {
          CTAButton("Scan cube again", symbol: "camera.viewfinder", identifier: "recovery.scan", kind: .secondary) {
            Task { await beginScan(purpose: .recovery, replacing: false) }
          }
        }
        CTAButton("Keep guide and compare again", identifier: "recovery.keep", kind: .secondary) {
          controller.send(.cancel)
        }
      }
      .card()
    }
    .alert("Replace your saved guide?", isPresented: $replacingAfterRecovery) {
      Button("Keep current", role: .cancel) {}.accessibilityIdentifier("recovery.cancelReplacement")
      Button("Replace and enter colors", role: .destructive) {
        reviewingInput = false
        controller.send(.startManual(replacing: true))
      }
      .accessibilityIdentifier("recovery.confirmReplacement")
    } message: {
      Text(
        "You will choose all six centers and enter your cube again. The previous instructions will no longer be active."
      )
    }
  }

  private var expectedSolvedContent: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 14) {
        completionArtwork
        Text("The guide is finished. Check that your cube is solved.").font(.title3.bold())
        Text(
          "Look at all six physical faces. This is the expected result of the moves you acknowledged; the camera has not checked your cube."
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        CTAButton(
          "Yes, my cube is solved", symbol: "checkmark", identifier: "completion.confirmPhysical",
          kind: .primary, action: confirmCompletion
        )
        if canScan {
          CTAButton("Check with camera", symbol: "camera.viewfinder", identifier: "completion.scan", kind: .secondary) {
            Task { await beginScan(purpose: .verification, replacing: false) }
          }
        }
        if controller.session.guideProgress?.hasCompletedSteps == true {
          CTAButton(
            "Review completed steps", symbol: "clock.arrow.circlepath",
            identifier: "completion.reviewSteps", kind: .secondary
          ) {
            reviewingCompletedSteps = true
          }
        }
        CTAButton("Still different", identifier: "completion.mismatch", kind: .secondary) {
          controller.send(.mismatch)
        }
      }
      .card()
    }
  }

  private var completedContent: some View {
    ScreenScaffold {
      VStack(spacing: 14) {
        ZStack {
          Circle().fill(Color.appSuccess.opacity(0.16)).frame(width: 52, height: 52)
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 32))
            .foregroundStyle(Color.appSuccess)
        }
        .accessibilityHidden(true)

        Text(completionTitle)
          .font(.title3.bold())
          .multilineTextAlignment(.center)

        completionArtwork

        VStack(spacing: 10) {
          if canScan {
            CTAButton(
              "Start another", symbol: "plus", identifier: "completion.startAnother", kind: .primary
            ) {
              replacingWithScan = true
            }
          }
          if canScan && controller.session.completion != .scanVerified {
            CTAButton("Check with camera", symbol: "camera.viewfinder", identifier: "completion.scan", kind: .secondary) {
              Task { await beginScan(purpose: .verification, replacing: false) }
            }
          }
          CTAButton("Home", identifier: "completion.home", kind: .secondary) {
            controller.send(.cancel)
          }
        }
      }
      .frame(maxWidth: .infinity)
      .card()
    }
  }

  @ViewBuilder
  private var completionArtwork: some View {
    if let palette = controller.palette,
      let state = controller.session.guideProgress?.state
        ?? controller.session.confirmedCube?.facelets
    {
      CompletionArtwork(
        state: state, palette: palette,
        pose: controller.session.guideProgress?.pose ?? .identity,
        showColorLabels: controller.preferences.colorLabelsEnabled(
          differentiateWithoutColor: differentiate))
    }
  }

  private var parkedScan: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "camera.viewfinder")
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)
          Text("Scan paused")
        }
        .font(.title3.bold())
        Text(
          "The faces you accepted are saved on this iPhone. Resume to keep scanning, or discard this scan to start over."
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        CTAButton("Resume scan", symbol: "camera", identifier: "scan.resumeSaved", kind: .primary) {
          controller.send(.resume)
        }
        CTAButton(
          "Discard scan", identifier: "scan.discard", kind: .secondary, role: .destructive
        ) {
          discardingScan = true
        }
      }
      .card()
      VStack(spacing: 0) {
        MenuRow("Settings", symbol: "gearshape", identifier: "scan.parked.settings") {
          controller.pauseForAuxiliaryNavigation()
          showingSettings = true
        }
        Divider().padding(.leading, 46)
        MenuRow(
          "Help", symbol: "questionmark.circle", identifier: "scan.parked.help", action: openHelp)
      }
      .card()
    }
    .alert("Discard this scan?", isPresented: $discardingScan) {
      Button("Keep scan", role: .cancel) {}.accessibilityIdentifier("scan.discard.keep")
      Button("Discard scan", role: .destructive) {
        controller.discardDraft(confirmed: true)
      }
      .accessibilityIdentifier("scan.discard.confirm")
    } message: {
      Text("The faces captured so far will be removed. A saved guide, if any, stays unchanged.")
    }
  }

  /// Practice and test hosts have no camera; never offer an action that cannot start.
  private var canScan: Bool { camera != nil }

  private func openHelp() {
    controller.pauseForAuxiliaryNavigation()
    showingHelp = true
  }

  private var completionTitle: String {
    switch controller.session.completion {
    case .enteredColorsSolved: "Your entered colors are solved"
    case .userConfirmed: "You confirmed your cube is solved"
    case .scanVerified: "Camera verified all six faces"
    case nil: "Your cube is solved"
    }
  }

  private func confirmCompletion() {
    switch controller.send(.confirmCompletion) {
    case .accepted:
      awaitingCompletionFeedback = true
    case .rejected:
      HapticFeedback.warning(
        enabled: controller.preferences.haptics,
        effectsEnabled: controller.preferences.effects)
    case .ignored:
      break
    }
  }

  private var relatedCells: Set<Int> {
    guard let draft = controller.session.draft,
      let faces = try? draft.canonicalFacelets()
    else { return [] }
    return Set(CubeValidation.reviewCells(in: faces))
  }

  private func goHome() {
    controller.send(.cancel)
    if [.resumeCheck, .offer, .expectedSolved].contains(controller.session.phase) {
      controller.send(.cancel)
    }
  }

  private func failure(_ title: String, retry: @escaping () -> Void) -> some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 12) {
        ContentUnavailableView(
          title, systemImage: "exclamationmark.triangle",
          description: Text(
            "The operation couldn't be confirmed. Try again, or delete the saved cube to start fresh."
          ))
        CTAButton("Try again", kind: .primary, action: retry)
        CTAButton("Help", identifier: "failure.help", kind: .secondary, action: openHelp)
        if !isPractice {
          CTAButton("Delete local data", kind: .secondary, role: .destructive) { deleting = true }
        }
      }
      .card()
    }
  }
}

enum IdleTimerPolicy {
  nonisolated static func shouldDisable(scanPhase: ScanPhase?, preview: PreviewStatus?) -> Bool {
    scanPhase == .scanning || scanPhase == .freezing || preview == .playing
  }
}
