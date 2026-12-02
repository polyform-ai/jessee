import Foundation

struct StoryDraft: Decodable {
  struct Step: Decodable {
    var startSeconds: Double
    var endSeconds: Double
    var screenshotTimeSeconds: Double?
    var referenceScreenshotTimeSeconds: Double?
    var clarificationQuestion: String?
    var targetEntryId: String?
    var coveredSegments: [Int]?
    var title: String
    var narrative: String
    var transcript: String
  }

  var title: String
  var sourceURL: String?
  var documentType: String?
  var entryLabel: String?
  var summary: String
  var keyPoints: [String]
  var steps: [Step]
  var contextSegments: [Int]?

  private enum CodingKeys: String, CodingKey {
    case title
    case sourceURL
    case sourceUrl
    case documentType
    case entryLabel
    case summary
    case keyPoints
    case contextSegments
    case entries
    case steps
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    title = try container.decode(String.self, forKey: .title)
    sourceURL =
      try container.decodeIfPresent(String.self, forKey: .sourceURL)
      ?? container.decodeIfPresent(String.self, forKey: .sourceUrl)
    documentType = try container.decodeIfPresent(String.self, forKey: .documentType)
    entryLabel = try container.decodeIfPresent(String.self, forKey: .entryLabel)
    contextSegments = try container.decodeIfPresent([Int].self, forKey: .contextSegments)
    summary = try container.decode(String.self, forKey: .summary)
    keyPoints = try container.decode([String].self, forKey: .keyPoints)
    steps =
      try container.decodeIfPresent([Step].self, forKey: .entries)
      ?? container.decode([Step].self, forKey: .steps)
  }
}

enum StoryRefinement {
  static let maximumRounds = 2
  static let nearbyOffsets = [-2.0, 0, 2.0]

  static func prompt(round: Int) -> String {
    if round == 0 {
      return """
        Revise the narrative of the single supplied section using its clarificationQuestion and clarificationAnswer.
        Return one entry in the story JSON shape below. Use the transcript to preserve details and later corrections.
        The answer resolves its specific question. Preserve unrelated content. Write in the speaker's direct voice.
        \(DirectOpenAIClient.storyOutputJSON)
        """
    }
    if round == 3 {
      return """
        Compare the full transcript against this edited story, including answered questions.
        Return only actionable omissions, contradictions with later corrections, or unresolved material ambiguities.
        Use the story JSON shape below. Return an empty entries array if it covers everything.
        For an existing section set targetEntryId to its exact id and return its complete proposed narrative.
        For missing material use null for targetEntryId and supply a new standalone section.
        Preserve user edits and decisions. Never infer what was on screen from a timestamp alone.
        For a consequential ambiguity, provide a concise clarificationQuestion. Never repeat a resolved question.
        \(DirectOpenAIClient.storyOutputJSON)
        """
    }
    return """
    Act as the final editor for a complete narrated visual document. This is refinement pass \(round) of \(maximumRounds).
    Read the entire current story, the full timestamped transcript, and every attached nearby screenshot before changing anything.
    Return the entire revised story as valid JSON matching this exact shape:
    \(DirectOpenAIClient.storyOutputJSON)
    Make the document coherent from beginning to end. Correct titles, summaries, entries, or visual choices that conflict with the transcript or visible evidence. Preserve concrete requests and the speaker's direct, reader-facing voice.
    Infer the best structure from the speaker's purpose. Choose documentType and entryLabel freely; they are open-ended labels, not an enum or fixed list. Do not force the recording into sequential steps. Preserve ordered instructions for a process; preserve every distinct item for collections of issues, feedback, findings, requests, decisions, examples, or other items; and use clear standalone sections for thematic explanations. Audit the full transcript before returning JSON so no meaningful item is merged away or dropped.
    In a visual batch review only the supplied entries. Use each entry’s requestedEvidenceTimes to identify its intended demonstration and reference among the attached candidates. Read visible labels, name the marked control or connector, and distinguish an existing visible behavior from one the speaker proposes. Preserve both images when the reference screen differs. Use the full transcript for later corrections. In the final audit compare every substantive transcript passage against the entire revised story, add missing requests, remove superseded instructions and distinguish proposed options from decisions. When the final audit has no attached pixels, preserve previously established visual choices by exact time, including paired reference images. Do not claim to have seen new evidence. Keep any still-needed clarificationQuestion. When currentStory contains a clarificationAnswer, use it as the speaker’s resolution of that question.
    Never invent an action, requirement, label, or completed result. When the transcript is incomplete or mistranscribed, use clearly visible screenshot evidence only to clarify what is actually on screen; otherwise state the uncertainty or omit that incomplete idea.
    When pixels are attached, choose screenshotTimeSeconds from the exact attached times. When pixels are absent, retain established evidence by its metadata timestamp. Prefer the stable frame that best proves the entry, including a useful annotation when present. Compare nearby before/after frames instead of automatically keeping the current image. Avoid loading, blank, transition, menu-hover, or incidental-click states unless that state is the subject of the entry.
    During the final audit assign each meaningful transcript segment id to coveredSegments on the entry that actually addresses it. Put only filler, navigation, or non-substantive context in top-level contextSegments. A later correction belongs to the entry stating the final decision. Check previouslyUnaccounted segments explicitly. Do not mark a segment covered unless the narrative conveys its material content.
    Keep sourceURL only when it is already supported by the draft or clearly readable in the screenshots. Return JSON only.
    """
  }

