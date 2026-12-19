import JesSeeCore
import SwiftUI

@main
struct JesSeeMacApp: App {
  @NSApplicationDelegateAdaptor(JesSeeDelegate.self) private var delegate
  private var store: AppStore { delegate.store }
  private let softwareUpdates = SoftwareUpdateController.shared

  var body: some Scene {
    MenuBarExtra {
      MenuPopoverView(store: store)
    } label: {
      RecorderMenuIcon(store: store)
    }
    .menuBarExtraStyle(.window)

    Window("Welcome to JesSee", id: "welcome") {
      WelcomeView(store: store)
    }
    .defaultSize(width: 520, height: 600)
    .defaultLaunchBehavior(store.isConfigured ? .suppressed : .presented)

    Window("JesSee Library", id: "library") {
      LibraryView(store: store)
    }
    .defaultSize(width: 1040, height: 720)
    .defaultLaunchBehavior(.suppressed)

    Settings {
      SettingsView(store: store)
    }
  }
}

private struct RecorderMenuIcon: View {
  @ObservedObject var store: AppStore
  @ObservedObject private var recorder: RecordingCoordinator
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings
  @AppStorage("jesseeAppearance") private var appearance = "System"
  @State private var handledLaunchRequest = false

  init(store: AppStore) {
    self.store = store
    self._recorder = ObservedObject(wrappedValue: store.recorder)
  }

  var body: some View {
    Group {
      if store.isSavingScreenshot {
        Label("JesSee is saving a screenshot", systemImage: "arrow.down.circle.fill")
      } else {
        switch recorder.state {
        case .recording, .stopping:
          Label("JesSee is recording", systemImage: "record.circle.fill")
        case .choosingRecording, .choosingScreenshot:
          Label("JesSee is choosing a screen", systemImage: "rectangle.dashed.badge.record")
        case .startingRecording:
          Label("JesSee is starting recording", systemImage: "record.circle")
        default:
          Label("JesSee", systemImage: "viewfinder.circle.fill")
        }
      }
    }
    .onChange(of: appearance, initial: true) { _, value in
      switch value {
      case "Dark": NSApp.appearance = NSAppearance(named: .darkAqua)
      case "Light": NSApp.appearance = NSAppearance(named: .aqua)
      default: NSApp.appearance = nil
      }
    }
    .task {
      guard !handledLaunchRequest else { return }
      if ProcessInfo.processInfo.arguments.contains("--open-settings") {
        handledLaunchRequest = true
        openSettings()
      } else if ProcessInfo.processInfo.arguments.contains("--open-library") {
        handledLaunchRequest = true
        openWindow(id: "library")
      } else if store.isConfigured {
        handledLaunchRequest = true
        openWindow(id: "library")
      } else {
        return
      }
      NSApp.activate(ignoringOtherApps: true)
    }
    .onChange(of: store.readyCaptureID) { _, captureID in
      guard let captureID else { return }
      store.selectedCaptureID = captureID
      openWindow(id: "library")
      NSApp.activate(ignoringOtherApps: true)
      store.consumeReadyCapture(captureID)
    }
  }

}

@MainActor
final class JesSeeDelegate: NSObject, NSApplicationDelegate {
  let store = AppStore()

  private var finderInbox: FinderUploadInbox?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.servicesProvider = self
    // Refresh stale service registrations after Sparkle replaces an older build.
    let defaults = UserDefaults.standard
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    if let build, defaults.string(forKey: "servicesBuild") != build {
      NSUpdateDynamicServices()
      defaults.set(build, forKey: "servicesBuild")
    }

    guard let group = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: FinderUploadInbox.group) else { return }
    finderInbox = FinderUploadInbox(
      groupURL: group, host: Bundle.main.bundleURL,
      receive: { [weak self] file in self?.store.handleFile(file, uploadOnly: true) },
      failed: { [weak self] reason in self?.store.showUploadIssue(reason) })
    finderInbox?.start()
  }

  static func selectedFile(on pasteboard: NSPasteboard) -> URL? {
    guard let files = pasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
      files.count == 1, let file = files.first, file.isFileURL
    else { return nil }
    return file
  }

  @objc func uploadWithJessee(
    _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    guard let file = Self.selectedFile(on: pasteboard) else {
      store.showUploadIssue("Select one file to upload.")
      error.pointee = "Select one file to upload."
      return
    }
    store.handleFile(file, uploadOnly: true)
  }
}
