import AppKit
import FinderSync
import JesSeeCore
import SwiftUI

private let accent = Color(red: 0.337, green: 0.325, blue: 0.91)
private let signal = Color(red: 1.0, green: 0.353, blue: 0.373)

struct MenuPopoverView: View {
  @ObservedObject var store: AppStore
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    VStack(spacing: 0) {
      HeaderView(store: store, openLibrary: { presentLibrary() })
      Divider()
      Group {
        if store.isConfigured {
          HomeView(store: store, openLibrary: presentLibrary)
        } else {
          SetupView(store: store)
        }
      }
      .padding(14)
    }
    .frame(width: 368)
    .background(Color(nsColor: .windowBackgroundColor))
    .overlay(alignment: .top) { NoticeView(notice: store.notice).padding(.top, 58) }
  }

  private func presentLibrary(captureID: String? = nil) {
    if let captureID { store.selectedCaptureID = captureID }
    openWindow(id: "library")
    DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
  }
}

private struct HeaderView: View {
  @ObservedObject var store: AppStore
  let openLibrary: () -> Void
  @Environment(\.openSettings) private var openSettings
  var body: some View {
    HStack(spacing: 10) {
      Image(nsImage: NSApplication.shared.applicationIconImage)
        .resizable().frame(width: 32, height: 32)
      Text("JesSee").font(.system(size: 15, weight: .semibold))
      Spacer()
      if store.isConfigured {
        Button(action: openLibrary) { Image(systemName: "books.vertical") }.help("Open Library")
        Button(action: presentSettings) { Image(systemName: "gearshape") }.help("Settings")
        Menu {
          Button("Check for Updates…") { SoftwareUpdateController.shared.checkForUpdates() }
          Button("Quit JesSee") { NSApp.terminate(nil) }
        } label: { Image(systemName: "ellipsis") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More options")
      }
    }
    .buttonStyle(.borderless).padding(.horizontal, 15).padding(.vertical, 10)
  }

  private func presentSettings() {
    openSettings()
    NSApp.activate(ignoringOtherApps: true)
  }
}

private struct HomeView: View {
  @ObservedObject var store: AppStore
  @ObservedObject private var recorder: RecordingCoordinator
  let openLibrary: (String?) -> Void

  init(store: AppStore, openLibrary: @escaping (String?) -> Void) {
    self.store = store
    self.recorder = store.recorder
    self.openLibrary = openLibrary
  }

  var body: some View {
    VStack(spacing: 16) {
      switch recorder.state {
      case .recording, .stopping:
        RecordingControls(recorder: recorder)
      case .choosingRecording:
        StatusCard(
          icon: "rectangle.dashed.badge.record", title: "Choose what to share",
          detail: "Pick one window, app, or display in the system panel.",
          actionTitle: "Retry", action: recorder.retryRecording,
          secondaryActionTitle: "Cancel", secondaryAction: recorder.cancelRecordingSetup)
      case .startingRecording:
        StatusCard(
          icon: "record.circle", title: "Starting recording…",
          detail: "Waiting for macOS to start capture. Allow microphone access if prompted.",
          actionTitle: "Retry", action: recorder.retryRecording,
          secondaryActionTitle: "Cancel", secondaryAction: recorder.cancelRecordingSetup)
      case .choosingScreenshot:
        StatusCard(
          icon: "camera.viewfinder", title: "Select an area",
          detail: "Drag over any part of the screen, or press Space to capture a window.")
      case .failed(let message):
        if recorder.canRetryRecording {
          RecordingMicrophonePicker(recorder: recorder)
          StatusCard(
            icon: "exclamationmark.triangle", title: "JesSee could not finish", detail: message,
            actionTitle: "Retry", action: recorder.retryRecording,
            secondaryActionTitle: "Cancel", secondaryAction: recorder.cancelRecordingSetup)
        } else {
          StatusCard(
            icon: "exclamationmark.triangle", title: "JesSee could not finish", detail: message,
            actionTitle: "Back", action: recorder.dismissError)
        }
      case .idle:
        StartCard(store: store)
      }

      Divider()
      RecentCapturesView(store: store, openLibrary: openLibrary)
    }
  }
}

private struct StartCard: View {
  @Environment(\.colorScheme) private var colorScheme
  private var secondaryFill: Color {
    colorScheme == .dark ? Color(white: 0.21) : Color(nsColor: .controlBackgroundColor)
  }

  @ObservedObject var store: AppStore

  var body: some View {
    VStack(spacing: 10) {
      captureButton("Start recording", icon: "record.circle", shortcut: "⌥⇧S", primary: true,
        action: store.startRecording)
        .help("Choose a window, app, or display to record")
      captureButton(store.isSavingScreenshot ? "Saving…" : "Screenshot", icon: "camera.viewfinder",
        shortcut: "⌥⇧C", primary: false, action: store.captureScreenshotLink)
        .disabled(store.isSavingScreenshot)
        .help(store.isSignedIntoPolyform ? "Capture and copy a public screenshot URL" : "Capture to the Library")
      HStack(spacing: 8) {
        Image(systemName: "mic")
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
        RecordingMicrophonePicker(recorder: store.recorder)
          .pickerStyle(.menu)
          .controlSize(.small)
          .buttonStyle(.borderless)
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
    }
  }


  private func captureButton(
    _ title: String, icon: String, shortcut: String, primary: Bool, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 9) {
        Image(systemName: icon).font(.system(size: primary ? 17 : 15))
        Text(title).font(.system(size: primary ? 14 : 12, weight: .semibold))
        Spacer()
        Text(shortcut).font(.system(size: 11, weight: .medium)).tracking(1)
          .padding(.horizontal, 7).padding(.vertical, 3)
          .background((primary ? Color.black : Color.primary).opacity(primary ? 0.16 : 0.08),
            in: RoundedRectangle(cornerRadius: 5))
      }
      .padding(.horizontal, 14).frame(height: primary ? 46 : 34)
      .foregroundStyle(primary ? Color.white : Color.primary)
      .background(primary ? accent : secondaryFill,
        in: RoundedRectangle(cornerRadius: 11))
      .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.primary.opacity(0.08)))
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}

