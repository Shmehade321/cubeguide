@preconcurrency import AVFoundation
import CubeCore
import CubeScan
import CubeSession
import SwiftUI
import UIKit

@MainActor
@Observable
final class CameraCapture: NSObject, ScanCamera {
  var session: AVCaptureSession { sessionWorker.session }
  private let sessionWorker: any CameraSessionControlling
  private var delegate: PhotoDelegate?
  private var attemptGuard = CaptureAttemptGuard()
  private var cameraEvent: (@MainActor @Sendable (ScanCameraEvent) -> Void)?
  private var startupTask: Task<Void, Never>?
  private var processingTask: Task<Void, Never>?
  private var notificationTokens: [NSObjectProtocol] = []
  private var frozenData: Data?
  private(set) var frozenImage: UIImage?
  private(set) var qualityHints: [String] = []
  private(set) var isTorchOn = false
  private(set) var hasTorch = false
  private var torchRequestGeneration: UInt64 = 0
  /// The on-screen capture grid; a frozen face's default crop is exactly this grid.
  @ObservationIgnored var viewfinder: ViewfinderLayout?

  override convenience init() {
    self.init(sessionWorker: CameraSessionWorker())
  }

  init(sessionWorker: any CameraSessionControlling) {
    self.sessionWorker = sessionWorker
    super.init()
    let center = NotificationCenter.default
    notificationTokens = [
      center.addObserver(
        forName: AVCaptureSession.wasInterruptedNotification, object: sessionWorker.session,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.sessionInterrupted() }
      },
      center.addObserver(
        forName: AVCaptureSession.runtimeErrorNotification, object: sessionWorker.session,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.sessionInterrupted() }
      },
    ]
  }

  isolated deinit {
    startupTask?.cancel()
    processingTask?.cancel()
    sessionWorker.setTorch(false) { _ in }
    sessionWorker.stop()
    for token in notificationTokens { NotificationCenter.default.removeObserver(token) }
  }

  func toggleTorch() {
    let desired = !isTorchOn
    torchRequestGeneration &+= 1
    let request = torchRequestGeneration
    sessionWorker.setTorch(desired) { [weak self] actual in
      Task { @MainActor in
        guard let self, self.torchRequestGeneration == request else { return }
        self.isTorchOn = actual
      }
    }
  }

  func focus(at normalizedPoint: CGPoint) {
    sessionWorker.focus(at: normalizedPoint)
  }

  func start(slot: Face, event: @escaping @MainActor @Sendable (ScanCameraEvent) -> Void) {
    startupTask?.cancel()
    cameraEvent = event
    startupTask = Task { [weak self] in
      guard let self else { return }
      let authorized: Bool
      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized: authorized = true
      case .notDetermined: authorized = await AVCaptureDevice.requestAccess(for: .video)
      default: authorized = false
      }
      guard !Task.isCancelled, cameraEvent != nil else { return }
      guard authorized else {
        cameraEvent = nil
        startupTask = nil
        event(.interrupted(.permissionDenied))
        return
      }
      do {
        let torchAvailable = try await sessionWorker.start()
        // stop() already stopped the worker; a newer start() owns the running session.
        guard !Task.isCancelled else { return }
        guard cameraEvent != nil else {
          sessionWorker.setTorch(false) { _ in }
          sessionWorker.stop()
          return
        }
        hasTorch = torchAvailable
        startupTask = nil
        event(.ready)
      } catch {
        guard !Task.isCancelled else { return }
        cameraEvent = nil
        startupTask = nil
        event(.interrupted(.cameraUnavailable))
      }
    }
  }

  func freeze(
    id: ScanOperationID, slot: Face,
    completion: @escaping @MainActor @Sendable (ScanCameraResult) -> Void
  ) {
    let token = attemptGuard.begin(id)
    let layout = viewfinder
    let proxy = PhotoDelegate { [weak self] data in
      guard let self else { return }
      guard self.attemptGuard.matches(id, token: token), let data else {
        guard self.attemptGuard.complete(id, token: token) else { return }
        self.delegate = nil
        completion(.failed(.captureFailed))
        return
      }
      self.processingTask?.cancel()
      self.processingTask = Task { [weak self] in
        let result = await Task.detached(priority: .userInitiated) {
          try Task.checkCancellation()
          return try CameraImageProcessor.process(data, slot: slot, viewfinder: layout)
        }.result
        guard let self, !Task.isCancelled,
          self.attemptGuard.complete(id, token: token)
        else { return }
        self.delegate = nil
        self.processingTask = nil
        switch result {
        case .success(let processed):
          self.frozenData = data
          self.frozenImage = processed.image
          self.qualityHints = processed.quality.hints
          completion(.captured(processed.face))
        case .failure:
          completion(.failed(.invalidObservation))
        }
      }
    }
    delegate = proxy
    sessionWorker.capture(
      delegate: proxy,
      rotationAngle: CaptureRotation.angle(for: activeInterfaceOrientation()))
  }

  func stop() {
    startupTask?.cancel()
    startupTask = nil
    attemptGuard.invalidate()
    processingTask?.cancel()
    processingTask = nil
    cameraEvent = nil
    torchRequestGeneration &+= 1
    isTorchOn = false
    if hasTorch {
      sessionWorker.setTorch(false) { _ in }
    }
    sessionWorker.stop()
  }

  func discardFrame() {
    attemptGuard.invalidate()
    processingTask?.cancel()
    processingTask = nil
    frozenImage = nil
    frozenData = nil
    qualityHints = []
    delegate = nil
  }

  func reprocess(slot: Face, corners: [ImagePoint]) async throws -> ScanFace {
    guard let data = frozenData else { throw CameraError.invalidImage }
    let result = try await Task.detached(priority: .userInitiated) {
      try Task.checkCancellation()
      return try CameraImageProcessor.process(data, slot: slot, corners: corners)
    }.value
    try Task.checkCancellation()
    guard frozenImage != nil else { throw CancellationError() }
    qualityHints = result.quality.hints
    return result.face
  }

  private func sessionInterrupted() {
    attemptGuard.invalidate()
    processingTask?.cancel()
    processingTask = nil
    torchRequestGeneration &+= 1
    isTorchOn = false
    if hasTorch {
      sessionWorker.setTorch(false) { _ in }
    }
    cameraEvent?(.interrupted(.cameraUnavailable))
    cameraEvent = nil
  }

  private func activeInterfaceOrientation() -> UIInterfaceOrientation {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let active = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    return active?.interfaceOrientation ?? .portrait
  }
}

