import AppKit
import AVFoundation
import Accelerate
import CoreVideo
import Foundation
import JesSeeCore
@preconcurrency import ScreenCaptureKit

@MainActor
final class RecordingCoordinator: NSObject, ObservableObject {
  struct Result {
    var url: URL
    var markups: [RecordingMarkupStroke]
    var geometry: [RecordingFrameGeometry]
    var sourceURL: String?
    var pageChanges: [PageChange]
  }

  struct ScreenshotResult {
    var url: URL
    var sourceURL: String?
  }

  enum State: Equatable {
    case idle
    case choosingRecording
    case startingRecording
    case choosingScreenshot
    case recording
    case stopping
    case failed(String)
  }

  @Published private(set) var state: State = .idle
  @Published private(set) var startedAt: Date?

  var overlayModel: RecordingOverlayModel { overlay.model }
  let audio = RecordingAudioModel()
  var onMicrophoneSelected: ((String) -> Void)?
  var onAudioWarning: ((String) -> Void)?

  var onFinished: ((Result) -> Void)?
  var onScreenshotCaptured: ((ScreenshotResult) -> Void)?
  var onStopRequested: (() -> Void)?

  private let presentPicker: (any SCContentSharingPickerObserver) -> Void
  private let dismissPicker: (any SCContentSharingPickerObserver) -> Void
  private let selectionTimeout: Duration
  private let startupTimeout: Duration
  private var pickerObserver: RecordingPickerObserver?
  private var timeoutTask: Task<Void, Never>?
  private final class RecordingAttempt {
    let id = UUID()
    var isCanceled = false
  }
  private var recordingAttempt: RecordingAttempt?
  var recordingAttemptID: UUID? { recordingAttempt?.id }
  private var lastCaptureWasRecording = true
  private var stream: SCStream?
  private var recordingOutput: SCRecordingOutput?
  private var outputURL: URL?
  private var discardCurrentRecording = false
  private let overlay = RecordingOverlayController()
  private var streamConfiguration: SCStreamConfiguration?
  private var audioHealth = MicrophoneCaptureHealth()
  private var audioMonitorTask: Task<Void, Never>?
  private var hasNotifiedAudioWarning = false
  private var activeInputID: String?
  private var recordingGeometry: [RecordingFrameGeometry] = []
  private var firstScreenTimestamp: Double?
  private var captureStartedAt: Date?
  private let screenQueue = DispatchQueue(label: "ai.polyform.jessee.capture-geometry")
  private let microphoneQueue = DispatchQueue(label: "ai.polyform.jessee.microphone-meter")
  private var recordingContentRect: CGRect = .zero
  private var recordingDisplayID: CGDirectDisplayID?
  private var pendingBrowserApplication: BrowserApplicationContext?
  private var pendingScreenshotSourceURL: String?
  private var recordingSourceURL: String?
  private var pageChanges: [PageChange] = []
  private var pageMonitor: Task<Void, Never>?
  private var screenshotProcess: Process?

