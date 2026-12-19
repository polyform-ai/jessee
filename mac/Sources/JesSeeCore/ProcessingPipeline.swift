import Foundation

public enum StoryProcessingService: Sendable {
  case polyform(client: PolyformClient, accessToken: String)
  case openAI(client: DirectOpenAIClient, apiKey: String)

  func transcribe(audioURL: URL) async throws -> TranscriptDocument {
    switch self {
    case .polyform(let client, let accessToken):
      try await client.transcribe(audioURL: audioURL, accessToken: accessToken)
    case .openAI(let client, let apiKey):
      try await client.transcribe(audioURL: audioURL, apiKey: apiKey)
    }
  }

  func createStory(
    transcript: TranscriptDocument, frames: [CapturedFrame], captureDirectory: URL,
    includeScreenshotPixels: Bool
  ) async throws -> StoryDocument {
    switch self {
    case .polyform(let client, let accessToken):
      try await client.createStory(
        transcript: transcript, frames: frames, captureDirectory: captureDirectory,
        accessToken: accessToken, includeScreenshotPixels: includeScreenshotPixels)
    case .openAI(let client, let apiKey):
      try await client.createStory(
        transcript: transcript, frames: frames, captureDirectory: captureDirectory,
        apiKey: apiKey, includeScreenshotPixels: includeScreenshotPixels)
    }
  }

  public func refineStory(
    _ story: StoryDocument, transcript: TranscriptDocument, frames: [CapturedFrame],
    captureDirectory: URL, round: Int, includeScreenshotPixels: Bool = true
  ) async throws -> StoryDocument {
    switch self {
    case .polyform(let client, let accessToken):
      try await client.refineStory(
        story, transcript: transcript, frames: frames, captureDirectory: captureDirectory,
        round: round, accessToken: accessToken, includeScreenshotPixels: includeScreenshotPixels)
    case .openAI(let client, let apiKey):
      try await client.refineStory(
        story, transcript: transcript, frames: frames, captureDirectory: captureDirectory,
        round: round, apiKey: apiKey, includeScreenshotPixels: includeScreenshotPixels)
    }
  }
}

public struct CaptureProcessor: Sendable {
  public typealias ProgressHandler = @Sendable (CaptureRecord) async -> Void

  private let workspace: CaptureWorkspace
  private let service: StoryProcessingService

  public init(workspace: CaptureWorkspace, service: StoryProcessingService) {
    self.workspace = workspace
    self.service = service
  }