struct CaptureAttemptGuard {
  private var generation: UInt64 = 0
  private var active: (id: ScanOperationID, token: UInt64)?

  mutating func begin(_ id: ScanOperationID) -> UInt64 {
    generation &+= 1
    active = (id, generation)
    return generation
  }

  mutating func complete(_ id: ScanOperationID, token: UInt64) -> Bool {
    guard matches(id, token: token) else { return false }
    active = nil
    return true
  }

  func matches(_ id: ScanOperationID, token: UInt64) -> Bool {
    active?.id == id && active?.token == token
  }

  mutating func invalidate() {
    generation &+= 1
    active = nil
  }
}

protocol CameraSessionControlling: AnyObject, Sendable {
  nonisolated var session: AVCaptureSession { get }
  nonisolated func start() async throws -> Bool
  nonisolated func stop()
  nonisolated func setTorch(_ enabled: Bool, completion: @escaping @Sendable (Bool) -> Void)
  nonisolated func focus(at normalizedPoint: CGPoint)
  nonisolated func capture(delegate: AVCapturePhotoCaptureDelegate, rotationAngle: CGFloat)
}

extension CameraSessionControlling {
  nonisolated func setTorch(_ enabled: Bool, completion: @escaping @Sendable (Bool) -> Void) {
    completion(false)
  }
  nonisolated func focus(at normalizedPoint: CGPoint) {}
}

private final class CameraSessionWorker: CameraSessionControlling, @unchecked Sendable {
  nonisolated let session = AVCaptureSession()
  nonisolated(unsafe) private let output = AVCapturePhotoOutput()
  nonisolated private let queue = DispatchQueue(
    label: "com.cubeguide.camera.session", qos: .userInitiated)
  nonisolated(unsafe) private var configured = false
  nonisolated(unsafe) private var device: AVCaptureDevice?