private struct RecordingControls: View {
  @ObservedObject var recorder: RecordingCoordinator
  @ObservedObject private var audio: RecordingAudioModel

  init(recorder: RecordingCoordinator) {
    self.recorder = recorder
    self.audio = recorder.audio
  }

  var body: some View {
    VStack(spacing: 14) {
      HStack {
        Circle().fill(.red).frame(width: 10, height: 10)
        Text("Recording").font(.headline)
        MicrophoneMeter(level: audio.level)
        Spacer()
        RecordingElapsedTime(startedAt: recorder.startedAt ?? .now)
          .font(.title3.weight(.semibold))
      }
      RecordingMicrophonePicker(recorder: recorder)
      if let warning = audio.warning {
        Label(warning, systemImage: "mic.slash.fill")
          .font(.caption).foregroundStyle(.orange)
      }
      HStack(spacing: 10) {
        Button(action: recorder.redo) { Label("Redo", systemImage: "arrow.counterclockwise") }
          .buttonStyle(.bordered).disabled(recorder.state == .stopping)
          .keyboardShortcut("r", modifiers: .command)
        Button(action: recorder.stop) {
          Label("Stop & process", systemImage: "stop.fill").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).tint(.red).disabled(recorder.state == .stopping)
        .keyboardShortcut("s", modifiers: [.option, .shift])
        .help("Stop and process (⌥⇧S)")
      }
      Text("Floating controls: ⌥D draw · ⌥H highlight · ⌥Z undo · ⌥C clear · ⌥⇧S stop")
        .font(.caption2).foregroundStyle(.secondary)
    }
    .padding(16)
    .background(.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
  }

}

private struct RecentCapturesView: View {
  @ObservedObject var store: AppStore
  let openLibrary: (String?) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Recent").font(.subheadline.weight(.semibold))
        Spacer()
        if !store.captures.isEmpty {
          Button("View Library") { openLibrary(nil) }.buttonStyle(.link)
        }
      }
      if store.recentCaptures.isEmpty {
        Text("Recordings, screenshots and uploads will appear here.")
          .font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
      } else {
        ForEach(store.recentCaptures) { record in
          CaptureRow(record: record, store: store) { openLibrary(record.id) }
        }
      }
    }
  }
}

private struct CaptureRow: View {
  let record: CaptureRecord
  @ObservedObject var store: AppStore
  let openEditor: () -> Void
  @State private var hovered = false
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 2) {
      Button(action: openEditor) { LibraryItem(record: record, store: store, inMenu: true) }
        .buttonStyle(.plain)
      HStack(spacing: 0) {
        if hovered || focused {
          if record.singleUseURL != nil {
            action("link", "Copy one-time link") { store.copyUploadLink(record) }
          } else if record.source == .screenshot, record.publicImageURL != nil {
            action("link", "Copy saved screenshot link") {
              Task { if await store.copyPublicImageURL(recordID: record.id) == nil { openEditor() } }
            }
          } else if record.pdfFilename != nil {
            action("doc.richtext", "Open PDF") { store.openPDF(record) }
          }
          action("folder", "Show in Finder") { store.reveal(record) }
        }
        Menu {
          ItemActions(record: record, store: store)
        } label: {
          Image(systemName: "ellipsis").frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("More actions")
      }
      .padding(3)
      .background(hovered || focused ? Color(nsColor: .controlBackgroundColor) : .clear,
        in: RoundedRectangle(cornerRadius: 9))
      .padding(.trailing, 5)
    }
    .focused($focused)
    .background(accent.opacity(hovered || focused ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 11))
    .jesseeHoverHelp(record.title) { label in
      withAnimation(.easeOut(duration: 0.14)) { hovered = label != nil }
    }
  }

  private func action(_ icon: String, _ title: String, perform: @escaping () -> Void) -> some View {
    Button(action: perform) {
      Image(systemName: icon).frame(width: 27, height: 26).contentShape(Rectangle())
    }.buttonStyle(.borderless).help(title).accessibilityLabel(title)
  }
}

private extension CaptureRecord {
  var isUploadedPDF: Bool {
    source == .uploadedFile && (mediaFilename as NSString).pathExtension.lowercased() == "pdf"
  }

  var itemKind: (label: String, icon: String, tint: Color) {
    switch source {
    case .uploadedFile:
      isUploadedPDF ? ("Uploaded PDF", "doc.richtext.fill", .red) : ("File upload", "arrow.up.doc.fill", .teal)
    case .screenshot: ("Screenshot", "camera.viewfinder", .blue)
    case .recording, .importedVideo:
      pdfFilename == nil ? (stage == .ready ? "Story" : source.label, "film", accent) : ("Story PDF", "doc.text.image", accent)
    }
  }
}

private struct ItemActions: View {
  let record: CaptureRecord
  @ObservedObject var store: AppStore

  var body: some View {
    if record.singleUseURL != nil {
      Button("Copy one-time link") { store.copyUploadLink(record) }
    }
    if record.pdfFilename != nil { Button("Open PDF") { store.openPDF(record) } }
    Button("Show in Finder") { store.reveal(record) }
  }
}

private struct LibraryItem: View {
  let record: CaptureRecord
  @ObservedObject var store: AppStore
  var inMenu = false
  @State private var hovered = false

