import type {
  GenerateContentRequest,
  GenerationScenario,
  Transcript,
  VideoChapter,
  VideoListItem
} from "@qreata-box/contracts";
import type { BoxEnvironmentShape } from "@qreata-box/config";

interface TranscriptDraftSegment {
  startTime: number;
  endTime: number;
  text: string;
}

const STT_REQUEST_TIMEOUT_MS = 10 * 60 * 1000;

function sanitizeSentence(input: string): string {
  return input.replace(/\s+/g, " ").trim();
}

function normalizeTranscriptSegments(raw: unknown): TranscriptDraftSegment[] | null {
  if (!Array.isArray(raw)) {
    return null;
  }

  const segments = raw
    .map((item) => {
      if (!item || typeof item !== "object") {
        return null;
      }

      const segment = item as Record<string, unknown>;
      const startTime = Number(segment.startTime ?? segment.start ?? segment.start_time);
      const endTime = Number(segment.endTime ?? segment.end ?? segment.end_time);
      const text = typeof segment.text === "string" ? sanitizeSentence(segment.text) : "";

      if (!Number.isFinite(startTime) || !Number.isFinite(endTime) || !text) {
        return null;
      }

      return { startTime, endTime, text };
    })
    .filter((item): item is TranscriptDraftSegment => item !== null);

  return segments;
}

export async function resolveTranscriptDraft(
  environment: BoxEnvironmentShape,
  input: {
    absoluteVideoPath: string;
    video: Pick<VideoListItem, "id" | "title" | "originalFilename" | "durationSeconds" | "tags">;
  }
): Promise<{ language: string; segments: TranscriptDraftSegment[]; provider: "stt" }> {
  const baseUrl = environment.sttBaseUrl.trim().replace(/\/$/, "");
  let failureReason = "STT service is unavailable.";

  if (baseUrl) {
    try {
      const response = await fetch(`${baseUrl}/transcribe`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          videoId: input.video.id,
          videoPath: input.absoluteVideoPath,
          language: "auto"
        }),
        signal: AbortSignal.timeout(STT_REQUEST_TIMEOUT_MS)
      });

      if (!response.ok) {
        const body = await response.text().catch(() => "");
        let reason = body;
        try {
          const parsed = JSON.parse(body) as { error?: unknown };
          if (typeof parsed.error === "string" && parsed.error.trim()) {
            reason = parsed.error;
          }
        } catch {
          // Keep raw body when it's not JSON.
        }

        const compactBody = reason.replace(/\s+/g, " ").trim();
        const excerpt = compactBody.length > 320 ? compactBody.slice(-320) : compactBody;
        failureReason = `STT service returned ${response.status}${excerpt ? `: ${excerpt}` : ""}`;
      } else {
        const payload = (await response.json()) as { language?: string; segments?: unknown } | unknown[];
        const segments = normalizeTranscriptSegments(Array.isArray(payload) ? payload : payload.segments);
        if (segments !== null) {
          return {
            language: Array.isArray(payload) ? "ru" : payload.language?.trim() || "ru",
            segments,
            provider: "stt"
          };
        }

        failureReason = "STT service returned an invalid transcript payload.";
      }
    } catch (error) {
      const message = error instanceof Error ? error.message.trim() : "";
      failureReason =
        message && message !== "fetch failed"
          ? message
          : `STT service is unavailable at ${baseUrl}. Start the local STT service and retry.`;
    }
  } else {
    failureReason = "STT base URL is not configured.";
  }

  throw new Error(failureReason || "Failed to generate transcript via STT.");
}

function buildChaptersFallback(transcript: Transcript): Array<Omit<VideoChapter, "id" | "videoId" | "createdAt" | "updatedAt">> {
  const segments = [...transcript.segments].sort((left, right) => left.index - right.index);
  if (!segments.length) {
    return [];
  }

  const chunkSize = Math.max(1, Math.ceil(segments.length / Math.min(4, segments.length)));
  const chapters: Array<Omit<VideoChapter, "id" | "videoId" | "createdAt" | "updatedAt">> = [];

  for (let index = 0; index < segments.length; index += chunkSize) {
    const chunk = segments.slice(index, index + chunkSize);
    const first = chunk[0];
    const last = chunk[chunk.length - 1];
    const titleSeed = first.text.split(/[.!?]/)[0]?.trim() || `Chapter ${chapters.length + 1}`;
    chapters.push({
      title: titleSeed.slice(0, 72),
      startTime: first.startTime,
      endTime: last.endTime,
      summary: chunk.map((item) => item.text).join(" ").slice(0, 240),
      index: chapters.length
    });
  }

  return chapters;
}

