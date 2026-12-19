import AppKit
import PDFKit
import Testing
@testable import JesSeeCore

@Test func uploadsSurviveColdLaunchAndPreserveNamesAndCaptures() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let first = CaptureWorkspace(rootURL: root)
  _ = try await first.load()
  let source = root.appendingPathComponent("capture.json")
  let bytes = Data("test file".utf8)
  try bytes.write(to: source)
  let existing = try await first.importMedia(from: source, source: .importedVideo)
  let fresh = CaptureWorkspace(rootURL: root)
  let link = try #require(URL(string: "https://example.com/once"))
  let result = try await fresh.uploadFile(from: source) { copy in
    #expect(copy.lastPathComponent == source.lastPathComponent)
    let copiedBytes = try Data(contentsOf: copy)
    #expect(copiedBytes == bytes)
    return link
  }
  try FileManager.default.removeItem(at: source)
  let uploaded = try #require(result.record)
  #expect(uploaded.stage == .ready)
  #expect(uploaded.source == .uploadedFile)
  #expect(uploaded.singleUseURL == link.absoluteString)
  #expect(!CaptureProcessingRetryPolicy.shouldStartProcessing(uploaded))
  #expect(try Data(contentsOf: fresh.mediaURL(for: uploaded)) == bytes)
  let reloaded = try await CaptureWorkspace(rootURL: root).load()
  #expect(Set(reloaded.map(\.id)) == [existing.id, uploaded.id])
  #expect(reloaded.first(where: { $0.id == uploaded.id })?.singleUseURL == link.absoluteString)
}

@Test func failedUploadsLeaveNoHistoryOrLocalCopy() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let workspace = CaptureWorkspace(rootURL: root)
  _ = try await workspace.load()
  let source = root.appendingPathComponent("document.pdf")
  try Data("pdf".utf8).write(to: source)
  do {
    _ = try await workspace.uploadFile(from: source) { _ in throw URLError(.timedOut) }
    Issue.record("A failed upload should throw")
  } catch let error as URLError {
    #expect(error.code == .timedOut)
  }
  let records = try await workspace.load()
  #expect(records.isEmpty)
  #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.rootURL.path).isEmpty)
}

@Test @MainActor func pageChangesFollowEachFrameAndExportAsLinks() throws {
  let first = "https://example.com/orders"
  let second = "https://example.com/cart?a=1&b=2"
  var capture = CaptureRecord(
    title: "Shopping", source: .recording, mediaFilename: "clip.mov",
    imageTimes: ["a.png": 1, "b.png": 2, "c.png": 4])
  capture.pageChanges = [
    PageChange(seconds: 0, url: first), PageChange(seconds: 2, url: second),
    PageChange(seconds: 3, url: nil),
  ]
  #expect(capture.pageURL(for: "c.png") == nil)
  #expect(capture.pageURL(for: "other.png") == nil)
  #expect(PageChange.webAddress("file:///tmp/private") == nil)
  #expect(PageChange.webAddress("https://user:pass@example.com/") == nil)
  var story = StoryDocument(title: "Shopping", summary: "", keyPoints: [], steps: [
    StoryStep(startSeconds: 0, endSeconds: 5, title: "Cart", narrative: "Details", transcript: "",
      imageFilename: "a.png", additionalImages: [StoryImage(filename: "b.png")])
  ])
  let oldState = story.pdfPublicationState
  capture.attachPageURLs(to: &story)
  #expect(story.steps[0].images.compactMap(\.sourceURL) == [first, second])
  #expect(story.pdfPublicationState != oldState)
  let data = try JesSeeJSON.encoder().encode(story)
  #expect(try JesSeeJSON.decoder().decode(StoryDocument.self, from: data) == story)

  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let image = NSImage(size: NSSize(width: 64, height: 32))
  image.lockFocus()
  NSColor.blue.setFill()
  NSRect(x: 0, y: 0, width: 64, height: 32).fill()
  image.unlockFocus()
  let pixels = try #require(image.tiffRepresentation)
  for name in ["a.png", "b.png"] { try pixels.write(to: dir.appendingPathComponent(name)) }
  let files = try DocumentRenderer.render(story: story, in: dir)
  let html = try String(contentsOf: dir.appendingPathComponent(files.html), encoding: .utf8)
  #expect(html.contains("href=\"https://example.com/cart?a=1&amp;b=2\""))
  let pdf = try #require(PDFDocument(url: dir.appendingPathComponent(files.pdf)))
  let page = try #require(pdf.page(at: 0))
  #expect(page.annotations.compactMap { $0.url?.absoluteString } == [first, second])
}
