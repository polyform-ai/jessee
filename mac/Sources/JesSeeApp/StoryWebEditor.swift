import JesSeeCore
import SwiftUI
import WebKit

struct StoryWebEditor: NSViewRepresentable {
  fileprivate struct PublicationSnapshot: Encodable, Equatable {
    var publicImageURL: String?
    var publicImagePublicationState: StoryImagePublicationState?
    var publicPDFURL: String?
    var publicPDFPublicationState: StoryPDFPublicationState?
    var publicPDFNeedsCleanup: Bool
  }

  struct Frame: Encodable {
    var filename: String
    var seconds: Double
    var sourceURL: String?
  }

  struct Payload: Encodable {
    var story: StoryDocument
    var transcriptSegments: [TranscriptSegment]
    var frames: [Frame]
    var fallbackImageFilename: String
    var publicImageURL: String?
    var publicImagePublicationState: StoryImagePublicationState?
    var publicImageIsCurrent: Bool
    var publicPDFURL: String?
    var publicPDFPublicationState: StoryPDFPublicationState?
    var publicPDFNeedsCleanup: Bool
    var canPublishImage: Bool
    var canCopyImage: Bool
    var canCopyPDF: Bool
    var efficiency: StoryEfficiencyMetrics?
    var totalEstimatedCostSaved: Double
  }

  struct BridgeMessage: Decodable {
    var type: String
    var story: StoryDocument
  }

  let story: StoryDocument
  let record: CaptureRecord
  let directoryURL: URL
  let totalEstimatedCostSaved: Double
  let reviewTranscript: (StoryDocument) async throws -> [StoryStep]
  let reviseSection: (StoryStep) async throws -> String
  let onAction: (StoryDocument, String, @escaping (Bool, String, String?) -> Void) -> Void

  private var publicationSnapshot: PublicationSnapshot {
    PublicationSnapshot(
      publicImageURL: record.publicImageURL,
      publicImagePublicationState: record.publicImagePublicationState,
      publicPDFURL: publicPDFIsCurrent ? record.publicPDFURL : nil,
      publicPDFPublicationState: record.publicPDFPublicationState,
      publicPDFNeedsCleanup: !(record.publicPDFCleanupUploadIDs ?? []).isEmpty)
  }

  private var publicPDFIsCurrent: Bool {
    record.publicPDFIsCurrent(for: story)
  }

  func makeCoordinator() -> Coordinator { Coordinator(onAction: onAction) }

  func makeNSView(context: Context) -> WKWebView {
    let controller = WKUserContentController()
    controller.add(context.coordinator, name: "storyEditor")
    let tools = EditorReviewTools(directory: directoryURL, frames: editorFrames, review: reviewTranscript, reviseSection: reviseSection)
    controller.addScriptMessageHandler(tools, contentWorld: .page, name: "reviewTools")
    let configuration = WKWebViewConfiguration()
    configuration.userContentController = controller
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.setValue(false, forKey: "drawsBackground")
    context.coordinator.webView = webView
    webView.navigationDelegate = context.coordinator
    context.coordinator.publicationSnapshot = publicationSnapshot
    context.coordinator.totalEstimatedCostSaved = totalEstimatedCostSaved
    load(in: webView)
    return webView
  }

  func updateNSView(_ webView: WKWebView, context: Context) {
    context.coordinator.onAction = onAction
    let nextSnapshot = publicationSnapshot
    if context.coordinator.publicationSnapshot != nextSnapshot {
      context.coordinator.publicationSnapshot = nextSnapshot
      context.coordinator.sendPublicationSnapshot()
    }
    if context.coordinator.totalEstimatedCostSaved != totalEstimatedCostSaved {
      context.coordinator.totalEstimatedCostSaved = totalEstimatedCostSaved
      context.coordinator.sendEstimatedSavings()
    }
  }

