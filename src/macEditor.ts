import { Editor, Node as TiptapNode, mergeAttributes, type JSONContent } from "@tiptap/core";
import StarterKit from "@tiptap/starter-kit";
import "./macEditor.css";
import {
  annotationsInsideCrop,
  containedContentBounds,
  normalizePointInBounds,
  pointIsInsideBounds,
  type RectangleBounds
} from "./annotationCoordinates";
import { htmlBlocks, htmlText, narrativeHTML, renderBlocks } from "./richTextHTML";
import {
  imagePublicationState,
  serializedImagePublicationState,
  type PublishedImageState
} from "./imagePublicationState";
import {
  pdfPublicationState,
  serializedPDFPublicationState,
  type PDFPublicationState
} from "./pdfPublicationState";
import { normalizeSourceURL, sourceURLForAutosave } from "./storyURL";
import { autosaveRetryDelay, shouldFlushPendingAutosave } from "./autosave";
import { sectionImages, imageFields, type SectionImage } from "./storyImages";
import { framesAroundSection } from "./frameChoices";

type AnnotationKind = "highlight" | "redaction";

interface Annotation {
  id: string;
  kind: AnnotationKind;
  x: number;
  y: number;
  width: number;
  height: number;
}

type Crop = Pick<Annotation, "x" | "y" | "width" | "height">;

interface StoryStep {
  clarificationQuestion?: string;
  clarificationAnswer?: string;
  id: string;
  startSeconds: number;
  endSeconds: number;
  title: string;
  narrative: string;
  narrativeHTML?: string;
  transcript: string;
  imageFilename?: string;
  imageSourceURL?: string;
  imageAnnotations: Annotation[];
  additionalImages?: SectionImage<Annotation>[];
}

interface Story {
  reviewGaps?: Array<{id: number; start: number; end: number; text: string}>;
  title: string;
  sourceURL?: string;
  documentType?: string;
  entryLabel?: string;
  summary: string;
  summaryHTML?: string;
  keyPoints: Array<{ id: string; text: string }>;
  steps: StoryStep[];
}

interface Frame {
  sourceURL?: string;
  filename: string;
  seconds: number;
}

interface EditorPayload {
  transcriptSegments?: Array<{start: number; end: number; text: string}>;
  story: Story;
  frames: Frame[];
  fallbackImageFilename: string;
  publicImageURL?: string;
  publicImagePublicationState?: PublishedImageState;
  publicImageIsCurrent: boolean;
  publicPDFURL?: string;
  publicPDFPublicationState?: PDFPublicationState;
  publicPDFNeedsCleanup: boolean;
  canPublishImage: boolean;
  canCopyImage: boolean;
  canCopyPDF: boolean;
  totalEstimatedCostSaved: number;
  efficiency?: {
    videoMinutes: number;
    documentTokens: number;
    videoTokens: number;
    tokensSaved: number;
    percentSaved: number;
    estimatedCostSaved: number;
  };
}

interface BridgeMessage {
  type:
    | "save"
    | "saveAndOpenPDF"
    | "saveAndPublishImage"
    | "saveAndPublishPDF"
    | "saveAndCopyImage"
    | "saveAndCopyPDF"
    | "saveAndCopyPublicPDFURL"
    | "saveAndCopyPublicImageURL"
    | "teardownComplete";
  story: Story;
}

declare global {
  interface Window {
    __JESSEE_EDITOR__: EditorPayload;
    jesseeDidSave?: (success: boolean, message: string, publicURL?: string) => void;
    jesseeDidUpdatePublicationState?: (update: {
      publicImageURL?: string;
      publicImagePublicationState?: PublishedImageState;
      publicPDFURL?: string;
      publicPDFPublicationState?: PDFPublicationState;
      publicPDFNeedsCleanup?: boolean;
    }) => void;
    jesseeDidUpdateEstimatedSavings?: (total: number) => void;
    jesseeBeginTeardown?: () => boolean;
    webkit?: {
      messageHandlers?: {
        reviewTools?: {
          postMessage(message: {action: "audit"; story: Story}): Promise<StoryStep[]>;
          postMessage(message: {action: "revise"; step: StoryStep}): Promise<string>;
          postMessage(message: {action: "crop"; filename: string; crop: Crop}): Promise<{filename: string; crop: Crop}>;
        };
        storyEditor?: { postMessage: (message: BridgeMessage) => void };
      };
    };
  }
}

const payload = window.__JESSEE_EDITOR__;
const app = document.querySelector<HTMLElement>("#app")!;
if (!app || !payload) throw new Error("JesSee editor payload is missing.");

const sectionLabel = normalizeLabel(payload.story.entryLabel, "Step");
const sectionLabelLower = sectionLabel.toLocaleLowerCase();

const StoryDocument = TiptapNode.create({
  name: "doc",
  topNode: true,
  content: "storyOverview storyStep+"
});

const StoryOverview = TiptapNode.create({
  name: "storyOverview",
  group: "block",
  content: "storyTitle storySummary bulletList?",
  isolating: true,
  parseHTML: () => [{ tag: "section[data-story-overview]" }],
  renderHTML: ({ HTMLAttributes }) => ["section", mergeAttributes(HTMLAttributes, { "data-story-overview": "" }), 0]
});

const StoryTitle = TiptapNode.create({
  name: "storyTitle",
  content: "inline*",
  marks: "bold italic",
  parseHTML: () => [{ tag: "h1[data-story-title]" }],
  renderHTML: ({ HTMLAttributes }) => ["h1", mergeAttributes(HTMLAttributes, { "data-story-title": "" }), 0]
});

const StorySummary = TiptapNode.create({
  name: "storySummary",
  content: "(paragraph | bulletList | orderedList | blockquote)+",
  parseHTML: () => [{ tag: "div[data-story-summary]" }],
  renderHTML: ({ HTMLAttributes }) => ["div", mergeAttributes(HTMLAttributes, { "data-story-summary": "" }), 0]
});

const StoryStepNode = TiptapNode.create({
  name: "storyStep",
  group: "block",
  content: "heading (paragraph | bulletList | orderedList | blockquote)+ storyImage+",
  isolating: true,
  addAttributes() {
    return {
      id: { default: "" },
      startSeconds: { default: 0 },
      endSeconds: { default: 0 },
      transcript: { default: "" },
      clarificationQuestion: { default: null },
      clarificationAnswer: { default: null },
      stepIndex: { default: 0 },
      stepLabel: { default: "Step 1" },
      stepMeta: { default: "" }
    };
  },
  parseHTML: () => [{ tag: "section[data-story-step]" }],
  renderHTML: ({ HTMLAttributes }) => ["section", mergeAttributes(HTMLAttributes, { "data-story-step": "" }), 0]
});

let editor: Editor;
let activeStepIndex: number | undefined;
let activeImageIndex = 0;
let candidates: Frame[] = [];
let candidateIndex = 0;
let showAllFrames = false;
let drawingMode: AnnotationKind | "crop" | undefined;
let draftCrop: Crop | undefined;
let draftAnnotations: Annotation[] = [];
let dragStart: { x: number; y: number } | undefined;
let editRevision = 0;
let publishedImageState = serializedImagePublicationState(payload.publicImagePublicationState);
let pendingSaveRevision: number | undefined;
let pendingImageState: string | undefined;
let pendingStoryState: string | undefined;
let pendingSourceURL: string | undefined;
let pendingAction: BridgeMessage["type"] | undefined;
let autosaveTimer: number | undefined;
let autosaveRetryCount = 0;
let teardownRequested = false;
let teardownCompleteSent = false;
let lastSavedSourceURL = normalizeSourceURL(payload.story.sourceURL || "");
let markupResizeObserver: ResizeObserver | undefined;
let savedPublicPDFURL = payload.publicPDFURL;
let publishedPDFStoryState = payload.publicPDFPublicationState
  ? serializedPDFPublicationState(payload.publicPDFPublicationState)
  : undefined;

