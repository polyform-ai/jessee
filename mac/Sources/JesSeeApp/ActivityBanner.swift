import AppKit
import JesSeeCore
import SwiftUI

enum ActivityPhase: Equatable {
  case upload, saving, audio, transcription, images, story, retry
  case copied, uploadIssue

  var isFeedback: Bool { self == .copied || self == .uploadIssue }

  init?(_ record: CaptureRecord) {
    guard record.source.isVideo, record.stage != .ready, record.stage != .failed else { return nil }
    if record.automaticProcessingRetryAt != nil { self = .retry; return }
    switch record.stage {
    case .saved: self = .saving
    case .preparingAudio: self = .audio
    case .transcribing: self = .transcription
    case .choosingImages: self = .images
    case .creatingStory: self = .story
    case .ready, .failed: return nil
    }
  }

  var label: String {
    switch self {
    case .upload: "Uploading file…"
    case .copied: "Link copied to clipboard"
    case .uploadIssue: "Upload needs attention"
    case .saving: "Saving video…"
    case .audio: "Preparing audio"
    case .transcription: "Transcribing video"
    case .images: "Choosing images"
    case .story: "Building your story"
    case .retry: "Waiting to retry"
    }
  }

  var step: Int? {
    switch self {
    case .audio: 1
    case .transcription: 2
    case .images: 3
    case .story: 4
    default: nil
    }
  }
}

struct ActivityQueue {
  struct Item: Identifiable, Equatable {
    let id = UUID()
    let title: String
    var phase: ActivityPhase
  }
  private(set) var items: [Item] = []

  func visibleItem(hiddenForCapture: Bool) -> Item? {
    guard !hiddenForCapture else { return nil }
    // A recording may start processing while a copy confirmation is waiting.
    return items.last(where: { $0.phase.isFeedback }) ?? items.last
  }

  mutating func begin(_ title: String, phase: ActivityPhase) -> UUID {
    // A newer result supersedes the previous one, even if its timer is still running.
    if phase.isFeedback { items.removeAll { $0.phase.isFeedback } }
    let item = Item(title: title, phase: phase)
    items.append(item)
    return item.id
  }

  mutating func update(_ id: UUID, phase: ActivityPhase) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    items[index].phase = phase
  }

  mutating func end(_ id: UUID) { items.removeAll { $0.id == id } }
  mutating func clearVideos() { items.removeAll { $0.phase != .upload && !$0.phase.isFeedback } }
}

struct ActivityProgress: View {
  let phase: ActivityPhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var moving = false

  var body: some View {
    HStack(spacing: 4) {
      ForEach(1..<(phase.step == nil ? 2 : 5), id: \.self) { index in
        Capsule().fill(Color.secondary.opacity(0.16))
          .overlay {
            if index < (phase.step ?? 1) {
              Capsule().fill(Color.indigo)
            } else if index == (phase.step ?? 1), phase != .retry {
              GeometryReader { geo in
                Capsule().fill(Color.indigo)
                  .frame(width: geo.size.width * 0.56)
                  .offset(x: geo.size.width * (reduceMotion ? 0.22 : moving ? 0.44 : 0))
                  .animation(reduceMotion ? nil : .easeInOut(duration: 0.85).repeatForever(), value: moving)
              }
            }
          }
      }
    }
    .frame(height: 4)
    .onAppear { moving = true }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(phase.label)
    .accessibilityValue(phase.step.map { "Step \($0) of 4" } ?? "")
  }
}

private struct ActivityBanner: View {
  let item: ActivityQueue.Item
  let count: Int
  let dismiss: () -> Void

