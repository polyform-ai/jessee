import Darwin
import Foundation

/// Only the shared app group carries requests. A notification can wake us but
/// can never specify what to upload. A cold launch also checks for pending work.
@MainActor
final class FinderUploadInbox: NSObject {
  static let wake = Notification.Name("ai.polyform.jessee.finder.upload")
  static let group = "UQ2Q6U9BR8.ai.polyform.jessee.finder"

  private struct Request: Decodable {
    let file: String
    let host: String
    let created: TimeInterval
  }

  private let directory: URL
  private let host: URL
  private let receive: (URL) -> Void
  private let failed: (String) -> Void

  init(groupURL: URL, host: URL, receive: @escaping (URL) -> Void,
       failed: @escaping (String) -> Void) {
    directory = groupURL.appendingPathComponent("FinderUploads", isDirectory: true)
    self.host = host.standardizedFileURL
    self.receive = receive
    self.failed = failed
    super.init()
  }

  func start() {
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(wakeUp(_:)), name: Self.wake,
      object: nil, suspensionBehavior: .deliverImmediately)
    drain()
  }

  @objc private nonisolated func wakeUp(_ notification: Notification) {
    Task { @MainActor [weak self] in self?.drain() }
  }

  func drain(now: Date = Date()) {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
    else { return }

    for entry in entries where entry.pathExtension == "json" {
      guard UUID(uuidString: entry.deletingPathExtension().lastPathComponent) != nil,
            let values = try? entry.resourceValues(forKeys: keys),
            values.isRegularFile == true, values.isSymbolicLink != true,
            let size = values.fileSize, size < 65536,
            let data = try? Data(contentsOf: entry),
            let request = try? JSONDecoder().decode(Request.self, from: data),
            request.host.hasPrefix("/"),
            URL(fileURLWithPath: request.host, isDirectory: true).standardizedFileURL == host
      else { continue }

      // A timeout or another consumer can win this race. Never replay a request.
      guard entry.withUnsafeFileSystemRepresentation({ path in
        guard let path else { return false }
        return unlink(path) == 0
      }) else { continue }

      guard (0..<15).contains(now.timeIntervalSince1970 - request.created),
            request.file.hasPrefix("/"), !request.file.utf8.contains(0)
      else {
        failed("The Finder request expired or was invalid. Select the file again.")
        continue
      }
      receive(URL(fileURLWithPath: request.file, isDirectory: false))
    }
  }
}