const StoryImage = TiptapNode.create({
  name: "storyImage",
  group: "block",
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      stepIndex: { default: 0 },
      imageIndex: { default: 0 },
      filename: { default: "" },
      sourceURL: { default: "" },
      annotations: { default: "[]" }
    };
  },
  parseHTML: () => [{ tag: "figure[data-story-image]" }],
  renderHTML: ({ HTMLAttributes }) => ["figure", mergeAttributes(HTMLAttributes, { "data-story-image": "" })],
  addNodeView() {
    return ({ node }) => {
      let currentNode = node;
      const group = document.createElement("div");
      group.className = "story-image-group";
      group.contentEditable = "false";
      const button = document.createElement("button");
      button.type = "button";
      button.className = "story-image";
      button.contentEditable = "false";

      const render = () => {
        imageResizeObserver?.disconnect();
        imageResizeObserver = undefined;
        const filename = String(currentNode.attrs.filename || "");
        const annotations = parseAnnotations(currentNode.attrs.annotations);
        button.replaceChildren();
        group.replaceChildren(button);
        group.classList.toggle("placeholder", !filename);
        const url = pageAddress(currentNode.attrs.sourceURL);
        const link = document.createElement("a");
        if (filename && url) {
          link.href = url;
          link.title = url;
          link.className = "page-link";
          link.textContent = "↗  " + url.replace(/^https?:\/\//, "");
          link.setAttribute("aria-label", "Open " + url);
          group.append(link);
        }
        button.disabled = document.body.classList.contains("reading") && !url;
        button.setAttribute("aria-label", filename ? "Change or mark up this screenshot" : "Choose a screenshot");

        const stage = document.createElement("span");
        stage.className = `story-image-stage${filename ? "" : " empty"}`;
        if (filename) {
          const image = document.createElement("img");
          image.src = filename;
          image.alt = "Selected screenshot";
          stage.append(image);
          for (const annotation of annotations) stage.append(markupAnnotationElement(annotation));
          const layout = () => layoutMarkupAnnotations(stage, image);
          image.addEventListener("load", layout, { once: true });
          imageResizeObserver = new ResizeObserver(layout);
          imageResizeObserver.observe(stage);
          imageResizeObserver.observe(image);
          requestAnimationFrame(layout);
        } else {
          const empty = document.createElement("strong");
          empty.textContent = Number(currentNode.attrs.imageIndex) > 0
            ? "+ Add another photo to this section" : "+ Add a photo to this section";
          stage.append(empty);
        }
        button.append(stage);
        if (filename) {
          const controls = document.createElement("div");
          controls.className = "story-image-controls";
          controls.setAttribute("role", "group");
          controls.setAttribute("aria-label", "Image actions");
          const tool = (title: string, path: string, run: () => void, label = "") => {
            const control = document.createElement("button");
            control.type = "button";
            control.setAttribute("aria-label", title);
            control.title = title;
            control.innerHTML = `<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${path}"/></svg>`;
            if (label) control.append(label);
            control.onclick = run;
            controls.append(control);
          };
          tool("Edit image", "M4 16L16 4a2.8 2.8 0 014 4L8 20l-5 1zM14 6l4 4", open, "Edit");
          tool("Edit page URL", "M10 14a5 5 0 007 0l3-3a5 5 0 00-7-7l-2 2M14 10a5 5 0 00-7 0l-3 3a5 5 0 007 7l2-2", () => {
            open();
            mustFind<HTMLInputElement>("#imageSource").select();
          });
          const change = (offset: -1 | 0 | 1) => () => changeSectionImage(
            Number(currentNode.attrs.stepIndex), Number(currentNode.attrs.imageIndex), offset);
          tool("Move earlier", "M12 20V4M5 11l7-7 7 7", change(-1));
          tool("Move later", "M12 4v16M5 13l7 7 7-7", change(1));
          tool("Remove photo", "M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7M14 10v7", change(0));
          group.append(controls);
        }
      };

      let imageResizeObserver: ResizeObserver | undefined;
      const open = () => {
        if (!editor.isEditable) {
          group.querySelector<HTMLAnchorElement>(".page-link")?.click();
          return;
        }
        openImagePicker(Number(currentNode.attrs.stepIndex), Number(currentNode.attrs.imageIndex));
      };
      button.addEventListener("click", open);
      render();
      return {
        dom: group,
        update: (nextNode) => {
          if (nextNode.type.name !== "storyImage") return false;
          currentNode = nextNode;
          render();
          return true;
        },
        stopEvent: () => true,
        destroy: () => {
          imageResizeObserver?.disconnect();
          button.removeEventListener("click", open);
        }
      };
    };
  }
});

renderShell();
editor = new Editor({
  element: mustFind("#storyEditor"),
  extensions: [
    StarterKit.configure({ document: false, heading: { levels: [2] } }),
    StoryDocument,
    StoryOverview,
    StoryTitle,
    StorySummary,
    StoryStepNode,
    StoryImage
  ],
  content: initialDocument(payload.story),
  editorProps: { attributes: { class: "story-content", "aria-label": "Edit visual story" } },
  onUpdate: markDirty,
  onSelectionUpdate: updateToolbar,
  onTransaction: updateToolbar
});
publishedPDFStoryState ??= payload.publicPDFURL ? currentStoryState() : undefined;
bindShellEvents();
document.querySelector<HTMLButtonElement>("#auditTranscript")?.addEventListener("click", auditTranscript);
renderQuestions();
updateToolbar();
if (!payload.canPublishImage && payload.publicPDFURL) showPublicLink(payload.publicPDFURL);
if (payload.canPublishImage) updateScreenshotURLAction();

window.jesseeDidSave = (success, message, publicURL) => {
  const savedRevision = pendingSaveRevision;
  const savedImageState = pendingImageState;
  const savedStoryState = pendingStoryState;
  const savedSourceURL = pendingSourceURL;
  const completedAction = pendingAction;
  pendingSaveRevision = undefined;
  pendingImageState = undefined;
  pendingStoryState = undefined;
  pendingSourceURL = undefined;
  pendingAction = undefined;
  setActionPending();
  const hasNewerEdits = savedRevision !== undefined && savedRevision !== editRevision;
  if (success && completedAction === "saveAndPublishImage") {
    publishedImageState = savedImageState;
  }
  if (success) {
    autosaveRetryCount = 0;
    lastSavedSourceURL = savedSourceURL;
  }
  const shouldRetryAutosave = !success && completedAction !== undefined
    && document.body.classList.contains("is-dirty");
  setStatus(shouldRetryAutosave
    ? "Autosave failed · Retrying…"
    : success && hasNewerEdits
      ? isPublishAction(completedAction)
        ? "Link copied · New edits not saved"
        : "Earlier version saved · New edits not saved"
      : message,
    !success);
  if (success && !hasNewerEdits) document.body.classList.remove("is-dirty");
  if (success && hasNewerEdits) scheduleAutosave(teardownRequested ? 0 : 300);
  if (shouldRetryAutosave) {
    const retryDelay = autosaveRetryDelay(autosaveRetryCount);
    autosaveRetryCount += 1;
    scheduleAutosave(retryDelay);
  }
  if (success && publicURL) showPublicLink(publicURL, "Copied", savedStoryState);
  updateScreenshotURLAction();
  completeTeardownIfSaved();
};

window.jesseeDidUpdatePublicationState = (update) => {
  payload.publicImageURL = update.publicImageURL;
  payload.publicImagePublicationState = update.publicImagePublicationState;
  payload.publicPDFNeedsCleanup = update.publicPDFNeedsCleanup ?? false;
  if (!payload.canPublishImage) {
    if (!update.publicPDFURL) {
      payload.publicPDFURL = undefined;
      savedPublicPDFURL = undefined;
      publishedPDFStoryState = undefined;
    } else if (!pendingAction) {
      payload.publicPDFURL = update.publicPDFURL;
      savedPublicPDFURL = update.publicPDFURL;
      publishedPDFStoryState = update.publicPDFPublicationState
        ? serializedPDFPublicationState(update.publicPDFPublicationState)
        : currentStoryState();
      if (publishedPDFStoryState !== currentStoryState()) payload.publicPDFURL = undefined;
    }
  } else {
    payload.publicPDFURL = update.publicPDFURL;
  }
  publishedImageState = serializedImagePublicationState(update.publicImagePublicationState);
  updateScreenshotURLAction();
  updatePublicPDFLink();
};