  public func process(
    recordID: String, includeScreenshotPixels: Bool = true,
    onProgress: ProgressHandler? = nil
  )
    async throws -> CaptureRecord
  {
    guard var record = await workspace.record(id: recordID) else {
      throw JesSeeError.invalidResponse("This capture is no longer in the JesSee Library.")
    }
    do {
      let directory = workspace.directoryURL(for: record)
      let mediaURL = workspace.mediaURL(for: record)
      let details = try await MediaTools.inspect(mediaURL)
      record.duration = details.duration
      try await update(&record, stage: .preparingAudio, onProgress: onProgress)

      let audioURL = directory.appendingPathComponent("narration.m4a")
      try await AudioSignal.requireSignal(in: mediaURL)
      try await MediaTools.extractAudio(from: mediaURL, to: audioURL)
      try await update(&record, stage: .transcribing, onProgress: onProgress)

      let transcript = try await service.transcribe(audioURL: audioURL)
      try await workspace.write(transcript, filename: "transcript.json", for: record)
      try MediaTools.srt(from: transcript).write(
        to: directory.appendingPathComponent("transcript.srt"), atomically: true, encoding: .utf8)
      try MediaTools.vtt(from: transcript).write(
        to: directory.appendingPathComponent("transcript.vtt"), atomically: true, encoding: .utf8)
      record.transcriptFilename = "transcript.json"
      try await update(&record, stage: .choosingImages, onProgress: onProgress)

      // Inventory the narration before selecting images so a sparse visual sample
      // cannot decide which requests make it into the draft.
      var story = try await service.createStory(
        transcript: transcript, frames: [], captureDirectory: directory, includeScreenshotPixels: false)
      let markTimes = record.recordingMarkups?.map(\.createdAtSeconds) ?? []
      let screenshotDirectory = directory.appendingPathComponent("screenshots", isDirectory: true)
      var frames: [CapturedFrame] = []
      var reviewed: [StoryStep] = []
      try await update(&record, stage: .creatingStory, onProgress: onProgress)
      for start in stride(from: 0, to: story.steps.count, by: 2) {
        var batch = story
        batch.steps = Array(story.steps[start..<min(start + 2, story.steps.count)])
        let times = StoryRefinement.evidenceTimes(
          for: batch.steps, transcript: transcript, markTimes: markTimes, duration: details.duration)
        let batchFrames = try await MediaTools.extractFrames(
          from: mediaURL, times: times, to: screenshotDirectory,
          recordingMarkups: record.recordingMarkups ?? [], recordingGeometry: record.recordingGeometry ?? [],
          filenamePrefix: "evidence-\(start)")
        frames += batchFrames
        if includeScreenshotPixels && !batchFrames.isEmpty {
          let visual = try await service.refineStory(
            batch, transcript: transcript, frames: batchFrames, captureDirectory: directory, round: 1)
          reviewed += visual.steps.isEmpty ? batch.steps : visual.steps
        } else {
          reviewed += batch.steps.map { step in
            var entry = step
            entry.imageFilename = MediaTools.nearestFrame(
              to: step.evidenceTimes?.first ?? step.endSeconds, frames: batchFrames)?.filename
            return entry
          }
        }
      }
      story.steps = reviewed
      // Always audit the assembled story, including recordings processed in text-only mode.
      // Supply the verified image times as metadata without re-uploading all the pixels.
      var audited = try await service.refineStory(
        story, transcript: transcript, frames: frames, captureDirectory: directory,
        round: 2, includeScreenshotPixels: false)
      if !audited.steps.isEmpty, audited.reviewGaps?.isEmpty == false {
        do {
          let checked = try await service.refineStory(
            audited, transcript: transcript, frames: frames, captureDirectory: directory,
            round: 2, includeScreenshotPixels: false)
          let previousGaps = Set((audited.reviewGaps ?? []).map(\.id))
          let remainingGaps = Set((checked.reviewGaps ?? []).map(\.id))
          if !checked.steps.isEmpty, remainingGaps.isStrictSubset(of: previousGaps) {
            audited = checked
          }
        } catch {
          if error is CancellationError { throw error }
          try Task.checkCancellation()
          // Gap repair is optional. Keep the completed audit and its visible gaps.
        }
      }
      guard !audited.steps.isEmpty else {
        throw JesSeeError.invalidResponse("The transcript review returned an empty story.")
      }
      story = audited
      record.imageFilenames = frames.map(\.filename)
      record.imageTimes = Dictionary(uniqueKeysWithValues: frames.map { ($0.filename, $0.seconds) })
      record.attachPageURLs(to: &story)
      if let capturedSourceURL = PolyformClient.normalizedWebURL(record.sourceURL) {
        story.sourceURL = capturedSourceURL
      }
      try await workspace.save(record)
      // Keep exact frames just before/after both section boundaries for manual selection, even
      // when screenshot pixels were not sent to AI. Optional extraction must not lose the story.
      if let prepared = try? await workspace.prepareImageChoices(for: record.id, story: story) {
        record = prepared
      }
      try Task.checkCancellation()
      try await workspace.write(story, filename: "story.json", for: record)
      let rendered = try await DocumentRenderer.render(story: story, in: directory)
      record.title = story.title.isEmpty ? record.title : story.title
      record.storyFilename = "story.json"
      record.htmlFilename = rendered.html
      record.pdfFilename = rendered.pdf
      record.error = nil
      try await update(&record, stage: .ready, onProgress: onProgress)
      return record
    } catch {
      // AppStore owns retry classification and persists the failed-attempt count, recovery
      // requirement, and visible error together. Leaving the latest processing stage here also
      // makes an interruption before that atomic update safely resumable on the next launch.
      throw error
    }
  }

  private func update(
    _ record: inout CaptureRecord,
    stage: CaptureStage,
    onProgress: ProgressHandler?
  ) async throws {
    record.stage = stage
    record.error = nil
    try await workspace.save(record)
    await onProgress?(record)
  }
}
