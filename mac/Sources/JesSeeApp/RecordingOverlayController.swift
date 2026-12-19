import AppKit
import Carbon.HIToolbox
import Combine
import JesSeeCore
import SwiftUI

@MainActor
final class RecordingOverlayModel: ObservableObject {
  @Published var tool: RecordingMarkupKind?
  @Published var strokes: [RecordingMarkupStroke] = []
  @Published var currentPoints: [RecordingMarkupPoint] = []
  @Published var isStopping = false
  private(set) var startedAt = Date()

  var visibleStrokes: [RecordingMarkupStroke] {
    strokes.filter { $0.removedAtSeconds == nil }
  }

  func reset(startedAt: Date) {
    self.startedAt = startedAt
    tool = nil
    strokes = []
    currentPoints = []
    isStopping = false
  }

  func toggle(_ nextTool: RecordingMarkupKind) {
    tool = tool == nextTool ? nil : nextTool
    currentPoints = []
  }

  func beginStroke(at point: CGPoint, size: CGSize) {
    guard tool != nil else { return }
    currentPoints = [normalized(point, in: size)]
  }

  func continueStroke(at point: CGPoint, size: CGSize) {
    guard tool != nil, !currentPoints.isEmpty else { return }
    let next = normalized(point, in: size)
    guard let last = currentPoints.last,
      hypot(next.x - last.x, next.y - last.y) > 0.002
    else { return }
    currentPoints.append(next)
  }

  func finishStroke(at point: CGPoint, size: CGSize) {
    guard let tool, !currentPoints.isEmpty else { return }
    continueStroke(at: point, size: size)
    if currentPoints.count > 1 {
      strokes.append(
        RecordingMarkupStroke(
          kind: tool,
          points: currentPoints,
          createdAtSeconds: elapsedSeconds))
    }
    currentPoints = []
  }

  func undo() {
    guard let index = strokes.lastIndex(where: { $0.removedAtSeconds == nil }) else { return }
    strokes[index].removedAtSeconds = elapsedSeconds
  }

  func clear() {
    let removedAt = elapsedSeconds
    for index in strokes.indices where strokes[index].removedAtSeconds == nil {
      strokes[index].removedAtSeconds = removedAt
    }
    currentPoints = []
  }

  private var elapsedSeconds: Double {
    max(0, Date().timeIntervalSince(startedAt))
  }

  private func normalized(_ point: CGPoint, in size: CGSize) -> RecordingMarkupPoint {
    RecordingMarkupPoint(
      x: max(0, min(1, point.x / max(1, size.width))),
      y: max(0, min(1, point.y / max(1, size.height))))
  }
}

@MainActor
final class RecordingOverlayController {
  let model = RecordingOverlayModel()

  private var annotationPanel: NSPanel?
  private var hudPanel: NSPanel?
  private var hotKeys: RecordingHotKeyController?