  init(
    selectionTimeout: Duration = .seconds(90),
    startupTimeout: Duration = .seconds(30),
    presentPicker: @escaping (any SCContentSharingPickerObserver) -> Void = { observer in
      let picker = SCContentSharingPicker.shared
      var configuration = SCContentSharingPickerConfiguration()
      configuration.allowedPickerModes = [.singleDisplay, .singleWindow, .singleApplication]
      configuration.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "ai.polyform.jessee"]
      configuration.allowsChangingSelectedContent = false
      picker.defaultConfiguration = configuration
      picker.maximumStreamCount = 1
      picker.add(observer)
      picker.isActive = true
      picker.present()
    },
    dismissPicker: @escaping (any SCContentSharingPickerObserver) -> Void = { observer in
      let picker = SCContentSharingPicker.shared
      picker.remove(observer)
      picker.isActive = false
    }
  ) {
    self.selectionTimeout = selectionTimeout
    self.startupTimeout = startupTimeout
    self.presentPicker = presentPicker
    self.dismissPicker = dismissPicker
    super.init()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(prepareForSleep), name: NSWorkspace.willSleepNotification, object: nil)
  }

  @objc func prepareForSleep() {
    switch state {
    case .choosingRecording, .startingRecording:
      cancelRecordingSetup()
    case .choosingScreenshot:
      if let process = screenshotProcess, process.isRunning { process.terminate() }
      screenshotProcess = nil
      pendingScreenshotSourceURL = nil
      pendingBrowserApplication = nil
      state = .idle
    default: break
    }
  }

  func chooseWhatToRecord() {
    guard state == .idle || isFailure else { return }
    lastCaptureWasRecording = true
    let attempt = RecordingAttempt()
    recordingAttempt = attempt
    let attemptID = attempt.id
    pendingBrowserApplication = BrowserURLReader.frontmostSupportedBrowser()
    state = .choosingRecording
    let observer = RecordingPickerObserver(coordinator: self, attemptID: attemptID)
    pickerObserver = observer
    scheduleTimeout(
      after: selectionTimeout, attemptID: attemptID, expectedState: .choosingRecording,
      message: "Screen selection did not finish. Retry to reopen the screen picker, or cancel.")
    presentPicker(observer)
  }

  var canRetryRecording: Bool {
    state == .choosingRecording || state == .startingRecording
      || (isFailure && lastCaptureWasRecording)
  }

  func retryRecording() {
    guard canRetryRecording else { return }
    cancelRecordingSetup()
    chooseWhatToRecord()
  }

  func cancelRecordingSetup() {
    guard canRetryRecording else { return }
    resetRecording()
    state = .idle
  }

  func chooseScreenshot() {
    guard state == .idle || isFailure else { return }
    lastCaptureWasRecording = false
    pendingBrowserApplication = BrowserURLReader.frontmostSupportedBrowser()
    pendingScreenshotSourceURL = pendingBrowserApplication.flatMap {
      BrowserURLReader.currentPage(for: $0)?.url
    }
    state = .choosingScreenshot
    let process = Process()
    screenshotProcess = process
    captureInteractiveScreenshot(process)
  }

  func stop() {
    stop(notifyUser: true)
  }

  private func stop(notifyUser: Bool) {
    guard state == .recording, let stream else { return }
    pageMonitor?.cancel()
    state = .stopping
    overlay.setStopping()
    if notifyUser { onStopRequested?() }
    Task {
      do { try await stream.stopCapture() } catch {
        guard self.stream === stream else { return }
        finishWithError(error.localizedDescription)
      }
    }
  }

  func redo() {
    guard state == .recording else { return }
    discardCurrentRecording = true
    stop(notifyUser: false)
  }

  func dismissError() {
    if isFailure {
      resetRecording()
      state = .idle
    }
  }

  private var isFailure: Bool {
    if case .failed = state { return true }
    return false
  }

  // Change state before awaiting macOS so duplicate selections cannot create two streams.
  func beginRecordingStartup(attemptID: UUID) -> Bool {
    guard recordingAttemptID == attemptID, state == .choosingRecording else { return false }
    state = .startingRecording
    scheduleTimeout(
      after: startupTimeout, attemptID: attemptID, expectedState: .startingRecording,
      message: "Recording did not start. Check any macOS permission prompts, then retry or cancel.")
    return true
  }

  fileprivate func startRecording(filter: SCContentFilter, attemptID: UUID) async {
    guard beginRecordingStartup(attemptID: attemptID), let attempt = recordingAttempt else {
      return
    }
    let microphoneAllowed = await AVCaptureDevice.requestAccess(for: .audio)
    guard recordingAttemptID == attemptID, state == .startingRecording else { return }
    guard microphoneAllowed else {
      finishWithError(
        "Microphone access is needed to narrate a recording. Enable JesSee in System Settings → Privacy & Security → Microphone, then retry.")
      return
    }
    audio.refreshInputs()
    guard let input = audio.resolvedInput() else {
      finishWithError("The selected microphone is unavailable. Choose another input, then retry.")
      return
    }
    activeInputID = input.id
    audio.activeInputName = input.name
    let browser = pendingBrowserApplication
    let startingPage = browser.flatMap { selectedSourceURL(for: filter, application: $0) }
    recordingSourceURL = startingPage
    pendingBrowserApplication = nil
    if #available(macOS 15.2, *), let browser {
      pageChanges = [PageChange(seconds: 0, url: startingPage)]
      pageMonitor = Task { [weak self] in
        while !Task.isCancelled {
          do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
          guard let self else { return }
          guard let start = self.startedAt, self.state == .recording else { continue }
          let url = BrowserURLReader.frontmostSupportedBrowser() == browser
            ? self.selectedSourceURL(for: filter, application: browser) : nil
          guard self.pageChanges.last?.url != url else { continue }
          self.pageChanges.append(PageChange(seconds: max(0, Date().timeIntervalSince(start)), url: url))
        }
      }
    }
    recordingContentRect = filter.contentRect
    if #available(macOS 15.2, *) {
      recordingDisplayID = filter.includedDisplays.first?.displayID
      // contentRect can be local to the capture. The overlay needs global screen coordinates.
      if filter.style == .window, let window = filter.includedWindows.first {
        recordingContentRect = window.frame
      } else if filter.style == .display, let display = filter.includedDisplays.first {
        recordingContentRect = display.frame
      }
    } else {
      recordingDisplayID = nil
    }
    let streamConfiguration = SCStreamConfiguration()
    let dimensions = CaptureDimensions.fitted(
      pointWidth: Double(filter.contentRect.width),
      pointHeight: Double(filter.contentRect.height),
      pointPixelScale: Double(filter.pointPixelScale)
    )
    streamConfiguration.width = dimensions.width
    streamConfiguration.height = dimensions.height
    streamConfiguration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    streamConfiguration.queueDepth = 5
    streamConfiguration.pixelFormat = kCVPixelFormatType_32BGRA
    streamConfiguration.showsCursor = true
    streamConfiguration.showMouseClicks = true
    streamConfiguration.capturesAudio = false
    streamConfiguration.captureMicrophone = true
    streamConfiguration.microphoneCaptureDeviceID = input.id
    self.streamConfiguration = streamConfiguration
    // Window shadows add pixels outside the bounds used by the drawing overlay.
    streamConfiguration.ignoreShadowsSingleWindow = true

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("JesSee-\(UUID().uuidString).mp4")
    let outputConfiguration = SCRecordingOutputConfiguration()
    outputConfiguration.outputURL = tempURL
    outputConfiguration.outputFileType = .mp4
    outputConfiguration.videoCodecType = .h264

    let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
    let output = SCRecordingOutput(configuration: outputConfiguration, delegate: self)
    do {
      try stream.addRecordingOutput(output)
      try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: microphoneQueue)
      try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: screenQueue)
      self.stream = stream
      recordingOutput = output
      outputURL = tempURL
      discardCurrentRecording = false
      try await stream.startCapture()
      // Cancellation can race with startCapture; stop again if it completed after cancellation.
      if attempt.isCanceled {
        try? await stream.stopCapture()
        try? FileManager.default.removeItem(at: tempURL)
      }
    } catch {
      guard recordingAttemptID == attemptID else {
        if attempt.isCanceled { try? FileManager.default.removeItem(at: tempURL) }
        return
      }
      finishWithError(error.localizedDescription)
    }
  }

  private func scheduleTimeout(
    after duration: Duration, attemptID: UUID, expectedState: State, message: String
  ) {
    timeoutTask?.cancel()
    timeoutTask = Task { [weak self] in
      do { try await Task.sleep(for: duration) } catch { return }
      guard let self, self.recordingAttemptID == attemptID, self.state == expectedState else {
        return
      }
      self.finishWithError(message)
    }
  }

  private func resetRecording() {
    let abandonedStream = stream
    let abandonedURL = outputURL
    recordingAttempt?.isCanceled = true
    recordingAttempt = nil
    timeoutTask?.cancel()
    timeoutTask = nil
    if let observer = pickerObserver { dismissPicker(observer) }
    pickerObserver = nil
    stopAudioMonitor()
    overlay.cancel()
    startedAt = nil
    stream = nil
    recordingOutput = nil
    outputURL = nil
    pendingBrowserApplication = nil
    pendingScreenshotSourceURL = nil
    recordingSourceURL = nil
    discardCurrentRecording = false
    recordingContentRect = .zero
    recordingDisplayID = nil
    // Clear identity first so callbacks from the stopped stream cannot affect a retry.
    Task {
      if let abandonedStream { try? await abandonedStream.stopCapture() }
      if let abandonedURL { try? FileManager.default.removeItem(at: abandonedURL) }
    }
  }

  fileprivate func finishWithError(_ message: String) {
    resetRecording()
    state = .failed(message)
  }

  private func completeRecording() {
    let finishedURL = outputURL
    let shouldRedo = discardCurrentRecording
    let markups = overlay.finish()
    let sourceURL = recordingSourceURL
    let geometry = recordingGeometry
    let pages = pageChanges
    stopAudioMonitor()
    recordingAttempt = nil
    timeoutTask?.cancel()
    timeoutTask = nil
    if let observer = pickerObserver { dismissPicker(observer) }
    pickerObserver = nil
    state = .idle
    startedAt = nil
    stream = nil
    recordingOutput = nil
    outputURL = nil
    discardCurrentRecording = false
    recordingSourceURL = nil
    pendingBrowserApplication = nil

    if shouldRedo {
      if let finishedURL { try? FileManager.default.removeItem(at: finishedURL) }
      chooseWhatToRecord()
    } else if let finishedURL {
      onFinished?(Result(url: finishedURL, markups: markups, geometry: geometry, sourceURL: sourceURL, pageChanges: pages))
    }
  }

  var canSelectMicrophone: Bool { state == .idle || isFailure || state == .recording }

  func selectMicrophone(_ id: String) {
    guard !audio.isSwitchingInput,
      state == .idle || isFailure || state == .recording
    else { return }
    audio.refreshInputs()
    if state != .recording {
      audio.selectedInputID = id
      onMicrophoneSelected?(id)
      return
    }
    guard let stream, let configuration = streamConfiguration else { return }
    let input = id.isEmpty
      ? audio.inputs.first { $0.id == AVCaptureDevice.default(for: .audio)?.uniqueID }
      : audio.inputs.first { $0.id == id }
    guard let input else {
      audio.warning = "That microphone is unavailable. Choose another input."
      return
    }
    audio.isSwitchingInput = true
    let previousID = configuration.microphoneCaptureDeviceID
    configuration.microphoneCaptureDeviceID = input.id
    Task {
      defer { if self.stream === stream { audio.isSwitchingInput = false } }
      do {
        try await stream.updateConfiguration(configuration)
        guard self.stream === stream, state == .recording else { return }
        activeInputID = input.id
        audio.selectedInputID = id
        audio.activeInputName = input.name
        audio.level = 0
        audio.warning = nil
        audioHealth.reset(at: .now)
        hasNotifiedAudioWarning = false
        onMicrophoneSelected?(id)
      } catch {
        guard self.stream === stream else { return }
        configuration.microphoneCaptureDeviceID = previousID
        audio.warning = "Could not switch microphones. Try another input or redo this take."
      }
    }
  }

  private func startAudioMonitor() {
    audioHealth.reset(at: .now)
    hasNotifiedAudioWarning = false
    audio.warning = nil
    audio.level = 0
    audioMonitorTask?.cancel()
    audioMonitorTask = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self, self.state == .recording else { return }
        self.audio.refreshInputs()
        let disconnected = !self.audio.inputs.contains { $0.id == self.activeInputID }
        if disconnected || self.audioHealth.isSilent(at: .now) {
          let message = disconnected
            ? "Microphone disconnected. Choose another input below."
            : "No microphone audio detected. Speak or choose another input below."
          self.audio.warning = message
          self.audio.level = 0
          if !self.hasNotifiedAudioWarning {
            self.hasNotifiedAudioWarning = true
            self.onAudioWarning?("\(self.audio.activeInputName): \(message)")
          }
        }
      }
    }
  }

  private func stopAudioMonitor() {
    pageMonitor?.cancel()
    pageMonitor = nil
    pageChanges = []
    audioMonitorTask?.cancel()
    audioMonitorTask = nil
    audio.warning = nil
    audio.level = 0
    audio.isSwitchingInput = false
    activeInputID = nil
    streamConfiguration = nil
    recordingGeometry = []
    firstScreenTimestamp = nil
    captureStartedAt = nil
  }

  private func captureInteractiveScreenshot(_ process: Process) {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("JesSee-Screenshot-\(UUID().uuidString).png")
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-i", "-Jselection", "-t", "png", url.path]
    process.terminationHandler = { [weak self] finished in
      Task { @MainActor in
        guard let self, self.screenshotProcess === finished else {
          try? FileManager.default.removeItem(at: url)
          return
        }
        let sourceURL = self.pendingScreenshotSourceURL
        self.screenshotProcess = nil
        self.pendingBrowserApplication = nil
        self.pendingScreenshotSourceURL = nil
        self.state = .idle
        if FileManager.default.fileExists(atPath: url.path) {
          self.onScreenshotCaptured?(ScreenshotResult(url: url, sourceURL: sourceURL))
        }
      }
    }
    do { try process.run() } catch {
      screenshotProcess = nil
      try? FileManager.default.removeItem(at: url)
      finishWithError(error.localizedDescription)
    }
  }

  private func selectedSourceURL(
    for filter: SCContentFilter, application: BrowserApplicationContext
  ) -> String? {
    guard #available(macOS 15.2, *),
      let context = BrowserURLReader.currentPage(for: application)
    else { return nil }
    if filter.style == .window {
      guard let windowID = context.windowID else { return nil }
      return filter.includedWindows.contains(where: { $0.windowID == windowID }) ? context.url : nil
    }
    if !filter.includedApplications.isEmpty,
      !filter.includedApplications.contains(where: { $0.processID == application.processIdentifier })
    { return nil }
    if let displayID = context.displayID,
      filter.includedDisplays.contains(where: { $0.displayID == displayID })
    {
      return context.url
    }
    return filter.includedDisplays.isEmpty && !filter.includedApplications.isEmpty ? context.url : nil
  }
}