  var body: some View {
    HStack(spacing: 11) {
      Image(nsImage: NSApplication.shared.applicationIconImage)
        .resizable().frame(width: 40, height: 40)
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          if item.phase == .copied {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
          } else if item.phase == .uploadIssue {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          }
          Text(item.phase.label).font(.headline)
          Spacer()
          if let step = item.phase.step {
            Text("\(step) of 4").font(.caption).foregroundStyle(.secondary)
          }
          Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(item.phase.isFeedback ? "Dismiss" : "Hide progress and keep working")
            .accessibilityLabel(item.phase.isFeedback ? "Dismiss" : "Hide progress")
        }
        HStack {
          Text(item.title).lineLimit(item.phase == .uploadIssue ? 2 : 1)
            .truncationMode(item.phase == .uploadIssue ? .tail : .middle)
          if count > 1 && !item.phase.isFeedback { Text("+\(count - 1) more").fixedSize() }
        }.font(.callout).foregroundStyle(.secondary)
        if !item.phase.isFeedback { ActivityProgress(phase: item.phase).id(item.phase) }
      }
    }
    .padding(14)
    .frame(width: 352, height: 88)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19))
    .overlay(RoundedRectangle(cornerRadius: 19).stroke(.white.opacity(0.25)))
  }
}

@MainActor
final class ActivityBannerController {
  private var queue = ActivityQueue()
  private var panel: NSPanel?
  var visiblePhase: ActivityPhase? {
    panel?.isVisible == true ? queue.visibleItem(hiddenForCapture: hiddenForCapture)?.phase : nil
  }
  private var expiration: Task<Void, Never>?
  private var expiringID: UUID?
  private var pendingSoundID: UUID?
  var hiddenForCapture = false { didSet { render() } }

  func showUploadResult(_ detail: String, success: Bool, sound: Bool = false) {
    let id = queue.begin(detail, phase: success ? .copied : .uploadIssue)
    pendingSoundID = sound ? id : nil
    render()
  }

  // Only count time on screen. A capture can hide an already visible result, too.
  private func scheduleExpiration(for item: ActivityQueue.Item?) {
    let feedback = item.flatMap { $0.phase.isFeedback ? $0 : nil }
    guard feedback?.id != expiringID else { return }
    expiration?.cancel()
    expiringID = feedback?.id
    guard let feedback else { return }
    if pendingSoundID == feedback.id {
      pendingSoundID = nil
      NSSound(named: "Glass")?.play()
    }
    expiration = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(feedback.phase == .copied ? 4 : 6)) }
      catch { return }
      self?.end(feedback.id)
    }
  }

  func begin(_ title: String, phase: ActivityPhase) -> UUID {
    let id = queue.begin(title, phase: phase)
    render()
    return id
  }

  func update(_ id: UUID, _ phase: ActivityPhase) {
    let previous = queue.items.last
    queue.update(id, phase: phase)
    if previous != queue.items.last { render() }
  }

  func end(_ id: UUID) {
    guard queue.items.contains(where: { $0.id == id }) else { return }
    queue.end(id)
    render()
  }
  func clearVideos() { queue.clearVideos(); render() }

  private func render() {
    guard let item = queue.visibleItem(hiddenForCapture: hiddenForCapture),
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main ?? NSScreen.screens.first
    else {
      scheduleExpiration(for: nil)
      panel?.orderOut(nil)
      panel = nil
      return
    }
    defer { scheduleExpiration(for: item) }
    let banner = ActivityBanner(item: item, count: queue.items.count) { [weak self] in
      self?.end(item.id)
    }
    let frame = screen.visibleFrame
    let origin = NSPoint(x: frame.maxX - 368, y: frame.maxY - 100)
    if let host = panel?.contentView as? NSHostingView<ActivityBanner> {
      host.rootView = banner
      panel?.setFrameOrigin(origin)
      panel?.orderFrontRegardless()
      return
    }
    let window = NSPanel(
      contentRect: NSRect(origin: origin, size: NSSize(width: 352, height: 88)),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.hidesOnDeactivate = false
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    window.contentView = NSHostingView(rootView: banner)
    panel = window
    window.orderFrontRegardless()
  }
}