  func start(
    contentRect: CGRect,
    displayID: CGDirectDisplayID?,
    startedAt: Date,
    audio: RecordingAudioModel,
    onSelectInput: @escaping (String) -> Void,
    onStop: @escaping () -> Void,
    onRedo: @escaping () -> Void
  ) {
    stopPanels()
    model.reset(startedAt: startedAt)

    let recordingFrame = Self.appKitFrame(for: contentRect, displayID: displayID)
    let overlay = RecordingAnnotationPanel(
      contentRect: recordingFrame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false)
    configure(panel: overlay, level: .statusBar)
    overlay.hasShadow = false
    overlay.ignoresMouseEvents = true
    overlay.contentView = RecordingMarkupCanvas(model: model)
    overlay.setFrame(recordingFrame, display: false)
    overlay.orderFrontRegardless()
    annotationPanel = overlay

    let hudWidth: CGFloat = min(660, max(360, recordingFrame.width - 24))
    let hudFrame = NSRect(
      x: recordingFrame.midX - hudWidth / 2,
      y: recordingFrame.minY + 18,
      width: hudWidth,
      height: 174)
    let hud = NSPanel(
      contentRect: hudFrame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false)
    configure(
      panel: hud,
      level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
    hud.hasShadow = true
    hud.contentView = NSHostingView(
      rootView: RecordingHUDView(
        model: model, audio: audio, onSelectInput: onSelectInput,
        setTool: { [weak self] in self?.setTool($0) },
        undo: { [weak self] in self?.model.undo() },
        clear: { [weak self] in self?.model.clear() },
        redo: onRedo,
        stop: onStop))
    hud.orderFrontRegardless()
    hudPanel = hud

    hotKeys = RecordingHotKeyController { [weak self] action in
      Task { @MainActor in
        guard let self else { return }
        switch action {
        case .draw: self.setTool(.pen)
        case .highlight: self.setTool(.highlight)
        case .undo: self.model.undo()
        case .clear: self.model.clear()
        case .redo: onRedo()
        }
      }
    }
  }

  func setStopping() {
    model.isStopping = true
    model.tool = nil
    annotationPanel?.ignoresMouseEvents = true
  }

  func updateCaptureFrame(_ contentRect: CGRect, displayID: CGDirectDisplayID?) {
    let frame = Self.appKitFrame(for: contentRect, displayID: displayID)
    if annotationPanel?.frame != frame { annotationPanel?.setFrame(frame, display: true) }
    if let hud = hudPanel {
      let origin = CGPoint(x: frame.midX - hud.frame.width / 2, y: frame.minY + 18)
      if hud.frame.origin != origin { hud.setFrameOrigin(origin) }
    }
  }

  func finish() -> [RecordingMarkupStroke] {
    let result = model.strokes
    stopPanels()
    return result
  }

  func cancel() {
    stopPanels()
    model.strokes = []
  }

  private func setTool(_ tool: RecordingMarkupKind) {
    guard !model.isStopping else { return }
    model.toggle(tool)
    annotationPanel?.ignoresMouseEvents = model.tool == nil
  }

  private func configure(panel: NSPanel, level: NSWindow.Level) {
    panel.level = level
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
  }

  private func stopPanels() {
    hotKeys = nil
    annotationPanel?.orderOut(nil)
    hudPanel?.orderOut(nil)
    annotationPanel = nil
    hudPanel = nil
  }

  private static func appKitFrame(
    for contentRect: CGRect,
    displayID: CGDirectDisplayID?
  ) -> CGRect {
    let resolvedDisplayID =
      displayID
      ?? NSScreen.screens.compactMap {
        screen -> (
          CGDirectDisplayID, CGFloat
        )? in
        guard
          let id =
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .uint32Value
        else { return nil }
        let overlap = CGDisplayBounds(id).intersection(contentRect)
        return (id, overlap.isNull ? 0 : overlap.width * overlap.height)
      }.max(by: { $0.1 < $1.1 })?.0
    let screen =
      resolvedDisplayID.flatMap { id in
        NSScreen.screens.first {
          ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .uint32Value == id
        }
      } ?? NSScreen.main ?? NSScreen.screens[0]
    let cgBounds =
      resolvedDisplayID.map(CGDisplayBounds)
      ?? CGRect(origin: .zero, size: screen.frame.size)
    return Self.convertCaptureFrame(contentRect, displayBounds: cgBounds, screenFrame: screen.frame)
  }

  static func convertCaptureFrame(
    _ contentRect: CGRect, displayBounds: CGRect, screenFrame: CGRect
  ) -> CGRect {
    // Preserve the entire captured window, including portions outside the display. Clipping the
    // panel changes the denominator of normalized strokes and shifts them when baked into images.
    CGRect(
      x: screenFrame.minX + contentRect.minX - displayBounds.minX,
      y: screenFrame.maxY - (contentRect.maxY - displayBounds.minY),
      width: contentRect.width, height: contentRect.height)
  }
}

private final class RecordingAnnotationPanel: NSPanel {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }
}