window.jesseeDidUpdateEstimatedSavings = (total) => {
  payload.totalEstimatedCostSaved = total;
  const value = document.querySelector<HTMLElement>("#totalEstimatedSavings");
  if (value) value.textContent = formatCurrency(total);
};

window.jesseeBeginTeardown = () => {
  teardownRequested = true;
  if (shouldFlushPendingAutosave(
    document.body.classList.contains("is-dirty"), pendingAction !== undefined
  )) send("save");
  completeTeardownIfSaved();
  return true;
};
window.addEventListener("pagehide", () => window.jesseeBeginTeardown?.());

function completeTeardownIfSaved(): void {
  if (!teardownRequested || teardownCompleteSent || pendingAction
    || document.body.classList.contains("is-dirty")) return;
  teardownCompleteSent = true;
  const bridge = window.webkit?.messageHandlers?.storyEditor;
  bridge?.postMessage({ type: "teardownComplete", story: serializeStory() });
}

function renderShell(): void {
  const standardActions = payload.canPublishImage ? "" : `<button class="button primary" id="openPDF">Open PDF</button><button class="button secondary" id="getLink" data-tooltip="${publicPDFActionHelp()}" title="${publicPDFActionHelp()}">${publicPDFActionLabel()}</button>`;
  const efficiency = payload.efficiency ? `
      <section class="efficiency-banner" aria-label="Estimated context savings">
        ${metric("Video", formatMinutes(payload.efficiency.videoMinutes), "The duration of the original screen recording.")}
        ${metric("PDF context", formatCompact(payload.efficiency.documentTokens), "Estimated as one token per four text characters plus 2,450 tokens for each selected high-resolution image.")}
        ${metric("Screen context", formatCompact(payload.efficiency.videoTokens), "GPT-6 Sol estimate: one 1920×1080 high-detail frame every five seconds, rounded to 500 visual tokens per second. Sol receives extracted images, not raw video.")}
        ${metric("Saved", `${payload.efficiency.percentSaved}%`, `${formatCompact(payload.efficiency.tokensSaved)} fewer estimated input tokens than the screen-context estimate.`)}
        ${metric("Cost saved", formatCurrency(payload.efficiency.estimatedCostSaved), "Estimated GPT-6 Sol input-cost difference: $2 per million tokens through 272K tokens, then $4 per million. Output, reasoning, and cache costs are excluded.")}
      </section>` : "";
  const screenshotActions = `
    <button class="button secondary" id="copyImage">Copy image</button>
    <button class="button primary" id="screenshotURLAction" title="Public screenshot link">Screenshot link</button>`;
  app.innerHTML = `
    <div class="editor-app${payload.canPublishImage ? " screenshot-document" : ""}">
      <header class="editor-header">
        <div class="segmented modes" aria-label="Document mode">
          <button id="editMode" aria-pressed="true">Edit</button>
          <button id="readMode" aria-pressed="false">Read</button>
        </div>
        <div class="header-actions">
          <span id="saveStatus" role="status">Saved</span>
          ${payload.canPublishImage ? screenshotActions : standardActions}
        </div>
      </header>
      <div class="public-link-row" id="publicLinkRow" hidden><span class="public-link-value" id="publicLink"></span><span id="publicLinkStatus"></span></div>
      ${payload.canPublishImage ? `
        <div class="formats">
          <span id="screenshotPublicURL" class="public-link-value"></span>
          <button class="button secondary" id="openPDF">Open PDF</button>
          <button class="button secondary" id="copyPDF">Copy PDF</button>
        </div>` : ""}
      <details class="details-panel">
        <summary>Document details${payload.transcriptSegments?.length ? " & transcript" : ""}${payload.story.reviewGaps?.length ? " · " + payload.story.reviewGaps.length + " to verify" : ""}</summary>
      ${payload.story.reviewGaps?.length ? `<details class="review-panel"><summary>Passages to verify (${payload.story.reviewGaps.length})</summary><div class="transcript-scroll">${payload.story.reviewGaps.map(s => `<p><time>${formatSeconds(s.start)}</time> ${pointingText(s.text)}</p>`).join("")}</div></details>` : ""}
      ${payload.transcriptSegments?.length ? `<section class="review-panel"><button class="button secondary" id="auditTranscript">Review story against transcript</button><div id="auditResults" aria-live="polite"></div></section><details class="review-panel"><summary>Full transcript</summary><div class="transcript-scroll">${payload.transcriptSegments.filter(segment => segment.text.trim()).map(segment =>
        `<p><time>${formatSeconds(segment.start)}</time> ${pointingText(segment.text)}</p>`).join("")}</div></details>` : ""}
      ${efficiency}
      <div class="total-savings"><span>Total saved ${infoButton("Total estimated GPT-6 Sol input cost saved across every completed recording in this Library, using the same assumptions shown below.", "total savings")}</span><strong id="totalEstimatedSavings">${formatCurrency(payload.totalEstimatedCostSaved)}</strong></div>
      </details>
      <section id="reviewQuestions" class="review-panel" hidden></section>
      <nav class="editor-toolbar" aria-label="Text formatting">
        ${tool("paragraph", "Text", true)}${tool("bold", "<strong>B</strong>")}${tool("italic", "<em>I</em>")}${tool("bulletList", "• Bullets", true)}${tool("orderedList", "1. List", true)}${tool("blockquote", "Callout", true)}<span class="divider"></span>${tool("undo", "↶")}${tool("redo", "↷")}<span class="toolbar-tip">Click anywhere to write · select text to format</span>
      </nav>
      <label class="source-field"><span>Source URL</span><input id="sourceURL" type="url" value="${escapeAttribute(payload.story.sourceURL || "")}" placeholder="https://example.com/page" aria-label="Source URL" /></label>
      <a id="readSource" class="page-link" hidden></a>
      <section class="paper" id="storyEditor"></section>
      <footer><span>The PDF follows this same order and keeps every divider, image, list, and callout.</span><button class="button secondary" id="addStep">+ Add another ${escapeHTML(sectionLabelLower)}</button></footer>
    </div>
    <dialog id="imagePicker" class="image-picker"><div class="picker-card" id="pickerCard"></div></dialog>`;
}

function setReadMode(reading: boolean): void {
  document.body.classList.toggle("reading", reading);
  editor.setEditable(!reading, false);
  editor.view.dom.setAttribute("aria-label", reading ? "Visual story" : "Edit visual story");
  mustFind("#editMode").setAttribute("aria-pressed", String(!reading));
  mustFind("#readMode").setAttribute("aria-pressed", String(reading));
  const source = mustFind<HTMLAnchorElement>("#readSource");
  const url = pageAddress(mustFind<HTMLInputElement>("#sourceURL").value);
  source.hidden = !reading || !url;
  source.href = url || "";
  source.textContent = url || "";
  document.querySelectorAll<HTMLButtonElement>(".story-image").forEach(button => {
    const link = button.parentElement?.querySelector<HTMLAnchorElement>(".page-link");
    button.disabled = reading && !link;
    button.setAttribute("aria-label", reading ? link ? "Open " + link.href : "Screenshot" : "Choose or edit image");
  });
}

function bindShellEvents(): void {
  mustFind<HTMLButtonElement>("#editMode").onclick = () => setReadMode(false);
  mustFind<HTMLButtonElement>("#readMode").onclick = () => setReadMode(true);
  document.querySelectorAll<HTMLButtonElement>("[data-action]").forEach((button) => {
    button.addEventListener("pointerdown", (event) => event.preventDefault());
    button.addEventListener("click", () => runAction(button.dataset.action || ""));
  });
  mustFind<HTMLButtonElement>("#openPDF").addEventListener("click", () => send("saveAndOpenPDF"));
  document.querySelector<HTMLButtonElement>("#getLink")
    ?.addEventListener("click", () =>
      send(payload.publicPDFURL && !payload.publicPDFNeedsCleanup
        ? "saveAndCopyPublicPDFURL" : "saveAndPublishPDF"));
  document.querySelector<HTMLButtonElement>("#screenshotURLAction")
    ?.addEventListener("click", () =>
      send(payload.publicImageURL && screenshotImageIsPublished()
        ? "saveAndCopyPublicImageURL" : "saveAndPublishImage")
    );
  document.querySelector<HTMLButtonElement>("#copyImage")
    ?.addEventListener("click", () => send("saveAndCopyImage"));
  document.querySelector<HTMLButtonElement>("#copyPDF")
    ?.addEventListener("click", () => send("saveAndCopyPDF"));
  mustFind<HTMLButtonElement>("#addStep").addEventListener("click", addStep);
  mustFind<HTMLInputElement>("#sourceURL").addEventListener("input", (event) => {
    (event.currentTarget as HTMLInputElement).setCustomValidity("");
    markDirty();
  });
  mustFind<HTMLDialogElement>("#imagePicker").addEventListener("cancel", (event) => {
    event.preventDefault();
    closePicker();
  });
}