  nonisolated func start() async throws -> Bool {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { [self] in
        do {
          try configureIfNeeded()
          if !session.isRunning { session.startRunning() }
          let torchSupported = device?.hasTorch == true && device?.isTorchModeSupported(.on) == true
          continuation.resume(returning: torchSupported)
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }

  nonisolated func stop() {
    queue.async { [session] in
      if session.isRunning { session.stopRunning() }
    }
  }

  nonisolated func setTorch(_ enabled: Bool, completion: @escaping @Sendable (Bool) -> Void) {
    queue.async { [self] in
      guard let device, device.hasTorch else {
        completion(false)
        return
      }
      let target: AVCaptureDevice.TorchMode = enabled ? .on : .off
      guard device.isTorchModeSupported(target),
        (try? device.lockForConfiguration()) != nil
      else {
        completion(device.torchMode == .on)
        return
      }
      defer { device.unlockForConfiguration() }
      device.torchMode = target
      completion(device.torchMode == .on)
    }
  }

  nonisolated func focus(at normalizedPoint: CGPoint) {
    queue.async { [self] in
      guard let device, (try? device.lockForConfiguration()) != nil else { return }
      defer { device.unlockForConfiguration() }
      let clamped = CGPoint(
        x: min(1, max(0, normalizedPoint.x)),
        y: min(1, max(0, normalizedPoint.y)))
      if device.isFocusPointOfInterestSupported {
        device.focusPointOfInterest = clamped
        if device.isFocusModeSupported(.continuousAutoFocus) {
          device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
          device.focusMode = .autoFocus
        }
      }
      if device.isExposurePointOfInterestSupported,
        device.isExposureModeSupported(.continuousAutoExposure)
      {
        device.exposurePointOfInterest = clamped
        device.exposureMode = .continuousAutoExposure
      }
      device.isSubjectAreaChangeMonitoringEnabled = true
    }
  }

  nonisolated func capture(delegate: AVCapturePhotoCaptureDelegate, rotationAngle: CGFloat) {
    queue.async { [output] in
      let settings = AVCapturePhotoSettings()
      settings.photoQualityPrioritization = .quality
      if let connection = output.connection(with: .video),
        connection.isVideoRotationAngleSupported(rotationAngle)
      {
        connection.videoRotationAngle = rotationAngle
      }
      output.capturePhoto(with: settings, delegate: delegate)
    }
  }

  nonisolated private func configureIfNeeded() throws {
    guard !configured else { return }
    guard
      let captureDevice = AVCaptureDevice.default(
        .builtInWideAngleCamera, for: .video, position: .back)
    else { throw CameraError.unavailable }
    let input = try AVCaptureDeviceInput(device: captureDevice)
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    session.sessionPreset = .photo
    guard session.canAddInput(input), session.canAddOutput(output) else {
      throw CameraError.unavailable
    }
    session.addInput(input)
    session.addOutput(output)
    output.maxPhotoQualityPrioritization = .quality
    device = captureDevice
    // The input and output are attached now, so this session is configured even if the optional
    // focus/exposure preferences cannot be applied; failing here would leave a half-configured
    // session that rejects every later attempt to add the same input.
    configured = true
    guard (try? captureDevice.lockForConfiguration()) != nil else { return }
    defer { captureDevice.unlockForConfiguration() }
    if captureDevice.isFocusModeSupported(.continuousAutoFocus) {
      captureDevice.focusMode = .continuousAutoFocus
    }
    if captureDevice.isExposureModeSupported(.continuousAutoExposure) {
      captureDevice.exposureMode = .continuousAutoExposure
    }
    captureDevice.isSubjectAreaChangeMonitoringEnabled = true
  }
}

enum CaptureRotation {
  nonisolated static func angle(for orientation: UIInterfaceOrientation) -> CGFloat {
    switch orientation {
    case .portrait: 90
    case .portraitUpsideDown: 270
    case .landscapeRight: 0
    case .landscapeLeft: 180
    default: 90
    }
  }
}

private enum CameraError: Error { case unavailable, invalidImage }

private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
  private let completion: @MainActor @Sendable (Data?) -> Void
  init(completion: @escaping @MainActor @Sendable (Data?) -> Void) {
    self.completion = completion
  }
  nonisolated func photoOutput(
    _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
    error: (any Error)?
  ) {
    let data = error == nil ? photo.fileDataRepresentation() : nil
    Task { @MainActor in completion(data) }
  }
}

enum CameraImageProcessor {
  struct Result: @unchecked Sendable {
    let image: UIImage
    let face: ScanFace
    let quality: CameraQualityAssessment
  }

