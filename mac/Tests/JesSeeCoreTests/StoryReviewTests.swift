import AppKit
import Foundation
import Testing
@testable import JesSeeCore

@Test func pointingCueFindsMarkedConnectorAndSeparateReference() {
  var step = StoryStep(startSeconds: 480, endSeconds: 535, title: "Connection",
    narrative: "Color the whole connector.", transcript: "This whole thing.")
  step.evidenceTimes = [505, 36]
  let times = StoryRefinement.evidenceTimes(for: [step],
    transcript: TranscriptDocument(text: "this whole thing", words: [.init(word: "this", start: 505.1, end: 505.4)]),
    markTimes: [35.44, 490, 506.67], duration: 766)
  #expect(times.contains { abs($0 - 490.08) < 0.001 })
  #expect(times.contains { abs($0 - 506.75) < 0.001 })
  #expect(times.contains { abs($0 - 35.52) < 0.001 })
  #expect(times.contains { abs($0 - 508.75) < 0.001 })
}

@Test func auditKeepsPairedEvidenceAndIdentifiesUnaccountedNarration() throws {
  let data = Data(#"""
    {"title":"Graph","summary":"Review","keyPoints":[],"contextSegments":[2],"entries":[
      {"title":"Connector","narrative":"Color the link","transcript":"here","startSeconds":4,"endSeconds":8,
       "screenshotTimeSeconds":5,"referenceScreenshotTimeSeconds":7,"coveredSegments":[0],
       "clarificationQuestion":"Which color?","targetEntryId":"existing"}
    ]}
    """#.utf8)
  let draft = try JSONDecoder().decode(StoryDraft.self, from: data)
  let segments = ["here", "add New graph", "moving on"].enumerated().map {
    TranscriptSegment(id: $0.offset, start: Double($0.offset), end: Double($0.offset + 1), text: $0.element)
  }
  let story = StoryRefinement.document(from: draft,
    eligibleFrames: [.init(seconds: 5, filename: "current.jpg"), .init(seconds: 7, filename: "reference.jpg")],
    targetEntryIDs: ["existing"], auditSegments: segments)
  let step = try #require(story.steps.first)
  #expect(step.id == "existing")
  #expect(step.images.map(\.filename) == ["current.jpg", "reference.jpg"])
  #expect(step.clarificationQuestion == "Which color?")
  #expect(story.reviewGaps?.map(\.text) == ["add New graph"])
  var answered = story
  answered.steps[0].clarificationAnswer = "Green"
  #expect(answered.pdfPublicationState.entries.first?.pendingClarification == "Which color?\nGreen")
  let saved = try JSONEncoder().encode(answered)
  #expect(try JSONDecoder().decode(StoryDocument.self, from: saved) == answered)
  let message = try StoryRefinement.userMessage(story: answered,
    transcript: .init(text: "add New graph", segments: segments), frames: [],
    includedImageFilenames: [], round: 0)
  let request = try #require(JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any])
  let currentStory = try #require(request["currentStory"] as? [String: Any])
  let entry = try #require((currentStory["entries"] as? [[String: Any]])?.first)
  #expect(entry["requestedEvidenceTimes"] as? [Double] == [5, 7])
  #expect(message.contains("Green"))
  #expect(message.contains("add New graph"))
}

@Test @MainActor func cropProducesPixelAlignedCopyAndPreservesSource() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let source = dir.appendingPathComponent("frame.png")
  let target = dir.appendingPathComponent("crop.png")
  let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  let original = try #require(bitmap.representation(using: .png, properties: [:]))
  try original.write(to: source)
  let region = FrameCrop(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
  let actual = try region.writeCopy(from: source, to: target)
  let copy = try #require(NSBitmapImageRep(data: Data(contentsOf: target)))
  #expect(copy.pixelsWide == 20 && copy.pixelsHigh == 10)
  #expect(actual.x == 0.25 && actual.y == 0.25)
  #expect(try Data(contentsOf: source) == original)
}