// A fresh observer captures each attempt's identity, including callbacks already queued at cancel.
private final class RecordingPickerObserver: NSObject, SCContentSharingPickerObserver {
  private weak var coordinator: RecordingCoordinator?
  private let attemptID: UUID

  init(coordinator: RecordingCoordinator, attemptID: UUID) {
    self.coordinator = coordinator
    self.attemptID = attemptID
  }

  nonisolated func contentSharingPicker(
    _ picker: SCContentSharingPicker,
    didCancelFor stream: SCStream?
  ) {
    guard stream == nil else { return }
    Task { @MainActor [weak coordinator, attemptID] in
      guard let coordinator, coordinator.recordingAttemptID == attemptID,
        coordinator.state == .choosingRecording
      else { return }
      coordinator.cancelRecordingSetup()
    }
  }

  nonisolated func contentSharingPicker(
    _ picker: SCContentSharingPicker,
    didUpdateWith filter: SCContentFilter,
    for stream: SCStream?
  ) {
    guard stream == nil else { return }
    Task { @MainActor [weak coordinator, attemptID] in
      await coordinator?.startRecording(filter: filter, attemptID: attemptID)
    }
  }

  nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
    Task { @MainActor [weak coordinator, attemptID] in
      guard let coordinator, coordinator.recordingAttemptID == attemptID,
        coordinator.state == .choosingRecording
      else { return }
      coordinator.finishWithError(error.localizedDescription)
    }
  }
}