  var body: some View {
    let kind = record.itemKind
    HStack(spacing: 10) {
      Image(systemName: kind.icon)
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(kind.tint)
        .frame(width: 34, height: 36)
        .background(kind.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
      VStack(alignment: .leading, spacing: 4) {
        Text(record.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
          .truncationMode(.middle)
        HStack(spacing: 5) {
          Text(kind.label)
          Text("·")
          if record.stage == .ready {
            Text(record.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
          } else {
            Text(record.stage.label).foregroundStyle(record.stage == .failed ? Color.red : .secondary)
          }
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      if record.stage.isProcessing { ProgressView().controlSize(.small) }
    }
    .padding(6)
    .background(Color.primary.opacity(hovered && !inMenu ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 10))
    .contentShape(Rectangle())
    .jesseeHoverHelp(record.title + " · " + kind.label) { value in
      withAnimation(.easeOut(duration: 0.14)) { hovered = value != nil }
    }
    .contextMenu { ItemActions(record: record, store: store) }
  }
}

private struct UploadDetail: View {
  let record: CaptureRecord
  @ObservedObject var store: AppStore

  var body: some View {
    let kind = record.itemKind
    VStack(spacing: 16) {
      Image(systemName: kind.icon).font(.system(size: 42)).foregroundStyle(kind.tint)
        .frame(width: 84, height: 84)
        .background(kind.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 20))
      VStack(spacing: 6) {
        Text(record.title).font(.title2.bold()).textSelection(.enabled)
        Text(kind.label + " · " + record.createdAt.formatted()).foregroundStyle(.secondary)
      }
      HStack {
        Button("Copy one-time link") { store.copyUploadLink(record) }
          .buttonStyle(.borderedProminent).disabled(record.singleUseURL == nil)
        Button("Show in Finder") { store.reveal(record) }
      }.controlSize(.large)
      Text("This link works for one download. Copying it again won’t renew it.")
        .foregroundStyle(.secondary).font(.callout)
      if let file = store.workspaceForEditorAction(recordID: record.id)?.mediaURL(for: record) {
        Button("Create a new link") { store.handleFile(file, uploadOnly: true) }
          .buttonStyle(.link).disabled(store.isUploadingFile)
          .help("Upload the saved copy again and copy a new one-time link")
      }
    }
    .multilineTextAlignment(.center).padding(36)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct SetupView: View {
  @ObservedObject var store: AppStore
  var onFinished: (() -> Void)? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Set up JesSee").font(.title2.weight(.bold))
        Text("Four quick steps, then JesSee lives in your menu bar.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      SetupProgress(step: store.setupStep)
      Group {
        switch store.setupStep {
        case 0: ProviderChoiceStep(store: store)
        case 1:
          if store.configuration.aiProviderMode == .polyformCovered {
            PolyformCoveredStep(store: store)
          } else {
            APIKeyStep(store: store)
          }
        case 2: FolderStep(store: store)
        case 3: MicrophoneStep(store: store)
        default: SetupCompleteStep(store: store, onFinished: onFinished)
        }
      }
      .padding(16).background(
        Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
    }
  }
}

private struct SetupProgress: View {
  let step: Int
  private let labels = ["Plan", "Connect", "Folder", "Mic"]
  var body: some View {
    HStack(spacing: 5) {
      ForEach(labels.indices, id: \.self) { index in
        VStack(spacing: 5) {
          Capsule().fill(index <= step ? accent : .gray.opacity(0.2)).frame(height: 4)
          Text(labels[index]).font(.caption2).foregroundStyle(index == step ? .primary : .secondary)
        }
      }
    }
  }
}

private struct ProviderChoiceStep: View {
  @ObservedObject var store: AppStore

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Choose how AI is covered", systemImage: "sparkles").font(.headline)
      Text(
        store.isPolyformCoveredAvailable
          ? "Both options create the same editable story and PDF."
          : "Choose Bring Your Own Key now. Polyform Covered will be selectable when available."
      )
        .font(.caption).foregroundStyle(.secondary)
      AIProviderModeSelector(
        selection: store.configuration.aiProviderMode,
        isPolyformCoveredAvailable: store.isPolyformCoveredAvailable,
        onSelect: store.selectProvider)
    }
  }
}

private struct AIProviderModeSelector: View {
  let selection: AIProviderMode?
  let isPolyformCoveredAvailable: Bool
  let onSelect: (AIProviderMode) -> Void

  var body: some View {
    VStack(spacing: 8) {
      providerButton(
        title: "Polyform Covered",
        detail: isPolyformCoveredAvailable
          ? "Sign in by email. Polyform covers transcription and AI costs."
          : "Temporarily unavailable in this version.",
        icon: "heart.fill", mode: .polyformCovered,
        isAvailable: isPolyformCoveredAvailable)
      providerButton(
        title: "Bring Your Own Key",
        detail: "Use your own OpenAI API key, saved securely in this Mac's Keychain.",
        icon: "key.fill", mode: .bringYourOwnKey, isAvailable: true)
    }
  }

  private func providerButton(
    title: String, detail: String, icon: String, mode: AIProviderMode, isAvailable: Bool
  ) -> some View {
    let isSelected = selection == mode
    return Button {
      onSelect(mode)
    } label: {
      HStack(alignment: .top, spacing: 11) {
        Image(systemName: icon).foregroundStyle(mode == .polyformCovered ? signal : accent)
          .frame(width: 24)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.subheadline.weight(.semibold))
          Text(detail).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isSelected ? accent : Color.secondary.opacity(0.45))
      }
      .padding(12).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(
      (isSelected ? accent.opacity(0.1) : accent.opacity(0.035)),
      in: RoundedRectangle(cornerRadius: 11))
    .overlay(
      RoundedRectangle(cornerRadius: 11)
        .stroke(isSelected ? accent.opacity(0.5) : accent.opacity(0.14)))
    .disabled(!isAvailable)
    .opacity(isAvailable ? 1 : 0.62)
    .accessibilityLabel(title)
    .accessibilityValue(isSelected ? "Selected" : isAvailable ? "Available" : "Unavailable")
  }
}

private struct PolyformCoveredStep: View {
  @ObservedObject var store: AppStore

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      Label("Polyform Covered", systemImage: "heart.fill").font(.headline).foregroundStyle(signal)
      Text("Polyform.AI is the company that built JesSee. We cover the AI cost.")
        .font(.caption).foregroundStyle(.secondary)
      Text("If JesSee helps you, we'd love either:").font(.caption.weight(.semibold))
      Text(
        "• Connect ahmed@polyform.ai with a Series A company hiring a data team or hitting the limits of AI for data.\n• Donate via Venmo @Ahmed-Elsamadisi to cover your own use or sponsor someone else's."
      )
      .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Link("Email Ahmed", destination: URL(string: "mailto:ahmed@polyform.ai")!)
        Link(
          "Open Venmo", destination: URL(string: "https://account.venmo.com/u/Ahmed-Elsamadisi")!)
      }.font(.caption)

      PolyformAuthenticationControls(store: store)
      if case .signedIn = store.authenticationState {
        Button("Continue") { store.setupStep = 2 }
          .buttonStyle(.borderedProminent).tint(accent)
      }
      Button("Choose a different option") { store.setupStep = 0 }.buttonStyle(.link)
    }
  }
}

