import Foundation

/// Nil marks a gap, for example when the recorded browser loses focus.
public struct PageChange: Codable, Equatable, Sendable {
  public var seconds: Double
  public var url: String?

  public init(seconds: Double, url: String?) {
    self.seconds = seconds
    self.url = Self.webAddress(url)
  }

  public static func webAddress(_ value: String?) -> String? {
    guard let value, let url = URL(string: value),
      let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      url.user == nil, url.password == nil, url.host?.isEmpty == false
    else { return nil }
    return url.absoluteString
  }
}

extension CaptureRecord {
  public func pageURL(for filename: String) -> String? {
    if source == .screenshot { return PageChange.webAddress(sourceURL) }
    guard let time = imageTimes?[filename] else { return nil }
    return PageChange.webAddress(pageChanges?.last(where: { $0.seconds <= time })?.url)
  }

  public func attachPageURLs(to story: inout StoryDocument) {
    for i in story.steps.indices {
      story.steps[i].imageSourceURL = story.steps[i].imageFilename.flatMap { pageURL(for: $0) }
      for j in story.steps[i].additionalImages.indices {
        let filename = story.steps[i].additionalImages[j].filename
        story.steps[i].additionalImages[j].sourceURL = pageURL(for: filename)
      }
    }
  }
}