function tool(action: string, content: string, wide = false): string {
  const label = toolLabel(action);
  return `<button type="button" class="tool${wide ? " wide" : ""}" data-action="${action}" data-tooltip="${label}" aria-label="${label}" title="${label}" aria-pressed="false">${content}</button>`;
}

function toolLabel(action: string): string {
  const labels: Record<string, string> = {
    paragraph: "Paragraph",
    bold: "Bold",
    italic: "Italic",
    bulletList: "Bulleted list",
    orderedList: "Numbered list",
    blockquote: "Callout",
    undo: "Undo text edit",
    redo: "Redo text edit"
  };
  return labels[action] || action;
}

function runAction(action: string): void {
  const chain = editor.chain().focus();
  if (action === "paragraph") chain.setParagraph().run();
  else if (action === "bold") chain.toggleBold().run();
  else if (action === "italic") chain.toggleItalic().run();
  else if (action === "bulletList") chain.toggleBulletList().run();
  else if (action === "orderedList") chain.toggleOrderedList().run();
  else if (action === "blockquote") chain.toggleBlockquote().run();
  else if (action === "undo") chain.undo().run();
  else if (action === "redo") chain.redo().run();
}

function updateToolbar(): void {
  document.querySelectorAll<HTMLButtonElement>("[data-action]").forEach((button) => {
    const action = button.dataset.action || "";
    if (["undo", "redo"].includes(action)) return;
    const nodeName = action === "blockquote" ? "blockquote" : action;
    button.setAttribute("aria-pressed", String(editor?.isActive(nodeName) ?? false));
  });
}

function markDirty(): void {
  editRevision += 1;
  autosaveRetryCount = 0;
  document.body.classList.add("is-dirty");
  setStatus("Saving soon…");
  if (!payload.canPublishImage && publishedPDFStoryState) {
    payload.publicPDFURL = currentStoryState() === publishedPDFStoryState
      ? savedPublicPDFURL : undefined;
    updatePublicPDFLink();
  }
  updateScreenshotURLAction();
  scheduleAutosave();
}

function scheduleAutosave(delay = 1200): void {
  if (autosaveTimer !== undefined) window.clearTimeout(autosaveTimer);
  autosaveTimer = window.setTimeout(() => {
    autosaveTimer = undefined;
    if (!document.body.classList.contains("is-dirty")) return;
    if (pendingAction) {
      scheduleAutosave(400);
      return;
    }
    send("save");
  }, delay);
}

function send(type: BridgeMessage["type"]): void {
  if (pendingAction) return;
  if (autosaveTimer !== undefined) {
    window.clearTimeout(autosaveTimer);
    autosaveTimer = undefined;
  }
  const sourceInput = mustFind<HTMLInputElement>("#sourceURL");
  const sourceValue = sourceInput.value.trim();
  const sourceURL = normalizeSourceURL(sourceValue);
  if (sourceValue && !sourceURL) {
    sourceInput.setCustomValidity("Enter a valid HTTP or HTTPS web address.");
    if (type !== "save") {
      if (!editor.isEditable) setReadMode(false);
      sourceInput.reportValidity();
      setStatus("Check the source URL", true);
      scheduleAutosave();
      return;
    }
  } else {
    sourceInput.setCustomValidity("");
    if (sourceURL) sourceInput.value = sourceURL;
  }
  setStatus(
    type === "save"
      ? "Saving…"
      : type === "saveAndOpenPDF"
        ? "Updating PDF…"
        : type === "saveAndCopyImage"
          ? "Saving and copying image…"
        : type === "saveAndCopyPDF"
          ? "Saving and copying PDF…"
          : type === "saveAndCopyPublicImageURL"
            ? "Saving and copying screenshot URL…"
            : type === "saveAndCopyPublicPDFURL"
              ? "Saving and copying public link…"
            : "Generating public link…"
  );
  pendingSaveRevision = editRevision;
  pendingAction = type;
  setActionPending(type);
  const story = serializeStory();
  story.sourceURL = sourceURLForAutosave(sourceValue, lastSavedSourceURL);
  pendingSourceURL = story.sourceURL;
  pendingStoryState = storyState(story);
  pendingImageState = imagePublicationState(story, payload.fallbackImageFilename);
  const message: BridgeMessage = { type, story };
  const bridge = window.webkit?.messageHandlers?.storyEditor;
  if (bridge) bridge.postMessage(message);
  else window.jesseeDidSave?.(
    true,
    isPublishAction(type) ? "Copied" : "Preview saved",
    isPublishAction(type) ? "https://example.com/jessee-preview" : undefined
  );
}

function setStatus(message: string, error = false): void {
  const status = mustFind<HTMLElement>("#saveStatus");
  status.textContent = message;
  status.classList.toggle("error", error);
}

function setActionPending(action?: BridgeMessage["type"]): void {
  for (const id of ["openPDF", "getLink", "copyImage", "copyPDF", "screenshotURLAction"]) {
    document.querySelector<HTMLButtonElement>(`#${id}`)
      ?.toggleAttribute("disabled", action !== undefined);
  }
  const getLink = document.querySelector<HTMLButtonElement>("#getLink");
  if (getLink) {
    getLink.textContent = action === "saveAndPublishPDF"
      ? "Generating…"
      : action === "saveAndCopyPublicPDFURL"
        ? "Copying…"
        : publicPDFActionLabel();
  }
  const screenshotURLAction = document.querySelector<HTMLButtonElement>("#screenshotURLAction");
  if (screenshotURLAction) {
    screenshotURLAction.textContent = action === "saveAndPublishImage"
      ? "Creating…"
      : action === "saveAndCopyPublicImageURL"
        ? "Copying…"
        : screenshotURLActionLabel();
  }
}

function updateScreenshotURLAction(): void {
  if (pendingAction) return;
  const isCurrent = screenshotImageIsPublished();
  const action = document.querySelector<HTMLButtonElement>("#screenshotURLAction");
  if (action) action.textContent = screenshotURLActionLabel();
  const value = document.querySelector<HTMLElement>("#screenshotPublicURL");
  if (value) {
    value.textContent = payload.publicImageURL && isCurrent
      ? payload.publicImageURL
      : payload.publicImageURL
        ? "Update the URL to match this screenshot."
        : "Create a public URL when you are ready.";
  }
}

function screenshotURLActionLabel(): string {
  if (!payload.publicImageURL) return "Create & copy URL";
  return screenshotImageIsPublished() ? "Copy URL" : "Update & copy URL";
}

function screenshotImageIsPublished(): boolean {
  return publishedImageState !== undefined
    && publishedImageState
      === imagePublicationState(serializeStory(), payload.fallbackImageFilename);
}

function isPublishAction(action?: BridgeMessage["type"]): boolean {
  return action === "saveAndPublishImage" || action === "saveAndPublishPDF"
    || action === "saveAndCopyPublicImageURL" || action === "saveAndCopyPublicPDFURL";
}

function publicPDFActionLabel(): string {
  return payload.publicPDFURL && !payload.publicPDFNeedsCleanup ? "Copy PDF link" : "Get PDF link";
}

function publicPDFActionHelp(): string {
  if (payload.publicPDFNeedsCleanup) return "Retry public link cleanup";
  return payload.publicPDFURL ? "Copy saved public link" : "Generate public link";
}

