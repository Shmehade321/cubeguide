import CubeCore
import CubeSolver3

public enum SessionPhase: String, CaseIterable, Sendable {
  case home, editing, invalid, alreadySolved, offer, solving, solveError, preparingAction,
    resumeCheck, guide, savingAcknowledgement, storageError, expectedSolved, recovery, savingDraft,
    draftStorageError, deleting, deletionError, startingManual, manualStartError, savingCompletion,
    completionStorageError, completed, savingRecovery, recoveryStorageError
}
public enum SessionRejection: Equatable, Sendable {
  case unavailableEvent, replacementRequired, revisionExhausted, confirmationRequired
  case draft(DraftError)
  case scanNeedsReview, invalidScan
}
public enum EventDisposition: Equatable, Sendable {
  case accepted, ignored
  case rejected(SessionRejection)
}
public enum SessionEvent: Sendable {
  case deleteLocalData(confirmed: Bool)
  case retryDeletion
  case deleted(DeletionID)
  case deletionFailed(DeletionID)
  case startManual(replacing: Bool)
  case manualStarted(SaveID)
  case manualStartFailed(SaveID)
  case retryManualStart
  case confirmCompletion, confirmScanVerified, retryCompletionSave
  case mismatch, retryRecoverySave
  case edit
  case editDraft(DraftEdit)
  case validateDraft, retryDraftSave
  case draftPersisted(SaveID)
  case draftPersistFailed(SaveID)
  case validate(Facelets)
  case consent(Bool)
  case cancel, background, resume, retryLonger
  case solveResult(SolverResponse)
  case persisted(SaveID)
  case persistFailed(SaveID)
  case confirmAlignment, play, pause, replay
  case previewFinished(PlaybackID)
  case acknowledge(ActionID)
  case stepBack
  case setGuideStyle(GuideStyle)
  case compare(PhysicalComparison)
}
public enum SessionCommand: Sendable {
  case startManual(SaveID)
  case deleteLocalData(DeletionID)
  case solve(LegalCube, revision: UInt64, budget: SolveBudget)
  case cancelSolve(revision: UInt64)
  case saveGuide(GuideSaveRequest)
  case saveDraft(DraftSaveRequest)
  case playPreview(GuideAction, PlaybackID, restart: Bool)
  case stopPreview, pausePreview
}
public struct Session: Equatable, Sendable {
  public fileprivate(set) var phase: SessionPhase = .home
  public fileprivate(set) var guideStyle: GuideStyle = .frontOnly
  fileprivate var revisionFloor: UInt64 = 0
  public var latestInputRevision: UInt64 { max(revision, revisionFloor) }
  func retainingInputRevision(_ floor: UInt64) -> Session {
    var result = self
    if floor > latestInputRevision { result.revisionFloor = floor }
    return result
  }
  public fileprivate(set) var revision: UInt64
  public fileprivate(set) var hasWork = false
  public fileprivate(set) var recoveryRequired = false
  public fileprivate(set) var completion: CompletionKind?
  public fileprivate(set) var pendingManualStart: SaveID?
  fileprivate var exitAfterManualStart = false
  fileprivate var completionCandidate: GuideProgress?
  fileprivate var exitAfterCompletionSave = false
  fileprivate var exitAfterRecoverySave = false
  public fileprivate(set) var pendingDeletion: DeletionID?
  public fileprivate(set) var draft: ManualDraft?
  public fileprivate(set) var durableDraft: ManualDraft?
  /// Accepted scan colors that become an editable draft only if the user chooses to edit.
  fileprivate var reviewedScan: ManualDraft?
  public fileprivate(set) var pendingDraftSave: DraftSaveRequest?
  fileprivate var exitAfterDraftSave = false
  public fileprivate(set) var confirmedCube: LegalCube?
  public fileprivate(set) var validationIssues: ValidationIssues?
  public var plan: VerifiedPlan? { guideProgress?.plan }
  public var pendingAction: GuideAction? { guideProgress?.pending }
  public fileprivate(set) var solveFailure: SolveOutcome?
  public fileprivate(set) var usedExtendedAttempt = false
  public fileprivate(set) var guideProgress: GuideProgress?
  public fileprivate(set) var pendingSave: GuideSaveRequest?
  public fileprivate(set) var preparationDurable = false
  public fileprivate(set) var aligned = false
  public fileprivate(set) var preview: PreviewStatus = .idle
  public fileprivate(set) var playbackID: PlaybackID?
  fileprivate var saveSequence: UInt64 = 0
  fileprivate var playbackSequence: UInt64 = 0
  fileprivate var interruptedSave = false
  fileprivate var failedSaveKind: GuideSaveKind?
  public init(revision: UInt64 = 0) { self.revision = revision }
  init(reviewingScan colors: ManualDraft, revision: UInt64) {
    self.init(revision: revision)
    phase = .editing
    hasWork = true
    reviewedScan = colors
  }
  init(rebasingCompleted source: Session, to revision: UInt64) throws {
    guard revision > source.latestInputRevision, let progress = source.guideProgress,
      progress.isComplete
    else { throw ArchiveError.invalidProgress }
    self = source
    self.revision = revision
    guideProgress = try GuideProgress(
      plan: progress.plan, revision: revision, style: progress.style,
      acknowledgedActions: progress.acknowledgedActions)
    completion = nil
    phase = .expectedSolved
  }
  init(restoringManualStart revision: UInt64) {
    self.init(revision: revision)
    phase = .editing
    hasWork = true
  }
  public init(restoringDraft draft: ManualDraft) {
    self.init(revision: draft.revision)
    self.draft = draft
    durableDraft = draft
    hasWork = true
    phase = .editing
  }
  public init(restoring archive: RestoredGuide) throws {
    self.init(revision: archive.progress.revision)
    guideStyle = archive.progress.style
    guideProgress = archive.progress
    confirmedCube = try CubeValidation.validate(archive.progress.plan.original).get()
    hasWork = true
    preparationDurable = archive.pendingPrepared
    saveSequence = archive.saveID.sequence
    completion = archive.completion
    recoveryRequired = archive.recoveryRequired
    if recoveryRequired {
      phase = .recovery
    } else if completion != nil {
      phase = .completed
    } else {
      phase = archive.progress.isComplete ? .expectedSolved : .resumeCheck
    }
  }
}
public struct SessionTransition: Sendable {
  public let session: Session
  public let disposition: EventDisposition
  public let commands: [SessionCommand]
}
public enum SessionReducer {
  public static func reduce(_ session: Session, event: SessionEvent) -> SessionTransition {
    func rejected(_ reason: SessionRejection = .unavailableEvent) -> SessionTransition {
      SessionTransition(session: session, disposition: .rejected(reason), commands: [])
    }
    var next = session
    var commands: [SessionCommand] = []
    func ignored() -> SessionTransition {
      SessionTransition(session: session, disposition: .ignored, commands: [])
    }
    func advanceRevision() -> Bool {
      let (revision, overflow) = session.latestInputRevision.addingReportingOverflow(1)
      guard !overflow else { return false }
      next.revision = revision
      return true
    }
    func beginSave(_ kind: GuideSaveKind, progress: GuideProgress?) -> Bool {
      guard let progress else { return false }
      let (sequence, overflow) = next.saveSequence.addingReportingOverflow(1)
      guard !overflow else {
        next.phase = kind.failurePhase
        next.failedSaveKind = kind
        return false
      }
      next.saveSequence = sequence
      let request = GuideSaveRequest(
        id: SaveID(revision: session.revision, sequence: sequence),
        kind: kind, progress: progress,
        pendingPrepared: kind == .preparation
          || (kind == .recovery && session.preparationDurable && !progress.isComplete))
      next.pendingSave = request
      next.phase = kind.savingPhase
      commands.append(.saveGuide(request))
      return true
    }
    func beginDraftSave() {
      guard let draft = next.draft else { return }
      let (sequence, overflow) = next.saveSequence.addingReportingOverflow(1)
      guard !overflow else {
        next.phase = .draftStorageError
        return
      }
      next.saveSequence = sequence
      let request = DraftSaveRequest(
        id: SaveID(revision: next.revision, sequence: sequence), draft: draft)
      next.pendingDraftSave = request
      next.phase = .savingDraft
      commands.append(.saveDraft(request))
    }
    func beginRecovery() {
      next.recoveryRequired = true
      next.completion = nil
      next.aligned = false
      next.preview = .idle
      next.playbackID = nil
      commands = [.stopPreview]
      _ = beginSave(.recovery, progress: session.guideProgress)
    }
    func beginManualStart() -> Bool {
      let (sequence, overflow) = next.saveSequence.addingReportingOverflow(1)
      guard !overflow else { return false }
      next.saveSequence = sequence
      let id = SaveID(revision: next.revision, sequence: sequence)
      next.pendingManualStart = id
      next.phase = .startingManual
      commands.append(.startManual(id))
      return true
    }
    func beginDeletion() {
      // Even at the final revision, deletion remains possible without wrapping counters.
      _ = advanceRevision()
      let id = DeletionID()
      next.pendingDeletion = id
      next.pendingSave = nil
      next.pendingDraftSave = nil
      next.pendingManualStart = nil
      next.completionCandidate = nil
      next.exitAfterCompletionSave = false
      next.exitAfterRecoverySave = false
      next.exitAfterManualStart = false
      next.exitAfterDraftSave = false
      next.preview = .idle
      next.playbackID = nil
      next.aligned = false
      next.phase = .deleting
      commands = [.cancelSolve(revision: session.revision), .stopPreview, .deleteLocalData(id)]
    }
    switch event {
    case .confirmScanVerified:
      if session.phase == .savingCompletion || session.phase == .completed { return ignored() }
      let progress: GuideProgress
      if session.phase == .expectedSolved, let guide = session.guideProgress, guide.isComplete {
        progress = guide
      } else if session.phase == .alreadySolved, let cube = session.confirmedCube,
        cube.facelets == .solved,
        let plan = try? Replay.verify([], for: cube, resourceVersion: "camera-scan-v1").get(),
        let checked = try? GuideProgress(plan: plan, revision: session.revision)
      {
        progress = checked
      } else {
        return rejected()
      }
      next.completionCandidate = progress
      _ = beginSave(.completion(.scanVerified), progress: progress)
    case .mismatch:
      if session.phase == .savingRecovery || session.phase == .recovery { return ignored() }
      guard [.guide, .expectedSolved, .completed].contains(session.phase),
        session.guideProgress != nil, session.pendingSave == nil
      else { return rejected() }
      beginRecovery()
    case .retryRecoverySave:
      guard session.phase == .recoveryStorageError, session.guideProgress != nil else {
        return rejected()
      }
      beginRecovery()
    case .confirmCompletion:
      if session.phase == .savingCompletion || session.phase == .completed { return ignored() }
      let progress: GuideProgress
      let kind: CompletionKind
      if session.phase == .expectedSolved, let guide = session.guideProgress, guide.isComplete {
        progress = guide
        kind = guide.plan.moves.isEmpty ? .enteredColorsSolved : .userConfirmed
      } else if session.phase == .alreadySolved, let cube = session.confirmedCube,
        cube.facelets == .solved
      {
        guard
          let plan = try? Replay.verify([], for: cube, resourceVersion: "entered-colors-v1").get(),
          let checked = try? GuideProgress(plan: plan, revision: session.revision)
        else { return rejected() }
        progress = checked
        kind = .enteredColorsSolved
      } else {
        return rejected()
      }
      next.completionCandidate = progress
      _ = beginSave(.completion(kind), progress: progress)
    case .retryCompletionSave:
      guard session.phase == .completionStorageError,
        let kind = session.failedSaveKind?.completion,
        let progress = session.completionCandidate
      else { return rejected() }
      _ = beginSave(.completion(kind), progress: progress)
    case .manualStarted(let id):
      guard session.phase == .startingManual, session.pendingManualStart == id else {
        return ignored()
      }
      next = Session(restoringManualStart: id.revision)
      next.guideStyle = session.guideStyle
      if session.exitAfterManualStart { next.phase = .home }
    case .manualStartFailed(let id):
      guard session.phase == .startingManual, session.pendingManualStart == id else {
        return ignored()
      }
      next.phase = .manualStartError
      next.pendingManualStart = nil
      next.exitAfterManualStart = false
    case .retryManualStart:
      guard session.phase == .manualStartError else { return rejected() }
      guard beginManualStart() else { return rejected(.revisionExhausted) }
    case .deleteLocalData(let confirmed):
      guard confirmed else { return rejected(.confirmationRequired) }
      if session.phase == .deleting { return ignored() }
      beginDeletion()
    case .retryDeletion:
      guard session.phase == .deletionError else { return rejected() }
      beginDeletion()
    case .deleted(let id):
      guard session.phase == .deleting, session.pendingDeletion == id else { return ignored() }
      next = Session(revision: session.revision)
    case .deletionFailed(let id):
      guard session.phase == .deleting, session.pendingDeletion == id else { return ignored() }
      next.pendingDeletion = nil
      next.phase = .deletionError
    case .editDraft(let edit):
      guard session.phase == .editing else { return rejected() }
      guard advanceRevision() else { return rejected(.revisionExhausted) }
      do {
        let candidate: ManualDraft
        switch edit {
        case .centers(let palette):
          candidate =
            try session.draft?.assigningCenters(palette)
            ?? ManualDraft(palette: palette, revision: next.revision)
        case .sticker(let face, let row, let column, let color):
          guard let draft = session.draft else { return rejected() }
          candidate = try draft.setting(face: face, row: row, column: column, color: color)
        case .rotate(let face, let turns):
          guard let draft = session.draft else { return rejected() }
          candidate = try draft.rotating(face, by: turns)
        }
        next.draft = candidate.rebased(to: next.revision)
        next.confirmedCube = nil
        next.validationIssues = nil
        next.solveFailure = nil
        next.usedExtendedAttempt = false
        beginDraftSave()
      } catch let error as DraftError { return rejected(.draft(error)) } catch {
        return rejected(.draft(.invalidShape))
      }
    case .validateDraft:
      guard session.phase == .editing, let draft = session.draft,
        session.durableDraft == draft
      else { return rejected() }
      do { return reduce(session, event: .validate(try draft.canonicalFacelets())) } catch let error
        as DraftError
      { return rejected(.draft(error)) } catch { return rejected(.draft(.invalidShape)) }
    case .draftPersisted(let id):
      guard let request = session.pendingDraftSave, request.id == id else { return ignored() }
      next.durableDraft = request.draft
      next.pendingDraftSave = nil
      next.phase = session.exitAfterDraftSave ? .home : .editing
      next.exitAfterDraftSave = false
    case .draftPersistFailed(let id):
      guard session.pendingDraftSave?.id == id else { return ignored() }
      next.pendingDraftSave = nil
      next.phase = .draftStorageError
      next.exitAfterDraftSave = false
    case .retryDraftSave:
      guard session.phase == .draftStorageError, session.draft != nil else { return rejected() }
      beginDraftSave()
    case .persisted(let id):
      guard let save = session.pendingSave, save.id == id else { return ignored() }
      next.pendingSave = nil
      next.guideProgress = save.progress
      next.preparationDurable = save.pendingPrepared
      next.recoveryRequired = save.kind == .recovery
      next.failedSaveKind = nil
      next.preview = .idle
      next.playbackID = nil
      if save.kind == .recovery {
        next.phase =
          session.exitAfterRecoverySave
          ? (save.progress.isComplete ? .expectedSolved : .resumeCheck) : .recovery
        next.exitAfterRecoverySave = false
      } else if let completion = save.kind.completion {
        next.completion = completion
        next.completionCandidate = nil
        next.phase = session.exitAfterCompletionSave ? .home : .completed
        next.exitAfterCompletionSave = false
      } else if save.progress.isComplete {
        next.phase = .expectedSolved
      } else if session.interruptedSave || session.phase == .resumeCheck || session.phase == .home {
        next.phase = session.phase == .home ? .home : .resumeCheck
      } else if save.kind == .acknowledgement {
        _ = beginSave(.preparation, progress: save.progress)
      } else {
        next.phase = .guide
      }
      next.interruptedSave = false
    case .confirmAlignment:
      guard session.phase == .guide, session.preparationDurable, session.pendingSave == nil,
        session.preview == .idle
      else { return rejected() }
      if session.aligned { return ignored() }
      next.aligned = true
    case .play, .replay:
      guard session.phase == .guide, session.preparationDurable, session.aligned,
        session.pendingSave == nil, let action = session.pendingAction
      else { return rejected() }
      if case .play = event, session.preview == .playing { return ignored() }
      let (sequence, overflow) = session.playbackSequence.addingReportingOverflow(1)
      guard !overflow else { return rejected(.revisionExhausted) }
      next.playbackSequence = sequence
      let id = PlaybackID(action: action.id, sequence: sequence)
      let restart: Bool
      if case .replay = event { restart = true } else { restart = session.preview != .paused }
      next.playbackID = id
      next.preview = .playing
      commands = [.stopPreview, .playPreview(action, id, restart: restart)]
      if !restart { commands.removeFirst() }
    case .pause:
      guard session.phase == .guide, session.preview == .playing else { return rejected() }
      next.preview = .paused
      next.playbackID = nil
      commands = [.pausePreview]
    case .previewFinished(let id):
      guard session.phase == .guide, session.preview == .playing, session.playbackID == id else {
        return ignored()
      }
      next.preview = .finished
      next.playbackID = nil
    case .setGuideStyle(let style):
      next.guideStyle = style
    case .stepBack:
      guard [.guide, .expectedSolved, .storageError].contains(session.phase),
        session.pendingSave == nil,
        session.phase != .guide || session.aligned,
        let previous = try? session.guideProgress?.steppingBack()
      else { return rejected() }
      next.preview = .idle
      next.playbackID = nil
      next.aligned = session.phase == .guide ? true : session.aligned
      commands = [.stopPreview]
      _ = beginSave(.preparation, progress: previous)
    case .acknowledge(let id):
      guard session.pendingAction?.id == id else { return ignored() }
      guard session.pendingSave == nil else { return ignored() }
      guard session.phase == .guide, session.aligned, session.preparationDurable,
        let candidate = try? session.guideProgress?.acknowledging(id)
      else { return rejected() }
      next.preview = .idle
      next.playbackID = nil
      commands = [.stopPreview]
      _ = beginSave(.acknowledgement, progress: candidate)
    case .persistFailed(let id):
      guard let request = session.pendingSave, request.id == id else { return ignored() }
      next.pendingSave = nil
      next.failedSaveKind = request.kind
      next.interruptedSave = false
      // If stepping back from a completed guide failed to persist, keep .storageError retryable
      // (or let the user return to .expectedSolved via .compare(.before) / .stepBack).
      next.phase = request.kind.failurePhase
      next.exitAfterCompletionSave = false
      next.exitAfterRecoverySave = false
      next.aligned = false
      next.preview = .idle
      next.playbackID = nil
      commands = [.stopPreview]
    case .compare(let choice):
      guard [.resumeCheck, .storageError].contains(session.phase), session.pendingSave == nil,
        let progress = session.guideProgress
      else { return rejected() }
      next.preview = .idle
      next.playbackID = nil
      commands = [.stopPreview]
      if progress.isComplete {
        // Recovering from a failed stepBack out of .expectedSolved.
        switch choice {
        case .before:
          next.failedSaveKind = nil
          next.phase = .expectedSolved
          return SessionTransition(session: next, disposition: .accepted, commands: commands)
        case .uncertain:
          beginRecovery()
          return SessionTransition(session: next, disposition: .accepted, commands: commands)
        case .after:
          return rejected()
        }
      }
      guard let action = progress.pending else { return rejected() }
      switch choice {
      case .uncertain:
        beginRecovery()
      case .before:
        next.aligned = true
        next.failedSaveKind = nil
        if session.preparationDurable && !session.recoveryRequired {
          next.phase = .guide
        } else {
          _ = beginSave(.preparation, progress: progress)
        }
      case .after:
        guard session.preparationDurable || session.failedSaveKind == .acknowledgement,
          let candidate = try? progress.acknowledging(action.id)
        else { return rejected() }
        next.aligned = true
        next.failedSaveKind = nil
        _ = beginSave(.acknowledgement, progress: candidate)
      }
    case .startManual(let replacing):
      guard session.phase == .home || session.phase == .recovery else { return rejected() }
      guard !session.hasWork || replacing else { return rejected(.replacementRequired) }
      let (revision, overflow) = session.latestInputRevision.addingReportingOverflow(1)
      guard !overflow else { return rejected(.revisionExhausted) }
      next.revision = revision
      next.saveSequence = 0
      next.pendingSave = nil
      next.pendingDraftSave = nil
      next.aligned = false
      next.preview = .idle
      next.playbackID = nil
      guard beginManualStart() else { return rejected(.revisionExhausted) }
    case .cancel, .background:
      if session.phase == .deleting { return ignored() }
      if session.phase == .savingRecovery {
        if case .background = event { return ignored() }
        next.exitAfterRecoverySave = true
      } else if session.phase == .savingCompletion {
        if case .background = event { return ignored() }
        next.exitAfterCompletionSave = true
      } else if session.phase == .startingManual {
        if case .background = event { return ignored() }
        next.exitAfterManualStart = true
      } else if session.phase == .savingDraft {
        if case .background = event { return ignored() }
        next.exitAfterDraftSave = true
      } else if [.preparingAction, .guide, .savingAcknowledgement].contains(session.phase) {
        next.aligned = false
        next.preview = .idle
        next.playbackID = nil
        next.interruptedSave = session.pendingSave != nil
        commands = [.stopPreview]
        if session.phase != .savingAcknowledgement { next.phase = .resumeCheck }
      } else if session.phase == .recovery {
        if case .background = event { return ignored() }
        next.phase = session.guideProgress?.isComplete == true ? .expectedSolved : .resumeCheck
      } else if session.phase == .solving {
        // At the final revision, leaving .solving still invalidates its callback;
        // further requests are rejected rather than wrapping the generation.
        _ = advanceRevision()
        next.phase = .offer
        commands = [.cancelSolve(revision: session.revision)]
      } else if case .background = event {
        return ignored()
      } else {
        guard
          [
            .editing, .invalid, .alreadySolved, .offer, .solveError, .resumeCheck, .storageError,
            .completed, .expectedSolved,
          ]
          .contains(
            session.phase)
        else {
          return rejected()
        }
        next.phase = .home
      }
    case .validate(let faces):
      guard session.phase == .editing else { return rejected() }
      if let draft = session.draft {
        guard session.durableDraft == draft, (try? draft.canonicalFacelets()) == faces else {
          return rejected()
        }
      }
      let (revision, overflow) = session.latestInputRevision.addingReportingOverflow(1)
      guard !overflow else { return rejected(.revisionExhausted) }
      next.revision = revision
      switch CubeValidation.validate(faces) {
      case .failure(let issues):
        next.phase = .invalid
        next.validationIssues = issues
        next.confirmedCube = nil
      case .success(let cube):
        next.confirmedCube = cube
        next.validationIssues = nil
        next.phase = faces == .solved ? .alreadySolved : .offer
      }
    case .consent(let accepted):
      guard session.phase == .offer, let cube = session.confirmedCube else { return rejected() }
      if accepted {
        let (revision, overflow) = session.latestInputRevision.addingReportingOverflow(1)
        guard !overflow else { return rejected(.revisionExhausted) }
        next.revision = revision
        next.phase = .solving
        next.usedExtendedAttempt = false
        next.solveFailure = nil
        commands = [.solve(cube, revision: revision, budget: .standard)]
      } else {
        next.phase = .home
      }
    case .edit:
      guard
        [.editing, .invalid, .alreadySolved, .offer, .solveError].contains(
          session.phase)
      else {
        return rejected()
      }
      guard advanceRevision() else { return rejected(.revisionExhausted) }
      next.phase = .editing
      next.confirmedCube = nil
      next.validationIssues = nil
      next.guideProgress = nil
      next.solveFailure = nil
      next.usedExtendedAttempt = false
      if session.draft == nil, let reviewed = session.reviewedScan {
        // Correcting an accepted scan starts from its reviewed colors, saved before editing.
        next.reviewedScan = nil
        next.draft = reviewed.rebased(to: next.revision)
        beginDraftSave()
      }
    case .resume:
      guard session.phase == .home, session.hasWork else { return rejected() }
      if session.completion != nil {
        next.phase = .completed
      } else if session.guideProgress?.isComplete == true {
        next.phase = .expectedSolved
      } else if session.plan != nil, session.pendingAction != nil {
        next.phase = .resumeCheck
      } else if let cube = session.confirmedCube {
        next.phase = cube.facelets == .solved ? .alreadySolved : .offer
      } else {
        next.phase = .editing
      }
    case .retryLonger:
      guard session.phase == .solveError, session.solveFailure == .timedOut,
        !session.usedExtendedAttempt, let cube = session.confirmedCube
      else { return rejected() }
      guard advanceRevision() else { return rejected(.revisionExhausted) }
      next.phase = .solving
      next.usedExtendedAttempt = true
      next.solveFailure = nil
      commands = [.solve(cube, revision: next.revision, budget: .extended)]
    case .solveResult(let response):
      guard session.phase == .solving, response.revision == session.revision,
        let cube = session.confirmedCube
      else { return ignored() }
      switch response.outcome {
      case .verified(let plan):
        guard plan.original == cube.facelets else {
          next.phase = .solveError
          next.solveFailure = .verificationFailure
          return SessionTransition(session: next, disposition: .accepted, commands: [])
        }
        do {
          next.guideProgress = try GuideProgress(
            plan: plan, revision: session.revision, style: session.guideStyle)
          guard next.pendingAction != nil else { throw GuidePlanningError.invalidState }
        } catch {
          next.guideProgress = nil
          next.phase = .solveError
          next.solveFailure = .invariantFailure
          return SessionTransition(session: next, disposition: .accepted, commands: [])
        }
        _ = beginSave(.preparation, progress: next.guideProgress)
      case .cancelled:
        next.phase = .offer
      case .invalidInput:
        // A job accepted a LegalCube, so contrary validation is an internal failure.
        next.phase = .solveError
        next.solveFailure = .invariantFailure
      default:
        next.phase = .solveError
        next.solveFailure = response.outcome
      }
    }
    return SessionTransition(session: next, disposition: .accepted, commands: commands)
  }
}

extension GuideSaveKind {
  fileprivate var savingPhase: SessionPhase {
    switch self {
    case .preparation: .preparingAction
    case .acknowledgement: .savingAcknowledgement
    case .completion: .savingCompletion
    case .recovery: .savingRecovery
    }
  }
  fileprivate var failurePhase: SessionPhase {
    switch self {
    case .completion: .completionStorageError
    case .recovery: .recoveryStorageError
    default: .storageError
    }
  }
}
