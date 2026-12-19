import Foundation
import Testing
import JesSeeCore
@testable import JesSeeApp

@Test func videoProgressTracksStagesAndRetries() {
  for source in [CaptureSource.recording, .importedVideo] {
    var record = CaptureRecord(title: "Walkthrough", source: source, mediaFilename: "demo.mov")
    #expect(ActivityPhase(record) == .saving)
    for (index, stage) in [CaptureStage.preparingAudio, .transcribing, .choosingImages, .creatingStory].enumerated() {
      record.stage = stage
      #expect(ActivityPhase(record)?.step == index + 1)
    }
    record.automaticProcessingRetryAt = Date()
    #expect(ActivityPhase(record) == .retry)
    for stage in [CaptureStage.ready, .failed] {
      record.stage = stage
      #expect(ActivityPhase(record) == nil)
    }
  }
}

@Test func dismissedAndCancelledActivitiesStayHidden() {
  var queue = ActivityQueue()
  let file = queue.begin("Proposal.pdf", phase: .upload)
  let first = queue.begin("First", phase: .saving)
  let next = queue.begin("Second", phase: .audio)
  queue.update(first, phase: .images)
  #expect(queue.items.last?.id == next)
  queue.end(next)
  queue.update(next, phase: .story)
  #expect(queue.items.last?.phase == .images)
  queue.clearVideos()
  #expect(queue.items.map(\.id) == [file])
  queue.end(file)
  #expect(queue.items.isEmpty)
}

@Test func uploadHistoryCanBeDisabledWithoutDeletingOriginal() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let workspace = CaptureWorkspace(rootURL: root)
  _ = try await workspace.load()
  let source = root.appendingPathComponent("report.pdf")
  try Data("original".utf8).write(to: source)
  let link = try #require(URL(string: "https://example.com/one-use"))
  let result = try await workspace.uploadFile(from: source, saveToLibrary: false) { _ in link }
  #expect(result.link == link)
  #expect(result.record == nil)
  #expect(try await workspace.load().isEmpty)
  #expect(try Data(contentsOf: source) == Data("original".utf8))
}

@Test func copyFeedbackOutlivesUploadAndRestoresVideoProgress() {
  var queue = ActivityQueue()
  let video = queue.begin("Recording", phase: .audio)
  let upload = queue.begin("Proposal.pdf", phase: .upload)
  let confirmation = queue.begin("Proposal.pdf", phase: .copied)
  queue.end(upload)
  queue.update(video, phase: .images)
  #expect(queue.items.last?.phase == .copied)
  #expect(queue.items.last?.phase.step == nil)
  queue.end(confirmation)
  #expect(queue.items.last?.phase == .images)
}

@Test func expiredOrDismissedFeedbackCannotHideANewerResult() {
  var queue = ActivityQueue()
  let first = queue.begin("First.pdf", phase: .copied)
  let next = queue.begin("Could not copy the link.", phase: .uploadIssue)
  queue.clearVideos()
  queue.end(first)
  #expect(queue.items.map(\.id) == [next])
  queue.end(next)
  #expect(queue.items.isEmpty)
}

@Test func uploadFeedbackWaitsForCaptureBeforeStartingItsDisplayInterval() {
  for phase in [ActivityPhase.copied, .uploadIssue] {
    var queue = ActivityQueue()
    let result = queue.begin("File", phase: phase)
    #expect(queue.visibleItem(hiddenForCapture: true) == nil)
    let recording = queue.begin("Recording", phase: .saving)
    #expect(queue.visibleItem(hiddenForCapture: false)?.id == result)
    #expect(queue.visibleItem(hiddenForCapture: true) == nil)
    #expect(queue.visibleItem(hiddenForCapture: false)?.id == result)
    queue.end(result)
    #expect(queue.visibleItem(hiddenForCapture: false)?.id == recording)
  }
}