function showPublicLink(publicURL: string, status = "", submittedStoryState?: string): void {
  if (payload.canPublishImage) {
    payload.publicImageURL = publicURL;
    updateScreenshotURLAction();
    const action = document.querySelector<HTMLButtonElement>("#screenshotURLAction");
    if (action) action.textContent = status ? `${status} · Copy again` : screenshotURLActionLabel();
    return;
  }
  savedPublicPDFURL = publicURL;
  publishedPDFStoryState = submittedStoryState ?? publishedPDFStoryState ?? currentStoryState();
  payload.publicPDFURL = currentStoryState() === publishedPDFStoryState
    ? publicURL : undefined;
  const row = mustFind<HTMLElement>("#publicLinkRow");
  const link = mustFind<HTMLElement>("#publicLink");
  link.textContent = payload.publicPDFURL || "";
  mustFind<HTMLElement>("#publicLinkStatus").textContent = status;
  row.hidden = !payload.publicPDFURL;
  const action = document.querySelector<HTMLButtonElement>("#getLink");
  if (action) action.textContent = publicPDFActionLabel();
}

function updatePublicPDFLink(): void {
  if (payload.canPublishImage) return;
  const row = mustFind<HTMLElement>("#publicLinkRow");
  const link = mustFind<HTMLElement>("#publicLink");
  const status = mustFind<HTMLElement>("#publicLinkStatus");
  link.textContent = payload.publicPDFURL || "";
  status.textContent = "";
  row.hidden = !payload.publicPDFURL;
  const action = document.querySelector<HTMLButtonElement>("#getLink");
  if (action) {
    action.textContent = publicPDFActionLabel();
    const help = publicPDFActionHelp();
    action.title = help;
    action.dataset.tooltip = help;
  }
}

function currentStoryState(): string {
  return serializedPDFPublicationState(pdfPublicationState(serializeStory()));
}

function storyState(story: Story): string {
  return serializedPDFPublicationState(pdfPublicationState(story));
}

function metric(label: string, value: string, detail: string): string {
  return `<div class="efficiency-metric"><span class="efficiency-label">${escapeHTML(label)} ${infoButton(detail, label)}</span><strong>${escapeHTML(value)}</strong></div>`;
}

function infoButton(detail: string, label: string): string {
  const escapedDetail = escapeAttribute(detail);
  return `<button type="button" class="metric-info" data-tooltip="${escapedDetail}" title="${escapedDetail}" aria-label="How ${escapeAttribute(label)} is calculated">i</button>`;
}

function formatMinutes(value: number): string {
  if (value < 1) return `${Math.max(1, Math.round(value * 60))} sec`;
  return `${value < 10 ? value.toFixed(1) : Math.round(value)} min`;
}

function formatCompact(value: number): string {
  return new Intl.NumberFormat("en-US", { notation: "compact", maximumFractionDigits: 1 })
    .format(value);
}

function formatCurrency(value: number): string {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    minimumFractionDigits: value < 1 ? 2 : 0,
    maximumFractionDigits: value < 1 ? 2 : 1
  }).format(value);
}

function addStep(): void {
  const steps = serializeStory().steps;
  const previous = steps.at(-1);
  const step: StoryStep = {
    id: crypto.randomUUID(),
    startSeconds: previous?.endSeconds ?? 0,
    endSeconds: previous?.endSeconds ?? 0,
    title: `New ${sectionLabelLower}`,
    narrative: "Add the next part of the document.",
    transcript: "",
    imageFilename: previous?.imageFilename,
    imageSourceURL: previous?.imageSourceURL,
    imageAnnotations: []
  };
  editor.chain().focus("end").insertContent(stepNode(step, steps.length)).run();
  requestAnimationFrame(() => document.querySelector(`[data-step-index="${steps.length}"]`)?.scrollIntoView({ behavior: "smooth", block: "center" }));
}

function initialDocument(story: Story): JSONContent {
  const steps = story.steps.length ? story.steps : [{
    id: crypto.randomUUID(), startSeconds: 0, endSeconds: 0, title: `First ${sectionLabelLower}`,
    narrative: "Add the first part of the document.", transcript: "", imageAnnotations: []
  }];
  return {
    type: "doc",
    content: [
      {
        type: "storyOverview",
        content: [
          textNode("storyTitle", story.title),
          { type: "storySummary", content: htmlBlocks(story.summaryHTML || narrativeHTML(story.summary)) },
          ...(story.keyPoints.length ? [{
            type: "bulletList",
            content: story.keyPoints.map((point) => ({ type: "listItem", content: [textNode("paragraph", point.text)] }))
          }] : [])
        ]
      },
      ...steps.map(stepNode)
    ]
  };
}

function stepNode(step: StoryStep, index: number): JSONContent {
  return {
    type: "storyStep",
    attrs: {
      id: step.id,
      startSeconds: step.startSeconds,
      endSeconds: step.endSeconds,
      transcript: step.transcript,
      clarificationQuestion: step.clarificationQuestion,
      clarificationAnswer: step.clarificationAnswer,
      stepIndex: index,
      stepLabel: `${sectionLabel} ${index + 1}`,
      stepMeta: formatRange(step.startSeconds, step.endSeconds)
    },
    content: [
      { type: "heading", attrs: { level: 2 }, content: textContent(step.title) },
      ...htmlBlocks(step.narrativeHTML || narrativeHTML(step.narrative)),
      ...imageNodes(sectionImages(step), index)
    ]
  };
}

function serializeStory(): Story {
  const json = editor.getJSON();
  const overview = children(json).find((node) => node.type === "storyOverview");
  const title = textOf(children(overview).find((node) => node.type === "storyTitle"));
  const summaryNode = children(overview).find((node) => node.type === "storySummary");
  const summaryHTML = renderBlocks(children(summaryNode));
  const summary = htmlText(summaryHTML);
  const points = children(overview).find((node) => node.type === "bulletList");
  const keyPoints = children(points).map((item, index) => ({
    id: payload.story.keyPoints[index]?.id || crypto.randomUUID(),
    text: textOf(item)
  })).filter((point) => point.text);
  const steps = children(json).filter((node) => node.type === "storyStep").map((node, index) => {
    const body = children(node).filter((child) => ["paragraph", "bulletList", "orderedList", "blockquote"].includes(child.type || ""));
    const narrativeHTML = renderBlocks(body);
    const images = children(node).filter((child) => child.type === "storyImage" && child.attrs?.filename)
      .map((image) => ({
        filename: String(image.attrs!.filename), sourceURL: pageAddress(image.attrs?.sourceURL),
        annotations: parseAnnotations(image.attrs?.annotations)
      }));
    return {
      id: String(node.attrs?.id || crypto.randomUUID()),
      startSeconds: Number(node.attrs?.startSeconds || 0),
      endSeconds: Number(node.attrs?.endSeconds || 0),
      title: textOf(children(node).find((child) => child.type === "heading")) || `${sectionLabel} ${index + 1}`,
      narrative: htmlText(narrativeHTML),
      narrativeHTML,
      transcript: String(node.attrs?.transcript || ""),
      clarificationQuestion: node.attrs?.clarificationQuestion || undefined,
      clarificationAnswer: node.attrs?.clarificationAnswer || undefined,
      ...imageFields(images)
    } satisfies StoryStep;
  });
  const sourceURL = normalizeSourceURL(mustFind<HTMLInputElement>("#sourceURL").value);
  return {
    title: title || "Untitled story", sourceURL,
    documentType: payload.story.documentType, entryLabel: payload.story.entryLabel,
    summary, summaryHTML, keyPoints, steps, reviewGaps: payload.story.reviewGaps
  };
}