  static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
    coordinator.beginTeardown(of: webView)
  }

  private func load(in webView: WKWebView) {
    guard
      let scriptURL = Bundle.main.url(forResource: "mac-editor", withExtension: "js"),
      let styleURL = Bundle.main.url(forResource: "mac-editor", withExtension: "css"),
      let script = try? String(contentsOf: scriptURL, encoding: .utf8),
      let style = try? String(contentsOf: styleURL, encoding: .utf8)
    else {
      webView.loadHTMLString(
        "<p style='font-family:-apple-system;padding:24px'>The story editor resources are missing. Reinstall JesSee and try again.</p>",
        baseURL: nil)
      return
    }

    let transcript = record.transcriptFilename.flatMap {
      try? JesSeeJSON.decoder().decode(TranscriptDocument.self, from: Data(contentsOf: directoryURL.appendingPathComponent($0)))
    }
    let payload = Payload(
      story: story,
      transcriptSegments: transcript?.segments ?? [],
      frames: editorFrames,
      fallbackImageFilename: record.imageFilenames.first ?? record.mediaFilename,
      publicImageURL: record.publicImageURL,
      publicImagePublicationState: record.publicImagePublicationState,
      publicImageIsCurrent: record.publicImageURL != nil
        && record.publicImagePublicationState
          == story.primaryImagePublicationState(
            fallbackFilename: record.imageFilenames.first ?? record.mediaFilename),
      publicPDFURL: publicPDFIsCurrent ? record.publicPDFURL : nil,
      publicPDFPublicationState: record.publicPDFPublicationState,
      publicPDFNeedsCleanup: !(record.publicPDFCleanupUploadIDs ?? []).isEmpty,
      canPublishImage: record.source == .screenshot,
      canCopyImage: record.source == .screenshot,
      canCopyPDF: record.pdfFilename != nil,
      efficiency: record.source != .screenshot
        ? StoryEfficiencyMetrics.estimate(story: story, duration: record.duration)
        : nil,
      totalEstimatedCostSaved: totalEstimatedCostSaved)
    guard let data = try? JesSeeJSON.encoder().encode(payload),
      let json = String(data: data, encoding: .utf8)
    else { return }

    let safeJSON = json.replacingOccurrences(of: "<", with: "\\u003c")
    let safeScript = script.replacingOccurrences(of: "</script", with: "<\\/script")
    let html = """
      <!doctype html><html><head><meta charset="utf-8">
      <meta name="viewport" content="width=device-width,initial-scale=1">
      <style>\(style)</style></head><body><main id="app"></main>
      <script>window.__JESSEE_EDITOR__=\(safeJSON);</script>
      <script>\(safeScript)</script></body></html>
      """
    let fileURL = directoryURL.appendingPathComponent(".jessee-editor.html")
    do {
      try html.write(to: fileURL, atomically: true, encoding: .utf8)
      webView.loadFileURL(fileURL, allowingReadAccessTo: directoryURL)
    } catch {
      webView.loadHTMLString(
        "<p style='font-family:-apple-system;padding:24px'>JesSee could not open this story editor.</p>",
        baseURL: nil)
    }
  }

  private var editorFrames: [Frame] {
    var frames = record.imageFilenames.enumerated().map { index, filename in
      Frame(
        filename: filename,
        seconds: record.imageTimes?[filename]
          ?? fallbackFrameTime(index: index, count: record.imageFilenames.count),
        sourceURL: record.pageURL(for: filename))
    }
    var seen = Set(frames.map(\.filename))
    for step in story.steps {
      for image in step.images where seen.insert(image.filename).inserted {
        frames.append(Frame(filename: image.filename, seconds: step.startSeconds, sourceURL: image.sourceURL))
      }
    }
    return frames
  }

  private func fallbackFrameTime(index: Int, count: Int) -> Double {
    guard let duration = record.duration, count > 0 else { return Double(index) }
    return (Double(index) + 0.5) * duration / Double(count)
  }

  @MainActor
  final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    weak var webView: WKWebView?
    private var teardownWebView: WKWebView?
    var onAction: (StoryDocument, String, @escaping (Bool, String, String?) -> Void) -> Void
    fileprivate var publicationSnapshot: PublicationSnapshot?
    fileprivate var totalEstimatedCostSaved = 0.0

    init(
      onAction: @escaping (StoryDocument, String, @escaping (Bool, String, String?) -> Void) -> Void
    ) {
      self.onAction = onAction
    }

    func userContentController(
      _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
      guard message.name == "storyEditor",
        JSONSerialization.isValidJSONObject(message.body),
        let data = try? JSONSerialization.data(withJSONObject: message.body),
        let value = try? JesSeeJSON.decoder().decode(BridgeMessage.self, from: data)
      else {
        complete(
          success: false, message: "JesSee could not read the editor changes.", publicURL: nil)
        return
      }
      if value.type == "teardownComplete" {
        finishTeardown()
        return
      }
      onAction(value.story, value.type) { [weak self] success, status, publicURL in
        Task { @MainActor in
          self?.complete(success: success, message: status, publicURL: publicURL)
        }
      }
    }

    private func complete(success: Bool, message: String, publicURL: String?) {
      let arguments: [Any] = [success, message, publicURL ?? NSNull()]
      guard let data = try? JSONSerialization.data(withJSONObject: arguments),
        let arguments = String(data: data, encoding: .utf8)
      else { return }
      webView?.evaluateJavaScript("window.jesseeDidSave(...\(arguments))")
    }

    func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
      let url = action.request.url
      if action.navigationType == .linkActivated {
        if let url, PageChange.webAddress(url.absoluteString) != nil {
          NSWorkspace.shared.open(url)
        }
        return .cancel
      }
      return url?.isFileURL == true || url?.scheme == "about" ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      sendPublicationSnapshot()
      sendEstimatedSavings()
    }

    fileprivate func sendPublicationSnapshot() {
      guard let webView, let publicationSnapshot,
        let data = try? JesSeeJSON.encoder().encode(publicationSnapshot),
        var json = String(data: data, encoding: .utf8)
      else { return }
      json = json.replacingOccurrences(of: "<", with: "\\u003c")
      webView.evaluateJavaScript("window.jesseeDidUpdatePublicationState?.(\(json))")
    }

    fileprivate func sendEstimatedSavings() {
      guard totalEstimatedCostSaved.isFinite else { return }
      webView?.evaluateJavaScript(
        "window.jesseeDidUpdateEstimatedSavings?.(\(totalEstimatedCostSaved))")
    }

    fileprivate func beginTeardown(of webView: WKWebView) {
      teardownWebView = webView
      webView.evaluateJavaScript("window.jesseeBeginTeardown?.()") { [weak self] result, error in
        guard error == nil, result as? Bool == true else {
          self?.finishTeardown()
          return
        }
      }
    }

    private func finishTeardown() {
      let webView = teardownWebView ?? webView
      webView?.configuration.userContentController.removeScriptMessageHandler(
        forName: "storyEditor")
      webView?.configuration.userContentController.removeScriptMessageHandler(forName: "reviewTools", contentWorld: .page)
      teardownWebView = nil
    }
  }
}