export async function buildChaptersFromTranscript(
  transcript: Transcript,
  environment?: BoxEnvironmentShape,
  chaptersModel?: string
): Promise<Array<Omit<VideoChapter, "id" | "videoId" | "createdAt" | "updatedAt">>> {
  const segments = [...transcript.segments].sort((left, right) => left.index - right.index);
  if (!segments.length) {
    return [];
  }

  const baseUrl = environment?.llmBaseUrl?.trim().replace(/\/$/, "");
  const apiKey = environment?.llmApiKey?.trim();

  if (!baseUrl || !apiKey || apiKey === "dev-key") {
    return buildChaptersFallback(transcript);
  }

  const transcriptText = segments
    .map((s) => `[${s.startTime.toFixed(1)}s] ${s.text}`)
    .join("\n");

  const systemPrompt = `You are a video editor assistant. Analyze the transcript and split it into logical chapters based on topic changes.

Return ONLY a JSON array. Each element must have:
- "title": short chapter title (max 60 chars, in the language of the transcript)
- "summary": 1-2 sentence summary (in the language of the transcript)
- "startTime": number (seconds, from the first segment of this chapter)
- "endTime": number (seconds, from the last segment of this chapter)

Rules:
- Create 2-8 chapters depending on content length and topic diversity
- Chapters must cover the entire transcript without gaps or overlaps
- Titles should be descriptive and specific, not generic like "Introduction"
- Use the same language as the transcript for titles and summaries`;

  try {
    const headers: Record<string, string> = {
      "Content-Type": "application/json",
      Authorization: `Bearer ${apiKey}`
    };

    if (baseUrl.includes("openrouter.ai") && environment) {
      headers["HTTP-Referer"] = environment.appUrl;
      headers["X-Title"] = "Qreata Box";
    }

    const response = await fetch(`${baseUrl}/chat/completions`, {
      method: "POST",
      headers,
      body: JSON.stringify({
        model: chaptersModel || "google/gemini-2.0-flash-001",
        stream: false,
        temperature: 0.3,
        max_tokens: 2000,
        messages: [
          { role: "system", content: systemPrompt },
          { role: "user", content: transcriptText }
        ]
      }),
      signal: AbortSignal.timeout(30_000)
    });

    if (!response.ok) {
      return buildChaptersFallback(transcript);
    }

    const payload = (await response.json()) as {
      choices?: Array<{ message?: { content?: string } }>;
    };

    const content = payload.choices?.[0]?.message?.content?.trim() ?? "";
    const jsonMatch = content.match(/\[[\s\S]*\]/);
    if (!jsonMatch) {
      return buildChaptersFallback(transcript);
    }

    const parsed = JSON.parse(jsonMatch[0]) as Array<{
      title?: string;
      summary?: string;
      startTime?: number;
      endTime?: number;
    }>;

    if (!Array.isArray(parsed) || parsed.length === 0) {
      return buildChaptersFallback(transcript);
    }

    return parsed
      .filter((ch) => typeof ch.startTime === "number" && typeof ch.endTime === "number" && ch.title)
      .map((ch, i) => ({
        title: (ch.title ?? `Chapter ${i + 1}`).slice(0, 72),
        startTime: ch.startTime!,
        endTime: ch.endTime!,
        summary: (ch.summary ?? "").slice(0, 240) || null,
        index: i
      }));
  } catch {
    return buildChaptersFallback(transcript);
  }
}

function buildGenerationPrompt(input: {
  video: Pick<VideoListItem, "title" | "tags" | "durationSeconds">;
  transcript: Transcript;
  scenario: GenerationScenario;
  chapters: VideoChapter[];
}): string {
  const transcriptText = input.transcript.segments
    .sort((left, right) => left.index - right.index)
    .map((segment) => segment.text)
    .join(" ");

  const chaptersBlock = input.chapters.length
    ? input.chapters
        .map((chapter) => `- ${chapter.title} (${chapter.startTime}-${chapter.endTime}): ${chapter.summary ?? ""}`)
        .join("\n")
    : "- No generated chapters yet";

  return [
    `Video title: ${input.video.title}`,
    `Duration: ${input.video.durationSeconds ?? "unknown"} seconds`,
    `Tags: ${input.video.tags.join(", ") || "none"}`,
    "",
    "Transcript:",
    transcriptText,
    "",
    "Chapters:",
    chaptersBlock
  ].join("\n");
}