extension RecordingCoordinator: SCRecordingOutputDelegate {
  nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
    Task { @MainActor [self] in
      guard self.recordingOutput === recordingOutput, self.state == .startingRecording else {
        return
      }
      self.timeoutTask?.cancel()
      self.timeoutTask = nil
      let startedAt = self.captureStartedAt ?? Date()
      self.startedAt = startedAt
      self.state = .recording
      self.overlay.start(
        contentRect: self.recordingContentRect,
        displayID: self.recordingDisplayID,
        startedAt: startedAt, audio: self.audio,
        onSelectInput: { [weak self] in self?.selectMicrophone($0) },
        onStop: { [weak self] in self?.stop() },
        onRedo: { [weak self] in self?.redo() })
      self.startAudioMonitor()
    }
  }

  nonisolated func recordingOutput(
    _ recordingOutput: SCRecordingOutput, didFailWithError error: any Error
  ) {
    Task { @MainActor in
      guard self.recordingOutput === recordingOutput else { return }
      self.finishWithError(error.localizedDescription)
    }
  }

  nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
    Task { @MainActor in
      guard self.recordingOutput === recordingOutput else { return }
      guard self.state == .recording || self.state == .stopping else {
        self.finishWithError("Recording ended before it could start. Retry or cancel.")
        return
      }
      self.completeRecording()
    }
  }
}