  static func candidateTimes(
    for story: StoryDocument,
    frames: [CapturedFrame],
    duration: Double,
    offsets: [Double] = nearbyOffsets
  ) -> [Double] {
    guard duration > 0, !story.steps.isEmpty else { return [] }
    let timeByFilename = Dictionary(uniqueKeysWithValues: frames.map { ($0.filename, $0.seconds) })
    let lastTime = max(0, duration - 0.05)
    let anchors = story.steps.map { step in
      max(0, min(lastTime, step.imageFilename.flatMap { timeByFilename[$0] } ?? step.endSeconds))
    }

    var centers: [Double] = []
    var neighbors: [Double] = []
    for anchor in anchors { appendUnique(anchor, to: &centers) }
    for anchor in anchors {
      for offset in offsets where offset != 0 {
        let neighbor = max(0, min(lastTime, anchor + offset))
        if !centers.contains(where: { abs($0 - neighbor) < 0.35 }) {
          appendUnique(neighbor, to: &neighbors)
        }
      }
    }
    return (centers + neighbors).sorted()
  }

  static func pointingWords(in transcript: TranscriptDocument) -> [TranscriptWord] {
    let pointingWords: Set<String> = ["this", "here", "these", "that", "there"]
    return transcript.words.filter {
      pointingWords.contains($0.word.lowercased().trimmingCharacters(in: .punctuationCharacters))
    }
  }

  static func evidenceTimes(
    for steps: [StoryStep], transcript: TranscriptDocument, markTimes: [Double], duration: Double
  ) -> [Double] {
    guard duration > 0 else { return [] }
    let cues = pointingWords(in: transcript)
    var times: [Double] = []
    for step in steps {
      let sectionMarks = markTimes.filter { $0 >= step.startSeconds && $0 <= step.endSeconds }.sorted()
      for mark in MediaTools.evenlySampled(sectionMarks, count: 4) {
        appendUnique(max(0, min(duration - 0.05, mark + 0.08)), to: &times)
      }
      let proposed = step.evidenceTimes ?? []
      let anchors = proposed.isEmpty ? [step.endSeconds] : proposed
      for anchor in anchors {
        let cue = cues.filter { $0.start >= step.startSeconds && $0.start <= step.endSeconds }
          .min { abs($0.start - anchor) < abs($1.start - anchor) }
        let target = cue.flatMap { abs($0.start - anchor) <= 4 ? $0.start : nil } ?? anchor
        let mark = markTimes.min { abs($0 - target) < abs($1 - target) }
        let center = mark.flatMap { abs($0 - target) <= 4 ? $0 + 0.08 : nil } ?? target
        for time in [center - 1, center, center + 2, anchor] {
          appendUnique(max(0, min(duration - 0.05, time)), to: &times)
        }
      }
    }
    return times.sorted()
  }

  static func selectedFrames(for story: StoryDocument, in frames: [CapturedFrame])
    -> [CapturedFrame]
  {
    let filenames = Set(story.steps.flatMap(\.images).map(\.filename))
    return frames.filter { filenames.contains($0.filename) }
  }

