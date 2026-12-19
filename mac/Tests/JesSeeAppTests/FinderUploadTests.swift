import AppKit
import Foundation
import JesSeeCore
import Testing
@testable import JesSeeApp

private struct FinderFixture {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var inbox: URL { root.appendingPathComponent("FinderUploads", isDirectory: true) }
  var file: URL { root.appendingPathComponent("JesSee test.rtf") }
  let host = URL(fileURLWithPath: "/Applications/JesSee.app", isDirectory: true)

  init() throws {
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    try Data(#"{\rtf1 JesSee right-click upload test.}"#.utf8).write(to: file)
  }

  @discardableResult
  func write(filePath: String? = nil, hostPath: String? = nil, date: Date = Date()) throws -> URL {
    let data = try JSONSerialization.data(withJSONObject: [
      "file": filePath ?? file.path, "host": hostPath ?? host.path,
      "created": date.timeIntervalSince1970
    ])
    let url = inbox.appendingPathComponent(UUID().uuidString + ".json")
    try data.write(to: url, options: .atomic)
    return url
  }
}

@MainActor
@Test func finderColdLaunchPublishesOnceAndShowsResult() async throws {
  let fixture = try FinderFixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  let pending = try fixture.write()
  var files: [URL] = []
  let inbox = FinderUploadInbox(groupURL: fixture.root, host: fixture.host,
    receive: { files.append($0) }, failed: { Issue.record("Unexpected failure: \($0)") })
  inbox.start()
  inbox.drain()
  #expect(files == [fixture.file])
  #expect(!FileManager.default.fileExists(atPath: pending.path))

  let workspace = CaptureWorkspace(rootURL: fixture.root)
  let link = try #require(URL(string: "https://example.com/one-time"))
  let source = try #require(files.first)
  let expected = try Data(contentsOf: source)
  let result = try await workspace.uploadFile(from: source) { copy in
    #expect(try Data(contentsOf: copy) == expected)
    return link
  }
  let saved = try await CaptureWorkspace(rootURL: fixture.root).load()
  #expect(saved.count == 1)
  #expect(saved.first?.title == source.lastPathComponent)
  #expect(saved.first?.singleUseURL == result.link.absoluteString)
}

@MainActor
@Test func finderWakeReceivesOnlyFreshRequestsForThisApp() async throws {
  let fixture = try FinderFixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  var files: [URL] = []
  var errors: [String] = []
  let inbox = FinderUploadInbox(groupURL: fixture.root, host: fixture.host,
    receive: { files.append($0) }, failed: { errors.append($0) })
  inbox.start()
  try fixture.write(date: Date(timeIntervalSinceNow: -120))
  try fixture.write(filePath: "https://example.com")
  try fixture.write(filePath: "relative.txt")
  let other = try fixture.write(hostPath: "/tmp/Other.app")
  let cancelled = try fixture.write()
  try FileManager.default.removeItem(at: cancelled)
  let pending = try fixture.write()
  DistributedNotificationCenter.default().postNotificationName(
    FinderUploadInbox.wake, object: nil, userInfo: nil, deliverImmediately: true)
  for _ in 0..<100 where files.isEmpty {
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(files == [fixture.file])
  #expect(errors.count == 3)
  #expect(FileManager.default.fileExists(atPath: other.path))
  #expect(!FileManager.default.fileExists(atPath: pending.path))
  inbox.drain()
  #expect(files.count == 1)
}

@MainActor
@Test func finderResultBannersAreVisibleForSuccessAndFailure() throws {
  _ = NSApplication.shared
  let banners = ActivityBannerController()
  defer { banners.hiddenForCapture = true }
  let progress = banners.begin("JesSee test.rtf", phase: .upload)
  banners.showUploadResult("JesSee test.rtf", success: true)
  banners.end(progress)
  #expect(banners.visiblePhase == .copied)
  banners.showUploadResult("Could not upload the file.", success: false)
  #expect(banners.visiblePhase == .uploadIssue)
}