private struct PolyformAuthenticationControls: View {
  @ObservedObject var store: AppStore
  var allowsSignOut = false
  @State private var email = ""

  var body: some View {
    Group {
      switch store.authenticationState {
      case .signedIn(let connectedEmail):
        HStack {
          Label("Signed in as \(connectedEmail)", systemImage: "checkmark.circle.fill")
            .font(.caption).foregroundStyle(.green)
          if allowsSignOut {
            Spacer()
            Button("Sign out") { store.signOut() }
          }
        }
      case .requesting:
        ProgressView("Sending your approval email…").controlSize(.small)
      case .waitingForApproval(let pendingEmail):
        HStack {
          ProgressView().controlSize(.small)
          Text("Approve the link sent to \(pendingEmail)").font(.caption)
          Spacer()
          Button("Cancel") { store.cancelSignIn() }
        }
      case .signedOut:
        Text("Your email").font(.caption.weight(.semibold))
        TextField("you@company.com", text: $email).textFieldStyle(.roundedBorder)
          .textContentType(.emailAddress)
        Text(
          "We use this to send your secure sign-in link. If product analytics is enabled, JesSee identifies the signed-in account with an opaque ID—not your email."
        )
        .font(.caption2).foregroundStyle(.secondary)
        Button("Email me a sign-in link") { store.beginSignIn(email) }
          .buttonStyle(.borderedProminent).tint(accent).disabled(email.isEmpty)
      }
    }
    .onAppear { email = store.configuration.email }
  }
}

private struct APIKeyStep: View {
  @ObservedObject var store: AppStore
  @State private var key = ""
  @State private var errorMessage: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      Label("Connect OpenAI", systemImage: "sparkles").font(.headline)
      Text(
        "Your key stays in this Mac's Keychain. Narration and selected screenshots are sent directly to OpenAI for transcription and story creation."
      ).font(.caption).foregroundStyle(.secondary)
      if store.hasAPIKey {
        Label("An OpenAI key is already saved", systemImage: "checkmark.circle.fill")
          .font(.caption).foregroundStyle(.green)
        Button("Use saved key") { store.setupStep = 2 }
          .buttonStyle(.borderedProminent).tint(accent)
        Divider()
        Text("Or replace it:").font(.caption.weight(.semibold))
      }
      SecureField("sk-…", text: $key).textFieldStyle(.roundedBorder)
      Button(store.isTestingAPIKey ? "Checking…" : "Save and test") {
        Task {
          errorMessage = nil
          if await store.saveAPIKey(key) {
            key = ""
          } else if case .error(let message) = store.notice {
            errorMessage = message
          }
        }
      }
      .buttonStyle(.borderedProminent).tint(accent).disabled(key.isEmpty || store.isTestingAPIKey)
      if let errorMessage {
        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
          .font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      Button("Choose a different option") { store.setupStep = 0 }.buttonStyle(.link)
    }
  }
}

private struct FolderStep: View {
  @ObservedObject var store: AppStore
  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      Label("Choose your library", systemImage: "folder").font(.headline)
      Text(
        "Every recording, transcript, screenshot, and finished story stays in a folder you control."
      ).font(.caption).foregroundStyle(.secondary)
      if !store.configuration.outputFolderPath.isEmpty {
        Text(store.configuration.outputFolderPath).font(.caption).lineLimit(2).padding(8)
          .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
      }
      Button(store.configuration.outputFolderPath.isEmpty ? "Choose folder" : "Continue") {
        if !store.configuration.outputFolderPath.isEmpty || store.chooseOutputFolder() {
          store.setupStep = 3
        }
      }.buttonStyle(.borderedProminent).tint(accent)
      if !store.configuration.outputFolderPath.isEmpty {
        Button("Choose a different folder") { _ = store.chooseOutputFolder() }.buttonStyle(.link)
      }
    }
  }
}

private struct MicrophoneStep: View {
  @ObservedObject var store: AppStore
  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      Label("Enable your microphone", systemImage: "mic").font(.headline)
      Text("JesSee needs your narration to understand the screenshots and build the story.").font(
        .caption
      ).foregroundStyle(.secondary)
      Button(store.microphoneAllowed ? "Continue" : "Enable microphone") {
        Task {
          if store.microphoneAllowed {
            store.setupStep = 4
          } else if await store.requestMicrophone() {
            store.setupStep = 4
          } else {
            store.openMicrophoneSettings()
          }
        }
      }.buttonStyle(.borderedProminent).tint(accent)
    }
  }
}