  static func userMessage(
    story: StoryDocument,
    transcript: TranscriptDocument,
    frames: [CapturedFrame],
    includedImageFilenames: Set<String>,
    round: Int
  ) throws -> String {
    let timeByFilename = Dictionary(uniqueKeysWithValues: frames.map { ($0.filename, $0.seconds) })
    let currentStory: [String: Any] = [
      "title": story.title,
      "sourceURL": story.sourceURL.map { $0 as Any } ?? NSNull(),
      "documentType": story.documentType.map { $0 as Any } ?? NSNull(),
      "entryLabel": story.entryLabel.map { $0 as Any } ?? NSNull(),
      "summary": story.summary,
      "keyPoints": story.keyPoints.map(\.text),
      "entries": story.steps.map { step in
        [
          "id": step.id,
          "requestedEvidenceTimes": step.evidenceTimes ?? [],
          "startSeconds": step.startSeconds,
          "endSeconds": step.endSeconds,
          "selectedScreenshotTimeSeconds": step.imageFilename.flatMap { timeByFilename[$0] }
            .map { $0 as Any } ?? NSNull(),
          "referenceScreenshotTimeSeconds": step.additionalImages.first.flatMap { timeByFilename[$0.filename] }.map { $0 as Any } ?? NSNull(),
          "clarificationQuestion": step.clarificationQuestion.map { $0 as Any } ?? NSNull(),
          "clarificationAnswer": step.clarificationAnswer.map { $0 as Any } ?? NSNull(),
          "title": step.title,
          "narrative": step.narrative,
          "transcript": step.transcript,
        ] as [String: Any]
      },
    ]
    let context: [String: Any] = [
      "refinementRound": round,
      "reviewScope": round == 1 ? "Visual batch" : "Transcript review",
      "currentStory": currentStory,
      "previouslyUnaccounted": story.reviewGaps?.map(\.id) ?? [],
      "transcriptText": transcript.text,
      "transcriptSegments": transcript.segments.map {
        ["id": $0.id, "start": $0.start, "end": $0.end, "text": $0.text]
      },
      "availableScreenshots": frames.map {
        [
          "timeSeconds": $0.seconds,
          "filename": $0.filename,
          "hasVisibleMarkup": $0.hasVisibleMarkup,
          "imageAttached": includedImageFilenames.contains($0.filename),
        ] as [String: Any]
      },
    ]
    return String(
      decoding: try JSONSerialization.data(withJSONObject: context, options: [.prettyPrinted]),
      as: UTF8.self)
  }

  static func document(
    from draft: StoryDraft,
    eligibleFrames: [CapturedFrame],
    defaultDocumentType: String? = nil,
    defaultEntryLabel: String? = nil,
    targetEntryIDs: Set<String> = [],
    auditSegments: [TranscriptSegment]? = nil
  ) -> StoryDocument {
    var story = StoryDocument(
      title: draft.title,
      sourceURL: PolyformClient.normalizedWebURL(draft.sourceURL),
      documentType: draft.documentType ?? defaultDocumentType,
      entryLabel: draft.entryLabel ?? defaultEntryLabel,
      summary: draft.summary,
      keyPoints: draft.keyPoints,
      steps: draft.steps.map { step in
        var frame = PolyformClient.selectedFrame(
          requestedSeconds: step.screenshotTimeSeconds,
          stepEndSeconds: step.endSeconds,
          frames: eligibleFrames)
        if auditSegments != nil,
          abs((frame?.seconds ?? -.infinity) - (step.screenshotTimeSeconds ?? .infinity)) > 0.6 {
          frame = nil
        }
        var result = StoryStep(
          startSeconds: step.startSeconds,
          endSeconds: step.endSeconds,
          title: step.title,
          narrative: step.narrative,
          transcript: step.transcript,
          imageFilename: frame?.filename)
        if let target = step.targetEntryId, targetEntryIDs.contains(target) { result.id = target }
        result.evidenceTimes = [step.screenshotTimeSeconds, step.referenceScreenshotTimeSeconds].compactMap { $0 }
        result.clarificationQuestion = step.clarificationQuestion
        if let reference = step.referenceScreenshotTimeSeconds,
          let other = MediaTools.nearestFrame(to: reference, frames: eligibleFrames),
          abs(reference - other.seconds) < 0.6, other.filename != frame?.filename
        {
          result.additionalImages = [StoryImage(filename: other.filename)]
        }
        return result
      })
    if let auditSegments {
      let accounted = Set((draft.contextSegments ?? []) + draft.steps.flatMap { $0.coveredSegments ?? [] })
      story.reviewGaps = auditSegments.filter {
        !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !accounted.contains($0.id)
      }
    }
    return story
  }

  private static func appendUnique(_ time: Double, to values: inout [Double]) {
    if !values.contains(where: { abs($0 - time) < 0.35 }) { values.append(time) }
  }
}
