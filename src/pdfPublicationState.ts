import type { SectionImage } from "./storyImages";

interface PDFAnnotation {
  id: string;
  kind: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

interface PDFStoryEntry {
  title: string;
  narrative: string;
  narrativeHTML?: string;
  clarificationQuestion?: string;
  clarificationAnswer?: string;
  pendingClarification?: string;
  imageFilename?: string;
  imageSourceURL?: string;
  imageAnnotations: PDFAnnotation[];
  additionalImages?: SectionImage<PDFAnnotation>[];
}

interface PDFStory {
  title: string;
  sourceURL?: string;
  documentType?: string;
  entryLabel?: string;
  summary: string;
  summaryHTML?: string;
  keyPoints: Array<{ text: string }>;
  steps: PDFStoryEntry[];
}

export interface PDFPublicationState {
  title: string;
  sourceURL?: string;
  documentType?: string;
  entryLabel?: string;
  summary: string;
  summaryHTML?: string;
  keyPoints: string[];
  entries: PDFStoryEntry[];
}

export function pdfPublicationState(story: PDFStory): PDFPublicationState {
  return {
    title: story.title,
    sourceURL: story.sourceURL,
    documentType: story.documentType,
    entryLabel: story.entryLabel,
    summary: story.summary,
    summaryHTML: story.summaryHTML,
    keyPoints: story.keyPoints.map((point) => point.text),
    entries: story.steps.map((step) => ({
      title: step.title,
      narrative: step.narrative,
      narrativeHTML: step.narrativeHTML,
      pendingClarification: step.clarificationQuestion && step.clarificationAnswer?.trim()
        ? step.clarificationQuestion + "\n" + step.clarificationAnswer.trim() : undefined,
      imageFilename: step.imageFilename,
      imageSourceURL: step.imageSourceURL,
      additionalImages: step.additionalImages?.length ? step.additionalImages : undefined,
      imageAnnotations: step.imageAnnotations.map((annotation) => ({
        id: annotation.id,
        kind: annotation.kind,
        x: annotation.x,
        y: annotation.y,
        width: annotation.width,
        height: annotation.height
      }))
    }))
  };
}

export function serializedPDFPublicationState(state: PDFPublicationState): string {
  return JSON.stringify({
    title: state.title,
    sourceURL: state.sourceURL,
    documentType: state.documentType,
    entryLabel: state.entryLabel,
    summary: state.summary,
    summaryHTML: state.summaryHTML,
    keyPoints: state.keyPoints,
    entries: state.entries.map((entry) => ({
      title: entry.title,
      narrative: entry.narrative,
      narrativeHTML: entry.narrativeHTML,
      pendingClarification: entry.pendingClarification,
      imageFilename: entry.imageFilename,
      imageSourceURL: entry.imageSourceURL,
      additionalImages: entry.additionalImages?.length ? entry.additionalImages.map((image) => ({
        filename: image.filename,
        sourceURL: image.sourceURL,
        annotations: image.annotations.map((annotation) => ({
          id: annotation.id, kind: annotation.kind, x: annotation.x, y: annotation.y,
          width: annotation.width, height: annotation.height
        }))
      })) : undefined,
      imageAnnotations: entry.imageAnnotations.map((annotation) => ({
        id: annotation.id,
        kind: annotation.kind,
        x: annotation.x,
        y: annotation.y,
        width: annotation.width,
        height: annotation.height
      }))
    }))
  });
}