  @MainActor
  static func process(
    _ source: UIImage, slot: Face, corners: [ImagePoint] = defaultCorners()
  ) throws -> Result {
    try processSource(source, slot: slot, corners: corners)
  }

  nonisolated static func process(
    _ data: Data, slot: Face, corners: [ImagePoint] = defaultCorners()
  ) throws -> Result {
    guard let source = UIImage(data: data) else { throw CameraError.invalidImage }
    return try processSource(source, slot: slot, corners: corners)
  }

  /// A new capture starts from the grid the user aligned the face with.
  nonisolated static func process(
    _ data: Data, slot: Face, viewfinder: ViewfinderLayout?
  ) throws -> Result {
    guard let source = UIImage(data: data) else { throw CameraError.invalidImage }
    return try processSource(
      source, slot: slot, corners: corners(for: viewfinder, imageSize: source.size))
  }

  /// Normalized crops depend only on the aspect ratio, so the upright source size suffices.
  nonisolated static func corners(for viewfinder: ViewfinderLayout?, imageSize: CGSize)
    -> [ImagePoint]
  {
    guard let viewfinder,
      let corners = try? ViewfinderCrop.corners(
        preview: .init(
          width: Double(viewfinder.preview.width), height: Double(viewfinder.preview.height)),
        gridSide: Double(viewfinder.gridSide),
        image: .init(width: Double(imageSize.width), height: Double(imageSize.height)))
    else { return defaultCorners() }
    return corners
  }

  nonisolated static func defaultCorners() -> [ImagePoint] {
    // Fail closed if ImagePoint's bounds ever change instead of crashing camera startup.
    [
      (0.14, 0.14), (0.86, 0.14), (0.86, 0.86), (0.14, 0.86),
    ].compactMap { try? ImagePoint(x: $0.0, y: $0.1) }
  }

  nonisolated private static func recordedProvenance(for orientation: UIImage.Orientation)
    -> (FrameOrientation, Bool)
  {
    switch orientation {
    case .up: return (.up, false)
    case .upMirrored: return (.up, true)
    case .down: return (.down, false)
    case .downMirrored: return (.down, true)
    case .left: return (.left, false)
    case .leftMirrored: return (.left, true)
    case .right: return (.right, false)
    case .rightMirrored: return (.right, true)
    @unknown default: return (.up, false)
    }
  }

  nonisolated private static func processSource(
    _ source: UIImage, slot: Face, corners: [ImagePoint]
  ) throws -> Result {
    guard source.size.width > 0, source.size.height > 0 else { throw CameraError.invalidImage }
    let scale = min(1, 1920 / max(source.size.width, source.size.height))
    let size = CGSize(
      width: max(1, floor(source.size.width * scale)),
      height: max(1, floor(source.size.height * scale)))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
      source.draw(in: CGRect(origin: .zero, size: size))
    }
    guard let cgImage = image.cgImage, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
      throw CameraError.invalidImage
    }
    let width = cgImage.width
    let height = cgImage.height
    var rgba = Array(repeating: UInt8.zero, count: width * height * 4)
    // A plain bitmap context already stores the image's top row first, which is the row order
    // SRGBImage, the crop corners and the sampler use. Flipping here would read faces upside down.
    let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: sRGB,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { throw CameraError.invalidImage }
    var rgb: [UInt8] = []
    rgb.reserveCapacity(width * height * 3)
    for offset in stride(from: 0, to: rgba.count, by: 4) {
      rgb.append(rgba[offset])
      rgb.append(rgba[offset + 1])
      rgb.append(rgba[offset + 2])
    }
    let sampledImage = try SRGBImage(width: width, height: height, bytes: rgb)
    let measurements = try FaceImageSampler.measurements(in: sampledImage, corners: corners)
    let tops: [Face] = [.back, .up, .up, .front, .up, .up]
    let pose = try CubeOrientation(front: slot, top: tops[Int(slot.rawValue)])
    let (recordedOrientation, recordedMirroring) = recordedProvenance(
      for: source.imageOrientation)
    let metadata = try CaptureMetadata(
      width: width, height: height, sourceOrientation: recordedOrientation,
      sourceMirrored: recordedMirroring,
      corners: corners, pose: pose, samplingVersion: "homography-srgb-d65-v1")
    let cropped = CameraQuality.croppedGrid(
      rgb: rgb, width: width, height: height, corners: corners)
    return try Result(
      image: image,
      face: ScanFace(slot: slot, measurements: measurements, metadata: metadata),
      quality: CameraQuality.assess(
        cropped.rgb, width: cropped.width, height: cropped.height,
        adjacentChange: cropped.adjacentChange))
  }
}

