# JesSee

### Help AI see what you see.

AI is bad at processing video. A screen recording contains the full story, but sending every frame consumes enormous context, a folder of screenshots loses the sequence, and rewriting the recording as a prompt means doing the work twice.

JesSee is a native Mac app that records how you explain work, connects the narration to the important screen states, and turns the result into an editable visual story and one continuous PDF.

Use it for:

- Product specs and bug reports for AI agents
- Tutorials, playbooks, and support guidance
- Detailed asynchronous handoffs
- Turning an existing video into structured context

## What the Mac app includes

- A guided choice between Polyform Covered and Bring Your Own Key, plus output folder and microphone access
- Menu-bar recording for any selected window, app, or display
- Mac-style screenshot capture: drag to select an area or press Space for a window; when signed in with Polyform, JesSee uploads it, copies its public URL, and opens the Library with clear Screenshot URL and PDF choices
- On macOS 15.2+, recordings started from a supported browser track page changes for the selected window, app or display. Each image can link to its page in Read mode, HTML and PDF. Check or remove the address in the image picker before sharing, especially if the URL contains private parameters.
- A live timer, microphone meter, drawing and highlighting controls
- One global `⌥⇧S` shortcut to start or stop and process a recording
- Select your microphone before recording or switch it from the floating controls; silence and disconnected inputs show a warning.
- Silent audio tracks are kept in the Library with a clear error instead of generating a guessed story.
- Use the Library toolbar to import a file. Import File turns videos into stories. Other files upload with Polyform and copy a one-time download link.
- In Settings → Sharing, use Manage Finder extension to enable the optional Finder menu icon. Right-click a single file and choose Upload with JesSee, or use Services → Upload with JesSee. This uploads the original file, including videos. Install and launch the app first. If hidden, enable the service in System Settings → Keyboard → Keyboard Shortcuts → Services.
- Successful uploads keep a local copy and the original one-time link in the Library by default. Change this in Settings → General. The floating progress banner can be dismissed without interrupting an upload or story. Settings → Sharing controls clipboard confirmations and sound. Copying a used link does not renew it. Choose Create a new link to upload the saved copy again.
- Background transcription and AI-chosen document structure with timestamp-aligned screenshots
- A local library with processing state, retry, replay, and editable history
- A Tiptap-based visual editor for headings, paragraphs, lists, callouts, image choice, and image markup
- One continuous PDF plus an HTML copy, captions, transcript, screenshots, narration, and original video in a folder you control
- Authenticated Polyform workflows for covered AI processing and public PDF links
- Signed updates through Sparkle

JesSee requires macOS 15 or newer. **Polyform Covered** lets you sign in by email while Polyform covers transcription and AI costs. **Bring Your Own Key** stores your OpenAI API key in the Mac Keychain and sends narration and selected screenshots directly to OpenAI. Recordings, generated story screenshots, generated files, and PDFs remain in the output folder you choose. When you capture a screenshot while signed in with Polyform, JesSee treats that capture as the publish action: it uploads the screenshot, copies its public URL, and keeps the URL with the Library item. PDF links remain opt-in.

Product analytics are on by default and have a clear opt-out in **Settings → Privacy**. JesSee sends completed feature names, app version, counts, and a random installation ID directly to GA4. After Polyform sign-in, events also carry an opaque ID derived from the authenticated Polyform grant so activity remains associated across app sessions. JesSee never sends media, narration, story text, filenames, email, API keys, or the underlying grant ID. See [Feature usage events](docs/FEATURE_USAGE_EVENTS.md) for the exact contract.

## Install

Download the latest signed and notarized installer from [jessee.ai](https://jessee.ai) or the [latest GitHub release](https://github.com/polyform-ai/jessee/releases/latest).

1. Open `JesSee.dmg`.
2. Drag JesSee to Applications.
3. Open JesSee from Applications and complete the four-step setup.
4. Look for the JesSee viewfinder icon at the top-right of your Mac. JesSee stays in the menu bar for recording, screenshots, imports, and updates, even when the Library window is closed.
5. JesSee opens at login by default so its menu-bar shortcuts are ready. You can turn this off in **Settings → App**.

The browser extensions have been retired. The native app records Safari, Chrome, and other Mac apps without an extension.

## Recording controls

The floating recording bar shows the elapsed time and microphone activity. Hover any control to see its purpose and shortcut.

| Action | Shortcut |
| --- | --- |
| Start or stop a recording | `⌥⇧S` |
| Capture an area or window into the Library | `⌥⇧C` |
| Draw | `⌥D` |
| Highlight | `⌥H` |
| Undo | `⌥Z` |
| Clear marks | `⌥C` |
| Redo take | `⌥R` |

Select an active drawing tool again to return to normal interaction with the recorded app.

## Build and test

```bash
npm install
npm run check
open mac/build/JesSee.app
```

`npm run check` builds the embedded story editor, runs the Swift test suite, creates the local app bundle, and verifies its signature.

The public release workflow creates a universal Developer ID-signed app, submits the app and DMG to Apple for notarization, and generates the signed Sparkle update feed. See [Signed Mac releases and automatic updates](docs/AUTOMATIC_UPDATES.md).

Polyform Covered workflow contracts and release secrets are documented in [Polyform setup for JesSee](docs/POLYFORM_SETUP.md).

## Website

The product site lives in `website/` and is hosted at [jessee.ai](https://jessee.ai) on Cloudflare Pages.

```bash
npm run site:preview
npm run deploy:cloudflare:preview
```

Publishing production remains an explicit release step: `npm run deploy:cloudflare`.

## Open source

JesSee is MIT licensed. Found a bug or confusing workflow? [Open an issue](https://github.com/polyform-ai/jessee/issues). Want to improve it? Fork the project and [open a pull request](https://github.com/polyform-ai/jessee/pulls).

Good first contributions include visual-story improvements, accessibility, capture quality, document output, and tests that make the native recording flow more reliable.