/// AppKit event coordinates and drawing use the same flipped content bounds. SwiftUI's
/// safe-area expansion near the menu bar must never become part of stored stroke coordinates.
@MainActor
final class RecordingMarkupCanvas: NSView {
  let model: RecordingOverlayModel
  private var observation: AnyCancellable?
  override var isFlipped: Bool { true }

  init(model: RecordingOverlayModel) {
    self.model = model
    super.init(frame: .zero)
    observation = model.objectWillChange.sink { [weak self] _ in self?.needsDisplay = true }
  }

  required init?(coder: NSCoder) { nil }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    model.beginStroke(at: convert(event.locationInWindow, from: nil), size: bounds.size)
  }

  override func mouseDragged(with event: NSEvent) {
    model.continueStroke(at: convert(event.locationInWindow, from: nil), size: bounds.size)
  }

  override func mouseUp(with event: NSEvent) {
    model.finishStroke(at: convert(event.locationInWindow, from: nil), size: bounds.size)
  }

  override func draw(_ dirtyRect: NSRect) {
    var strokes = model.visibleStrokes
    if let tool = model.tool, model.currentPoints.count > 1 {
      strokes.append(RecordingMarkupStroke(
        kind: tool, points: model.currentPoints, createdAtSeconds: 0))
    }
    for stroke in strokes {
      guard let first = stroke.points.first else { continue }
      let path = NSBezierPath()
      path.move(to: CGPoint(x: first.x * bounds.width, y: first.y * bounds.height))
      for point in stroke.points.dropFirst() {
        path.line(to: CGPoint(x: point.x * bounds.width, y: point.y * bounds.height))
      }
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      path.lineWidth = stroke.kind == .pen ? 5 : 22
      (stroke.kind == .pen ? NSColor.systemRed : NSColor.systemYellow.withAlphaComponent(0.46))
        .setStroke()
      path.stroke()
    }
  }
}

private struct RecordingHUDView: View {
  @ObservedObject var model: RecordingOverlayModel
  @ObservedObject var audio: RecordingAudioModel
  let onSelectInput: (String) -> Void
  let setTool: (RecordingMarkupKind) -> Void
  let undo: () -> Void
  let clear: () -> Void
  let redo: () -> Void
  let stop: () -> Void
  @State private var hoveredControl: String?

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 9) {
        Circle().fill(.red).frame(width: 9, height: 9)
        RecordingElapsedTime(startedAt: model.startedAt)
          .font(.system(size: 14, weight: .bold))
          .frame(width: 48, alignment: .leading)
        MicrophoneMeter(level: audio.level)
        Divider().frame(height: 24)
        RecordingToolButton(
          title: "Draw", shortcut: "⌥D", systemImage: "pencil.tip",
          isActive: model.tool == .pen,
          onHover: showControl
        ) { setTool(.pen) }
        RecordingToolButton(
          title: "Highlight", shortcut: "⌥H", systemImage: "highlighter",
          isActive: model.tool == .highlight,
          onHover: showControl
        ) { setTool(.highlight) }
        RecordingToolButton(
          title: "Undo", shortcut: "⌥Z", systemImage: "arrow.uturn.backward",
          onHover: showControl
        ) {
          undo()
        }
        RecordingToolButton(
          title: "Clear", shortcut: "⌥C", systemImage: "eraser",
          onHover: showControl
        ) {
          clear()
        }
        Spacer(minLength: 2)
        RecordingToolButton(
          title: "Redo take", shortcut: "⌥R", systemImage: "arrow.counterclockwise",
          onHover: showControl
        ) {
          redo()
        }
        Button(action: stop) {
          HStack(spacing: 5) {
            Label(model.isStopping ? "Finishing…" : "Stop", systemImage: "stop.fill")
              .font(.system(size: 12, weight: .bold))
            Text("⌥⇧S").font(.system(size: 9, weight: .bold)).opacity(0.82)
          }
          .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.borderedProminent).tint(.red).disabled(model.isStopping)
        .jesseeHoverHelp("Stop and process · ⌥⇧S", onChange: showControl)
      }
      MicrophoneInputPicker(audio: audio, onSelect: onSelectInput)
        .font(.system(size: 11))
        .disabled(model.isStopping)
      if let warning = audio.warning {
        Label(warning, systemImage: "mic.slash.fill")
          .font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
          .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
      }
      Text(hoveredControl ?? (model.tool == nil ? "Recording" : "Select the active tool again to return to the page"))
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(hoveredControl == nil ? Color.secondary : .primary)
        .contentTransition(.opacity)
    }
    .padding(.horizontal, 13).padding(.vertical, 10)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .stroke(.white.opacity(0.3), lineWidth: 1)
    )
    .padding(8)
  }

  private func showControl(_ label: String?) {
    withAnimation(.easeOut(duration: 0.12)) { hoveredControl = label }
  }
}