async function requestOpenAiCompatibleCompletion(
  environment: BoxEnvironmentShape,
  scenario: GenerationScenario,
  prompt: string
): Promise<{ content: string; modelUsed: string; tokensUsed: number | null } | null> {
  const baseUrl = environment.llmBaseUrl.trim().replace(/\/$/, "");
  if (!baseUrl) {
    return null;
  }

  try {
    const headers: Record<string, string> = {
      "Content-Type": "application/json",
      Authorization: `Bearer ${environment.llmApiKey}`
    };

    if (baseUrl.includes("openrouter.ai")) {
      headers["HTTP-Referer"] = environment.appUrl;
      headers["X-Title"] = "Qreata Box";
    }

    const response = await fetch(`${baseUrl}/chat/completions`, {
      method: "POST",
      headers,
      body: JSON.stringify({
        model: scenario.modelId,
        stream: false,
        temperature: scenario.temperature,
        max_tokens: scenario.maxTokens,
        messages: [
          { role: "system", content: scenario.systemPrompt },
          { role: "user", content: prompt }
        ]
      }),
      signal: AbortSignal.timeout(60_000)
    });

    if (!response.ok) {
      return null;
    }

    const payload = (await response.json()) as {
      choices?: Array<{ message?: { content?: string | Array<{ text?: string }> } }>;
      usage?: { total_tokens?: number };
      model?: string;
    };

    const contentValue = payload.choices?.[0]?.message?.content;
    const content = Array.isArray(contentValue)
      ? contentValue.map((item) => item.text ?? "").join("")
      : typeof contentValue === "string"
        ? contentValue
        : "";

    if (!content.trim()) {
      return null;
    }

    return {
      content: content.trim(),
      modelUsed: payload.model ?? scenario.modelId,
      tokensUsed: payload.usage?.total_tokens ?? null
    };
  } catch {
    return null;
  }
}

function buildFallbackDocument(input: {
  video: Pick<VideoListItem, "title" | "tags" | "durationSeconds">;
  transcript: Transcript;
  scenario: GenerationScenario;
  chapters: VideoChapter[];
}): { content: string; modelUsed: string; tokensUsed: number } {
  const transcriptText = input.transcript.segments.map((segment) => segment.text).join(" ");
  const highlights = input.transcript.segments.slice(0, 4).map((segment) => `- ${segment.text}`);
  const chapterLines = input.chapters.map((chapter) => `- ${chapter.title}: ${chapter.summary ?? ""}`);
  const content = [
    `# ${input.scenario.name}`,
    "",
    `Video: ${input.video.title}`,
    `Duration: ${input.video.durationSeconds ?? "unknown"} seconds`,
    `Tags: ${input.video.tags.join(", ") || "none"}`,
    "",
    "## Executive summary",
    `${input.scenario.description ?? "Structured document generated from the current transcript."}`,
    "",
    "## Highlights",
    ...(highlights.length ? highlights : ["- No transcript highlights available yet."]),
    "",
    "## Chapter map",
    ...(chapterLines.length ? chapterLines : ["- Chapters have not been generated yet."]),
    "",
    "## Source transcript excerpt",
    transcriptText.slice(0, 1200) || "Transcript is empty."
  ].join("\n");

  return {
    content,
    modelUsed: "fallback-box-generator",
    tokensUsed: Math.ceil((transcriptText.length + content.length) / 4)
  };
}

export async function resolveGeneratedDocument(
  environment: BoxEnvironmentShape,
  input: {
    request: GenerateContentRequest;
    video: Pick<VideoListItem, "title" | "tags" | "durationSeconds">;
    transcript: Transcript;
    scenario: GenerationScenario;
    chapters: VideoChapter[];
  }
): Promise<{ content: string; modelUsed: string; tokensUsed: number | null }> {
  const prompt = buildGenerationPrompt(input);
  const llmResult = await requestOpenAiCompatibleCompletion(environment, input.scenario, prompt);
  if (llmResult) {
    return llmResult;
  }

  return buildFallbackDocument(input);
}