struct ViewfinderLayout: Equatable, Sendable {
  let preview: CGSize
  let gridSide: CGFloat
}

struct CameraQualityAssessment: Equatable, Sendable {
  let hints: [String]
}

enum CameraQuality {
  /// Extracts RGB pixels inside the cropped cube face bounding box so background clutter
  /// and overhead lights outside the cube do not trigger false glare/exposure hints.
  nonisolated static func croppedRegion(
    rgb: [UInt8], width: Int, height: Int, corners: [ImagePoint]
  ) -> [UInt8] {
    croppedGrid(rgb: rgb, width: width, height: height, corners: corners).rgb
  }

  nonisolated static func croppedGrid(
    rgb: [UInt8], width: Int, height: Int, corners: [ImagePoint]
  ) -> (rgb: [UInt8], width: Int, height: Int, adjacentChange: Double?) {
    guard width > 0, height > 0, rgb.count == width * height * 3, corners.count == 4 else {
      return (rgb, width, height, nil)
    }
    let minX = max(0, Int(floor((corners.map(\.x).min() ?? 0) * Double(width))))
    let maxX = min(width - 1, Int(ceil((corners.map(\.x).max() ?? 1) * Double(width))) - 1)
    let minY = max(0, Int(floor((corners.map(\.y).min() ?? 0) * Double(height))))
    let maxY = min(height - 1, Int(ceil((corners.map(\.y).max() ?? 1) * Double(height))) - 1)
    guard maxX > minX, maxY > minY else { return (rgb, width, height, nil) }
    // Sample strided positions for exposure/glare and measure 1-pixel sharpness between
    // adjacent source-pixel pairs (x, x + 1) so downsampling cannot mask soft focus.
    let step = max(1, min(maxX - minX, maxY - minY) / 120)
    let xs = Array(stride(from: minX, through: maxX, by: step))
    let ys = Array(stride(from: minY, through: maxY, by: step))
    var cropped: [UInt8] = []
    cropped.reserveCapacity(ys.count * xs.count * 3)
    var pairDiffSum = 0.0
    var pairCount = 0
    for y in ys {
      let rowOffset = y * width * 3
      for x in xs {
        let idx = rowOffset + x * 3
        let r = rgb[idx], g = rgb[idx + 1], b = rgb[idx + 2]
        cropped.append(r)
        cropped.append(g)
        cropped.append(b)
        if x + 1 <= maxX {
          let nextIdx = idx + 3
          let l0 = (0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)) / 255
          let l1 = (0.2126 * Double(rgb[nextIdx]) + 0.7152 * Double(rgb[nextIdx + 1])
            + 0.0722 * Double(rgb[nextIdx + 2])) / 255
          pairDiffSum += abs(l0 - l1)
          pairCount += 1
        }
      }
    }
    guard cropped.count >= 6 else { return (rgb, width, height, nil) }
    let adjacent = pairCount > 0 ? pairDiffSum / Double(pairCount) : nil
    return (cropped, xs.count, ys.count, adjacent)
  }

  /// Advisory thresholds only. They never accept or reject a face; corpus qualification must
  /// calibrate any future blocking policy.
  nonisolated static func assess(
    _ rgb: [UInt8], width: Int? = nil, height: Int? = nil,
    adjacentChange precomputedAdjacent: Double? = nil
  ) -> CameraQualityAssessment {
    guard rgb.count >= 6, rgb.count.isMultiple(of: 3) else {
      return CameraQualityAssessment(hints: ["Retake the picture; the image could not be checked."])
    }
    let pixelCount = rgb.count / 3
    var luminances: [Double] = []
    luminances.reserveCapacity(pixelCount)
    var clipped = 0
    for offset in stride(from: 0, to: rgb.count, by: 3) {
      let value = (0.2126 * Double(rgb[offset]) + 0.7152 * Double(rgb[offset + 1])
        + 0.0722 * Double(rgb[offset + 2])) / 255
      luminances.append(value)
      if rgb[offset] >= 250 && rgb[offset + 1] >= 250 && rgb[offset + 2] >= 250 { clipped += 1 }
    }
    let mean = luminances.reduce(0, +) / Double(luminances.count)
    let deviation = sqrt(luminances.reduce(0) { $0 + pow($1 - mean, 2) } / Double(luminances.count))
    let adjacentChange: Double
    if let precomputedAdjacent {
      adjacentChange = precomputedAdjacent
    } else if let w = width, let h = height, w > 1, h > 0, w * h == luminances.count {
      var sum = 0.0
      var count = 0
      for y in 0..<h {
        let base = y * w
        for x in 0..<(w - 1) {
          sum += abs(luminances[base + x] - luminances[base + x + 1])
          count += 1
        }
      }
      adjacentChange = sum / Double(max(1, count))
    } else {
      adjacentChange = zip(luminances, luminances.dropFirst()).reduce(0) { $0 + abs($1.0 - $1.1) }
        / Double(max(1, luminances.count - 1))
    }
    var hints: [String] = []
    if mean < 0.16 { hints.append("Add more even light before accepting this face.") }
    if mean > 0.90 { hints.append("Reduce direct light before accepting this face.") }
    if Double(clipped) / Double(luminances.count) > 0.12 {
      hints.append("Move the cube to remove bright glare from its stickers.")
    }
    if deviation < 0.035 { hints.append("Check that sticker edges and colors are clearly visible.") }
    if adjacentChange < 0.004 { hints.append("Hold the phone steady and retake if the image looks soft.") }
    return CameraQualityAssessment(hints: hints)
  }
}