private struct SetupCompleteStep: View {
  @ObservedObject var store: AppStore
  var onFinished: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 34, weight: .semibold))
          .foregroundStyle(.green)
        Text("Congrats, you're all ready to use JesSee.")
          .font(.title3.weight(.bold))
      }
      Text(
        "JesSee opens your Library when it launches. Closing the Library does not quit the app—JesSee keeps running in your Mac's menu bar."
      )
      .font(.subheadline).foregroundStyle(.secondary)

      MenuBarLocationGuide()

      Label(
        "Product analytics are on by default. JesSee never sends your media, narration, story text, email, or filenames. Polyform sign-in uses an opaque account ID, and you can opt out in Settings.",
        systemImage: "chart.bar.xaxis"
      )
      .font(.caption)
      .foregroundStyle(.secondary)

      Button("Start using JesSee") {
        store.finishSetup()
        onFinished?()
      }
      .buttonStyle(.borderedProminent).tint(accent).controlSize(.large)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct MenuBarLocationGuide: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        Image(systemName: "apple.logo")
          .foregroundStyle(.secondary)
        Text("Mac menu bar")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
        Spacer()
        Image(systemName: "wifi")
        Image(systemName: "battery.100percent")
        ZStack {
          RoundedRectangle(cornerRadius: 7)
            .fill(accent.opacity(0.14))
          Image(systemName: "viewfinder.circle.fill")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(accent)
        }
        .frame(width: 30, height: 26)
        .overlay(
          RoundedRectangle(cornerRadius: 7)
            .stroke(accent.opacity(0.5), lineWidth: 1))
      }
      .font(.system(size: 12, weight: .medium))

      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "arrow.up.right")
          .foregroundStyle(accent)
        VStack(alignment: .leading, spacing: 3) {
          Text("Look for this icon at the top-right of your screen.")
            .font(.caption.weight(.semibold))
          Text(
            "Click it anytime to record, capture a screenshot, import a video, or reopen your Library. Start or stop a recording with ⌥⇧S."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .padding(12)
    .background(accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(accent.opacity(0.2), lineWidth: 1))
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      "JesSee stays in the Mac menu bar. Look for the viewfinder icon at the top-right of the screen."
    )
  }
}

private struct StatusCard: View {
  let icon: String
  let title: String
  let detail: String
  var actionTitle: String = "Dismiss"
  var action: (() -> Void)? = nil
  var secondaryActionTitle: String = "Cancel"
  var secondaryAction: (() -> Void)? = nil
  var body: some View {
    VStack(spacing: 9) {
      Image(systemName: icon).font(.system(size: 28)).foregroundStyle(accent)
      Text(title).font(.headline)
      Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
      HStack {
        if let action { Button(actionTitle, action: action).buttonStyle(.bordered) }
        if let secondaryAction {
          Button(secondaryActionTitle, action: secondaryAction).buttonStyle(.bordered)
        }
      }
    }.frame(maxWidth: .infinity).padding(20).background(
      accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
  }
}

private struct NoticeView: View {
  let notice: AppStore.Notice?
  var body: some View {
    if notice != nil {
      HStack(spacing: 8) {
        Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
        Text(message).font(.caption.weight(.medium)).lineLimit(2)
      }
      .foregroundStyle(isError ? .red : .green)
      .padding(.horizontal, 12).padding(.vertical, 9)
      .background(.regularMaterial, in: Capsule()).shadow(radius: 8, y: 3).transition(
        .move(edge: .top).combined(with: .opacity))
    }
  }
  private var isError: Bool {
    if case .error = notice { return true }
    return false
  }
  private var message: String {
    switch notice {
    case .success(let value), .error(let value): value
    case nil: ""
    }
  }
}

struct LibraryView: View {
  @ObservedObject var store: AppStore

  var body: some View {
    NavigationSplitView {
      List(store.captures, selection: $store.selectedCaptureID) { record in
        LibraryItem(record: record, store: store).tag(record.id)
      }
      .navigationSplitViewColumnWidth(min: 225, ideal: 275, max: 360)
      .navigationTitle("Library")
      .toolbar {
        Button(action: store.importFile) {
          Label(store.isUploadingFile ? "Uploading file…" : "Import file", systemImage: "plus")
        }
        .help("Import a video or create a one-time download link for another file")
        .disabled(store.isUploadingFile)
      }
    } detail: {
      if let id = store.selectedCaptureID,
        let record = store.captures.first(where: { $0.id == id })
      {
        if record.source == .uploadedFile {
          UploadDetail(record: record, store: store)
        } else {
          CaptureDetailView(store: store, record: record)
        }
      } else {
        ContentUnavailableView(
          "Choose a Library item", systemImage: "books.vertical",
          description: Text("Open a story, screenshot or uploaded file."))
      }
    }
    .frame(minWidth: 900, minHeight: 620)
    .overlay(alignment: .top) { NoticeView(notice: store.notice).padding(.top, 16) }
    .onAppear(perform: selectDefaultCapture)
    .onChange(of: store.captures.map(\.id)) { _, _ in selectDefaultCapture() }
  }

  private func selectDefaultCapture() {
    if let selectedCaptureID = store.selectedCaptureID,
      store.captures.contains(where: { $0.id == selectedCaptureID })
    {
      return
    }
    store.selectedCaptureID = store.captures.first?.id
  }
}

private struct CaptureDetailView: View {
  private struct EditorTaskID: Hashable {
    let workspaceID: ObjectIdentifier?
    let recordID: String
    let stage: String
  }

  private struct StorySavingsVersion: Hashable {
    let recordID: String
    let storyFilename: String?
    let duration: Double?
  }

  private struct SavingsTaskID: Hashable {
    let editorTaskID: EditorTaskID
    let editorID: UUID?
    let otherStoryVersions: [StorySavingsVersion]
  }

  private struct LoadedStory {
    let recordID: String
    let editorID: UUID
    var document: StoryDocument
    let workspace: CaptureWorkspace
  }

  @ObservedObject var store: AppStore
  let record: CaptureRecord
  @Environment(\.openSettings) private var openSettings
  @State private var loadedStory: LoadedStory?
  @State private var totalEstimatedCostSaved = 0.0

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .center) {
        VStack(alignment: .leading, spacing: 4) {
          Text(record.title).font(.title2.weight(.bold)).lineLimit(1)
          Label(record.stage == .ready ? record.itemKind.label : record.stage.label, systemImage: record.stage == .ready ? record.itemKind.icon : stageIcon).foregroundStyle(stageColor).font(
            .caption)
        }
        Spacer()
        EditorActionToolbar(store: store, record: record)
      }
      .padding(.horizontal, 22).padding(.vertical, 14)
      Divider()