@MainActor
private final class EditorReviewTools: NSObject, WKScriptMessageHandlerWithReply {
  private struct Request: Decodable {
    var action: String
    var filename: String?
    var crop: FrameCrop?
    var story: StoryDocument?
    var step: StoryStep?
  }

  private let directory: URL
  private var filenames: Set<String>
  private let review: (StoryDocument) async throws -> [StoryStep]
  private let revise: (StoryStep) async throws -> String

  init(directory: URL, frames: [StoryWebEditor.Frame], review: @escaping (StoryDocument) async throws -> [StoryStep], reviseSection: @escaping (StoryStep) async throws -> String) {
    self.directory = directory
    filenames = Set(frames.map(\.filename))
    self.review = review
    revise = reviseSection
  }

  func userContentController(_ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
    Task { @MainActor in
      do {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.standardizedFileURL == directory.appendingPathComponent(".jessee-editor.html").standardizedFileURL else {
          throw JesSeeError.invalidResponse("Open the local story editor first.")
        }
        let data = try JSONSerialization.data(withJSONObject: message.body)
        let request = try JesSeeJSON.decoder().decode(Request.self, from: data)
        if request.action == "audit", let story = request.story {
          let suggestions = try await review(story)
          let json = try JSONSerialization.jsonObject(with: JesSeeJSON.encoder().encode(suggestions))
          replyHandler(json, nil)
          return
        }
        if request.action == "revise", let step = request.step {
          replyHandler(try await revise(step), nil)
          return
        }
        guard request.action == "crop", let name = request.filename, filenames.contains(name),
          let crop = request.crop else { throw JesSeeError.invalidResponse("Select a local screenshot.") }
        let source = directory.appendingPathComponent(name).resolvingSymlinksInPath().standardizedFileURL
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard source.path.hasPrefix(root + "/") else { throw JesSeeError.invalidResponse("Invalid screenshot location.") }
        let filename = "crop-\(UUID().uuidString).png"
        let actual = try crop.writeCopy(from: source, to: directory.appendingPathComponent(filename))
        filenames.insert(filename)
        let bounds = try JSONSerialization.jsonObject(with: JSONEncoder().encode(actual))
        replyHandler(["filename": filename, "crop": bounds], nil)
      } catch {
        replyHandler(nil, error.localizedDescription)
      }
    }
  }
}
