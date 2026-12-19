import AppKit
import JesSeeCore
import SwiftUI

enum ActivityPhase: Equatable {
  case upload, saving, audio, transcription, images, story, retry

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

  mutating func begin(_ title: String, phase: ActivityPhase) -> UUID {
    let item = Item(title: title, phase: phase)
    items.append(item)
    return item.id
  }

  mutating func update(_ id: UUID, phase: ActivityPhase) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    items[index].phase = phase
  }

  mutating func end(_ id: UUID) { items.removeAll { $0.id == id } }
  mutating func clearVideos() { items.removeAll { $0.phase != .upload } }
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
          Text(item.phase.label).font(.headline)
          Spacer()
          if let step = item.phase.step {
            Text("\(step) of 4").font(.caption).foregroundStyle(.secondary)
          }
          Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help("Hide progress and keep working").accessibilityLabel("Hide progress")
        }
        HStack {
          Text(item.title).lineLimit(1).truncationMode(.middle)
          if count > 1 { Text("+\(count - 1) more").fixedSize() }
        }.font(.callout).foregroundStyle(.secondary)
        ActivityProgress(phase: item.phase).id(item.phase)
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
  var hiddenForCapture = false { didSet { render() } }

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

  func end(_ id: UUID) { queue.end(id); render() }
  func clearVideos() { queue.clearVideos(); render() }

  private func render() {
    guard !hiddenForCapture, let item = queue.items.last, let screen = NSScreen.main else {
      panel?.orderOut(nil)
      panel = nil
      return
    }
    let banner = ActivityBanner(item: item, count: queue.items.count) { [weak self] in
      self?.end(item.id)
    }
    if let host = panel?.contentView as? NSHostingView<ActivityBanner> {
      host.rootView = banner
      return
    }
    let frame = screen.visibleFrame
    let window = NSPanel(
      contentRect: NSRect(x: frame.maxX - 368, y: frame.maxY - 100, width: 352, height: 88),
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