      if let error = record.error {
        Text(error).foregroundStyle(.red).padding(12).frame(
          maxWidth: .infinity, alignment: .leading
        )
        .background(.red.opacity(0.08))
      }

      if let loadedStory, loadedStory.recordID == record.id {
        let directory = loadedStory.workspace.directoryURL(for: record)
        StoryWebEditor(
          story: loadedStory.document, record: record, directoryURL: directory,
          totalEstimatedCostSaved: totalEstimatedCostSaved,
          reviewTranscript: { story in
            try await store.reviewTranscript(story, record: record, workspace: loadedStory.workspace)
          },
          reviseSection: { step in
            try await store.reviseSection(step, record: record, workspace: loadedStory.workspace)
          }
        ) {
          updatedStory, action, completion in
          let actionWorkspace = loadedStory.workspace
          Task {
            let saved = await store.saveStory(
              updatedStory, for: record, in: actionWorkspace, isAutosave: action == "save")
            if saved {
              if self.loadedStory?.recordID == record.id,
                self.loadedStory?.editorID == loadedStory.editorID,
                self.loadedStory?.workspace === actionWorkspace
              {
                if record.source != .screenshot, let currentStory = self.loadedStory?.document {
                  let previousSavings = StoryEfficiencyMetrics.estimate(
                    story: currentStory, duration: record.duration
                  ).estimatedCostSaved
                  let updatedSavings = StoryEfficiencyMetrics.estimate(
                    story: updatedStory, duration: record.duration
                  ).estimatedCostSaved
                  self.totalEstimatedCostSaved += updatedSavings - previousSavings
                }
                self.loadedStory = LoadedStory(
                  recordID: record.id, editorID: loadedStory.editorID,
                  document: updatedStory, workspace: actionWorkspace)
              }
              if action == "saveAndOpenPDF" {
                store.openPDF(recordID: record.id)
                completion(true, "PDF updated and opened", nil)
              } else if action == "saveAndCopyImage" {
                let copied = await store.copyPrimaryImage(recordID: record.id)
                completion(
                  copied, copied ? "Image copied" : "JesSee could not copy the image", nil)
              } else if action == "saveAndCopyPDF" {
                let copied = store.copyPDF(recordID: record.id)
                completion(copied, copied ? "PDF copied" : "JesSee could not copy the PDF", nil)
              } else if action == "saveAndCopyPublicImageURL" {
                if let publicURL = await store.copyPublicImageURL(
                  recordID: record.id, in: actionWorkspace)
                {
                  completion(true, "Copied", publicURL)
                } else {
                  completion(false, "JesSee could not find the screenshot URL.", nil)
                }
              } else if action == "saveAndCopyPublicPDFURL" {
                if let publicURL = await store.copyPublicPDFURL(
                  recordID: record.id, in: actionWorkspace)
                {
                  completion(true, "Copied", publicURL)
                } else {
                  completion(false, "JesSee could not find the public PDF link.", nil)
                }
              } else if action == "saveAndPublishImage" || action == "saveAndPublishPDF" {
                guard store.isPublicLinkPublishingAvailable else {
                  completion(false, "Public links are unavailable in this build.", nil)
                  return
                }
                guard store.isSignedIntoPolyform else {
                  completion(false, "Sign in with Polyform in Settings to generate a link.", nil)
                  presentSettings()
                  return
                }
                let publicURL = action == "saveAndPublishImage"
                  ? await store.publishPrimaryImage(recordID: record.id, in: actionWorkspace)
                  : await store.publishPDF(recordID: record.id, in: actionWorkspace)
                if let publicURL {
                  completion(true, "Copied", publicURL)
                } else {
                  completion(false, "JesSee could not generate the public link.", nil)
                }
              } else {
                completion(true, "Saved", nil)
              }
            } else {
              completion(false, "JesSee could not save these changes.", nil)
            }
          }
        }
        .id(loadedStory.editorID)
      } else if record.stage.isProcessing {
        VStack(spacing: 14) {
          if let phase = ActivityPhase(record) {
            Text(phase.label).font(.headline)
            ActivityProgress(phase: phase).id(phase).frame(width: 256)
            Text("You can keep working while JesSee finishes.").foregroundStyle(.secondary)
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ContentUnavailableView(
          "Story not ready", systemImage: "doc.badge.clock",
          description: Text(
            "JesSee retries temporary failures automatically. Check the message above for anything that needs your attention."))
      }
    }
    .task(id: editorTaskID) {
      loadedStory = nil
      totalEstimatedCostSaved = 0
      guard let sourceWorkspace = store.workspaceForEditorAction(recordID: record.id) else { return }
      guard let loadedDocument = await store.loadStory(for: record, in: sourceWorkspace) else {
        return
      }
      guard !Task.isCancelled else { return }
      let editorID = UUID()
      loadedStory = LoadedStory(
        recordID: record.id, editorID: editorID, document: loadedDocument,
        workspace: sourceWorkspace)
      if record.source != .screenshot {
        totalEstimatedCostSaved = StoryEfficiencyMetrics.estimate(
          story: loadedDocument, duration: record.duration
        ).estimatedCostSaved
      }
    }
    .task(id: savingsTaskID) {
      guard let sourceWorkspace = store.workspaceForEditorAction(recordID: record.id) else { return }
      let editorID = loadedStory?.editorID
      let otherSavings = await store.totalEstimatedCostSaved(
        excludingRecordID: record.id, in: sourceWorkspace)
      guard !Task.isCancelled, self.loadedStory?.recordID == record.id,
        self.loadedStory?.editorID == editorID,
        self.loadedStory?.workspace === sourceWorkspace,
        let currentStory = self.loadedStory?.document
      else { return }
      let currentSavings = record.source == .screenshot
        ? 0
        : StoryEfficiencyMetrics.estimate(
          story: currentStory, duration: record.duration
        ).estimatedCostSaved
      totalEstimatedCostSaved = otherSavings + currentSavings
    }
  }