function pageAddress(raw?: string): string | undefined {
  if (raw && /^[a-z][a-z\d+.-]*:/i.test(raw) && !/^https?:\/\//i.test(raw)) return undefined;
  const value = normalizeSourceURL(raw || "");
  if (!value) return undefined;
  const parsed = new URL(value);
  return parsed.username || parsed.password ? undefined : value;
}

let draftPage = "";

function openImagePicker(stepIndex: number, imageIndex = 0): void {
  activeStepIndex = stepIndex;
  activeImageIndex = imageIndex;
  showAllFrames = false;
  drawingMode = undefined;
  const step = serializeStory().steps[stepIndex];
  candidates = rankedFrames(step);
  const selected = sectionImages(step)[imageIndex];
  const selectedIndex = candidates.findIndex((frame) => frame.filename === selected?.filename);
  candidateIndex = selectedIndex >= 0 ? selectedIndex : Math.max(0, candidates.findIndex((frame) => frame.seconds >= step.startSeconds));
  syncDraftAnnotations();
  renderPicker();
  mustFind<HTMLDialogElement>("#imagePicker").showModal();
}

function renderPicker(): void {
  if (activeStepIndex === undefined) return;
  markupResizeObserver?.disconnect();
  markupResizeObserver = undefined;
  const step = serializeStory().steps[activeStepIndex];
  const frame = candidates[candidateIndex];
  const card = mustFind<HTMLElement>("#pickerCard");
  card.innerHTML = `
    <header><div><p class="kicker">${escapeHTML(sectionLabel)} ${activeStepIndex + 1} visual</p><h2>Inspect screenshot</h2><p>${escapeHTML(step.title)}</p></div><button class="icon" id="closePicker" data-tooltip="Close image picker" aria-label="Close image picker" title="Close image picker">×</button></header>
    <div class="picker-toolbar">
      <div class="segmented"><button id="bestFrames" class="${showAllFrames ? "" : "active"}">Around this section</button><button id="allFrames" class="${showAllFrames ? "active" : ""}">All images</button></div>
      <div class="markup-tools"><button id="cropMode" class="${drawingMode === "crop" ? "active" : ""}">Crop</button><button id="highlightMode" class="${drawingMode === "highlight" ? "active" : ""}">Highlight</button><button id="redactMode" class="${drawingMode === "redaction" ? "active" : ""}">Redact</button><button id="undoMarkup" ${draftAnnotations.length || draftCrop ? "" : "disabled"}>Undo</button><button id="clearMarkup" ${draftAnnotations.length || draftCrop ? "" : "disabled"}>Clear</button></div>
      <span>${frame ? `${candidateIndex + 1} of ${candidates.length}` : "No images"}</span>
    </div>
    ${frame ? `<div class="picker-stage-row"><button class="arrow" id="previousFrame" data-tooltip="Previous screenshot" aria-label="Previous screenshot" title="Previous screenshot" ${candidateIndex === 0 ? "disabled" : ""}>←</button><figure><div class="markup-stage ${drawingMode ? "drawing" : ""}" id="markupStage"><img src="${escapeAttribute(frame.filename)}" alt="Screenshot ${candidateIndex + 1}" />${draftCrop ? cropOverlay(draftCrop) : ""}${draftAnnotations.map((annotation) => markupAnnotationElement(annotation).outerHTML).join("")}</div><figcaption><strong>${escapeHTML(frame.filename.split("/").at(-1) || frame.filename)}</strong><span>${formatSeconds(frame.seconds)} · ${frame.seconds < step.startSeconds ? "Before section" : frame.seconds > step.endSeconds ? "After section" : "Within section"}</span></figcaption></figure><button class="arrow" id="nextFrame" data-tooltip="Next screenshot" aria-label="Next screenshot" title="Next screenshot" ${candidateIndex === candidates.length - 1 ? "disabled" : ""}>→</button></div>` : `<div class="empty-picker">No screenshots are available for this recording.</div>`}
    <label class="image-source"><span>Image source</span><input id="imageSource" type="url" value="${escapeAttribute(draftPage)}" placeholder="https://example.com/page" /></label>
    <div class="picker-actions"><button class="button secondary" id="textOnly">${sectionImages(step)[activeImageIndex] ? "Remove this photo" : sectionImages(step).length ? "Cancel" : "Keep text only"}</button><span>${drawingMode === "crop" ? "Drag to select the area to keep." : drawingMode ? "Drag on the screenshot to add markup." : `Section ${formatRange(step.startSeconds, step.endSeconds)} · Browse before and after with the arrows.`}</span><button class="button secondary" id="useAndAddFrame" ${frame ? "" : "disabled"}>Use & add another</button><button class="button primary" id="useFrame" ${frame ? "" : "disabled"}>Use this image</button></div>
    <p class="frame-narration" role="status" id="frameNarration">${frame ? nearbyNarration(frame.seconds) : ""}</p>
    <div class="filmstrip">${candidates.map((item, index) => `<button data-frame-index="${index}" class="${index === candidateIndex ? "active" : ""}" aria-label="Choose screenshot at ${formatSeconds(item.seconds)}" title="${formatSeconds(item.seconds)}"><img src="${escapeAttribute(item.filename)}" alt="" /><span>${formatSeconds(item.seconds)}</span></button>`).join("")}</div>`;

  const pageField = mustFind<HTMLInputElement>("#imageSource");
  pageField.oninput = () => {
    draftPage = pageField.value;
    pageField.setCustomValidity("");
  };
  mustFind<HTMLButtonElement>("#closePicker").onclick = closePicker;
  mustFind<HTMLButtonElement>("#bestFrames").onclick = () => changeFrameCollection(false);
  mustFind<HTMLButtonElement>("#allFrames").onclick = () => changeFrameCollection(true);
  mustFind<HTMLButtonElement>("#cropMode").onclick = () => toggleDrawing("crop");
  mustFind<HTMLButtonElement>("#highlightMode").onclick = () => toggleDrawing("highlight");
  mustFind<HTMLButtonElement>("#redactMode").onclick = () => toggleDrawing("redaction");
  mustFind<HTMLButtonElement>("#undoMarkup").onclick = () => { if (draftCrop) draftCrop = undefined; else draftAnnotations.pop(); renderPicker(); };
  mustFind<HTMLButtonElement>("#clearMarkup").onclick = () => { draftCrop = undefined; draftAnnotations = []; renderPicker(); };
  const previousFrame = document.querySelector<HTMLButtonElement>("#previousFrame");
  const nextFrame = document.querySelector<HTMLButtonElement>("#nextFrame");
  if (previousFrame) previousFrame.onclick = () => moveFrame(-1);
  if (nextFrame) nextFrame.onclick = () => moveFrame(1);
  mustFind<HTMLButtonElement>("#textOnly").onclick = () => applyImage(undefined, []);
  mustFind<HTMLButtonElement>("#useFrame").onclick = () => applyImage(frame, draftAnnotations);
  mustFind<HTMLButtonElement>("#useAndAddFrame").onclick = () => applyImage(frame, draftAnnotations, true);
  document.querySelectorAll<HTMLButtonElement>("[data-frame-index]").forEach((button) => {
    button.onclick = () => { candidateIndex = Number(button.dataset.frameIndex || 0); syncDraftAnnotations(); renderPicker(); };
  });
  const stage = document.querySelector<HTMLElement>("#markupStage");
  const image = stage?.querySelector<HTMLImageElement>("img");
  stage?.addEventListener("pointerdown", startMarkup);
  stage?.addEventListener("pointerup", finishMarkup);
  stage?.addEventListener("pointercancel", () => { dragStart = undefined; });
  stage?.addEventListener("pointermove", event => {
    if (!dragStart || drawingMode !== "crop" || !image) return;
    const bounds = displayedImageBounds(image);
    const end = bounds && normalizePointInBounds(event.clientX, event.clientY, bounds);
    if (!end) return;
    stage.querySelector(".crop-box")?.remove();
    stage.insertAdjacentHTML("beforeend", cropOverlay({ x: Math.min(dragStart.x, end.x),
      y: Math.min(dragStart.y, end.y), width: Math.abs(end.x - dragStart.x), height: Math.abs(end.y - dragStart.y) }));
    layoutMarkupAnnotations(stage, image);
  });
  if (stage && image) {
    const layout = () => layoutMarkupAnnotations(stage, image);
    image.addEventListener("load", layout, { once: true });
    markupResizeObserver = new ResizeObserver(layout);
    markupResizeObserver.observe(stage);
    markupResizeObserver.observe(image);
    requestAnimationFrame(layout);
  }
}

function cropOverlay(rect: Crop): string {
  return `<span class="annotation crop-box" data-x="${rect.x}" data-y="${rect.y}" data-width="${rect.width}" data-height="${rect.height}"></span>`;
}

function pointingText(text: string): string {
  return escapeHTML(text).replace(/\b(right here|over here|this|here|these|that|there)\b/gi, "<mark>$1</mark>");
}

function nearbyNarration(seconds: number): string {
  return (payload.transcriptSegments ?? []).filter(s => s.start <= seconds + 2 && s.end >= seconds - 2)
    .map(s => pointingText(s.text.trim())).join(" ");
}

async function auditTranscript(): Promise<void> {
  const button = mustFind<HTMLButtonElement>("#auditTranscript");
  const results = mustFind<HTMLElement>("#auditResults");
  const original = serializeStory();
  const bridge = window.webkit?.messageHandlers?.reviewTools;
  button.disabled = true;
  results.textContent = "Checking the saved transcript against this draft…";
  try {
    if (!bridge) throw new Error("Open JesSee to review this story.");
    const suggestions = await bridge.postMessage({ action: "audit", story: original });
    results.textContent = suggestions.length ? "" : "The review found no missing feedback.";
    for (const suggestion of suggestions) {
      const previous = original.steps.find(step => step.id === suggestion.id);
      const row = document.createElement("article");
      const title = document.createElement("h3");
      title.textContent = `${formatSeconds(suggestion.startSeconds)} · ${suggestion.title}`;
      const proposed = document.createElement("p");
      proposed.textContent = suggestion.narrative;
      const question = document.createElement("p");
      question.textContent = suggestion.clarificationQuestion ?? "";
      const use = document.createElement("button");
      use.className = "button secondary";
      use.textContent = previous ? "Update this section" : "Add missing section";
      use.onclick = () => {
        const steps = serializeStory().steps;
        const index = steps.findIndex(step => step.id === suggestion.id);
        if (previous && (index < 0 || JSON.stringify(previous) !== JSON.stringify(steps[index]))) {
          use.disabled = true;
          use.textContent = "Section changed. Run the review again.";
          return;
        }
        if (previous) {
          const clarificationQuestion = suggestion.clarificationQuestion ?? previous.clarificationQuestion;
          const updated = { ...previous, title: suggestion.title, narrative: suggestion.narrative,
            narrativeHTML: previous.narrative === suggestion.narrative ? previous.narrativeHTML : undefined,
            clarificationQuestion,
            clarificationAnswer: clarificationQuestion === previous.clarificationQuestion ? previous.clarificationAnswer : undefined };
          replaceStep(updated, index);
        } else {
          editor.commands.insertContentAt(editor.state.doc.content.size, stepNode({
            ...suggestion,
            ...imageFields(sectionImages(suggestion).map(image => ({
              ...image, sourceURL: payload.frames.find(frame => frame.filename === image.filename)?.sourceURL
            })))
          }, steps.length));
        }
        use.disabled = true;
        use.textContent = "Applied";
        renderQuestions();
      };
      row.append(title, proposed, question, use);
      results.append(row);
    }
  } catch (error) {
    results.textContent = String(error);
  } finally {
    button.disabled = false;
  }
}

function replaceStep(step: StoryStep, index: number): void {
  editor.state.doc.forEach((node, pos) => {
    if (node.type.name !== "storyStep" || node.attrs.id !== step.id) return;
    const replacement = editor.schema.nodeFromJSON(stepNode(step, index));
    editor.view.dispatch(editor.state.tr.replaceWith(pos, pos + node.nodeSize, replacement));
  });
}

function renderQuestions(): void {
  const panel = mustFind<HTMLElement>("#reviewQuestions");
  const steps = serializeStory().steps.filter(step => step.clarificationQuestion);
  panel.hidden = !steps.length;
  panel.replaceChildren();
  if (!steps.length) return;
  const heading = document.createElement("h2");
  heading.textContent = "Questions about this recording";
  panel.append(heading);
  for (const step of steps) {
    const row = document.createElement("div");
    const label = document.createElement("label");
    label.textContent = `${formatSeconds(step.startSeconds)} · ${step.title} · ${step.clarificationQuestion}`;
    const answer = document.createElement("textarea");
    answer.value = step.clarificationAnswer ?? "";
    label.append(answer);
    const preview = document.createElement("p");
    preview.setAttribute("role", "status");
    const revise = document.createElement("button");
    revise.className = "button secondary";
    revise.textContent = "Preview revised section";
    revise.disabled = !answer.value.trim();
    const apply = document.createElement("button");
    apply.className = "button primary";
    apply.textContent = "Use revision";
    apply.hidden = true;
    function updateStep(change: (pos: number, node: typeof editor.state.doc) => void): void {
      editor.state.doc.forEach((node, pos) => {
        if (node.type.name === "storyStep" && node.attrs.id === step.id) change(pos, node);
      });
    }
    answer.oninput = () => {
      apply.hidden = true;
      preview.textContent = "";
      revise.disabled = !answer.value.trim();
      updateStep((pos, node) => editor.view.dispatch(editor.state.tr.setNodeMarkup(pos, undefined,
        { ...node.attrs, clarificationAnswer: answer.value })));
    };
    revise.onclick = async () => {
      const current = serializeStory().steps.find(s => s.id === step.id);
      if (!current) return;
      revise.disabled = true;
      answer.readOnly = true;
      apply.hidden = true;
      preview.textContent = "Reviewing your answer with the transcript…";
      try {
        const bridge = window.webkit?.messageHandlers?.reviewTools;
        if (!bridge) throw new Error("Open JesSee to revise this section.");
        const revision = await bridge.postMessage({action: "revise", step: current});
        preview.textContent = revision;
        apply.hidden = false;
        apply.onclick = () => {
          const latest = serializeStory().steps.find(s => s.id === step.id);
          if (!latest || latest.narrativeHTML !== current.narrativeHTML || latest.clarificationAnswer !== current.clarificationAnswer) {
            preview.textContent = "The section changed. Preview the revision again.";
            apply.hidden = true;
            return;
          }
          const index = serializeStory().steps.findIndex(s => s.id === step.id);
          replaceStep({ ...latest, narrative: revision, narrativeHTML: undefined,
            clarificationQuestion: undefined, clarificationAnswer: undefined }, index);
          renderQuestions();
        };
      } catch (error) {
        preview.textContent = String(error);
      } finally {
        answer.readOnly = false;
        revise.disabled = !answer.value.trim();
      }
    };
    row.append(label, revise, preview, apply);
    panel.append(row);
  }
}

function changeFrameCollection(showAll: boolean): void {
  const current = candidates[candidateIndex]?.filename;
  showAllFrames = showAll;
  const step = serializeStory().steps[activeStepIndex || 0];
  candidates = rankedFrames(step);
  candidateIndex = Math.max(0, candidates.findIndex((frame) => frame.filename === current));
  syncDraftAnnotations();
  renderPicker();
}

function rankedFrames(step: StoryStep): Frame[] {
  if (showAllFrames) return [...payload.frames].sort((a, b) => a.seconds - b.seconds);
  return framesAroundSection(payload.frames, step.startSeconds, step.endSeconds, sectionImages(step).map((image) => image.filename));
}

function toggleDrawing(mode: AnnotationKind | "crop"): void {
  drawingMode = drawingMode === mode ? undefined : mode;
  renderPicker();
}

function startMarkup(event: PointerEvent): void {
  if (!drawingMode) return;
  const target = event.currentTarget as HTMLElement;
  const rect = displayedImageBounds(target.querySelector("img"));
  if (!rect || !pointIsInsideBounds(event.clientX, event.clientY, rect)) return;
  dragStart = normalizePointInBounds(event.clientX, event.clientY, rect);
  if (!dragStart) return;
  target.setPointerCapture(event.pointerId);
}

function finishMarkup(event: PointerEvent): void {
  if (!drawingMode || !dragStart) return;
  const rect = displayedImageBounds((event.currentTarget as HTMLElement).querySelector("img"));
  if (!rect) {
    dragStart = undefined;
    return;
  }
  const end = normalizePointInBounds(event.clientX, event.clientY, rect);
  if (!end) {
    dragStart = undefined;
    return;
  }
  const rectangle: Crop = {
    x: Math.min(dragStart.x, end.x), y: Math.min(dragStart.y, end.y),
    width: Math.abs(end.x - dragStart.x), height: Math.abs(end.y - dragStart.y)
  };
  dragStart = undefined;
  if (rectangle.width > 0.012 && rectangle.height > 0.012) {
    if (drawingMode === "crop") draftCrop = rectangle;
    else draftAnnotations.push({ ...rectangle, id: crypto.randomUUID(), kind: drawingMode });
  }
  renderPicker();
}

function moveFrame(offset: number): void {
  candidateIndex = Math.max(0, Math.min(candidates.length - 1, candidateIndex + offset));
  syncDraftAnnotations();
  renderPicker();
}

function syncDraftAnnotations(): void {
  draftCrop = undefined;
  dragStart = undefined;
  if (activeStepIndex === undefined) return;
  const step = serializeStory().steps[activeStepIndex];
  const selected = sectionImages(step)[activeImageIndex];
  const frame = candidates[candidateIndex];
  const same = !!frame && !!selected && frame.filename === selected.filename;
  draftPage = (same ? selected.sourceURL : frame?.sourceURL) ?? "";
  draftAnnotations = same ? [...selected.annotations] : [];
}

function imageNodes(images: SectionImage<Annotation>[], stepIndex: number): JSONContent[] {
  return [...images, { filename: "", annotations: [], sourceURL: undefined }].map((image, imageIndex) => ({
    type: "storyImage",
    attrs: { stepIndex, imageIndex, filename: image.filename, sourceURL: image.sourceURL || "", annotations: JSON.stringify(image.annotations) }
  }));
}

function replaceSectionImages(stepIndex: number, images: SectionImage<Annotation>[]): void {
  const transaction = editor.state.tr;
  let index = -1;
  editor.state.doc.forEach((node, position) => {
    if (node.type.name !== "storyStep" || ++index !== stepIndex) return;
    let first = -1;
    node.forEach((child, offset) => {
      if (child.type.name === "storyImage" && first < 0) first = position + 1 + offset;
    });
    if (first >= 0) transaction.replaceWith(first, position + node.nodeSize - 1,
      imageNodes(images, stepIndex).map((image) => editor.schema.nodeFromJSON(image)));
  });
  editor.view.dispatch(transaction);
}

function changeSectionImage(stepIndex: number, imageIndex: number, offset: number): void {
  const images = sectionImages(serializeStory().steps[stepIndex]);
  if (offset === 0) images.splice(imageIndex, 1);
  else {
    const target = imageIndex + offset;
    if (target < 0 || target >= images.length) return;
    [images[imageIndex], images[target]] = [images[target], images[imageIndex]];
  }
  replaceSectionImages(stepIndex, images);
}

async function applyImage(frame: Frame | undefined, annotations: Annotation[], addAnother = false): Promise<void> {
  if (activeStepIndex === undefined) return;
  const stepIndex = activeStepIndex;
  const images = sectionImages(serializeStory().steps[stepIndex]);
  const sourceURL = pageAddress(draftPage);
  if (frame && draftPage.trim() && !sourceURL) {
    const field = mustFind<HTMLInputElement>("#imageSource");
    field.setCustomValidity("Use a web address without embedded credentials.");
    field.reportValidity();
    return;
  }
  if (frame && draftCrop) {
    const dialog = mustFind<HTMLDialogElement>("#imagePicker");
    const card = mustFind<HTMLElement>("#pickerCard");
    card.inert = true;
    try {
      const bridge = window.webkit?.messageHandlers?.reviewTools;
      if (!bridge) throw new Error("Open JesSee to save this crop.");
      const result = await bridge.postMessage({ action: "crop", filename: frame.filename, crop: draftCrop });
      if (!dialog.open || activeStepIndex !== stepIndex) return;
      annotations = annotationsInsideCrop(annotations, result.crop);
      frame = {filename: result.filename, seconds: frame.seconds, sourceURL};
      payload.frames.push(frame);
    } catch (error) {
      mustFind<HTMLElement>("#frameNarration").textContent = String(error);
      return;
    } finally {
      card.inert = false;
    }
  }
  if (frame) images.splice(activeImageIndex, 1, {
    filename: frame.filename, sourceURL, annotations: [...annotations]
  });
  else images.splice(activeImageIndex, 1);
  replaceSectionImages(stepIndex, images);
  closePicker();
  if (addAnother) openImagePicker(stepIndex, images.length);
}

function closePicker(): void {
  markupResizeObserver?.disconnect();
  markupResizeObserver = undefined;
  mustFind<HTMLDialogElement>("#imagePicker").close();
  activeStepIndex = undefined;
  candidates = [];
  drawingMode = undefined;
}

function annotationElement(annotation: Annotation): HTMLSpanElement {
  const element = document.createElement("span");
  element.className = `annotation ${annotation.kind}`;
  element.style.left = `${clamp(annotation.x) * 100}%`;
  element.style.top = `${clamp(annotation.y) * 100}%`;
  element.style.width = `${clamp(annotation.width) * 100}%`;
  element.style.height = `${clamp(annotation.height) * 100}%`;
  return element;
}

function markupAnnotationElement(annotation: Annotation): HTMLSpanElement {
  const element = annotationElement(annotation);
  element.dataset.x = String(annotation.x);
  element.dataset.y = String(annotation.y);
  element.dataset.width = String(annotation.width);
  element.dataset.height = String(annotation.height);
  element.style.visibility = "hidden";
  return element;
}

function layoutMarkupAnnotations(stage: HTMLElement, image: HTMLImageElement): void {
  const stageBounds = stage.getBoundingClientRect();
  const imageBounds = displayedImageBounds(image);
  if (!imageBounds) return;
  for (const element of stage.querySelectorAll<HTMLElement>(".annotation")) {
    const x = clamp(Number(element.dataset.x));
    const y = clamp(Number(element.dataset.y));
    const width = clamp(Number(element.dataset.width));
    const height = clamp(Number(element.dataset.height));
    element.style.left = `${imageBounds.left - stageBounds.left + x * imageBounds.width}px`;
    element.style.top = `${imageBounds.top - stageBounds.top + y * imageBounds.height}px`;
    element.style.width = `${width * imageBounds.width}px`;
    element.style.height = `${height * imageBounds.height}px`;
    element.style.visibility = "visible";
  }
}

function displayedImageBounds(image: HTMLImageElement | null): RectangleBounds | undefined {
  if (!image) return undefined;
  return containedContentBounds(image.getBoundingClientRect(), image.naturalWidth, image.naturalHeight);
}

function parseAnnotations(value: unknown): Annotation[] {
  if (Array.isArray(value)) return value as Annotation[];
  try { return JSON.parse(String(value || "[]")) as Annotation[]; } catch { return []; }
}

function textNode(type: string, text: string): JSONContent {
  return { type, content: textContent(text) };
}

function textContent(text: string): JSONContent[] {
  return text ? [{ type: "text", text }] : [];
}

function textOf(node?: JSONContent): string {
  if (!node) return "";
  return [node.text || "", ...children(node).map(textOf)].join("").trim();
}

function children(node?: JSONContent): JSONContent[] {
  return (node?.content || []) as JSONContent[];
}

function formatRange(start: number, end: number): string {
  return `${formatSeconds(start)}–${formatSeconds(end)}`;
}

function formatSeconds(value: number): string {
  const total = Math.max(0, Math.round(value));
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}

function clamp(value: number): number {
  return Math.max(0, Math.min(1, value));
}

function normalizeLabel(value: string | undefined, fallback: string): string {
  const normalized = value?.trim().replace(/\s+/g, " ").slice(0, 48) || "";
  return normalized || fallback;
}

function escapeHTML(value: string): string {
  return value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;");
}

function escapeAttribute(value: string): string {
  return escapeHTML(value).replaceAll("'", "&#39;");
}

function mustFind<T extends Element = HTMLElement>(selector: string): T {
  const element = document.querySelector<T>(selector);
  if (!element) throw new Error(`Missing ${selector}`);
  return element;
}