struct RecordingElapsedTime: View {
  let startedAt: Date

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let seconds = max(0, Int(context.date.timeIntervalSince(startedAt)))
      Text(String(format: "%02d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
    }
  }
}

struct MicrophoneMeter: View {
  let level: Double

  var body: some View {
    HStack(spacing: 2) {
      Image(systemName: "mic.fill").font(.system(size: 12)).foregroundStyle(.secondary)
      ForEach(0..<4, id: \.self) { index in
        Capsule()
          .fill(level * 4 > Double(index) ? Color.green : Color.secondary.opacity(0.22))
          .frame(width: 3, height: CGFloat(7 + index * 3))
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Microphone level")
    .accessibilityValue(level > 0.05 ? "Active" : "Quiet")
  }
}

private struct RecordingToolButton: View {
  let title: String
  let shortcut: String
  let systemImage: String
  var isActive = false
  @State private var hovered = false
  let onHover: (String?) -> Void
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 1) {
        Image(systemName: systemImage).font(.system(size: 13, weight: .semibold))
        Text(shortcut).font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
      }
      .frame(minWidth: 29)
    }
    .buttonStyle(.plain)
    .padding(.vertical, 4).padding(.horizontal, 3)
    .background(
      isActive ? Color.accentColor.opacity(0.18) : Color.primary.opacity(hovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 7)
    )
    .foregroundStyle(isActive ? Color.accentColor : Color.primary)
    .jesseeHoverHelp("\(title) · \(shortcut)") { message in
      withAnimation(.easeOut(duration: 0.12)) { hovered = message != nil }
      onHover(message)
    }
    .accessibilityLabel(title)
    .accessibilityHint("Shortcut \(shortcut)")
  }
}

private enum RecordingHotKeyAction: UInt32 {
  case draw = 1
  case highlight
  case undo
  case clear
  case redo
}

private final class RecordingHotKeyController {
  private let handler: (RecordingHotKeyAction) -> Void
  private var controller: GlobalHotKeyController?

  init(handler: @escaping (RecordingHotKeyAction) -> Void) {
    self.handler = handler
    controller = GlobalHotKeyController(
      signature: 0x4A53_4545,
      registrations: [
        registration(.draw, keyCode: kVK_ANSI_D),
        registration(.highlight, keyCode: kVK_ANSI_H),
        registration(.undo, keyCode: kVK_ANSI_Z),
        registration(.clear, keyCode: kVK_ANSI_C),
        registration(.redo, keyCode: kVK_ANSI_R),
      ]
    ) { [weak self] id in
      guard let action = RecordingHotKeyAction(rawValue: id) else { return }
      self?.handler(action)
    }
  }

  private func registration(
    _ action: RecordingHotKeyAction, keyCode: Int
  ) -> GlobalHotKeyRegistration {
    GlobalHotKeyRegistration(
      id: action.rawValue, keyCode: UInt32(keyCode), modifiers: UInt32(optionKey))
  }
}