  private var editorTaskID: EditorTaskID {
    EditorTaskID(
      workspaceID: store.workspaceForEditorAction(recordID: record.id).map(ObjectIdentifier.init),
      recordID: record.id,
      stage: record.stage.rawValue)
  }

  private var savingsTaskID: SavingsTaskID {
    SavingsTaskID(
      editorTaskID: editorTaskID,
      editorID: loadedStory?.editorID,
      otherStoryVersions: store.captures
        .filter { $0.id != record.id && $0.source.isVideo }
        .map {
          StorySavingsVersion(
            recordID: $0.id, storyFilename: $0.storyFilename, duration: $0.duration)
        }
        .sorted { $0.recordID < $1.recordID })
  }

  private var stageIcon: String {
    record.stage == .ready
      ? "checkmark.circle.fill"
      : record.stage == .failed ? "exclamationmark.triangle.fill" : "clock.fill"
  }
  private var stageColor: Color {
    record.stage == .ready ? record.itemKind.tint : record.stage == .failed ? .red : accent
  }

  private func presentSettings() {
    openSettings()
    NSApp.activate(ignoringOtherApps: true)
  }
}

private struct EditorActionToolbar: View {
  @ObservedObject var store: AppStore
  let record: CaptureRecord

  var body: some View {
    HStack(spacing: 4) {
      if record.pdfFilename != nil {
        EditorIconButton(title: "Open PDF", systemImage: "doc.richtext") {
          store.openPDF(record)
        }
      }
      EditorIconButton(title: "Show in Finder", systemImage: "folder") {
        store.reveal(record)
      }
    }
  }
}

private struct EditorIconButton: View {
  let title: String
  let systemImage: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
      .frame(width: 28, height: 28)
      .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .help(title)
    .accessibilityLabel(title)
  }
}

struct WelcomeView: View {
  @ObservedObject var store: AppStore
  @Environment(\.dismissWindow) private var dismissWindow
  var body: some View {
    SetupView(store: store) { dismissWindow(id: "welcome") }
      .padding(30).frame(width: 520, height: 600)
      .overlay(alignment: .top) { NoticeView(notice: store.notice).padding(.top, 16) }
  }
}

private enum PreferencePage: String, CaseIterable, Identifiable {
  case general = "General", sharing = "Sharing", recording = "Recording", shortcuts = "Shortcuts"
  case ai = "AI processing", privacy = "Privacy", updates = "Updates"
  var id: Self { self }
  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .sharing: "square.and.arrow.up"
    case .recording: "record.circle"
    case .shortcuts: "keyboard"
    case .ai: "sparkles"
    case .privacy: "lock"
    case .updates: "arrow.triangle.2.circlepath"
    }
  }
}

