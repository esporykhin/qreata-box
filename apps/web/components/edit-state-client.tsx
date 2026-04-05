"use client";

import { useBranding } from "@/hooks/use-branding";
import Image from "next/image";
import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  AlertCircle,
  ArrowLeft,
  ChevronLeft,
  ChevronRight,
  Check,
  Copy,
  Download,
  FileText,
  Focus,
  Lock,
  Loader2,
  PanelRight,
  PanelRightClose,
  Pause,
  Pencil,
  Play,
  Plus,
  Redo,
  Scissors,
  Search,
  SkipBack,
  SkipForward,
  Sparkles,
  RefreshCw,
  Trash2,
  Undo,
  Upload,
  Volume2,
  VolumeX,
  X,
  ZoomIn,
  ZoomOut
} from "lucide-react";
import { EffectsPanel } from "@/components/effects-panel";
import { Alert, AlertDescription } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Checkbox } from "@/components/ui/checkbox";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Progress } from "@/components/ui/progress";
import { ResizableHandle, ResizablePanel, ResizablePanelGroup } from "@/components/ui/resizable";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue
} from "@/components/ui/select";
import { Slider } from "@/components/ui/slider";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { Textarea } from "@/components/ui/textarea";
import { useToast } from "@/components/ui/use-toast";
import { Skeleton } from "@/components/ui/skeleton";
import { BOX_API_URL, boxApiFetch, boxApiRequest, getApiErrorMessage } from "@/lib/box-api";
import { cn } from "@/lib/utils";
import type {
  ChaptersResponse,
  CreateCustomDocumentRequest,
  DocumentsResponse,
  GenerateContentRequest,
  GeneratedDocument,
  GenerationScenario,
  RenderJob,
  RenderJobResponse,
  RenderVideoRequest,
  ScenariosResponse,
  StreamEvent,
  Transcript,
  TranscriptResponse,
  UpdateDocumentRequest,
  VideoBackgroundState,
  VideoChapter,
  VideoEditSegment,
  VideoEditState,
  VideoEditStateResponse,
  VideoResponse,
  VideoZoomRegion
} from "@qreata-box/contracts";

interface EditStateClientProps {
  videoId: string;
}

type SideTab = "effects" | "transcript" | "documents";

type DocumentDrafts = Record<
  string,
  {
    title: string;
    content: string;
    isPublic: boolean;
  }
>;

interface EditorSnapshot {
  segments: VideoEditSegment[];
  zoomRegions: VideoZoomRegion[];
  background: VideoBackgroundState;
  videoPadding: number;
  videoBorderRadius: number;
}

const DEFAULT_BACKGROUND_COLOR = "#1a1a2e";
const PANEL_WIDTH_STORAGE_KEY = "qreata-box-edit-panel-width";
const DEFAULT_SNAPSHOT: EditorSnapshot = {
  segments: [],
  zoomRegions: [],
  background: { type: "solid", color: DEFAULT_BACKGROUND_COLOR },
  videoPadding: 0,
  videoBorderRadius: 16
};

const EPSILON = 0.01;

function createId(prefix: string) {
  if (typeof crypto !== "undefined" && "randomUUID" in crypto) {
    return `${prefix}_${crypto.randomUUID()}`;
  }

  return `${prefix}_${Math.random().toString(36).slice(2, 10)}`;
}

function cloneSnapshot(snapshot: EditorSnapshot): EditorSnapshot {
  return {
    segments: snapshot.segments.map((segment) => ({ ...segment })),
    zoomRegions: snapshot.zoomRegions.map((region) => ({ ...region })),
    background: { ...snapshot.background },
    videoPadding: snapshot.videoPadding,
    videoBorderRadius: snapshot.videoBorderRadius
  };
}

function formatTime(seconds: number) {
  if (!seconds || Number.isNaN(seconds) || !Number.isFinite(seconds)) {
    return "0:00";
  }

  const minutes = Math.floor(seconds / 60);
  const remainder = Math.floor(seconds % 60);
  return `${minutes}:${String(remainder).padStart(2, "0")}`;
}

function formatPreciseTime(seconds: number) {
  if (!seconds || Number.isNaN(seconds) || !Number.isFinite(seconds)) {
    return "0:00.00";
  }

  const minutes = Math.floor(seconds / 60);
  const remainder = Math.floor(seconds % 60);
  const milliseconds = Math.floor((seconds % 1) * 100);
  return `${minutes}:${String(remainder).padStart(2, "0")}.${String(milliseconds).padStart(2, "0")}`;
}

function clamp(value: number, min: number, max: number) {
  return Math.max(min, Math.min(max, value));
}

function formatDateTime(value: string) {
  return new Date(value).toLocaleString("ru-RU", {
    day: "2-digit",
    month: "short",
    hour: "2-digit",
    minute: "2-digit"
  });
}

function getTranscriptText(transcript: Transcript | null) {
  return transcript?.segments.map((segment) => segment.text).join(" ").trim() ?? "";
}

function buildTranscriptSrt(transcript: Transcript | null) {
  if (!transcript?.segments.length) {
    return "";
  }

  const formatSrtTime = (seconds: number) => {
    const hours = Math.floor(seconds / 3600);
    const minutes = Math.floor((seconds % 3600) / 60);
    const secs = Math.floor(seconds % 60);
    const milliseconds = Math.floor((seconds % 1) * 1000);
    return `${String(hours).padStart(2, "0")}:${String(minutes).padStart(2, "0")}:${String(secs).padStart(2, "0")},${String(
      milliseconds
    ).padStart(3, "0")}`;
  };

  return transcript.segments
    .map(
      (segment, index) =>
        `${index + 1}\n${formatSrtTime(segment.startTime)} --> ${formatSrtTime(segment.endTime)}\n${segment.text}`
    )
    .join("\n\n");
}

function getSegmentsDuration(segments: VideoEditSegment[]) {
  return segments.reduce((sum, segment) => sum + (segment.end - segment.start), 0);
}

function buildDefaultSegment(duration: number): VideoEditSegment[] {
  if (!Number.isFinite(duration) || duration <= 0) {
    return [];
  }

  return [{ id: createId("segment"), start: 0, end: duration }];
}

function hasMeaningfulChanges(snapshot: EditorSnapshot, originalDuration: number) {
  const hasSegmentChanges =
    snapshot.segments.length > 1 ||
    (snapshot.segments.length === 1 &&
      (snapshot.segments[0].start > EPSILON || Math.abs(snapshot.segments[0].end - originalDuration) > EPSILON));

  const hasBackgroundChanges =
    snapshot.background.type !== "solid" ||
    (snapshot.background.color ?? DEFAULT_BACKGROUND_COLOR) !== DEFAULT_BACKGROUND_COLOR;

  return (
    hasSegmentChanges ||
    snapshot.zoomRegions.length > 0 ||
    snapshot.videoPadding > 0 ||
    snapshot.videoBorderRadius !== 16 ||
    hasBackgroundChanges
  );
}

function isSegmentedPreview(snapshot: EditorSnapshot, originalDuration: number) {
  return (
    snapshot.segments.length > 1 ||
    (snapshot.segments.length === 1 &&
      (snapshot.segments[0].start > EPSILON || Math.abs(snapshot.segments[0].end - originalDuration) > EPSILON))
  );
}

function mapEditedTimeToSourceTime(editedTime: number, segments: VideoEditSegment[]) {
  let accumulated = 0;

  for (const segment of segments) {
    const segmentDuration = segment.end - segment.start;
    if (editedTime <= accumulated + segmentDuration) {
      return segment.start + Math.max(0, editedTime - accumulated);
    }
    accumulated += segmentDuration;
  }

  return segments[segments.length - 1]?.end ?? 0;
}

function mapSourceTimeToEditedTime(sourceTime: number, segments: VideoEditSegment[]) {
  let accumulated = 0;

  for (const segment of segments) {
    if (sourceTime < segment.start) {
      return accumulated;
    }

    if (sourceTime <= segment.end) {
      return accumulated + (sourceTime - segment.start);
    }

    accumulated += segment.end - segment.start;
  }

  return accumulated;
}

function getNextPlayableSourceTime(sourceTime: number, segments: VideoEditSegment[]) {
  for (const segment of segments) {
    if (sourceTime < segment.start) {
      return segment.start;
    }

    if (sourceTime >= segment.start && sourceTime <= segment.end) {
      return sourceTime;
    }
  }

  return null;
}

function calculateZoomState(regions: VideoZoomRegion[], currentTime: number) {
  const active = regions.find((region) => currentTime >= region.startTime && currentTime <= region.endTime);
  if (!active) {
    return { zoom: 1, x: 50, y: 50 };
  }

  return {
    zoom: active.zoom,
    x: active.x,
    y: active.y
  };
}