struct CameraPreview: UIViewRepresentable {
  let session: AVCaptureSession
  var onFocusTap: ((_ devicePoint: CGPoint, _ viewPoint: CGPoint) -> Void)? = nil

  final class Coordinator: NSObject {
    var onFocusTap: ((_ devicePoint: CGPoint, _ viewPoint: CGPoint) -> Void)?
    weak var previewView: PreviewView?

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
      guard let previewView, let layer = previewView.layerView else { return }
      let location = gesture.location(in: previewView)
      let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: location)
      onFocusTap?(devicePoint, location)
    }
  }

  func makeCoordinator() -> Coordinator {
    let coordinator = Coordinator()
    coordinator.onFocusTap = onFocusTap
    return coordinator
  }

  func makeUIView(context: Context) -> PreviewView {
    let view = PreviewView()
    view.layerView?.session = session
    view.layerView?.videoGravity = .resizeAspectFill
    context.coordinator.previewView = view
    let tap = UITapGestureRecognizer(
      target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
    view.addGestureRecognizer(tap)
    return view
  }

  func updateUIView(_ uiView: PreviewView, context: Context) {
    context.coordinator.onFocusTap = onFocusTap
    uiView.updateVideoRotation()
  }
}

final class PreviewView: UIView {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
  var layerView: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
  private var orientationObserver: NSObjectProtocol?

  override init(frame: CGRect) {
    super.init(frame: frame)
    orientationObserver = NotificationCenter.default.addObserver(
      forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.updateVideoRotation() }
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  isolated deinit {
    if let orientationObserver { NotificationCenter.default.removeObserver(orientationObserver) }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    updateVideoRotation()
  }

  func updateVideoRotation() {
    let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
    let angle = CaptureRotation.angle(for: orientation)
    if layerView?.connection?.isVideoRotationAngleSupported(angle) == true {
      layerView?.connection?.videoRotationAngle = angle
    }
  }
}