struct SettingsView: View {
  @ObservedObject var store: AppStore
  @State private var page: PreferencePage = .general
  @State private var finderEnabled = false
  @State private var key = ""
  @State private var apiSaved = false
  @State private var apiError: String?
  @AppStorage("saveUploads") private var saveUploads = true
  @AppStorage("notifyLinkCopied") private var notifyLinkCopied = true
  @AppStorage("uploadSound") private var uploadSound = false
  @AppStorage("disablePageLinks") private var disablePageLinks = false
  @AppStorage("jesseeAppearance") private var appearance = "System"

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable().frame(width: 29, height: 29)
          Text("JesSee").font(.headline)
        }.padding(.bottom, 14)
        ForEach(PreferencePage.allCases) { item in
          Button {
            page = item
          } label: {
            HStack(spacing: 9) {
              Image(systemName: item.symbol).frame(width: 18)
              Text(item.rawValue)
              Spacer()
            }
            .padding(9).contentShape(Rectangle())
            .foregroundStyle(item == page ? Color.white : .primary)
            .background(item == page ? accent : .clear, in: RoundedRectangle(cornerRadius: 8))
          }.buttonStyle(.plain)
        }
        Spacer()
      }.padding(14).frame(width: 181).background(.regularMaterial)
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        Text(page.rawValue).font(.title2.bold()).padding(.leading, 21).padding(.top, 19)
        Form {
          switch page {
          case .general: general
          case .sharing: sharing
          case .recording: recording
          case .shortcuts: shortcuts
          case .ai: ai
          case .privacy: privacy
          case .updates: updates
          }
        }.formStyle(.grouped).toggleStyle(.switch).tint(accent)
      }
    }
    .frame(width: 720, height: 550)
    .onAppear { finderEnabled = FIFinderSyncController.isExtensionEnabled }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      finderEnabled = FIFinderSyncController.isExtensionEnabled
    }
  }

  @ViewBuilder private var shortcuts: some View {
    Section("Capture") {
      LabeledContent("Start or stop recording", value: "⌥⇧S")
      LabeledContent("Screenshot", value: "⌥⇧C")
    }
    Section("During recording") {
      LabeledContent("Draw", value: "⌥D")
      LabeledContent("Highlight", value: "⌥H")
      LabeledContent("Undo", value: "⌥Z")
      LabeledContent("Clear annotations", value: "⌥C")
      LabeledContent("Redo take", value: "⌥R")
    }
  }

  @ViewBuilder private var general: some View {
      Section("App") {
        Toggle(
          "Open JesSee at login",
          isOn: Binding(
            get: { store.configuration.openAtLogin },
            set: { store.setOpenAtLogin($0) }
          )
        )
        Text(
          store.openAtLoginNeedsApproval
            ? "macOS needs your approval in System Settings → General → Login Items."
            : "JesSee starts with your Mac so the Library and menu-bar shortcuts are ready."
        ).font(.caption).foregroundStyle(.secondary)
      }
      Section("Library") {
        Text(
          store.configuration.outputFolderPath.isEmpty
            ? "No folder chosen" : store.configuration.outputFolderPath
        ).font(.caption).textSelection(.enabled)
        Button("Choose a different folder") { _ = store.chooseOutputFolder() }
      }
      Toggle("Save uploads to Library", isOn: $saveUploads)
      Picker("Appearance", selection: $appearance) {
        ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
      }
  }

  @ViewBuilder private var sharing: some View {
      if store.isPublicLinkPublishingAvailable {
        Section("Public links") {
          Text(
            "Sign in with Polyform to upload a screenshot or finished PDF, generate a public URL, and copy it for sharing. Your local story and source files stay on this Mac."
          )
          .font(.caption).foregroundStyle(.secondary)
          PolyformAuthenticationControls(store: store, allowsSignOut: true)
        }
      }
      Section("Finder") {
        LabeledContent("Upload with JesSee", value: finderEnabled ? "Enabled" : "Extension off")
        Text(finderEnabled
          ? "Right-click a file and choose Upload with JesSee to copy a one-time download link."
          : "Turn on JesSee in Extensions to see its icon in Finder. You can also use Services → Copy One-Time Link via JesSee.")
          .font(.caption).foregroundStyle(.secondary)
        Button(finderEnabled ? "Manage Finder extension…" : "Set up Finder extension…") { FIFinderSyncController.showExtensionManagementInterface() }
      }
      Section("File uploads") {
        Toggle("Show a banner when a link is copied", isOn: $notifyLinkCopied)
        Button("Preview banner") { store.showCopyBanner("Preview · Example.pdf") }
          .disabled(!notifyLinkCopied)
        Toggle("Play a sound", isOn: $uploadSound).disabled(!notifyLinkCopied)
      }
  }

  @ViewBuilder private var recording: some View {
      Section("Recording") {
        RecordingMicrophonePicker(recorder: store.recorder)
        LabeledContent("Microphone", value: store.microphoneAllowed ? "Enabled" : "Needs access")
        if !store.microphoneAllowed {
          Button("Enable microphone") {
            Task {
              if !(await store.requestMicrophone()) { store.openMicrophoneSettings() }
            }
          }
        }
        Toggle("Save page URLs with images", isOn: Binding(
          get: { !disablePageLinks }, set: { disablePageLinks = !$0 }))
        Text("Applies to new captures in supported browsers. Review page URLs before sharing your story.")
          .font(.caption).foregroundStyle(.secondary)
      }
  }

  @ViewBuilder private var ai: some View {
      Section("AI processing") {
        AIProviderModeSelector(
          selection: store.configuration.aiProviderMode,
          isPolyformCoveredAvailable: store.isPolyformCoveredAvailable,
          onSelect: store.changeProviderFromSettings)

        if store.isPolyformCoveredAvailable,
          store.configuration.aiProviderMode == .polyformCovered
        {
          Text(
            "Polyform.AI built JesSee and covers its AI costs. You can support it by introducing ahmed@polyform.ai to a Series A company hiring a data team or hitting the limits of AI for data, or by donating via Venmo @Ahmed-Elsamadisi."
          )
          .font(.caption).foregroundStyle(.secondary)
          HStack {
            Link("Email Ahmed", destination: URL(string: "mailto:ahmed@polyform.ai")!)
            Link(
              "Open Venmo",
              destination: URL(string: "https://account.venmo.com/u/Ahmed-Elsamadisi")!)
          }
        } else {
          SecureField(store.hasAPIKey ? "Replace OpenAI API key" : "OpenAI API key", text: $key)
          Button(store.isTestingAPIKey ? "Checking…" : "Save and test key") {
            Task {
              apiSaved = await store.saveAPIKey(key)
              if apiSaved {
                key = ""
                apiError = nil
              } else if case .error(let message) = store.notice {
                apiError = message
              }
            }
          }
          .disabled(key.isEmpty || store.isTestingAPIKey)
          if apiSaved || store.hasAPIKey {
            Label("Saved securely in this Mac's Keychain", systemImage: "checkmark.circle.fill")
              .font(.caption).foregroundStyle(.green)
          } else if let apiError {
            Label(apiError, systemImage: "exclamationmark.circle.fill")
              .font(.caption).foregroundStyle(.red)
          }
        }
      }
  }

  @ViewBuilder private var privacy: some View {
      Section("Privacy") {
        Toggle(
          "Share selected screenshots for story creation",
          isOn: Binding(
            get: { store.configuration.shareScreenshotsForStory },
            set: { store.setScreenshotSharing($0) }
          )
        )
        Text(
          store.configuration.shareScreenshotsForStory
            ? "Improves visual understanding. Selected evidence is sent through your chosen AI option. Original videos and the full library stay in your folder."
            : "Only narration, timestamps, and screenshot timing are used to plan the story."
        ).font(.caption).foregroundStyle(.secondary)
        Toggle(
          "Opt out of product analytics",
          isOn: Binding(
            get: { !store.configuration.shareAnonymousFeatureUsage },
            set: { store.setAnonymousFeatureUsageSharing(!$0) }
          )
        )
        Text(
          "Analytics are on by default. Turn on this opt-out to stop sharing and remove local analytics identifiers. JesSee sends completed feature names, app version, counts, and a random installation ID directly to Google Analytics. After Polyform sign-in, events also use an opaque account ID. Your email, recordings, screenshots, narration, story text, filenames, and API keys are never sent."
        ).font(.caption).foregroundStyle(.secondary)
      }
  }

  @ViewBuilder private var updates: some View {
      Section("Software Updates") {
        LabeledContent("Installed", value: SoftwareUpdateController.shared.displayVersion)
        Button("Check for Updates…") { SoftwareUpdateController.shared.checkForUpdates() }
        Text("JesSee checks for signed updates automatically and lets you install them in place.")
          .font(.caption).foregroundStyle(.secondary)
      }
  }
}