export function EditStateClient({ videoId }: EditStateClientProps) {
  const { toast } = useToast();
  const branding = useBranding();

  const videoRef = useRef<HTMLVideoElement | null>(null);
  const blurVideoRef = useRef<HTMLVideoElement | null>(null);
  const timelineRef = useRef<HTMLDivElement | null>(null);
  const autosaveTimerRef = useRef<number | null>(null);
  const skipAutosaveRef = useRef(true);
  const draggingRef = useRef<"playhead" | null>(null);
  const previewAnimationFrameRef = useRef<number | null>(null);
  const transcriptRecoveryRequestedRef = useRef(false);
  const chaptersRecoveryRequestedRef = useRef(false);

  const historyEntriesRef = useRef<EditorSnapshot[]>([]);
  const historyIndexRef = useRef(-1);

  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [status, setStatus] = useState("");
  const [videoStatus, setVideoStatus] = useState<string>("processing");

  const [title, setTitle] = useState("");
  const [editedTitle, setEditedTitle] = useState("");
  const [isEditingTitle, setIsEditingTitle] = useState(false);
  const [savingTitle, setSavingTitle] = useState(false);

  const [originalPlaybackUrl, setOriginalPlaybackUrl] = useState<string | null>(null);
  const [videoOwnerId, setVideoOwnerId] = useState("");
  const [viewerUserId, setViewerUserId] = useState("");
  const [originalDuration, setOriginalDuration] = useState(0);
  const [duration, setDuration] = useState(0);
  const [videoSize, setVideoSize] = useState({ width: 16, height: 9 });

  const [segments, setSegments] = useState<VideoEditSegment[]>([]);
  const [selectedSegmentId, setSelectedSegmentId] = useState<string | null>(null);
  const [zoomRegions, setZoomRegions] = useState<VideoZoomRegion[]>([]);
  const [selectedRegionId, setSelectedRegionId] = useState<string | null>(null);
  const [background, setBackground] = useState<VideoBackgroundState>(DEFAULT_SNAPSHOT.background);
  const [videoPadding, setVideoPadding] = useState(0);
  const [videoBorderRadius, setVideoBorderRadius] = useState(16);
  const [editorReady, setEditorReady] = useState(false);
  const [isSavingEditState, setIsSavingEditState] = useState(false);
  const [hasUnsavedChanges, setHasUnsavedChanges] = useState(false);
  const [canUndo, setCanUndo] = useState(false);
  const [canRedo, setCanRedo] = useState(false);

  const [isPlaying, setIsPlaying] = useState(false);
  const [currentTime, setCurrentTime] = useState(0);
  const [isMuted, setIsMuted] = useState(false);
  const [timelineZoom, setTimelineZoom] = useState(1);
  const [dragging, setDragging] = useState<"playhead" | null>(null);
  const [thumbnails, setThumbnails] = useState<string[]>([]);
  const [generatingThumbnails, setGeneratingThumbnails] = useState(false);

  const [isZoomMode, setIsZoomMode] = useState(false);
  const [isCreatingRegion, setIsCreatingRegion] = useState(false);
  const [newRegionStart, setNewRegionStart] = useState<number | null>(null);

  const [transcript, setTranscript] = useState<Transcript | null>(null);
  const [chapters, setChapters] = useState<VideoChapter[]>([]);
  const [scenarios, setScenarios] = useState<GenerationScenario[]>([]);
  const [selectedScenarioId, setSelectedScenarioId] = useState("");
  const [documents, setDocuments] = useState<GeneratedDocument[]>([]);
  const [documentDrafts, setDocumentDrafts] = useState<DocumentDrafts>({});
  const [streamedContent, setStreamedContent] = useState("");
  const [newDocumentTitle, setNewDocumentTitle] = useState("");
  const [newDocumentContent, setNewDocumentContent] = useState("");
  const [documentsLoading, setDocumentsLoading] = useState(false);
  const [documentsError, setDocumentsError] = useState("");
  const [transcriptSearchQuery, setTranscriptSearchQuery] = useState("");
  const [transcriptSearchOpen, setTranscriptSearchOpen] = useState(false);
  const [activeDocumentId, setActiveDocumentId] = useState<string | null>(null);
  const [isCreatingDocument, setIsCreatingDocument] = useState(false);
  const [isGeneratingTranscript, setIsGeneratingTranscript] = useState(false);
  const [isGeneratingChapters, setIsGeneratingChapters] = useState(false);
  const [isGeneratingDocument, setIsGeneratingDocument] = useState(false);
  const [generationError, setGenerationError] = useState("");
  const [savingDocumentId, setSavingDocumentId] = useState<string | null>(null);
  const [deletingDocumentId, setDeletingDocumentId] = useState<string | null>(null);
  const [copiedDocumentId, setCopiedDocumentId] = useState<string | null>(null);
  const [renderJob, setRenderJob] = useState<RenderJob | null>(null);
  const [panelCollapsed, setPanelCollapsed] = useState(false);
  const [defaultPanelSize, setDefaultPanelSize] = useState<number | undefined>(undefined);
  const [activeTab, setActiveTab] = useState<SideTab>("effects");

  const selectedRegion = useMemo(
    () => zoomRegions.find((region) => region.id === selectedRegionId) ?? null,
    [selectedRegionId, zoomRegions]
  );
  const selectedSegment = useMemo(
    () => segments.find((segment) => segment.id === selectedSegmentId) ?? null,
    [segments, selectedSegmentId]
  );

  const currentSnapshot = useMemo<EditorSnapshot>(
    () => ({
      segments,
      zoomRegions,
      background,
      videoPadding,
      videoBorderRadius
    }),
    [background, segments, videoBorderRadius, videoPadding, zoomRegions]
  );

  const totalSegmentsDuration = useMemo(() => getSegmentsDuration(segments), [segments]);
  const usesSegmentedPreview = useMemo(
    () => editorReady && originalDuration > 0 && isSegmentedPreview(currentSnapshot, originalDuration),
    [currentSnapshot, editorReady, originalDuration]
  );
  const currentZoom = useMemo(
    () => calculateZoomState(zoomRegions, currentTime),
    [currentTime, zoomRegions]
  );
  const previewAspectRatio = useMemo(
    () => (videoSize.width + videoPadding * 2) / Math.max(1, videoSize.height + videoPadding * 2),
    [videoPadding, videoSize.height, videoSize.width]
  );
  const previewMaxHeightVh = isZoomMode ? 52 : 60;
  const previewWidthStyle = `min(100%, calc(${previewMaxHeightVh}vh * ${previewAspectRatio}))`;
  const isOwner = Boolean(viewerUserId && videoOwnerId && viewerUserId === videoOwnerId);
  const hasSegmentChanges = useMemo(
    () =>
      segments.length > 1 ||
      (segments.length === 1 &&
        (segments[0].start > EPSILON || Math.abs(segments[0].end - originalDuration) > EPSILON)),
    [originalDuration, segments]
  );
  const hasEffectChanges = useMemo(
    () =>
      zoomRegions.length > 0 ||
      videoPadding > 0 ||
      videoBorderRadius !== 16 ||
      background.type !== "solid" ||
      (background.color ?? DEFAULT_BACKGROUND_COLOR) !== DEFAULT_BACKGROUND_COLOR,
    [background, videoBorderRadius, videoPadding, zoomRegions.length]
  );
  const hasChanges = hasSegmentChanges || hasEffectChanges;
  const filteredTranscriptSegments = useMemo(() => {
    if (!transcript?.segments.length) {
      return [];
    }

    const query = transcriptSearchQuery.trim().toLowerCase();
    if (!query) {
      return transcript.segments;
    }

    return transcript.segments.filter((segment) => segment.text.toLowerCase().includes(query));
  }, [transcript, transcriptSearchQuery]);
  const selectedScenario = useMemo(
    () => scenarios.find((scenario) => scenario.id === selectedScenarioId) ?? null,
    [scenarios, selectedScenarioId]
  );
  const selectedDocument = useMemo(
    () => documents.find((document) => document.id === activeDocumentId) ?? null,
    [activeDocumentId, documents]
  );

  const segmentLayouts = useMemo(() => {
    let previousDuration = 0;

    return segments.map((segment) => {
      const segmentDuration = segment.end - segment.start;
      const leftPct = totalSegmentsDuration > 0 ? (previousDuration / totalSegmentsDuration) * 100 : 0;
      const widthPct = totalSegmentsDuration > 0 ? (segmentDuration / totalSegmentsDuration) * 100 : 0;
      const startThumbIndex = originalDuration > 0 ? Math.floor((segment.start / originalDuration) * thumbnails.length) : 0;
      const endThumbIndex = originalDuration > 0 ? Math.ceil((segment.end / originalDuration) * thumbnails.length) : 0;
      const segmentThumbs = thumbnails.slice(startThumbIndex, endThumbIndex);

      previousDuration += segmentDuration;

      return {
        segment,
        leftPct,
        widthPct,
        isSelected: segment.id === selectedSegmentId,
        label: formatTime(segmentDuration),
        thumbnails: segmentThumbs
      };
    });
  }, [originalDuration, selectedSegmentId, segments, thumbnails, totalSegmentsDuration]);

  const timeMarkers = useMemo(() => {
    if (totalSegmentsDuration <= 0) {
      return [];
    }

    return Array.from({ length: Math.ceil(totalSegmentsDuration / 5) + 1 }, (_, index) => {
      const time = index * 5;
      if (time > totalSegmentsDuration) {
        return null;
      }

      return {
        key: time,
        label: formatTime(time),
        leftPct: (time / totalSegmentsDuration) * 100
      };
    }).filter((marker): marker is { key: number; label: string; leftPct: number } => marker !== null);
  }, [totalSegmentsDuration]);

  const playheadPct = totalSegmentsDuration > 0 ? (currentTime / totalSegmentsDuration) * 100 : 0;

  function syncHistoryFlags() {
    setCanUndo(historyIndexRef.current > 0);
    setCanRedo(historyIndexRef.current >= 0 && historyIndexRef.current < historyEntriesRef.current.length - 1);
  }

  const applySnapshot = useCallback((snapshot: EditorSnapshot) => {
    const cloned = cloneSnapshot(snapshot);
    setSegments(cloned.segments);
    setZoomRegions(cloned.zoomRegions);
    setBackground(cloned.background);
    setVideoPadding(cloned.videoPadding);
    setVideoBorderRadius(cloned.videoBorderRadius);
    setSelectedSegmentId((current) => (cloned.segments.some((segment) => segment.id === current) ? current : null));
    setSelectedRegionId((current) => (cloned.zoomRegions.some((region) => region.id === current) ? current : null));
  }, []);

  const resetHistory = useCallback((snapshot: EditorSnapshot) => {
    historyEntriesRef.current = [cloneSnapshot(snapshot)];
    historyIndexRef.current = 0;
    syncHistoryFlags();
  }, []);

  const recordHistory = useCallback((snapshot: EditorSnapshot) => {
    const nextSnapshot = cloneSnapshot(snapshot);
    const currentHistory = historyEntriesRef.current[historyIndexRef.current];

    if (currentHistory && JSON.stringify(currentHistory) === JSON.stringify(nextSnapshot)) {
      return;
    }

    const entries = historyEntriesRef.current.slice(0, historyIndexRef.current + 1);
    entries.push(nextSnapshot);
    historyEntriesRef.current = entries.slice(-100);
    historyIndexRef.current = historyEntriesRef.current.length - 1;
    syncHistoryFlags();
  }, []);

  const undoHistory = useCallback(() => {
    if (historyIndexRef.current <= 0) {
      return null;
    }

    historyIndexRef.current -= 1;
    syncHistoryFlags();
    return cloneSnapshot(historyEntriesRef.current[historyIndexRef.current]);
  }, []);

  const redoHistory = useCallback(() => {
    if (historyIndexRef.current >= historyEntriesRef.current.length - 1) {
      return null;
    }

    historyIndexRef.current += 1;
    syncHistoryFlags();
    return cloneSnapshot(historyEntriesRef.current[historyIndexRef.current]);
  }, []);

  function primeDocumentDrafts(items: GeneratedDocument[]) {
    const nextDrafts: DocumentDrafts = {};
    for (const item of items) {
      nextDrafts[item.id] = {
        title: item.title,
        content: item.content,
        isPublic: item.isPublic
      };
    }
    setDocumentDrafts(nextDrafts);
  }

  async function loadDocuments({ silent = false }: { silent?: boolean } = {}) {
    if (!silent) {
      setDocumentsLoading(true);
    }
    setDocumentsError("");

    try {
      const response = await boxApiFetch<DocumentsResponse>(`/api/ai/documents?videoId=${videoId}`);
      setDocuments(response.documents);
      primeDocumentDrafts(response.documents);
      setActiveDocumentId((current) => {
        if (current && response.documents.some((document) => document.id === current)) {
          return current;
        }
        return response.documents[0]?.id ?? null;
      });
    } catch (requestError) {
      setDocumentsError(getApiErrorMessage(requestError));
    } finally {
      if (!silent) {
        setDocumentsLoading(false);
      }
    }
  }

  async function loadTranscriptAndChapters() {
    const [transcriptResponse, chaptersResponse] = await Promise.all([
      boxApiFetch<TranscriptResponse>(`/api/videos/${videoId}/transcript`),
      boxApiFetch<ChaptersResponse>(`/api/videos/${videoId}/chapters`)
    ]);

    setTranscript(transcriptResponse.transcript);
    setChapters(chaptersResponse.chapters);
  }

  async function load() {
    setLoading(true);
    setError("");

    try {
      const [sessionResponse, videoResponse, editStateResponse, transcriptResponse, chaptersResponse, scenariosResponse, documentsResponse] = await Promise.all([
        boxApiFetch<{ authenticated: boolean; session: { user: { id: string } } | null }>("/api/auth/session"),
        boxApiFetch<VideoResponse>(`/api/videos/${videoId}`),
        boxApiFetch<VideoEditStateResponse>(`/api/videos/${videoId}/edit-state`),
        boxApiFetch<TranscriptResponse>(`/api/videos/${videoId}/transcript`),
        boxApiFetch<ChaptersResponse>(`/api/videos/${videoId}/chapters`),
        boxApiFetch<ScenariosResponse>("/api/ai/scenarios"),
        boxApiFetch<DocumentsResponse>(`/api/ai/documents?videoId=${videoId}`)
      ]);

      const playbackUrl =
        videoResponse.video.status === "ready"
          ? `${BOX_API_URL}/api/public/videos/${videoId}/stream`
          : videoResponse.video.playbackUrl
            ? `${BOX_API_URL}${videoResponse.video.playbackUrl}`
            : null;
      const loadedDuration = videoResponse.video.durationSeconds ?? 0;

      setViewerUserId(sessionResponse.session?.user.id ?? "");
      setVideoOwnerId(videoResponse.video.ownerUserId);
      setVideoStatus(videoResponse.video.status);
      setTitle(videoResponse.video.title);
      setEditedTitle(videoResponse.video.title);
      setOriginalPlaybackUrl(playbackUrl);
      setOriginalDuration(loadedDuration);
      setDuration(loadedDuration);
      setTranscript(transcriptResponse.transcript);
      setChapters(chaptersResponse.chapters);
      setScenarios(scenariosResponse.scenarios);
      setSelectedScenarioId((current) => current || scenariosResponse.scenarios[0]?.id || "");
      setDocuments(documentsResponse.documents);
      primeDocumentDrafts(documentsResponse.documents);
      setActiveDocumentId(documentsResponse.documents[0]?.id ?? null);
      setDocumentsError("");

      const loadedSnapshot: EditorSnapshot = editStateResponse.editState
        ? {
            segments: editStateResponse.editState.segments ?? buildDefaultSegment(loadedDuration),
            zoomRegions: editStateResponse.editState.zoomRegions ?? [],
            background: editStateResponse.editState.background ?? DEFAULT_SNAPSHOT.background,
            videoPadding: editStateResponse.editState.videoPadding ?? 0,
            videoBorderRadius: editStateResponse.editState.videoBorderRadius ?? 16
          }
        : {
            ...DEFAULT_SNAPSHOT,
            segments: buildDefaultSegment(loadedDuration)
          };

      skipAutosaveRef.current = true;
      applySnapshot(loadedSnapshot);
      resetHistory(loadedSnapshot);
      setEditorReady(true);
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    void load();
  }, [videoId]);

  useEffect(() => {
    if (videoStatus === "ready" || !videoId) {
      return;
    }

    const interval = window.setInterval(() => {
      void (async () => {
        try {
          const response = await boxApiFetch<VideoResponse>(`/api/videos/${videoId}`);
          setVideoStatus(response.video.status);
          if (response.video.status === "ready") {
            const url = `${BOX_API_URL}/api/public/videos/${videoId}/stream`;
            setOriginalPlaybackUrl(url);
            setOriginalDuration(response.video.durationSeconds ?? 0);
            setDuration(response.video.durationSeconds ?? 0);
            setTitle(response.video.title);
          }
        } catch {
          // ignore transient polling failures
        }
      })();
    }, 3000);

    return () => window.clearInterval(interval);
  }, [videoStatus, videoId]);

  useEffect(() => {
    if (typeof window === "undefined") {
      return;
    }

    const savedPanelSize = window.localStorage.getItem(PANEL_WIDTH_STORAGE_KEY);
    if (!savedPanelSize) {
      return;
    }

    const parsedSize = Number(savedPanelSize);
    if (Number.isFinite(parsedSize)) {
      setDefaultPanelSize(clamp(parsedSize, 20, 45));
    }
  }, []);

  useEffect(() => {
    if (typeof window === "undefined") {
      return;
    }

    if (defaultPanelSize !== undefined) {
      window.localStorage.setItem(PANEL_WIDTH_STORAGE_KEY, String(defaultPanelSize));
    }
  }, [defaultPanelSize]);

  useEffect(() => {
    if (!renderJob || (renderJob.status !== "pending" && renderJob.status !== "processing")) {
      return;
    }

    const interval = window.setInterval(() => {
      void (async () => {
        try {
          const response = await boxApiFetch<RenderJobResponse>(`/api/videos/render/${renderJob.id}`);
          setRenderJob(response.job);
        } catch {
          // Ignore transient polling failures while the editor stays open.
        }
      })();
    }, 2000);

    return () => window.clearInterval(interval);
  }, [renderJob]);

  useEffect(() => {
    const shouldPollTranscript = transcript?.status === "processing" || transcript?.status === "pending";
    if (!shouldPollTranscript) {
      return;
    }

    const interval = window.setInterval(() => {
      void loadTranscriptAndChapters().catch(() => undefined);
    }, 2000);

    return () => window.clearInterval(interval);
  }, [transcript?.status, videoId]);

  useEffect(() => {
    if (!editorReady || !originalPlaybackUrl || transcript || transcriptRecoveryRequestedRef.current) {
      return;
    }

    transcriptRecoveryRequestedRef.current = true;
    setStatus("Восстанавливаем транскрипт...");
    void generateTranscript().finally(() => {
      transcriptRecoveryRequestedRef.current = false;
    });
  }, [editorReady, originalPlaybackUrl, transcript]);

  useEffect(() => {
    const shouldRecoverChapters =
      editorReady &&
      transcript?.status === "completed" &&
      transcript.segments.length > 0 &&
      chapters.length === 0 &&
      !chaptersRecoveryRequestedRef.current;

    if (!shouldRecoverChapters) {
      return;
    }

    chaptersRecoveryRequestedRef.current = true;
    setStatus("Восстанавливаем главы...");
    void generateChapters().finally(() => {
      chaptersRecoveryRequestedRef.current = false;
    });
  }, [chapters.length, editorReady, transcript]);

  useEffect(() => {
    if (!editorReady || originalDuration <= 0) {
      return;
    }

    if (skipAutosaveRef.current) {
      skipAutosaveRef.current = false;
      return;
    }

    if (autosaveTimerRef.current) {
      window.clearTimeout(autosaveTimerRef.current);
    }

    setHasUnsavedChanges(true);

    autosaveTimerRef.current = window.setTimeout(() => {
      void (async () => {
        setIsSavingEditState(true);
        try {
          if (hasMeaningfulChanges(currentSnapshot, originalDuration)) {
            await boxApiFetch(`/api/videos/${videoId}/edit-state`, {
              method: "PUT",
              body: JSON.stringify({
                version: 2,
                segments: currentSnapshot.segments,
                zoomRegions: currentSnapshot.zoomRegions,
                background: currentSnapshot.background,
                videoPadding: currentSnapshot.videoPadding,
                videoBorderRadius: currentSnapshot.videoBorderRadius
              } satisfies Partial<VideoEditState>)
            });
          } else {
            await boxApiFetch(`/api/videos/${videoId}/edit-state`, { method: "DELETE" });
          }
          setHasUnsavedChanges(false);
        } catch (requestError) {
          setError(getApiErrorMessage(requestError));
        } finally {
          setIsSavingEditState(false);
        }
      })();
    }, 1200);

    return () => {
      if (autosaveTimerRef.current) {
        window.clearTimeout(autosaveTimerRef.current);
      }
    };
  }, [currentSnapshot, editorReady, originalDuration, videoId]);

  useEffect(() => {
    if (!originalPlaybackUrl || originalDuration <= 0) {
      return;
    }

    const playbackUrl = originalPlaybackUrl;
    let cancelled = false;
    const generatedUrls: string[] = [];

    async function generateThumbnails() {
      setGeneratingThumbnails(true);
      try {
        const previewVideo = document.createElement("video");
        previewVideo.src = playbackUrl;
        previewVideo.preload = "metadata";
        previewVideo.muted = true;
        previewVideo.playsInline = true;

        await new Promise<void>((resolvePromise, rejectPromise) => {
          const onReady = () => {
            cleanup();
            resolvePromise();
          };
          const onError = () => {
            cleanup();
            rejectPromise(new Error("Не удалось подготовить thumbnails."));
          };
          const cleanup = () => {
            previewVideo.removeEventListener("loadeddata", onReady);
            previewVideo.removeEventListener("loadedmetadata", onReady);
            previewVideo.removeEventListener("error", onError);
          };
          previewVideo.addEventListener("loadeddata", onReady, { once: true });
          previewVideo.addEventListener("loadedmetadata", onReady, { once: true });
          previewVideo.addEventListener("error", onError, { once: true });
        });

        const canvas = document.createElement("canvas");
        canvas.width = 160;
        canvas.height = 90;
        const context = canvas.getContext("2d");
        if (!context) {
          throw new Error("Canvas context unavailable");
        }

        const count = Math.min(24, Math.max(8, Math.ceil(originalDuration / 15)));
        const nextThumbs: string[] = [];

        for (let index = 0; index < count; index += 1) {
          if (cancelled) {
            return;
          }

          const targetTime = clamp((originalDuration / count) * index, 0, Math.max(0, originalDuration - 0.05));
          await new Promise<void>((resolvePromise) => {
            const onSeeked = () => {
              previewVideo.removeEventListener("seeked", onSeeked);
              resolvePromise();
            };
            previewVideo.addEventListener("seeked", onSeeked, { once: true });
            previewVideo.currentTime = targetTime;
          });

          context.drawImage(previewVideo, 0, 0, canvas.width, canvas.height);
          const blob = await new Promise<Blob | null>((resolvePromise) => canvas.toBlob(resolvePromise, "image/jpeg", 0.55));
          if (!blob) {
            continue;
          }

          const objectUrl = URL.createObjectURL(blob);
          generatedUrls.push(objectUrl);
          nextThumbs.push(objectUrl);
        }

        if (!cancelled) {
          setThumbnails((current) => {
            current.forEach((url) => URL.revokeObjectURL(url));
            return nextThumbs;
          });
        }
      } catch {
        // Keep timeline usable even if thumbnail extraction fails.
      } finally {
        if (!cancelled) {
          setGeneratingThumbnails(false);
        }
      }
    }

    void generateThumbnails();

    return () => {
      cancelled = true;
      generatedUrls.forEach((url) => URL.revokeObjectURL(url));
    };
  }, [originalDuration, originalPlaybackUrl]);

  useEffect(() => {
    const video = videoRef.current;
    if (!video || !originalPlaybackUrl) {
      return;
    }

    const handleTimeUpdate = () => {
      if (draggingRef.current) {
        return;
      }

      let nextTime = video.currentTime;
      if (usesSegmentedPreview) {
        const nextPlayable = getNextPlayableSourceTime(video.currentTime, segments);
        if (nextPlayable === null) {
          video.pause();
          nextTime = totalSegmentsDuration;
        } else if (Math.abs(nextPlayable - video.currentTime) > 0.05) {
          video.currentTime = nextPlayable;
          return;
        } else {
          nextTime = mapSourceTimeToEditedTime(video.currentTime, segments);
        }
      }

      if (previewAnimationFrameRef.current !== null) {
        return;
      }

      previewAnimationFrameRef.current = window.requestAnimationFrame(() => {
        previewAnimationFrameRef.current = null;
        setCurrentTime(nextTime);
      });
    };

    const handleLoadedMetadata = () => {
      if (video.duration && Number.isFinite(video.duration)) {
        setVideoSize({ width: video.videoWidth || 16, height: video.videoHeight || 9 });
        if (originalDuration <= 0) {
          const durationFromVideo = video.duration;
          setOriginalDuration(durationFromVideo);
          const fallbackSnapshot = { ...DEFAULT_SNAPSHOT, segments: buildDefaultSegment(durationFromVideo) };
          skipAutosaveRef.current = true;
          applySnapshot(fallbackSnapshot);
          resetHistory(fallbackSnapshot);
          setEditorReady(true);
          setDuration(durationFromVideo);
        } else {
          setDuration(usesSegmentedPreview ? totalSegmentsDuration : video.duration);
        }
      }
    };

    const handlePlay = () => setIsPlaying(true);
    const handlePause = () => setIsPlaying(false);

    video.addEventListener("timeupdate", handleTimeUpdate);
    video.addEventListener("loadedmetadata", handleLoadedMetadata);
    video.addEventListener("durationchange", handleLoadedMetadata);
    video.addEventListener("play", handlePlay);
    video.addEventListener("pause", handlePause);

    if (video.readyState >= 1) {
      handleLoadedMetadata();
    }

    return () => {
      video.removeEventListener("timeupdate", handleTimeUpdate);
      video.removeEventListener("loadedmetadata", handleLoadedMetadata);
      video.removeEventListener("durationchange", handleLoadedMetadata);
      video.removeEventListener("play", handlePlay);
      video.removeEventListener("pause", handlePause);
      if (previewAnimationFrameRef.current !== null) {
        window.cancelAnimationFrame(previewAnimationFrameRef.current);
        previewAnimationFrameRef.current = null;
      }
    };
  }, [
    applySnapshot,
    editorReady,
    originalDuration,
    originalPlaybackUrl,
    resetHistory,
    segments,
    totalSegmentsDuration,
    usesSegmentedPreview
  ]);

  useEffect(() => {
    const source = videoRef.current;
    const blur = blurVideoRef.current;
    if (!source || !blur || background.type !== "blur") {
      return;
    }

    if (Math.abs(blur.currentTime - source.currentTime) > 0.08) {
      blur.currentTime = source.currentTime;
    }

    if (source.paused) {
      blur.pause();
    } else {
      void blur.play().catch(() => undefined);
    }
  }, [background.type, currentTime, isPlaying]);

  useEffect(() => {
    draggingRef.current = dragging;
    if (!dragging) {
      return;
    }

    const handleMove = (event: MouseEvent) => {
      if (dragging !== "playhead") {
        return;
      }
      seekTo(getTimeFromX(event.clientX));
    };

    const handleUp = () => setDragging(null);

    document.addEventListener("mousemove", handleMove);
    document.addEventListener("mouseup", handleUp);

    return () => {
      document.removeEventListener("mousemove", handleMove);
      document.removeEventListener("mouseup", handleUp);
    };
  }, [dragging]);

  useEffect(() => {
    const handleKeyDown = (event: KeyboardEvent) => {
      const target = event.target as HTMLElement | null;
      const isEditable = Boolean(
        target &&
          (target.isContentEditable ||
            target.tagName === "INPUT" ||
            target.tagName === "TEXTAREA" ||
            target.tagName === "SELECT")
      );

      if (isEditable) {
        return;
      }

      const hasModifier = event.metaKey || event.ctrlKey;
      const key = event.key.toLowerCase();

      if (hasModifier && key === "z") {
        event.preventDefault();
        if (event.shiftKey) {
          const snapshot = redoHistory();
          if (snapshot) {
            applySnapshot(snapshot);
          }
        } else {
          const snapshot = undoHistory();
          if (snapshot) {
            applySnapshot(snapshot);
          }
        }
        return;
      }

      if (hasModifier && key === "y") {
        event.preventDefault();
        const snapshot = redoHistory();
        if (snapshot) {
          applySnapshot(snapshot);
        }
        return;
      }

      if (event.key === " ") {
        event.preventDefault();
        togglePlay();
        return;
      }

      if (event.key === "ArrowLeft") {
        event.preventDefault();
        seekTo(currentTime - (event.shiftKey ? 10 : 5));
        return;
      }

      if (event.key === "ArrowRight") {
        event.preventDefault();
        seekTo(currentTime + (event.shiftKey ? 10 : 5));
        return;
      }

      if (key === "s" && !isZoomMode) {
        event.preventDefault();
        splitAtPlayhead();
        return;
      }

      if (key === "m") {
        event.preventDefault();
        toggleMute();
        return;
      }

      if (event.key === "Escape") {
        event.preventDefault();
        setIsCreatingRegion(false);
        setNewRegionStart(null);
        setSelectedSegmentId(null);
        setSelectedRegionId(null);
        return;
      }

      if ((event.key === "Delete" || event.key === "Backspace") && selectedSegmentId && !isZoomMode && segments.length > 1) {
        event.preventDefault();
        void deleteSelectedSegment();
      }

      if ((event.key === "Delete" || event.key === "Backspace") && selectedRegionId && isZoomMode) {
        event.preventDefault();
        deleteZoomRegion(selectedRegionId);
      }
    };

    window.addEventListener("keydown", handleKeyDown);
    return () => window.removeEventListener("keydown", handleKeyDown);
  }, [applySnapshot, currentTime, isZoomMode, redoHistory, segments.length, selectedRegionId, selectedSegmentId, undoHistory]);

  function getTimeFromX(clientX: number) {
    const timeline = timelineRef.current;
    if (!timeline || totalSegmentsDuration <= 0) {
      return 0;
    }

    const rect = timeline.getBoundingClientRect();
    const x = clientX - rect.left + timeline.scrollLeft;
    return clamp((x / timeline.scrollWidth) * totalSegmentsDuration, 0, totalSegmentsDuration);
  }

  function seekTo(nextEditedTime: number) {
    const video = videoRef.current;
    const clamped = clamp(nextEditedTime, 0, duration || totalSegmentsDuration || originalDuration || 0);
    setCurrentTime(clamped);

    if (!video) {
      return;
    }

    if (usesSegmentedPreview) {
      video.currentTime = mapEditedTimeToSourceTime(clamped, segments);
    } else {
      video.currentTime = clamped;
    }
  }

  function togglePlay() {
    const video = videoRef.current;
    if (!video) {
      return;
    }

    if (video.paused) {
      void video.play().catch(() => undefined);
      return;
    }

    video.pause();
  }

  function toggleMute() {
    const video = videoRef.current;
    if (!video) {
      return;
    }

    const nextMutedState = !video.muted;
    video.muted = nextMutedState;
    setIsMuted(nextMutedState);
  }

  function splitAtPlayhead() {
    if (!segments.length) {
      return;
    }

    let accumulated = 0;
    let targetIndex = -1;
    let splitPoint = 0;

    for (let index = 0; index < segments.length; index += 1) {
      const segment = segments[index];
      const segmentDuration = segment.end - segment.start;
      if (currentTime >= accumulated && currentTime < accumulated + segmentDuration) {
        targetIndex = index;
        splitPoint = segment.start + (currentTime - accumulated);
        break;
      }
      accumulated += segmentDuration;
    }

    if (targetIndex < 0) {
      return;
    }

    const targetSegment = segments[targetIndex];
    if (splitPoint - targetSegment.start < 0.5 || targetSegment.end - splitPoint < 0.5) {
      toast({
        variant: "destructive",
        title: "Слишком близко к краю",
        description: "Разрез можно поставить только внутри сегмента."
      });
      return;
    }

    const nextSegments = [...segments];
    nextSegments.splice(
      targetIndex,
      1,
      { id: createId("segment"), start: targetSegment.start, end: splitPoint },
      { id: createId("segment"), start: splitPoint, end: targetSegment.end }
    );

    const nextSnapshot = { ...currentSnapshot, segments: nextSegments };
    applySnapshot(nextSnapshot);
    recordHistory(nextSnapshot);
    setSelectedSegmentId(null);
  }

  async function deleteSelectedSegment() {
    if (!selectedSegmentId || segments.length <= 1) {
      return;
    }

    const nextSegments = segments.filter((segment) => segment.id !== selectedSegmentId);
    const nextSnapshot = { ...currentSnapshot, segments: nextSegments };
    applySnapshot(nextSnapshot);
    recordHistory(nextSnapshot);
    setSelectedSegmentId(null);
    seekTo(0);
  }

  function startCreatingRegion() {
    setNewRegionStart(currentTime);
    setIsCreatingRegion(true);
    setSelectedRegionId(null);
  }

  function cancelCreatingRegion() {
    setNewRegionStart(null);
    setIsCreatingRegion(false);
  }

  function finishCreatingRegion(x = 50, y = 50) {
    if (newRegionStart === null) {
      return;
    }

    const startTime = Math.min(newRegionStart, currentTime);
    const endTime = Math.max(newRegionStart, currentTime);
    if (endTime - startTime < 0.5) {
      toast({
        variant: "destructive",
        title: "Слишком короткий zoom",
        description: "Минимальная длина zoom-региона — 0.5 секунды."
      });
      cancelCreatingRegion();
      return;
    }

    const region: VideoZoomRegion = {
      id: createId("zoom"),
      startTime,
      endTime,
      zoom: 2,
      x,
      y,
      easeIn: 0.3,
      easeOut: 0.3
    };

    const nextRegions = [...zoomRegions, region].sort((left, right) => left.startTime - right.startTime);
    const nextSnapshot = { ...currentSnapshot, zoomRegions: nextRegions };
    applySnapshot(nextSnapshot);
    recordHistory(nextSnapshot);
    setSelectedRegionId(region.id);
    cancelCreatingRegion();
  }

  function updateRegion(regionId: string, patch: Partial<VideoZoomRegion>, record = false) {
    const nextRegions = zoomRegions
      .map((region) => (region.id === regionId ? { ...region, ...patch } : region))
      .sort((left, right) => left.startTime - right.startTime);
    const nextSnapshot = { ...currentSnapshot, zoomRegions: nextRegions };
    applySnapshot(nextSnapshot);
    if (record) {
      recordHistory(nextSnapshot);
    }
  }

  function updateZoomRegion(regionId: string, patch: Partial<VideoZoomRegion>) {
    updateRegion(regionId, patch, false);
  }

  function commitZoomRegion(regionId: string, patch: Partial<VideoZoomRegion>) {
    updateRegion(regionId, patch, true);
  }

  function deleteZoomRegion(regionId: string) {
    const nextRegions = zoomRegions.filter((region) => region.id !== regionId);
    const nextSnapshot = { ...currentSnapshot, zoomRegions: nextRegions };
    applySnapshot(nextSnapshot);
    recordHistory(nextSnapshot);
    if (selectedRegionId === regionId) {
      setSelectedRegionId(null);
    }
  }

  function updateSnapshotField(field: keyof Omit<EditorSnapshot, "segments" | "zoomRegions">, value: VideoBackgroundState | number) {
    const nextSnapshot = {
      ...currentSnapshot,
      [field]: value
    } as EditorSnapshot;
    applySnapshot(nextSnapshot);
    recordHistory(nextSnapshot);
  }

  function handleBackgroundChange(nextBackground: VideoBackgroundState) {
    updateSnapshotField("background", nextBackground);
  }

  function handleVideoPaddingChange(nextPadding: number) {
    updateSnapshotField("videoPadding", nextPadding);
  }

  function handleVideoBorderRadiusChange(nextRadius: number) {
    updateSnapshotField("videoBorderRadius", nextRadius);
  }

  function handleUndo() {
    const snapshot = undoHistory();
    if (snapshot) {
      applySnapshot(snapshot);
    }
  }

  function handleRedo() {
    const snapshot = redoHistory();
    if (snapshot) {
      applySnapshot(snapshot);
    }
  }

  function handlePanelResize(layout: number[]) {
    if (layout.length > 1) {
      setDefaultPanelSize(clamp(layout[1], 20, 45));
    }
  }

  function startEditingTitle() {
    setEditedTitle(title);
    setIsEditingTitle(true);
  }

  function cancelEditingTitle() {
    setEditedTitle(title);
    setIsEditingTitle(false);
  }

  async function saveTitle() {
    const nextTitle = editedTitle.trim();
    if (!nextTitle) {
      return;
    }

    setSavingTitle(true);
    setError("");

    try {
      const response = await boxApiFetch<VideoResponse>(`/api/videos/${videoId}`, {
        method: "PATCH",
        body: JSON.stringify({ title: nextTitle })
      });
      setTitle(response.video.title);
      setEditedTitle(response.video.title);
      setIsEditingTitle(false);
      setStatus("Название обновлено.");
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
    } finally {
      setSavingTitle(false);
    }
  }

  async function generateTranscript() {
    setIsGeneratingTranscript(true);
    setStatus("Создаём транскрипт...");
    setError("");

    try {
      const response = await boxApiFetch<TranscriptResponse>(`/api/videos/${videoId}/transcript`, { method: "POST" });
      setTranscript(response.transcript);
      setStatus("Транскрипт готов.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setIsGeneratingTranscript(false);
    }
  }

  async function generateChapters() {
    setIsGeneratingChapters(true);
    setStatus("Создаём главы...");
    setError("");

    try {
      const response = await boxApiFetch<ChaptersResponse>(`/api/videos/${videoId}/chapters`, { method: "POST" });
      setChapters(response.chapters);
      setStatus("Главы обновлены.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setIsGeneratingChapters(false);
    }
  }

  async function generateDocument() {
    if (!selectedScenarioId) {
      setError("Сначала выберите сценарий.");
      return;
    }

    setStatus("Генерируем документ...");
    setError("");
    setStreamedContent("");
    setGenerationError("");
    setIsGeneratingDocument(true);

    try {
      const response = await boxApiRequest("/api/ai/generate", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ videoId, scenarioId: selectedScenarioId } satisfies GenerateContentRequest)
      });

      if (!response.ok) {
        throw new Error(await response.text());
      }

      const reader = response.body?.getReader();
      if (!reader) {
        throw new Error("Не удалось прочитать поток генерации.");
      }

      const decoder = new TextDecoder();
      let buffer = "";

      while (true) {
        const { done, value } = await reader.read();
        if (done) {
          break;
        }

        buffer += decoder.decode(value, { stream: true });
        const events = buffer.split("\n\n");
        buffer = events.pop() ?? "";

        for (const rawEvent of events) {
          const line = rawEvent
            .split("\n")
            .map((item) => item.trim())
            .find((item) => item.startsWith("data:"));

          if (!line) {
            continue;
          }

          const event = JSON.parse(line.slice(5).trim()) as StreamEvent;
          if (event.type === "start") {
            setStatus(`Генерируем: ${event.scenarioName}`);
          }
          if (event.type === "chunk") {
            setStreamedContent((current) => current + event.content);
          }
          if (event.type === "done") {
            setStreamedContent(event.document.content);
            await loadDocuments({ silent: true });
            setActiveDocumentId(event.document.id);
            setIsCreatingDocument(false);
            setStatus("Документ создан.");
          }
          if (event.type === "error") {
            throw new Error(event.error);
          }
        }
      }
    } catch (requestError) {
      setStatus("");
      const message = getApiErrorMessage(requestError);
      setError(message);
      setGenerationError(message);
    } finally {
      setIsGeneratingDocument(false);
    }
  }

  async function createCustomDocument() {
    setStatus("Создаём пользовательский документ...");
    setError("");
    setDocumentsError("");

    try {
      const response = await boxApiFetch<{ document: GeneratedDocument }>("/api/ai/documents", {
        method: "POST",
        body: JSON.stringify({
          videoId,
          title: newDocumentTitle || "Пользовательский документ",
          content: newDocumentContent,
          isPublic: false
        } satisfies CreateCustomDocumentRequest)
      });
      setNewDocumentTitle("");
      setNewDocumentContent("");
      setIsCreatingDocument(false);
      await loadDocuments({ silent: true });
      setActiveDocumentId(response.document.id);
      setStatus("Пользовательский документ создан.");
    } catch (requestError) {
      setStatus("");
      const message = getApiErrorMessage(requestError);
      setError(message);
      setDocumentsError(message);
    }
  }

  function setDocumentDraft(documentId: string, patch: Partial<DocumentDrafts[string]>) {
    setDocumentDrafts((current) => ({
      ...current,
      [documentId]: {
        title: current[documentId]?.title ?? "",
        content: current[documentId]?.content ?? "",
        isPublic: current[documentId]?.isPublic ?? false,
        ...patch
      }
    }));
  }

  async function saveDocument(documentId: string) {
    const draft = documentDrafts[documentId];
    if (!draft) {
      return;
    }

    setStatus("Сохраняем документ...");
    setError("");
    setSavingDocumentId(documentId);
    setDocumentsError("");

    try {
      await boxApiFetch(`/api/ai/documents/${documentId}`, {
        method: "PATCH",
        body: JSON.stringify({
          title: draft.title,
          content: draft.content,
          isPublic: draft.isPublic
        } satisfies UpdateDocumentRequest)
      });
      await loadDocuments({ silent: true });
      setStatus("Документ сохранён.");
    } catch (requestError) {
      setStatus("");
      const message = getApiErrorMessage(requestError);
      setError(message);
      setDocumentsError(message);
    } finally {
      setSavingDocumentId(null);
    }
  }

  async function deleteDocument(documentId: string) {
    setStatus("Удаляем документ...");
    setError("");
    setDeletingDocumentId(documentId);
    setDocumentsError("");

    try {
      await boxApiFetch(`/api/ai/documents/${documentId}`, { method: "DELETE" });
      setActiveDocumentId((current) => (current === documentId ? null : current));
      await loadDocuments({ silent: true });
      setStatus("Документ удалён.");
    } catch (requestError) {
      setStatus("");
      const message = getApiErrorMessage(requestError);
      setError(message);
      setDocumentsError(message);
    } finally {
      setDeletingDocumentId(null);
    }
  }

  async function copyTranscriptText() {
    const transcriptText = getTranscriptText(transcript);
    if (!transcriptText) {
      return;
    }

    try {
      await navigator.clipboard.writeText(transcriptText);
      toast({ title: "Скопировано", description: "Текст транскрипта скопирован." });
    } catch {
      setError("Не удалось скопировать транскрипт.");
    }
  }

  function downloadTranscript() {
    const srt = buildTranscriptSrt(transcript);
    if (!srt) {
      return;
    }

    const blob = new Blob([srt], { type: "text/plain;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = `${title || "transcript"}.srt`;
    link.click();
    URL.revokeObjectURL(url);
  }

  async function copyDocument(document: GeneratedDocument) {
    try {
      await navigator.clipboard.writeText(document.content);
      setCopiedDocumentId(document.id);
      toast({ title: "Скопировано", description: "Документ скопирован в буфер обмена." });
      window.setTimeout(() => {
        setCopiedDocumentId((current) => (current === document.id ? null : current));
      }, 1600);
    } catch {
      setError("Не удалось скопировать документ.");
    }
  }

  async function saveToCloud() {
    if (!hasMeaningfulChanges(currentSnapshot, originalDuration)) {
      setError("Сначала внесите изменения.");
      return;
    }

    setStatus("Запускаем серверный рендер...");
    setError("");

    try {
      const createResponse = await boxApiFetch<{ jobId: string }>("/api/videos/render", {
        method: "POST",
        body: JSON.stringify({
          videoId,
          segments: currentSnapshot.segments,
          zoomRegions: currentSnapshot.zoomRegions,
          background: currentSnapshot.background,
          videoPadding: currentSnapshot.videoPadding,
          videoBorderRadius: currentSnapshot.videoBorderRadius
        } satisfies RenderVideoRequest)
      });

      const jobResponse = await boxApiFetch<RenderJobResponse>(`/api/videos/render/${createResponse.jobId}`);
      setRenderJob(jobResponse.job);
      setStatus("Рендер запущен.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  async function downloadVideo() {
    const path = renderJob?.status === "completed" && renderJob.outputPlaybackUrl ? renderJob.outputPlaybackUrl : `/api/videos/${videoId}/stream`;

    try {
      const response = await boxApiRequest(path);
      if (!response.ok) {
        throw new Error("Не удалось скачать видео.");
      }

      const blob = await response.blob();
      const objectUrl = URL.createObjectURL(blob);
      const anchor = document.createElement("a");
      anchor.href = objectUrl;
      anchor.download = `${title || "qreata-edit"}.mp4`;
      document.body.appendChild(anchor);
      anchor.click();
      document.body.removeChild(anchor);
      URL.revokeObjectURL(objectUrl);
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
    }
  }

  function resetToOriginal() {
    const resetSnapshot = {
      ...DEFAULT_SNAPSHOT,
      segments: buildDefaultSegment(originalDuration)
    };
    applySnapshot(resetSnapshot);
    resetHistory(resetSnapshot);
    skipAutosaveRef.current = true;
    setCurrentTime(0);
    setSelectedSegmentId(null);
    setSelectedRegionId(null);
    setIsCreatingRegion(false);
    setNewRegionStart(null);
  }

  function handleVideoClick(event: React.MouseEvent<HTMLVideoElement>) {
    if (!isZoomMode || !videoRef.current) {
      return;
    }

    const rect = videoRef.current.getBoundingClientRect();
    const x = ((event.clientX - rect.left) / rect.width) * 100;
    const y = ((event.clientY - rect.top) / rect.height) * 100;

    if (isCreatingRegion) {
      finishCreatingRegion(x, y);
      return;
    }

    if (selectedRegionId) {
      updateRegion(selectedRegionId, { x, y }, true);
    }
  }

  const isCloudSaving = renderJob?.status === "processing" || renderJob?.status === "pending";

  if (loading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-gradient-to-b from-qreata-primary-50 to-white">
        <Loader2 className="h-8 w-8 animate-spin text-rose-400" />
      </div>
    );
  }

  if (error && !originalPlaybackUrl) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-gradient-to-b from-qreata-primary-50 to-white px-6">
        <div className="max-w-xl rounded-3xl border border-rose-200 bg-white p-8 shadow-xl">
          <h1 className="text-xl font-semibold text-qreata-dark">Редактор недоступен</h1>
          <p className="mt-3 text-sm text-slate-600">{error}</p>
          <Link href="/my-videos" className="mt-6 inline-flex text-sm font-medium text-rose-500 hover:text-rose-600">
            Вернуться в библиотеку
          </Link>
        </div>
      </div>
    );
  }

  if (viewerUserId && !isOwner) {
    return (
      <div className="min-h-screen bg-gradient-to-b from-qreata-primary-50 to-white p-8">
        <Alert className="mx-auto max-w-lg">
          <AlertDescription>Нет доступа к редактированию</AlertDescription>
        </Alert>
      </div>
    );
  }

  if (!originalPlaybackUrl) {
    return (
      <div className="h-screen bg-gradient-to-b from-qreata-primary-50 to-white flex flex-col overflow-hidden">
        <header className="flex-shrink-0 border-b border-slate-100 bg-white/80 px-3 py-2 backdrop-blur-xl sm:px-4 sm:py-3">
          <div className="mx-auto flex max-w-7xl items-center justify-between gap-2">
            <Link href="/my-videos" className="flex items-center gap-2">
              <Image src={branding.logoUrl} alt={branding.productName} width={32} height={32} className="rounded-lg" />
              <span className="hidden text-lg font-semibold text-qreata-dark sm:inline">{branding.productName}</span>
            </Link>
            <h1 className="max-w-md truncate text-sm font-medium text-qreata-dark">{title || "Видео"}</h1>
            <div className="w-24" />
          </div>
        </header>
        <div className="flex flex-1 items-center justify-center">
          <div className="space-y-6 text-center">
            <div className="relative mx-auto h-24 w-24">
              <div className="absolute inset-0 rounded-full bg-gradient-to-br from-rose-400/20 to-orange-400/20 animate-pulse" />
              <div className="absolute inset-2 rounded-full bg-gradient-to-br from-rose-400/30 to-orange-400/30 animate-pulse" style={{ animationDelay: "150ms" }} />
              <div className="absolute inset-4 flex items-center justify-center rounded-full bg-white">
                <div className="h-8 w-8 rounded-full border-2 border-rose-400 border-t-transparent animate-spin" />
              </div>
            </div>
            <div className="space-y-2">
              <h2 className="text-xl font-semibold text-qreata-dark">Видео обрабатывается</h2>
              <p className="max-w-sm text-sm text-muted-foreground">
                Подождите немного, видео скоро будет готово к редактированию. Страница обновится автоматически.
              </p>
            </div>
            <div className="flex items-center justify-center gap-1.5">
              <div className="h-2 w-2 rounded-full bg-rose-400 animate-bounce" style={{ animationDelay: "0ms" }} />
              <div className="h-2 w-2 rounded-full bg-rose-400 animate-bounce" style={{ animationDelay: "150ms" }} />
              <div className="h-2 w-2 rounded-full bg-rose-400 animate-bounce" style={{ animationDelay: "300ms" }} />
            </div>
            {videoStatus !== "ready" ? <p className="text-xs text-slate-500">Статус: {videoStatus}</p> : null}
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="flex h-screen flex-col overflow-hidden bg-gradient-to-b from-qreata-primary-50 to-white">
      <header className="flex-shrink-0 border-b border-slate-100 bg-white/80 px-3 py-2 backdrop-blur-xl sm:px-4 sm:py-3">
        <div className="mx-auto flex max-w-7xl items-center justify-between gap-2">
          <div className="flex min-w-0 items-center gap-2 sm:gap-4">
            <Link href="/my-videos" className="flex flex-shrink-0 items-center gap-2">
              <Image src={branding.logoUrl} alt={branding.productName} width={32} height={32} className="rounded-lg" />
              <span className="hidden text-lg font-semibold text-qreata-dark sm:inline">{branding.productName}</span>
            </Link>
            <div className="hidden h-6 w-px bg-slate-200 sm:block" />
            <Button variant="ghost" size="sm" className="hidden text-slate-600 hover:text-qreata-dark sm:flex" asChild>
              <Link href={`/share/${videoId}`}>
                <ArrowLeft className="mr-2 h-4 w-4" />
                Назад
              </Link>
            </Button>
            <Button variant="ghost" size="icon" className="text-slate-600 hover:text-qreata-dark sm:hidden" asChild>
              <Link href={`/share/${videoId}`}>
                <ArrowLeft className="h-4 w-4" />
              </Link>
            </Button>
            {isEditingTitle ? (
              <div className="flex items-center gap-2">
                <Input
                  value={editedTitle}
                  onChange={(event) => setEditedTitle(event.target.value)}
                  className="h-8 w-40 text-sm font-medium text-qreata-dark sm:w-64"
                  placeholder="Название видео"
                  autoFocus
                  onKeyDown={(event) => {
                    if (event.key === "Enter") {
                      void saveTitle();
                    }
                    if (event.key === "Escape") {
                      cancelEditingTitle();
                    }
                  }}
                  disabled={savingTitle}
                />
                <Button
                  variant="ghost"
                  size="icon"
                  className="h-8 w-8 text-green-600 hover:bg-green-50 hover:text-green-700"
                  onClick={() => void saveTitle()}
                  disabled={savingTitle || !editedTitle.trim()}
                >
                  {savingTitle ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}
                </Button>
                <Button
                  variant="ghost"
                  size="icon"
                  className="h-8 w-8 text-slate-500 hover:text-qreata-dark"
                  onClick={cancelEditingTitle}
                  disabled={savingTitle}
                >
                  <X className="h-4 w-4" />
                </Button>
              </div>
            ) : (
              <button
                type="button"
                className="group flex max-w-[120px] items-center gap-2 truncate text-left text-sm font-medium text-qreata-dark hover:text-qreata-dark sm:max-w-md sm:text-base"
                onClick={startEditingTitle}
                title="Нажмите чтобы переименовать"
              >
                <span className="truncate">{title || "Видео"}</span>
                <Pencil className="hidden h-4 w-4 text-slate-400 transition-opacity group-hover:opacity-100 sm:block sm:opacity-0" />
              </button>
            )}
            {hasChanges ? (
              <span className="hidden items-center gap-1 text-xs text-slate-500 sm:inline-flex">
                {isSavingEditState ? (
                  <>
                    <Loader2 className="h-3 w-3 animate-spin" />
                    <span>Сохранение...</span>
                  </>
                ) : hasUnsavedChanges ? (
                  <span className="text-amber-500">●</span>
                ) : (
                  <span className="text-green-500">✓ Сохранено</span>
                )}
              </span>
            ) : null}
          </div>

          <div className="flex items-center gap-1 sm:gap-2">
            <Button
              variant="outline"
              size="icon"
              className="h-8 w-8 border-slate-200 text-slate-600 hover:text-qreata-dark"
              onClick={handleUndo}
              disabled={!canUndo || isCloudSaving}
              title="Отменить (Cmd/Ctrl+Z)"
            >
              <Undo className="h-4 w-4" />
            </Button>
            <Button
              variant="outline"
              size="icon"
              className="h-8 w-8 border-slate-200 text-slate-600 hover:text-qreata-dark"
              onClick={handleRedo}
              disabled={!canRedo || isCloudSaving}
              title="Повторить (Cmd/Ctrl+Shift+Z)"
            >
              <Redo className="h-4 w-4" />
            </Button>
            {hasChanges ? (
              <>
                <Button
                  variant="outline"
                  size="sm"
                  className="hidden border-slate-200 text-slate-600 hover:text-qreata-dark sm:inline-flex"
                  onClick={() => void downloadVideo()}
                >
                  <Download className="mr-2 h-4 w-4" />
                  Скачать
                </Button>
                <Button
                  variant="outline"
                  size="icon"
                  className="h-8 w-8 border-slate-200 text-slate-600 hover:text-qreata-dark sm:hidden"
                  onClick={() => void downloadVideo()}
                >
                  <Download className="h-4 w-4" />
                </Button>
                <Button
                  variant="outline"
                  size="sm"
                  className="hidden border-slate-200 text-slate-600 hover:text-qreata-dark sm:inline-flex"
                  onClick={resetToOriginal}
                >
                  <Undo className="mr-2 h-4 w-4" />
                  Сбросить
                </Button>
                <Button
                  variant="outline"
                  size="icon"
                  className="h-8 w-8 border-slate-200 text-slate-600 hover:text-qreata-dark sm:hidden"
                  onClick={resetToOriginal}
                >
                  <Undo className="h-4 w-4" />
                </Button>
              </>
            ) : null}
            <Button
              size="sm"
              className="bg-gradient-to-br from-rose-400 to-orange-400 text-white shadow-lg hover:from-rose-500 hover:to-orange-500"
              onClick={() => void saveToCloud()}
              disabled={!hasChanges || isCloudSaving}
              title={!hasChanges ? "Сначала внесите изменения" : undefined}
            >
              {isCloudSaving ? <Loader2 className="h-4 w-4 animate-spin sm:mr-2" /> : <Upload className="h-4 w-4 sm:mr-2" />}
              <span className="hidden sm:inline">{isCloudSaving ? `${renderJob?.progress ?? 0}%` : "В облако"}</span>
            </Button>
            <Button
              variant="ghost"
              size="icon"
              className="hidden text-slate-500 hover:text-qreata-dark lg:inline-flex"
              onClick={() => setPanelCollapsed((current) => !current)}
            >
              {panelCollapsed ? <PanelRight className="h-4 w-4" /> : <PanelRightClose className="h-4 w-4" />}
            </Button>
          </div>
        </div>
      </header>

      <ResizablePanelGroup direction="horizontal" className="min-h-0 flex-1" onLayout={handlePanelResize}>
        <ResizablePanel defaultSize={panelCollapsed ? 100 : 100 - (defaultPanelSize ?? 30)} minSize={panelCollapsed ? 100 : 55}>
          <section className="flex min-h-0 flex-col">
          <div className="flex min-h-0 flex-1 items-center justify-center p-3 sm:p-4">
            <div
              className="relative max-w-full"
              style={{
                width: previewWidthStyle,
                maxWidth: "100%",
                maxHeight: `${previewMaxHeightVh}vh`,
                aspectRatio: `${videoSize.width + videoPadding * 2} / ${videoSize.height + videoPadding * 2}`
              }}
            >
              <div
                className="absolute inset-0"
                style={{
                  background:
                    background.type === "solid"
                      ? background.color
                      : background.type === "gradient"
                        ? `linear-gradient(${background.gradientAngle ?? 135}deg, ${background.gradientFrom ?? "#fb7185"}, ${background.gradientTo ?? "#f97316"})`
                        : background.type === "image" && background.imageUrl
                          ? `url(${background.imageUrl}) center/cover`
                          : "transparent"
                }}
              />

              {background.type === "blur" && originalPlaybackUrl ? (
                <video
                  ref={blurVideoRef}
                  src={originalPlaybackUrl}
                  className="absolute inset-0 h-full w-full object-cover"
                  style={{ filter: `blur(${background.blurAmount ?? 20}px)`, transform: "scale(1.1)" }}
                  muted
                  playsInline
                />
              ) : null}

              <div
                className="absolute inset-0 z-10 flex items-center justify-center overflow-hidden"
                style={{
                  top: videoPadding,
                  left: videoPadding,
                  right: videoPadding,
                  bottom: videoPadding,
                  borderRadius: videoBorderRadius
                }}
              >
                {originalPlaybackUrl ? (
                  <video
                    ref={videoRef}
                    src={originalPlaybackUrl}
                    className={cn("block max-h-full max-w-full", isZoomMode ? "cursor-crosshair" : "cursor-pointer")}
                    style={{
                      borderRadius: videoBorderRadius,
                      transform:
                        currentZoom.zoom > 1
                          ? `scale(${currentZoom.zoom}) translate(${50 - currentZoom.x}%, ${50 - currentZoom.y}%)`
                          : undefined,
                      transformOrigin: "center center",
                      transition: isPlaying ? "transform 0.08s linear" : "transform 0.2s ease-out"
                    }}
                    onClick={isZoomMode ? handleVideoClick : togglePlay}
                    muted={isMuted}
                    playsInline
                  />
                ) : null}

                {isZoomMode && selectedRegion ? (
                  <div
                    className="pointer-events-none absolute h-6 w-6 text-violet-500 drop-shadow-lg"
                    style={{
                      left: `${selectedRegion.x}%`,
                      top: `${selectedRegion.y}%`,
                      transform: "translate(-50%, -50%)"
                    }}
                  >
                    <Focus className="h-6 w-6" />
                  </div>
                ) : null}
              </div>

              <div className="absolute inset-0 z-20 flex items-center justify-center opacity-0 transition-opacity hover:opacity-100">
                <Button
                  variant="ghost"
                  size="icon"
                  className="h-16 w-16 rounded-full bg-white/80 text-qreata-dark shadow-lg hover:bg-white"
                  onClick={togglePlay}
                >
                  {isPlaying ? <Pause className="h-7 w-7" /> : <Play className="ml-1 h-7 w-7" />}
                </Button>
              </div>

              <div className="absolute left-1/2 top-3 z-20 hidden -translate-x-1/2 items-center gap-2 rounded-full bg-black/55 px-2.5 py-1 text-[10px] font-medium text-white shadow md:flex">
                <span>
                  <kbd className="rounded bg-white/15 px-1 py-0.5 font-mono">Space</kbd> Play
                </span>
                <span>
                  <kbd className="rounded bg-white/15 px-1 py-0.5 font-mono">S</kbd> Split
                </span>
                <span>
                  <kbd className="rounded bg-white/15 px-1 py-0.5 font-mono">Ctrl/Cmd+Z</kbd> Undo
                </span>
              </div>

              <div className="absolute bottom-3 left-3 z-20 rounded-xl bg-white/90 px-3 py-1.5 text-sm font-mono text-qreata-dark shadow">
                {formatPreciseTime(currentTime)} / {formatTime(duration || totalSegmentsDuration || originalDuration)}
              </div>

              {hasSegmentChanges ? (
                <div className="absolute left-3 top-3 z-20 rounded-xl bg-gradient-to-br from-rose-400 to-orange-400 px-3 py-1.5 text-xs font-medium text-white shadow">
                  {segments.length} сегм. • {formatTime(totalSegmentsDuration || originalDuration)}
                </div>
              ) : null}

              {currentZoom.zoom > 1 ? (
                <div className="absolute bottom-3 right-3 z-20 rounded-xl bg-violet-500/95 px-3 py-1.5 text-xs font-medium text-white shadow">
                  {Math.round(currentZoom.zoom * 100)}%
                </div>
              ) : null}

              {isZoomMode ? (
                <div className="absolute right-3 top-3 z-20 rounded-xl bg-violet-500 px-3 py-1.5 text-xs font-medium text-white shadow">
                  {isCreatingRegion ? "Перемотай к концу zoom-региона" : "Кликни по видео для точки фокуса"}
                </div>
              ) : null}
            </div>
          </div>

          <div className="border-t border-slate-100 bg-white shadow-lg shadow-slate-100/50">
            <div className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-100 px-3 py-3 sm:px-4">
              <div className="flex flex-wrap items-center gap-2">
                <div className="rounded-lg bg-muted p-0.5">
                  <Button variant={!isZoomMode ? "default" : "ghost"} size="sm" className="h-8 text-xs" onClick={() => setIsZoomMode(false)}>
                    <Scissors className="mr-1 h-3.5 w-3.5" />
                    Обрезка
                  </Button>
                  <Button variant={isZoomMode ? "default" : "ghost"} size="sm" className="h-8 text-xs" onClick={() => setIsZoomMode(true)}>
                    <Focus className="mr-1 h-3.5 w-3.5" />
                    Zoom
                  </Button>
                </div>

                {!isZoomMode ? (
                  <>
                    <Button variant="outline" size="sm" className="h-8 text-xs sm:text-sm" onClick={splitAtPlayhead}>
                      <Scissors className="mr-2 h-4 w-4" />
                      Разрезать
                    </Button>
                    {selectedSegment ? (
                      <>
                        <span className="text-xs text-slate-500 sm:text-sm">
                          Выбран: <span className="font-mono text-qreata-dark">{formatPreciseTime(selectedSegment.start)}</span>
                          <span className="mx-1 text-slate-400">→</span>
                          <span className="font-mono text-qreata-dark">{formatPreciseTime(selectedSegment.end)}</span>
                          <span className="ml-2 text-slate-400">({formatTime(selectedSegment.end - selectedSegment.start)})</span>
                        </span>
                        <Button variant="destructive" size="sm" className="h-8 text-xs sm:text-sm" onClick={() => void deleteSelectedSegment()}>
                          <Trash2 className="mr-2 h-4 w-4" />
                          Удалить
                        </Button>
                        <Button variant="ghost" size="sm" className="h-8 text-xs sm:text-sm" onClick={() => setSelectedSegmentId(null)}>
                          Отмена
                        </Button>
                      </>
                    ) : (
                      <span className="text-xs text-slate-500 sm:text-sm">Кликни по сегменту, чтобы выделить его</span>
                    )}
                  </>
                ) : (
                  <>
                    {!isCreatingRegion ? (
                      <Button variant="outline" size="sm" className="h-8 text-xs sm:text-sm" onClick={startCreatingRegion}>
                        <Plus className="mr-2 h-4 w-4" />
                        Начать zoom
                      </Button>
                    ) : (
                      <>
                        <span className="text-xs text-violet-600 sm:text-sm">Начало: {formatTime(newRegionStart ?? 0)}</span>
                        <Button size="sm" className="h-8 bg-violet-500 text-xs text-white hover:bg-violet-600 sm:text-sm" onClick={() => finishCreatingRegion(50, 50)}>
                          <Check className="mr-2 h-4 w-4" />
                          Завершить
                        </Button>
                        <Button variant="ghost" size="sm" className="h-8 text-xs sm:text-sm" onClick={cancelCreatingRegion}>
                          <X className="mr-2 h-4 w-4" />
                          Отмена
                        </Button>
                      </>
                    )}
                    {selectedRegion ? (
                      <>
                        <span className="text-xs text-violet-600 sm:text-sm">
                          {formatTime(selectedRegion.startTime)} → {formatTime(selectedRegion.endTime)}
                        </span>
                        <div className="hidden items-center gap-2 sm:flex">
                          <Label className="text-xs text-slate-500">Zoom:</Label>
                          <Slider
                            value={[selectedRegion.zoom]}
                            min={1.2}
                            max={4}
                            step={0.1}
                            className="w-20"
                            onValueChange={([value]: number[]) => updateZoomRegion(selectedRegion.id, { zoom: value })}
                            onValueCommit={([value]: number[]) => commitZoomRegion(selectedRegion.id, { zoom: value })}
                          />
                          <span className="w-10 text-xs text-slate-600">{Math.round(selectedRegion.zoom * 100)}%</span>
                        </div>
                        <Button
                          size="sm"
                          variant="outline"
                          className="h-8 border-red-200 text-xs text-red-500 hover:bg-red-50"
                          onClick={() => deleteZoomRegion(selectedRegion.id)}
                        >
                          <Trash2 className="mr-1 h-4 w-4" />
                          Удалить
                        </Button>
                      </>
                    ) : null}
                  </>
                )}
              </div>

              <div className="flex items-center gap-2 justify-end">
                {renderJob && (renderJob.status === "pending" || renderJob.status === "processing") ? (
                  <>
                    <Progress value={renderJob.progress} className="h-2 w-16 sm:w-24" />
                    <span className="text-xs text-slate-500">{renderJob.progress}%</span>
                  </>
                ) : null}
                <Button variant="ghost" size="icon" className="h-7 w-7 text-slate-400 hover:text-qreata-dark" onClick={() => setTimelineZoom(Math.max(1, timelineZoom - 0.25))}>
                  <ZoomOut className="h-4 w-4" />
                </Button>
                <span className="w-8 text-center text-xs text-slate-400">{Math.round(timelineZoom * 100)}%</span>
                <Button variant="ghost" size="icon" className="h-7 w-7 text-slate-400 hover:text-qreata-dark" onClick={() => setTimelineZoom(Math.min(4, timelineZoom + 0.25))}>
                  <ZoomIn className="h-4 w-4" />
                </Button>
              </div>
            </div>

            <div className="overflow-x-auto px-3 py-3 sm:px-4" ref={timelineRef}>
              <div
                className="relative h-20 cursor-pointer select-none overflow-hidden rounded-xl bg-slate-100"
                style={{ width: `${100 * timelineZoom}%`, minWidth: "100%" }}
                onClick={(event) => {
                  const target = event.target as HTMLElement;
                  if (target.closest("[data-segment]")) {
                    return;
                  }
                  seekTo(getTimeFromX(event.clientX));
                }}
              >
                <div className="absolute inset-0 flex opacity-30">
                  {generatingThumbnails ? (
                    <div className="flex h-full w-full items-center justify-center">
                      <Loader2 className="h-5 w-5 animate-spin text-slate-400" />
                    </div>
                  ) : thumbnails.length ? (
                    thumbnails.map((thumb, index) => (
                      <div key={index} className="h-full flex-1 bg-cover bg-center" style={{ backgroundImage: `url(${thumb})` }} />
                    ))
                  ) : null}
                </div>

                {segmentLayouts.map((layout) => (
                  <div
                    key={layout.segment.id}
                    data-segment
                    className={cn(
                      "absolute bottom-1 top-1 cursor-pointer overflow-hidden rounded-lg transition-all",
                      layout.isSelected ? "ring-2 ring-rose-500 ring-offset-2 ring-offset-slate-100 z-10" : "hover:ring-2 hover:ring-slate-300"
                    )}
                    style={{
                      left: `${layout.leftPct}%`,
                      width: `calc(${layout.widthPct}% - 2px)`,
                      marginLeft: "1px"
                    }}
                    onClick={(event) => {
                      event.stopPropagation();
                      setSelectedSegmentId((current) => (current === layout.segment.id ? null : layout.segment.id));
                    }}
                  >
                    <div className="absolute inset-0 flex">
                      {layout.thumbnails.length ? (
                        layout.thumbnails.map((thumb, index) => (
                          <div key={index} className="h-full flex-1 bg-cover bg-center" style={{ backgroundImage: `url(${thumb})` }} />
                        ))
                      ) : (
                        <div className="h-full w-full bg-slate-200" />
                      )}
                    </div>
                    <div className={cn("absolute inset-0", layout.isSelected ? "bg-rose-500/20" : "bg-transparent hover:bg-white/10")} />
                    <div className={cn("absolute bottom-1 left-1 rounded px-1.5 py-0.5 text-[10px] font-medium", layout.isSelected ? "bg-rose-500 text-white" : "bg-black/50 text-white")}>
                      {layout.label}
                    </div>
                    <div className={cn("absolute inset-y-0 left-0 w-1", layout.isSelected ? "bg-rose-500" : "bg-slate-400/50")} />
                    <div className={cn("absolute inset-y-0 right-0 w-1", layout.isSelected ? "bg-rose-500" : "bg-slate-400/50")} />
                  </div>
                ))}

                <div
                  className="absolute bottom-0 top-0 z-20 w-0.5 cursor-ew-resize bg-qreata-dark"
                  style={{ left: `${playheadPct}%` }}
                  onMouseDown={(event) => {
                    event.preventDefault();
                    setDragging("playhead");
                  }}
                >
                  <div className="absolute -top-1 left-1/2 h-3 w-3 -translate-x-1/2 rotate-45 rounded-sm bg-qreata-dark" />
                </div>

                <div className="pointer-events-none absolute bottom-0 left-0 right-0 h-4">
                  {timeMarkers.map((marker) => (
                    <div key={marker.key} className="absolute bottom-0 flex flex-col items-center" style={{ left: `${marker.leftPct}%` }}>
                      <div className="h-1.5 w-px bg-slate-400/50" />
                      <span className="text-[8px] font-mono text-slate-400">{marker.label}</span>
                    </div>
                  ))}
                </div>
              </div>

              {isZoomMode ? (
                <div
                  className="relative mt-3 h-10 cursor-pointer rounded-lg bg-violet-50"
                  style={{ width: `${100 * timelineZoom}%`, minWidth: "100%" }}
                  onClick={(event) => {
                    const rect = event.currentTarget.getBoundingClientRect();
                    const time = ((event.clientX - rect.left) / rect.width) * totalSegmentsDuration;
                    seekTo(time);
                  }}
                >
                  {zoomRegions.map((region) => {
                    const startPct = totalSegmentsDuration > 0 ? (region.startTime / totalSegmentsDuration) * 100 : 0;
                    const endPct = totalSegmentsDuration > 0 ? (region.endTime / totalSegmentsDuration) * 100 : 0;
                    const isSelected = region.id === selectedRegionId;

                    return (
                      <button
                        key={region.id}
                        type="button"
                        className={cn(
                          "absolute inset-y-1 rounded-md border px-2 text-left text-[11px] font-medium transition-all",
                          isSelected
                            ? "border-violet-500 bg-violet-500 text-white shadow"
                            : "border-violet-200 bg-violet-100 text-violet-700 hover:bg-violet-200"
                        )}
                        style={{ left: `${startPct}%`, width: `${Math.max(3, endPct - startPct)}%` }}
                        onClick={(event) => {
                          event.stopPropagation();
                          setSelectedRegionId((current) => (current === region.id ? null : region.id));
                        }}
                      >
                        {Math.round(region.zoom * 100)}%
                      </button>
                    );
                  })}
                </div>
              ) : null}

              <div className="mt-3 flex items-center justify-center gap-1 border-t border-slate-100 px-2 py-2 sm:px-4">
                <Button variant="ghost" size="icon" className="h-8 w-8 text-slate-400 hover:text-qreata-dark" onClick={() => seekTo(0)}>
                  <SkipBack className="h-4 w-4" />
                </Button>
                <Button variant="ghost" size="icon" className="hidden h-8 w-8 text-slate-400 hover:text-qreata-dark sm:flex" onClick={() => seekTo(currentTime - 5)}>
                  <ChevronLeft className="h-4 w-4" />
                </Button>
                <Button
                  variant="outline"
                  size="icon"
                  className="h-10 w-10 rounded-full border-slate-200 text-qreata-dark hover:bg-slate-50"
                  onClick={togglePlay}
                >
                  {isPlaying ? <Pause className="h-4 w-4" /> : <Play className="ml-0.5 h-4 w-4" />}
                </Button>
                <Button variant="ghost" size="icon" className="hidden h-8 w-8 text-slate-400 hover:text-qreata-dark sm:flex" onClick={() => seekTo(currentTime + 5)}>
                  <ChevronRight className="h-4 w-4" />
                </Button>
                <Button
                  variant="ghost"
                  size="icon"
                  className="h-8 w-8 text-slate-400 hover:text-qreata-dark"
                  onClick={() => seekTo(duration || totalSegmentsDuration || originalDuration)}
                >
                  <SkipForward className="h-4 w-4" />
                </Button>
                <div className="mx-1 h-6 w-px bg-slate-200 sm:mx-2" />
                <Button variant="ghost" size="icon" className="h-8 w-8 text-slate-400 hover:text-qreata-dark" onClick={toggleMute}>
                  {isMuted ? <VolumeX className="h-4 w-4" /> : <Volume2 className="h-4 w-4" />}
                </Button>
                <span className="ml-1 hidden font-mono text-xs text-slate-500 sm:inline">
                  {formatPreciseTime(currentTime)}
                </span>
              </div>
            </div>
          </div>

          {(status || error) ? (
            <div className={cn("border-t px-4 py-2 text-sm", error ? "border-rose-200 bg-rose-50 text-rose-600" : "border-emerald-200 bg-emerald-50 text-emerald-700")}>
              {error || status}
            </div>
          ) : null}
          </section>
        </ResizablePanel>

        {!panelCollapsed ? (
          <ResizableHandle withHandle className="hidden bg-border transition-colors hover:bg-primary/20 lg:flex" />
        ) : null}

        {!panelCollapsed ? (
          <ResizablePanel
            defaultSize={defaultPanelSize ?? 30}
            minSize={22}
            maxSize={45}
            className="hidden border-l border-slate-100 bg-white lg:block"
          >
            <aside className="hidden min-h-0 bg-white lg:flex lg:h-full lg:flex-col">
              <Tabs value={activeTab} onValueChange={(value) => setActiveTab(value as SideTab)} className="flex h-full min-h-0 flex-col">
              <div className="flex items-center justify-between border-b border-slate-100 px-3 py-2">
                <TabsList className="grid w-full grid-cols-3">
                  <TabsTrigger value="effects">Эффекты</TabsTrigger>
                  <TabsTrigger value="transcript">Текст</TabsTrigger>
                  <TabsTrigger value="documents">AI</TabsTrigger>
                </TabsList>
              </div>

              <TabsContent value="effects" className="mt-0 min-h-0 flex-1 overflow-hidden">
                <EffectsPanel
                  zoomRegions={zoomRegions}
                  selectedRegionId={selectedRegionId}
                  onSelectRegion={setSelectedRegionId}
                  onUpdateRegion={updateZoomRegion}
                  onCommitRegion={commitZoomRegion}
                  onDeleteRegion={deleteZoomRegion}
                  background={background}
                  onBackgroundChange={handleBackgroundChange}
                  videoPadding={videoPadding}
                  onVideoPaddingChange={handleVideoPaddingChange}
                  videoBorderRadius={videoBorderRadius}
                  onVideoBorderRadiusChange={handleVideoBorderRadiusChange}
                />
              </TabsContent>

              <TabsContent value="transcript" className="mt-0 min-h-0 flex-1 overflow-y-auto p-4">
                <div className="space-y-4">
                  <div className="rounded-3xl border border-slate-200 bg-white shadow-sm">
                    <div className="border-b border-slate-100 p-4">
                      <div className="flex items-start justify-between gap-3">
                        <div className="space-y-1">
                          <div className="flex items-center gap-2">
                            <h3 className="text-sm font-semibold text-qreata-dark">Транскрипт</h3>
                            <Badge variant="outline" className="rounded-full border-slate-200 bg-slate-50 text-[11px] text-slate-600">
                              {transcript?.status === "completed"
                                ? `${transcript.segments.length} сегм.`
                                : transcript?.status === "processing"
                                  ? "в обработке"
                                  : transcript?.status === "error"
                                    ? "ошибка"
                                    : "ожидание"}
                            </Badge>
                          </div>
                          <p className="text-xs text-slate-500">
                            {transcript?.status === "processing"
                              ? "Транскрипт создаётся автоматически, как и в SaaS."
                              : transcript?.status === "completed"
                                ? "Сегменты синхронизированы с таймлайном и доступны для поиска."
                                : "После обработки видео здесь появятся сегменты речи и главы."}
                          </p>
                        </div>
                        <div className="flex shrink-0 items-center gap-2">
                          <Button variant="outline" size="sm" onClick={() => void generateTranscript()} disabled={isGeneratingTranscript}>
                            {isGeneratingTranscript ? <Loader2 className="mr-2 h-4 w-4 animate-spin" /> : <RefreshCw className="mr-2 h-4 w-4" />}
                            {isGeneratingTranscript ? "Создаём..." : "Транскрибировать"}
                          </Button>
                          <Button
                            variant="outline"
                            size="sm"
                            onClick={() => void generateChapters()}
                            disabled={transcript?.status !== "completed" || isGeneratingChapters}
                          >
                            {isGeneratingChapters ? <Loader2 className="mr-2 h-4 w-4 animate-spin" /> : null}
                            {isGeneratingChapters ? "Создаём..." : "Главы"}
                          </Button>
                        </div>
                      </div>
                      <div className="mt-3 flex flex-wrap items-center gap-2">
                        <Button variant="ghost" size="sm" className="h-8 px-2 text-slate-600" onClick={() => setTranscriptSearchOpen((current) => !current)}>
                          <Search className="mr-2 h-4 w-4" />
                          Поиск
                        </Button>
                        <Button
                          variant="ghost"
                          size="sm"
                          className="h-8 px-2 text-slate-600"
                          onClick={() => void copyTranscriptText()}
                          disabled={!transcript?.segments.length}
                        >
                          <Copy className="mr-2 h-4 w-4" />
                          Копировать
                        </Button>
                        <Button
                          variant="ghost"
                          size="sm"
                          className="h-8 px-2 text-slate-600"
                          onClick={downloadTranscript}
                          disabled={!transcript?.segments.length}
                        >
                          <Download className="mr-2 h-4 w-4" />
                          SRT
                        </Button>
                      </div>
                      {transcriptSearchOpen ? (
                        <div className="mt-3 flex items-center gap-2">
                          <Input
                            value={transcriptSearchQuery}
                            onChange={(event) => setTranscriptSearchQuery(event.target.value)}
                            placeholder="Поиск по тексту..."
                            className="h-9 rounded-xl border-slate-200"
                          />
                          <Button
                            variant="ghost"
                            size="icon"
                            className="h-9 w-9 shrink-0 text-slate-500"
                            onClick={() => {
                              setTranscriptSearchQuery("");
                              setTranscriptSearchOpen(false);
                            }}
                          >
                            <X className="h-4 w-4" />
                          </Button>
                        </div>
                      ) : null}
                    </div>

                    {transcript?.status === "processing" ? (
                      <div className="flex flex-col items-center justify-center gap-3 px-6 py-16 text-center">
                        <div className="flex h-12 w-12 items-center justify-center rounded-full bg-rose-50 text-rose-500">
                          <Loader2 className="h-6 w-6 animate-spin" />
                        </div>
                        <div className="space-y-1">
                          <p className="text-sm font-medium text-qreata-dark">Создаём транскрипт</p>
                          <p className="text-xs text-slate-500">Это займёт несколько минут. Главы появятся автоматически следом.</p>
                        </div>
                      </div>
                    ) : transcript?.status === "error" ? (
                      <div className="p-4">
                        <Alert className="border-rose-200 bg-rose-50 text-rose-700">
                          <AlertDescription className="flex items-start gap-3">
                            <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
                            <span>{transcript.errorMessage || "Не удалось создать транскрипт. Попробуй повторить позже."}</span>
                          </AlertDescription>
                        </Alert>
                      </div>
                    ) : !transcript || transcript.status === "pending" ? (
                      <div className="flex flex-col items-center justify-center gap-3 px-6 py-16 text-center">
                        <div className="flex h-12 w-12 items-center justify-center rounded-full bg-slate-100 text-slate-400">
                          <FileText className="h-6 w-6" />
                        </div>
                        <div className="space-y-1">
                          <p className="text-sm font-medium text-qreata-dark">Транскрипт ещё не готов</p>
                          <p className="text-xs text-slate-500">Как только обработка завершится, текст и главы появятся здесь автоматически.</p>
                        </div>
                      </div>
                    ) : transcript.segments.length === 0 ? (
                      <div className="flex flex-col items-center justify-center gap-3 px-6 py-16 text-center">
                        <div className="flex h-12 w-12 items-center justify-center rounded-full bg-slate-100 text-slate-400">
                          <FileText className="h-6 w-6" />
                        </div>
                        <div className="space-y-1">
                          <p className="text-sm font-medium text-qreata-dark">Речь не найдена</p>
                          <p className="text-xs text-slate-500">В этом видео пока нет распознанных сегментов.</p>
                        </div>
                      </div>
                    ) : (
                      <>
                        <div className="border-b border-slate-100 px-4 py-3">
                          <div className="flex items-center justify-between gap-3">
                            <strong className="text-sm text-qreata-dark">Сегменты</strong>
                            {transcriptSearchQuery ? (
                              <span className="text-xs text-slate-500">Найдено: {filteredTranscriptSegments.length}</span>
                            ) : null}
                          </div>
                        </div>
                        <div className="max-h-[38vh] overflow-y-auto">
                          {filteredTranscriptSegments.length ? (
                            filteredTranscriptSegments.map((segment) => {
                              const isActive = currentTime >= segment.startTime && currentTime <= segment.endTime;
                              return (
                                <button
                                  key={segment.id}
                                  type="button"
                                  className={cn(
                                    "flex w-full items-start gap-3 border-b border-slate-100 px-4 py-3 text-left transition-colors last:border-b-0",
                                    isActive ? "bg-rose-50/80" : "hover:bg-slate-50"
                                  )}
                                  onClick={() => seekTo(segment.startTime)}
                                >
                                  <span className="rounded-full bg-slate-100 px-2 py-1 text-[11px] font-medium text-slate-600">
                                    {formatTime(segment.startTime)}
                                  </span>
                                  <span className="line-clamp-4 text-sm leading-6 text-slate-700">{segment.text}</span>
                                </button>
                              );
                            })
                          ) : (
                            <div className="px-4 py-8 text-center text-sm text-slate-500">Ничего не найдено по этому запросу.</div>
                          )}
                        </div>
                      </>
                    )}
                  </div>

                  <div className="rounded-3xl border border-slate-200 bg-white shadow-sm">
                    <div className="border-b border-slate-100 px-4 py-3">
                      <div className="flex items-center justify-between gap-3">
                        <strong className="text-sm text-qreata-dark">Главы</strong>
                        <Badge variant="outline" className="rounded-full border-slate-200 bg-slate-50 text-[11px] text-slate-600">
                          {chapters.length || 0}
                        </Badge>
                      </div>
                    </div>
                    <div className="max-h-[24vh] overflow-y-auto">
                      {transcript?.status === "processing" ? (
                        <div className="space-y-3 p-4">
                          <Skeleton className="h-16 rounded-2xl" />
                          <Skeleton className="h-16 rounded-2xl" />
                          <Skeleton className="h-16 rounded-2xl" />
                        </div>
                      ) : chapters.length ? (
                        chapters.map((chapter) => (
                          <button
                            key={chapter.id}
                            type="button"
                            className="flex w-full items-start justify-between gap-3 border-b border-slate-100 px-4 py-3 text-left transition-colors last:border-b-0 hover:bg-slate-50"
                            onClick={() => seekTo(chapter.startTime)}
                          >
                            <div className="min-w-0">
                              <strong className="block truncate text-sm text-qreata-dark">{chapter.title}</strong>
                              <span className="mt-1 block text-xs leading-5 text-slate-500">{chapter.summary ?? "Краткое описание появится после генерации глав."}</span>
                            </div>
                            <span className="rounded-full bg-slate-100 px-2 py-1 text-[11px] font-medium text-slate-600">
                              {formatTime(chapter.startTime)}
                            </span>
                          </button>
                        ))
                      ) : (
                        <div className="px-4 py-8 text-center text-sm text-slate-500">Главы появятся автоматически после готовности транскрипта.</div>
                      )}
                    </div>
                  </div>
                </div>
              </TabsContent>

              <TabsContent value="documents" className="mt-0 min-h-0 flex-1 overflow-y-auto p-4">
                <div className="space-y-4">
                  <div className="rounded-3xl border border-slate-200 bg-white shadow-sm">
                    <div className="border-b border-slate-100 p-4">
                      <div className="flex items-start justify-between gap-3">
                        <div className="space-y-1">
                          <div className="flex items-center gap-2">
                            <h3 className="text-sm font-semibold text-qreata-dark">AI-генерация</h3>
                            <Badge variant="outline" className="rounded-full border-rose-200 bg-rose-50 text-[11px] text-rose-600">
                              {selectedScenario?.name ?? "Сценарий"}
                            </Badge>
                          </div>
                          <p className="text-xs text-slate-500">Документы генерируются из текущего транскрипта и сразу сохраняются в библиотеку видео.</p>
                        </div>
                        <Sparkles className="mt-0.5 h-4 w-4 text-rose-500" />
                      </div>
                    </div>
                    <div className="space-y-3 p-4">
                      {!transcript || transcript.status !== "completed" ? (
                        <Alert className="border-amber-200 bg-amber-50 text-amber-800">
                          <AlertDescription className="flex items-start gap-3">
                            <Lock className="mt-0.5 h-4 w-4 shrink-0" />
                            <span>AI-фичи станут доступны, когда транскрипт будет готов. Сейчас box повторяет SaaS-поток: сначала transcript, потом generate.</span>
                          </AlertDescription>
                        </Alert>
                      ) : null}

                      <div className="space-y-2">
                        <Label className="text-xs uppercase tracking-[0.14em] text-slate-400">Сценарий</Label>
                        <Select value={selectedScenarioId} onValueChange={setSelectedScenarioId}>
                          <SelectTrigger className="rounded-2xl border-slate-200">
                            <SelectValue placeholder="Выберите сценарий" />
                          </SelectTrigger>
                          <SelectContent>
                            {scenarios.map((scenario) => (
                              <SelectItem key={scenario.id} value={scenario.id}>
                                {scenario.name}
                              </SelectItem>
                            ))}
                          </SelectContent>
                        </Select>
                        {selectedScenario?.description ? (
                          <p className="text-xs leading-5 text-slate-500">{selectedScenario.description}</p>
                        ) : null}
                      </div>

                      <Button
                        className="w-full"
                        onClick={() => void generateDocument()}
                        disabled={!selectedScenarioId || transcript?.status !== "completed" || isGeneratingDocument}
                      >
                        {isGeneratingDocument ? (
                          <>
                            <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                            Генерируем документ...
                          </>
                        ) : (
                          <>
                            <Sparkles className="mr-2 h-4 w-4" />
                            Сгенерировать
                          </>
                        )}
                      </Button>

                      {generationError ? (
                        <Alert className="border-rose-200 bg-rose-50 text-rose-700">
                          <AlertDescription className="flex items-start gap-3">
                            <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
                            <span>{generationError}</span>
                          </AlertDescription>
                        </Alert>
                      ) : null}

                      {isGeneratingDocument || streamedContent ? (
                        <div className="rounded-2xl border border-slate-200 bg-slate-50 p-4">
                          <div className="mb-3 flex items-center justify-between gap-3">
                            <div>
                              <p className="text-sm font-medium text-qreata-dark">Черновик генерации</p>
                              <p className="text-xs text-slate-500">Потоковый ответ идёт в реальном времени, как в SaaS.</p>
                            </div>
                            {isGeneratingDocument ? <Loader2 className="h-4 w-4 animate-spin text-rose-500" /> : null}
                          </div>
                          <div className="max-h-56 overflow-y-auto rounded-2xl bg-white px-4 py-3 shadow-inner">
                            {streamedContent ? (
                              <div className="prose prose-sm max-w-none whitespace-pre-wrap break-words text-slate-700">
                                {streamedContent}
                              </div>
                            ) : (
                              <div className="space-y-3">
                                <Skeleton className="h-4 w-full" />
                                <Skeleton className="h-4 w-5/6" />
                                <Skeleton className="h-4 w-2/3" />
                              </div>
                            )}
                          </div>
                        </div>
                      ) : null}
                    </div>
                  </div>

                  <div className="rounded-3xl border border-slate-200 bg-white shadow-sm">
                    <div className="border-b border-slate-100 p-4">
                      <div className="flex items-center justify-between gap-3">
                        <div className="space-y-1">
                          <h3 className="text-sm font-semibold text-qreata-dark">Документы</h3>
                          <p className="text-xs text-slate-500">AI-материалы и ручные заметки по текущему видео.</p>
                        </div>
                        <div className="flex items-center gap-2">
                          <Badge variant="outline" className="rounded-full border-slate-200 bg-slate-50 text-[11px] text-slate-600">
                            {documents.length}
                          </Badge>
                          <Button variant="outline" size="sm" onClick={() => setIsCreatingDocument((current) => !current)}>
                            <Plus className="mr-2 h-4 w-4" />
                            Новый
                          </Button>
                        </div>
                      </div>
                    </div>

                    <div className="space-y-4 p-4">
                      {documentsError ? (
                        <Alert className="border-rose-200 bg-rose-50 text-rose-700">
                          <AlertDescription className="flex items-start gap-3">
                            <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
                            <span>{documentsError}</span>
                          </AlertDescription>
                        </Alert>
                      ) : null}

                      {isCreatingDocument ? (
                        <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 p-4">
                          <div className="space-y-3">
                            <Input
                              value={newDocumentTitle}
                              onChange={(event) => setNewDocumentTitle(event.target.value)}
                              placeholder="Название документа"
                              className="rounded-xl border-slate-200 bg-white"
                            />
                            <Textarea
                              className="min-h-36 rounded-2xl border-slate-200 bg-white"
                              value={newDocumentContent}
                              onChange={(event) => setNewDocumentContent(event.target.value)}
                              placeholder="Заметки, summary, action items или любой рабочий документ."
                            />
                            <div className="flex items-center justify-between gap-3">
                              <p className="text-xs text-slate-500">Ручные документы создаются приватными по умолчанию.</p>
                              <div className="flex gap-2">
                                <Button variant="ghost" size="sm" onClick={() => setIsCreatingDocument(false)}>
                                  Отмена
                                </Button>
                                <Button size="sm" onClick={() => void createCustomDocument()} disabled={!newDocumentTitle.trim() || !newDocumentContent.trim()}>
                                  Создать
                                </Button>
                              </div>
                            </div>
                          </div>
                        </div>
                      ) : null}

                      {documentsLoading ? (
                        <div className="space-y-3">
                          <Skeleton className="h-20 rounded-2xl" />
                          <Skeleton className="h-20 rounded-2xl" />
                          <Skeleton className="h-52 rounded-2xl" />
                        </div>
                      ) : documents.length ? (
                        <>
                          <div className="space-y-2">
                            {documents.map((document) => (
                              <button
                                key={document.id}
                                type="button"
                                className={cn(
                                  "w-full rounded-2xl border px-4 py-3 text-left transition-colors",
                                  selectedDocument?.id === document.id
                                    ? "border-rose-200 bg-rose-50"
                                    : "border-slate-200 bg-white hover:bg-slate-50"
                                )}
                                onClick={() => {
                                  setActiveDocumentId(document.id);
                                  setIsCreatingDocument(false);
                                }}
                              >
                                <div className="flex items-start justify-between gap-3">
                                  <div className="min-w-0">
                                    <div className="flex items-center gap-2">
                                      <p className="truncate text-sm font-medium text-qreata-dark">{document.title}</p>
                                      <Badge
                                        variant="outline"
                                        className={cn(
                                          "rounded-full text-[10px]",
                                          document.isCustom
                                            ? "border-slate-200 bg-slate-50 text-slate-600"
                                            : "border-rose-200 bg-rose-50 text-rose-600"
                                        )}
                                      >
                                        {document.isCustom ? "ручной" : "AI"}
                                      </Badge>
                                    </div>
                                    <p className="mt-1 truncate text-xs text-slate-500">
                                      {document.scenarioName} • {formatDateTime(document.createdAt)}
                                    </p>
                                  </div>
                                  <Badge variant="outline" className="rounded-full border-slate-200 bg-white text-[10px] text-slate-500">
                                    {document.isPublic ? "public" : "private"}
                                  </Badge>
                                </div>
                              </button>
                            ))}
                          </div>

                          {selectedDocument ? (
                            <div className="rounded-2xl border border-slate-200 bg-slate-50 p-4">
                              <div className="mb-4 flex items-start justify-between gap-3">
                                <div className="min-w-0">
                                  <div className="flex items-center gap-2">
                                    <h4 className="truncate text-sm font-semibold text-qreata-dark">{selectedDocument.title}</h4>
                                    <Badge
                                      variant="outline"
                                      className={cn(
                                        "rounded-full text-[10px]",
                                        selectedDocument.isCustom
                                          ? "border-slate-200 bg-white text-slate-600"
                                          : "border-rose-200 bg-rose-50 text-rose-600"
                                      )}
                                    >
                                      {selectedDocument.isCustom ? "ручной" : "AI"}
                                    </Badge>
                                  </div>
                                  <p className="mt-1 text-xs text-slate-500">
                                    {selectedDocument.scenarioName} • {formatDateTime(selectedDocument.updatedAt)}
                                  </p>
                                </div>
                                <div className="flex items-center gap-1">
                                  <Button
                                    variant="ghost"
                                    size="icon"
                                    className="h-8 w-8 text-slate-500"
                                    onClick={() => void copyDocument(selectedDocument)}
                                  >
                                    {copiedDocumentId === selectedDocument.id ? <Check className="h-4 w-4 text-emerald-600" /> : <Copy className="h-4 w-4" />}
                                  </Button>
                                  <Button
                                    variant="ghost"
                                    size="icon"
                                    className="h-8 w-8 text-rose-500"
                                    onClick={() => void deleteDocument(selectedDocument.id)}
                                    disabled={deletingDocumentId === selectedDocument.id}
                                  >
                                    {deletingDocumentId === selectedDocument.id ? <Loader2 className="h-4 w-4 animate-spin" /> : <Trash2 className="h-4 w-4" />}
                                  </Button>
                                </div>
                              </div>

                              <div className="space-y-3">
                                <Input
                                  value={(documentDrafts[selectedDocument.id] ?? selectedDocument).title}
                                  onChange={(event) => setDocumentDraft(selectedDocument.id, { title: event.target.value })}
                                  className="rounded-xl border-slate-200 bg-white"
                                />
                                <Textarea
                                  className="min-h-52 rounded-2xl border-slate-200 bg-white"
                                  value={(documentDrafts[selectedDocument.id] ?? selectedDocument).content}
                                  onChange={(event) => setDocumentDraft(selectedDocument.id, { content: event.target.value })}
                                />
                                <label className="flex items-center gap-2 text-sm text-slate-600">
                                  <Checkbox
                                    checked={(documentDrafts[selectedDocument.id] ?? selectedDocument).isPublic}
                                    onCheckedChange={(checked) => setDocumentDraft(selectedDocument.id, { isPublic: checked === true })}
                                  />
                                  Публичный документ
                                </label>
                                <div className="flex items-center justify-between gap-3">
                                  <p className="text-xs text-slate-500">Публичные документы можно показывать в share-представлении, как в SaaS.</p>
                                  <Button onClick={() => void saveDocument(selectedDocument.id)} disabled={savingDocumentId === selectedDocument.id}>
                                    {savingDocumentId === selectedDocument.id ? (
                                      <>
                                        <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                                        Сохраняем
                                      </>
                                    ) : (
                                      <>
                                        <Check className="mr-2 h-4 w-4" />
                                        Сохранить
                                      </>
                                    )}
                                  </Button>
                                </div>
                              </div>
                            </div>
                          ) : null}
                        </>
                      ) : (
                        <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 px-4 py-10 text-center">
                          <div className="mx-auto flex h-12 w-12 items-center justify-center rounded-full bg-white text-slate-400 shadow-sm">
                            <FileText className="h-6 w-6" />
                          </div>
                          <p className="mt-4 text-sm font-medium text-qreata-dark">Документов пока нет</p>
                          <p className="mt-1 text-xs text-slate-500">Сначала сгенерируй AI-документ или создай ручную заметку.</p>
                        </div>
                      )}
                    </div>
                  </div>
                </div>
              </TabsContent>
              </Tabs>
            </aside>
          </ResizablePanel>
        ) : null}
      </ResizablePanelGroup>
    </div>
  );
}