extension RecordingCoordinator: SCStreamDelegate {
  nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
    Task { @MainActor in
      guard self.stream === stream else { return }
      if self.state != .stopping { self.finishWithError(error.localizedDescription) }
    }
  }
}

extension RecordingCoordinator: SCStreamOutput {
  nonisolated func stream(
    _ stream: SCStream,
    didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of outputType: SCStreamOutputType
  ) {
    guard sampleBuffer.isValid else { return }
    if outputType == .microphone, let rms = AudioSignal.rms(in: sampleBuffer) {
      let receivedAt = Date()
      Task { @MainActor in
        guard self.stream === stream, self.state == .recording else { return }
        self.audioHealth.receive(rms: rms, at: receivedAt)
        let decibels = 20 * log10(max(rms, 0.00001))
        self.audio.level = max(0, min(1, (decibels + 55) / 55))
        if rms > 0.0001 { self.audio.warning = nil }
      }
    } else if outputType == .screen,
      let buffer = sampleBuffer.imageBuffer,
      let attachments = CMSampleBufferGetSampleAttachmentsArray(
        sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let info = attachments.first,
      let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue,
      let contentDictionary = info[.contentRect] as? [String: Any],
      let contentRect = CGRect(dictionaryRepresentation: contentDictionary as CFDictionary),
      let scaleFactor = info[.scaleFactor] as? Double,
      contentRect.width > 0, contentRect.height > 0,
      scaleFactor > 0
    {
      let screenRect = (info[.screenRect] as? [String: Any]).flatMap {
        CGRect(dictionaryRepresentation: $0 as CFDictionary)
      }
      let timestamp = sampleBuffer.presentationTimeStamp.seconds
      let surfaceSize = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
      Task { @MainActor in
        guard self.stream === stream,
          self.state == .startingRecording || self.state == .recording,
          timestamp.isFinite
        else { return }
        if self.firstScreenTimestamp == nil {
          self.firstScreenTimestamp = timestamp
          self.captureStartedAt = Date()
        }
        let seconds = max(0, timestamp - (self.firstScreenTimestamp ?? timestamp))
        let geometry = RecordingFrameGeometry(
          seconds: seconds, contentRect: contentRect,
          scaleFactor: scaleFactor, surfaceSize: surfaceSize)
        let old = self.recordingGeometry.last
        if old == nil || old?.x != geometry.x || old?.y != geometry.y
          || old?.width != geometry.width || old?.height != geometry.height
        {
          self.recordingGeometry.append(geometry)
        }
        if let screenRect, screenRect.width > 0, screenRect.height > 0 {
          self.recordingContentRect = screenRect
          self.overlay.updateCaptureFrame(screenRect, displayID: nil)
        }
      }
    }
  }
}
