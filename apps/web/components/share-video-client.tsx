"use client";

import { useBranding } from "@/hooks/use-branding";
import Image from "next/image";
import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  Activity,
  Check,
  ChevronRight,
  Code,
  Copy,
  Eye,
  FileText,
  FolderOpen,
  Globe,
  Loader2,
  Lock,
  MessageCircle,
  PanelRight,
  PanelRightClose,
  Pencil,
  Sparkles,
  X
} from "lucide-react";
import { BoxVideoPlayer, type BoxVideoPlayerHandle } from "@/components/box-video-player";
import { MarkdownViewer } from "@/components/markdown-viewer";
import { Alert, AlertDescription } from "@/components/ui/alert";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle, DialogTrigger } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { ResizableHandle, ResizablePanel, ResizablePanelGroup } from "@/components/ui/resizable";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Sheet, SheetContent, SheetHeader, SheetTitle } from "@/components/ui/sheet";
import { Skeleton } from "@/components/ui/skeleton";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { Textarea } from "@/components/ui/textarea";
import { useToast } from "@/components/ui/use-toast";
import { BOX_API_URL, boxApiFetch, boxApiRequest, getApiErrorMessage } from "@/lib/box-api";
import { cn } from "@/lib/utils";
import type {
  ChaptersResponse,
  CreateVideoCommentRequest,
  DocumentsResponse,
  GenerateContentRequest,
  PublicVideoResponse,
  RecordViewResponse,
  ScenariosResponse,
  SessionResponse,
  StreamEvent,
  TranscriptResponse,
  VideoComment,
  VideoCommentsResponse,
  VideoViewer,
  VideoViewersResponse,
  VideoResponse,
  ViewStatsResponse
} from "@qreata-box/contracts";

interface ShareVideoClientProps {
  videoId: string;
  mode: "share" | "embed";
}

type ShareTab = "transcript" | "generate" | "documents" | "comments" | "activity";
const VIEW_RECORDED_PREFIX = "qreata_box_view_recorded_";
const SHARE_PANEL_WIDTH_KEY = "qreata-box-share-panel-width";
const SHARE_PANEL_COLLAPSED_KEY = "qreata-box-share-panel-collapsed";

function getAnonymousViewerId() {
  const storageKey = "qreata_box_viewer_id";
  const existing = window.localStorage.getItem(storageKey);
  if (existing) {
    return existing;
  }

  const created = `anon_${crypto.randomUUID()}`;
  window.localStorage.setItem(storageKey, created);
  return created;
}

function isViewRecordedInSession(videoId: string) {
  try {
    return window.sessionStorage.getItem(`${VIEW_RECORDED_PREFIX}${videoId}`) === "true";
  } catch {
    return false;
  }
}

function markViewRecordedInSession(videoId: string) {
  try {
    window.sessionStorage.setItem(`${VIEW_RECORDED_PREFIX}${videoId}`, "true");
  } catch {
    // Ignore sessionStorage failures.
  }
}

function formatTime(seconds: number) {
  if (!seconds || Number.isNaN(seconds) || !Number.isFinite(seconds)) {
    return "0:00";
  }

  const minutes = Math.floor(seconds / 60);
  const remainder = Math.floor(seconds % 60);
  return `${minutes}:${String(remainder).padStart(2, "0")}`;
}

function sortCommentsDesc(items: VideoComment[]) {
  return [...items].sort((left, right) => right.createdAt.localeCompare(left.createdAt));
}

function mergeComments(current: VideoComment[], incoming: VideoComment[]) {
  const byId = new Map<string, VideoComment>();
  for (const item of current) {
    byId.set(item.id, item);
  }
  for (const item of incoming) {
    byId.set(item.id, item);
  }
  return sortCommentsDesc(Array.from(byId.values()));
}

export function ShareVideoClient({ videoId, mode }: ShareVideoClientProps) {
  const { toast } = useToast();
  const branding = useBranding();
  const playerRef = useRef<BoxVideoPlayerHandle | null>(null);
  const recordAttemptedRef = useRef(false);
  const [video, setVideo] = useState<PublicVideoResponse["video"] | null>(null);
  const [session, setSession] = useState<SessionResponse["session"] | null>(null);
  const [isOwner, setIsOwner] = useState(false);
  const [transcript, setTranscript] = useState<TranscriptResponse["transcript"]>(null);
  const [chapters, setChapters] = useState<ChaptersResponse["chapters"]>([]);
  const [documents, setDocuments] = useState<DocumentsResponse["documents"]>([]);
  const [scenarios, setScenarios] = useState<ScenariosResponse["scenarios"]>([]);
  const [comments, setComments] = useState<VideoComment[]>([]);
  const [viewStats, setViewStats] = useState<ViewStatsResponse | null>(null);
  const [viewers, setViewers] = useState<VideoViewer[]>([]);
  const [selectedScenarioId, setSelectedScenarioId] = useState("");
  const [streamedContent, setStreamedContent] = useState("");
  const [activeTab, setActiveTab] = useState<ShareTab>("transcript");
  const [panelCollapsed, setPanelCollapsed] = useState(false);
  const [panelSize, setPanelSize] = useState(28);
  const [canScrollRight, setCanScrollRight] = useState(false);
  const [currentTime, setCurrentTime] = useState(0);
  const [status, setStatus] = useState("");
  const [error, setError] = useState("");
  const [isLoading, setIsLoading] = useState(true);
  const [isGeneratingTranscript, setIsGeneratingTranscript] = useState(false);
  const [isGeneratingChapters, setIsGeneratingChapters] = useState(false);
  const [isGeneratingDocument, setIsGeneratingDocument] = useState(false);
  const [editingTitle, setEditingTitle] = useState(false);
  const [editedTitle, setEditedTitle] = useState("");
  const [savingTitle, setSavingTitle] = useState(false);
  const [savingAccess, setSavingAccess] = useState(false);
  const [commentDraft, setCommentDraft] = useState("");
  const [isSavingComment, setIsSavingComment] = useState(false);
  const [mobileSheetOpen, setMobileSheetOpen] = useState(false);
  const [mobileActiveTab, setMobileActiveTab] = useState<ShareTab>("transcript");
  const [embedWidth, setEmbedWidth] = useState("1280");
  const [embedHeight, setEmbedHeight] = useState("720");
  const [embedCopied, setEmbedCopied] = useState(false);
  const tabsContainerRef = useRef<HTMLDivElement | null>(null);

  async function loadOwnerData() {
    const [documentsResponse, scenariosResponse, statsResponse, viewersResponse] = await Promise.all([
      boxApiFetch<DocumentsResponse>(`/api/ai/documents?videoId=${videoId}`),
      boxApiFetch<ScenariosResponse>("/api/ai/scenarios"),
      boxApiFetch<ViewStatsResponse>(`/api/views/stats?videoId=${videoId}`),
      boxApiFetch<VideoViewersResponse>(`/api/views/viewers?videoId=${videoId}`)
    ]);

    setDocuments(documentsResponse.documents);
    setScenarios(scenariosResponse.scenarios);
    setViewStats(statsResponse);
    setViewers(viewersResponse.viewers);
    setSelectedScenarioId((current) => current || scenariosResponse.scenarios[0]?.id || "");
  }

  async function loadPublicData() {
    const [transcriptResponse, chaptersResponse, commentsResponse] = await Promise.all([
      boxApiFetch<TranscriptResponse>(`/api/public/videos/${videoId}/transcript`),
      boxApiFetch<ChaptersResponse>(`/api/public/videos/${videoId}/chapters`),
      boxApiFetch<VideoCommentsResponse>(`/api/videos/${videoId}/comments`)
    ]);

    setTranscript(transcriptResponse.transcript);
    setChapters(chaptersResponse.chapters);
    setComments(commentsResponse.comments);
  }

  async function loadCommentsOnly() {
    const response = await boxApiFetch<VideoCommentsResponse>(`/api/videos/${videoId}/comments`);
    setComments(response.comments);
    return response.comments;
  }

  async function loadPublicDocuments() {
    const documentsResponse = await boxApiFetch<DocumentsResponse>(`/api/public/videos/${videoId}/documents`);
    setDocuments(documentsResponse.documents);
  }

  async function load() {
    setIsLoading(true);
    setError("");

    try {
      const [publicVideo, auth] = await Promise.all([
        boxApiFetch<PublicVideoResponse>(`/api/public/videos/${videoId}`),
        boxApiFetch<SessionResponse>("/api/auth/session")
      ]);

      setVideo(publicVideo.video);
      setEditedTitle(publicVideo.video.title);
      setSession(auth.session);
      await loadPublicData();

      if (auth.authenticated && auth.session) {
        try {
          const privateVideo = await boxApiFetch<VideoResponse>(`/api/videos/${videoId}`);
          const owner = privateVideo.video.ownerUserId === auth.session.user.id;
          setIsOwner(owner);
          if (owner) {
            await loadOwnerData();
          } else {
            setViewStats(null);
            setViewers([]);
            await loadPublicDocuments();
          }
        } catch {
          setIsOwner(false);
          setViewStats(null);
          setViewers([]);
          await loadPublicDocuments();
        }
      } else {
        setIsOwner(false);
        setViewStats(null);
        setViewers([]);
        await loadPublicDocuments();
      }
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
    } finally {
      setIsLoading(false);
    }
  }

  useEffect(() => {
    void load();
  }, [mode, videoId]);

  useEffect(() => {
    if (!video || video.status === "ready") return;

    const interval = window.setInterval(() => {
      void (async () => {
        try {
          const response = await boxApiFetch<PublicVideoResponse>(`/api/public/videos/${videoId}`);
          setVideo(response.video);
          if (response.video.status === "ready") {
            setPlaybackUrl(`${BOX_API_URL}/api/public/videos/${videoId}/stream`);
            void loadPublicData();
          }
        } catch { /* ignore */ }
      })();
    }, 3000);

    return () => window.clearInterval(interval);
  }, [video?.status, videoId]);

  useEffect(() => {
    recordAttemptedRef.current = false;
  }, [videoId, mode]);

  useEffect(() => {
    if (typeof window === "undefined") {
      return;
    }

    const savedCollapsed = window.localStorage.getItem(SHARE_PANEL_COLLAPSED_KEY);
    const savedWidth = window.localStorage.getItem(SHARE_PANEL_WIDTH_KEY);

    if (savedCollapsed) {
      setPanelCollapsed(savedCollapsed === "true");
    }

    if (savedWidth) {
      const parsed = Number(savedWidth);
      if (!Number.isNaN(parsed) && parsed >= 20 && parsed <= 50) {
        setPanelSize(parsed);
      }
    }
  }, []);

  useEffect(() => {
    if (mode !== "share" || isLoading || !video || video.status !== "ready" || isOwner || recordAttemptedRef.current) {
      return;
    }

    if (isViewRecordedInSession(videoId)) {
      recordAttemptedRef.current = true;
      return;
    }

    const timer = window.setTimeout(() => {
      recordAttemptedRef.current = true;

      const body =
        session?.user?.id
          ? {
              videoId,
              viewerId: session.user.id,
              userAgent: navigator.userAgent
            }
          : video.access === "public"
            ? {
                videoId,
                anonymousId: getAnonymousViewerId(),
                userAgent: navigator.userAgent
              }
            : null;

      if (!body) {
        return;
      }

      void boxApiFetch<RecordViewResponse>("/api/views/record", {
        method: "POST",
        body: JSON.stringify(body)
      })
        .then((response) => {
          if (response.recorded) {
            markViewRecordedInSession(videoId);
          }
        })
        .catch(() => {
          recordAttemptedRef.current = false;
        });
    }, 3000);

    return () => window.clearTimeout(timer);
  }, [isLoading, isOwner, mode, session, video, videoId]);

  const canGenerate = isOwner && Boolean(selectedScenarioId);
  const playbackUrl = video?.playbackUrl ? `${BOX_API_URL}${video.playbackUrl}` : null;

  function togglePanel() {
    const next = !panelCollapsed;
    setPanelCollapsed(next);
    if (typeof window !== "undefined") {
      window.localStorage.setItem(SHARE_PANEL_COLLAPSED_KEY, String(next));
    }
  }

  function handlePanelResize(layout: number[]) {
    if (layout[1] !== undefined) {
      const next = Math.max(20, Math.min(50, layout[1]));
      setPanelSize(next);
      if (typeof window !== "undefined") {
        window.localStorage.setItem(SHARE_PANEL_WIDTH_KEY, String(next));
      }
    }
  }

  function checkTabsScroll() {
    const container = tabsContainerRef.current;
    if (!container) {
      return;
    }

    const canScroll = container.scrollWidth > container.clientWidth;
    const isAtEnd = container.scrollLeft + container.clientWidth >= container.scrollWidth - 5;
    setCanScrollRight(canScroll && !isAtEnd);
  }

  function scrollTabsRight() {
    const container = tabsContainerRef.current;
    if (!container) {
      return;
    }

    container.scrollBy({ left: 120, behavior: "smooth" });
  }

  useEffect(() => {
    checkTabsScroll();
    window.addEventListener("resize", checkTabsScroll);
    return () => window.removeEventListener("resize", checkTabsScroll);
  }, [activeTab, panelCollapsed, panelSize, isOwner, comments.length, documents.length]);

  const activityItems = useMemo(() => {
    if (!video) {
      return [];
    }

    return [
      `Создано: ${new Date(video.createdAt).toLocaleString("ru-RU")}`,
      `Статус: ${video.status === "ready" ? "Готово" : video.status === "processing" ? "Обработка" : "Ошибка"}`,
      `Транскрипт: ${transcript?.segments.length ?? 0} сегментов`,
      `Главы: ${chapters.length}`,
      `Документы: ${documents.length}`,
      `Комментарии: ${comments.length}`
    ];
  }, [chapters.length, comments.length, documents.length, transcript?.segments.length, video]);

  async function generateTranscript() {
    setIsGeneratingTranscript(true);
    setStatus("Создаём транскрипт...");
    setError("");

    try {
      const response = await boxApiFetch<TranscriptResponse>(`/api/videos/${videoId}/transcript`, {
        method: "POST"
      });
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
      const response = await boxApiFetch<ChaptersResponse>(`/api/videos/${videoId}/chapters`, {
        method: "POST"
      });
      setChapters(response.chapters);
      setStatus("Главы готовы.");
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

    setIsGeneratingDocument(true);
    setStatus("Генерируем документ...");
    setError("");
    setStreamedContent("");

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

        for (const eventText of events) {
          const line = eventText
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
            await loadOwnerData();
            setStatus("Документ создан.");
          }

          if (event.type === "error") {
            throw new Error(event.error);
          }
        }
      }
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setIsGeneratingDocument(false);
    }
  }

  async function saveTitle() {
    if (!editedTitle.trim()) {
      return;
    }

    setSavingTitle(true);
    setStatus("Сохраняем название...");
    setError("");

    try {
      const response = await boxApiFetch<VideoResponse>(`/api/videos/${videoId}`, {
        method: "PATCH",
        body: JSON.stringify({ title: editedTitle.trim() })
      });
      setVideo((current) => (current ? { ...current, title: response.video.title } : current));
      setEditingTitle(false);
      setStatus("Название сохранено.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setSavingTitle(false);
    }
  }

  async function toggleVideoAccess() {
    if (!video || !isOwner) {
      return;
    }

    const nextAccess = video.access === "public" ? "authenticated" : "public";
    setSavingAccess(true);
    setStatus("Сохраняем доступ к видео...");
    setError("");

    try {
      const response = await boxApiFetch<VideoResponse>(`/api/videos/${videoId}`, {
        method: "PATCH",
        body: JSON.stringify({ access: nextAccess })
      });
      setVideo((current) => (current ? { ...current, access: response.video.access } : current));
      setStatus(nextAccess === "public" ? "Видео доступно всем по ссылке." : "Видео доступно только авторизованным.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setSavingAccess(false);
    }
  }

  async function createComment() {
    const content = commentDraft.trim();
    if (!content) {
      setError("Введите комментарий.");
      return;
    }

    setIsSavingComment(true);
    setStatus("Сохраняем комментарий...");
    setError("");

    try {
      const response = await boxApiFetch<{ comment: VideoComment }>(`/api/videos/${videoId}/comments`, {
        method: "POST",
        body: JSON.stringify({
          content,
          timestamp: currentTime
        } satisfies CreateVideoCommentRequest)
      });

      setComments((current) => mergeComments([response.comment], current));
      await loadCommentsOnly().catch(() => undefined);
      playerRef.current?.refreshComments?.();
      setCommentDraft("");
      setStatus("Комментарий сохранён.");
      toast({ title: "Комментарий добавлен", description: "Комментарий привязан к текущему таймкоду." });
    } catch (requestError) {
      setStatus("");
      const message = getApiErrorMessage(requestError);
      setError(message);
      toast({ variant: "destructive", title: "Не удалось добавить комментарий", description: message });
    } finally {
      setIsSavingComment(false);
    }
  }

  async function copyLink() {
    try {
      await navigator.clipboard.writeText(window.location.href);
      setStatus("Ссылка скопирована.");
      toast({ title: "Ссылка скопирована", description: "Ссылка на видео сохранена в буфер обмена." });
    } catch {
      setError("Не удалось скопировать ссылку.");
      toast({ variant: "destructive", title: "Ошибка", description: "Не удалось скопировать ссылку." });
    }
  }

  function getEmbedCode() {
    const origin = typeof window === "undefined" ? "" : window.location.origin;
    return `<iframe src="${origin}/embed/${videoId}" width="${embedWidth}" height="${embedHeight}" frameborder="0" allow="autoplay; fullscreen; picture-in-picture" allowfullscreen></iframe>`;
  }

  async function copyEmbedCode() {
    try {
      await navigator.clipboard.writeText(getEmbedCode());
      setEmbedCopied(true);
      setStatus("Код встраивания скопирован.");
      toast({ title: "Код скопирован", description: "Код для встраивания сохранён в буфер обмена." });
      window.setTimeout(() => setEmbedCopied(false), 2000);
    } catch {
      setError("Не удалось скопировать код встраивания.");
      toast({ variant: "destructive", title: "Ошибка", description: "Не удалось скопировать код встраивания." });
    }
  }

  const handlePlayerCommentsChange = useCallback((next: VideoComment[]) => {
    setComments((current) => mergeComments(current, next));
  }, []);

  function openMobileTab(tab: ShareTab) {
    setMobileActiveTab(tab);
    setMobileSheetOpen(true);
  }

  function renderTranscriptSection() {
    return (
      <section className="space-y-4">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-sm font-semibold text-qreata-dark">Транскрипт</h3>
          {isOwner ? (
            <div className="flex items-center gap-2">
              <Button
                type="button"
                variant="outline"
                size="sm"
                className="rounded-full"
                onClick={() => void generateTranscript()}
                disabled={isGeneratingTranscript}
              >
                {isGeneratingTranscript ? (
                  <>
                    <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                    Создаём...
                  </>
                ) : (
                  "Создать"
                )}
              </Button>
              <Button
                type="button"
                variant="ghost"
                size="sm"
                className="rounded-full"
                onClick={() => void generateChapters()}
                disabled={isGeneratingChapters}
              >
                {isGeneratingChapters ? (
                  <>
                    <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                    Создаём...
                  </>
                ) : (
                  "Главы"
                )}
              </Button>
            </div>
          ) : null}
        </div>

        {transcript?.segments.length ? (
          <div className="space-y-2 rounded-2xl border border-slate-200 bg-slate-50 p-3">
            {transcript.segments.map((segment) => {
              const isActive = currentTime >= segment.startTime && currentTime <= segment.endTime;
              return (
                <button
                  key={segment.id}
                  type="button"
                  className={`w-full rounded-xl border px-3 py-2 text-left transition-colors ${
                    isActive ? "border-rose-200 bg-rose-50" : "border-slate-200 bg-white hover:bg-slate-50"
                  }`}
                  onClick={() => {
                    playerRef.current?.seekTo(segment.startTime);
                    setMobileSheetOpen(false);
                  }}
                >
                  <strong className="block text-xs text-slate-500">
                    {Math.floor(segment.startTime / 60)}:{String(Math.floor(segment.startTime % 60)).padStart(2, "0")}
                  </strong>
                  <span className="mt-1 block text-sm text-slate-700">{segment.text}</span>
                </button>
              );
            })}
          </div>
        ) : (
          <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 px-4 py-8 text-center text-sm text-slate-500">
            Транскрипт пока недоступен для этого видео.
          </div>
        )}

        {chapters.length ? (
          <div className="rounded-2xl border border-slate-200 bg-white p-4">
            <h4 className="mb-3 text-sm font-semibold text-qreata-dark">Главы</h4>
            <div className="space-y-2">
              {chapters.map((chapter) => (
                <button
                  key={chapter.id}
                  type="button"
                  className="flex w-full items-center justify-between rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-left transition-colors hover:bg-slate-100"
                  onClick={() => {
                    playerRef.current?.seekTo(chapter.startTime);
                    setMobileSheetOpen(false);
                  }}
                >
                  <strong className="truncate pr-4 text-sm text-qreata-dark">{chapter.title}</strong>
                  <span className="shrink-0 text-xs text-slate-500">
                    {Math.floor(chapter.startTime / 60)}:{String(Math.floor(chapter.startTime % 60)).padStart(2, "0")}
                  </span>
                </button>
              ))}
            </div>
          </div>
        ) : null}
      </section>
    );
  }

  function renderGenerateSection() {
    if (!isOwner) {
      return null;
    }

    return (
      <section className="space-y-4">
        <div className="rounded-2xl border border-slate-200 bg-white p-4">
          <h3 className="text-sm font-semibold text-qreata-dark">AI-генерация</h3>
          <div className="mt-3 space-y-2">
            <Label>Сценарий</Label>
            <Select value={selectedScenarioId} onValueChange={setSelectedScenarioId}>
              <SelectTrigger>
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
          </div>
          <Button
            type="button"
            className="mt-3 w-full rounded-full bg-qreata-dark text-white hover:bg-qreata-dark-hover"
            disabled={!canGenerate || isGeneratingDocument}
            onClick={() => void generateDocument()}
          >
            {isGeneratingDocument ? (
              <>
                <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                Генерируем...
              </>
            ) : (
              <>
                <Sparkles className="mr-2 h-4 w-4" />
                Сгенерировать документ
              </>
            )}
          </Button>
        </div>
        {isGeneratingDocument || streamedContent ? (
          <div className="rounded-2xl border border-slate-200 bg-slate-50 p-4">
            <div className="mb-2 flex items-center justify-between gap-3">
              <p className="text-sm font-medium text-qreata-dark">{isGeneratingDocument ? "Черновик генерации" : "Результат генерации"}</p>
              {isGeneratingDocument ? <Loader2 className="h-4 w-4 animate-spin text-rose-500" /> : null}
            </div>
            <div className="max-h-[48vh] overflow-auto rounded-xl bg-white p-3 text-xs text-slate-700">
              {streamedContent ? (
                <MarkdownViewer content={streamedContent} className="text-sm" />
              ) : (
                <div className="space-y-2">
                  <Skeleton className="h-4 w-full" />
                  <Skeleton className="h-4 w-5/6" />
                  <Skeleton className="h-4 w-3/4" />
                </div>
              )}
            </div>
          </div>
        ) : (
          <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 px-4 py-8 text-center text-sm text-slate-500">
            Результат генерации появится здесь.
          </div>
        )}
      </section>
    );
  }

  function renderDocumentsSection() {
    return (
      <section className="space-y-4">
        <h3 className="text-sm font-semibold text-qreata-dark">Документы</h3>
        {documents.length ? (
          documents.map((document) => (
            <article key={document.id} className="rounded-2xl border border-slate-200 bg-white p-4">
              <div className="mb-2 flex items-center justify-between gap-3">
                <strong className="truncate text-sm text-qreata-dark">{document.title}</strong>
                <span className="text-xs text-slate-500">{document.scenarioName}</span>
              </div>
              <div className="max-h-[40vh] overflow-auto rounded-xl bg-slate-50 p-3">
                <MarkdownViewer content={document.content} className="text-sm" />
              </div>
            </article>
          ))
        ) : (
          <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 px-4 py-8 text-center text-sm text-slate-500">
            Документы для этого видео пока не созданы.
          </div>
        )}
      </section>
    );
  }

  function renderCommentsSection() {
    return (
      <section className="space-y-4">
        <h3 className="text-sm font-semibold text-qreata-dark">Комментарии</h3>
        {session || video?.access === "public" ? (
          <div className="rounded-2xl border border-slate-200 bg-white p-4">
            <div className="mb-3 flex items-center justify-between gap-3">
              <strong className="text-sm text-qreata-dark">Новый комментарий</strong>
              <span className="text-xs text-slate-500">{formatTime(currentTime)}</span>
            </div>
            <form
              className="space-y-3"
              onSubmit={(event) => {
                event.preventDefault();
                void createComment();
              }}
            >
              <Textarea
                value={commentDraft}
                onChange={(event) => setCommentDraft(event.target.value)}
                placeholder="Добавьте заметку к этому моменту видео"
                onKeyDown={(event) => {
                  if ((event.metaKey || event.ctrlKey) && event.key === "Enter") {
                    event.preventDefault();
                    void createComment();
                  }
                }}
              />
              <div className="flex items-center justify-between gap-3">
                <p className="text-xs text-slate-500">
                  {session ? "Ctrl/Cmd + Enter для быстрой отправки" : "Комментарий будет опубликован как анонимный"}
                </p>
                <Button type="submit" className="rounded-full bg-qreata-dark text-white hover:bg-qreata-dark-hover" disabled={isSavingComment}>
                  {isSavingComment ? "Сохраняем..." : "Сохранить комментарий"}
                </Button>
              </div>
            </form>
          </div>
        ) : (
          <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 px-4 py-8 text-center text-sm text-slate-500">
            Чтобы оставлять комментарии, войдите в систему.
          </div>
        )}

        {comments.length ? (
          comments.map((comment) => (
            <article key={comment.id} className="rounded-2xl border border-slate-200 bg-white p-4">
              <div className="mb-2 flex items-center justify-between gap-3">
                <strong className="truncate text-sm text-qreata-dark">{comment.userEmail || "Пользователь"}</strong>
                <span className="text-xs text-slate-500">{new Date(comment.createdAt).toLocaleDateString("ru-RU")}</span>
              </div>
              <p className="text-sm text-slate-700">{comment.content}</p>
              <Button
                type="button"
                variant="ghost"
                size="sm"
                className="mt-2 rounded-full"
                onClick={() => {
                  playerRef.current?.seekTo(comment.timestamp);
                  setMobileSheetOpen(false);
                }}
              >
                Перейти к {formatTime(comment.timestamp)}
              </Button>
            </article>
          ))
        ) : (
          <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 px-4 py-8 text-center text-sm text-slate-500">
            Комментариев пока нет.
          </div>
        )}
      </section>
    );
  }

  function renderActivitySection() {
    if (!isOwner) {
      return null;
    }

    return (
      <section className="space-y-4">
        <h3 className="text-sm font-semibold text-qreata-dark">Активность</h3>
        {viewStats ? (
          <>
            <div className="grid grid-cols-2 gap-3">
              <div className="rounded-2xl border border-slate-200 bg-white p-3">
                <p className="text-xl font-semibold text-qreata-dark">{viewStats.totalViews}</p>
                <p className="text-xs text-slate-500">Всего просмотров</p>
              </div>
              <div className="rounded-2xl border border-slate-200 bg-white p-3">
                <p className="text-xl font-semibold text-qreata-dark">{viewStats.uniqueViewers}</p>
                <p className="text-xs text-slate-500">Уникальных зрителей</p>
              </div>
              <div className="rounded-2xl border border-slate-200 bg-white p-3">
                <p className="text-xl font-semibold text-qreata-dark">{viewStats.authenticatedViews}</p>
                <p className="text-xs text-slate-500">Авторизованных</p>
              </div>
              <div className="rounded-2xl border border-slate-200 bg-white p-3">
                <p className="text-xl font-semibold text-qreata-dark">{viewStats.anonymousViews}</p>
                <p className="text-xs text-slate-500">Анонимных</p>
              </div>
            </div>

            <div className="rounded-2xl border border-slate-200 bg-white p-4">
              <h4 className="mb-3 text-sm font-semibold text-qreata-dark">Зрители</h4>
              {viewers.length ? (
                <div className="space-y-2">
                  {viewers.map((viewer) => (
                    <div key={`${viewer.type}:${viewer.id}:${viewer.viewedAt}`} className="flex items-center justify-between gap-3 rounded-xl border border-slate-200 bg-slate-50 px-3 py-2">
                      <strong className="truncate text-sm text-qreata-dark">
                        {viewer.type === "anonymous" ? "Аноним" : viewer.email || "Пользователь"}
                      </strong>
                      <span className="shrink-0 text-xs text-slate-500">{new Date(viewer.viewedAt).toLocaleDateString("ru-RU")}</span>
                    </div>
                  ))}
                </div>
              ) : (
                <div className="rounded-xl border border-dashed border-slate-200 bg-slate-50 px-3 py-5 text-center text-sm text-slate-500">
                  Пока нет просмотревших пользователей.
                </div>
              )}
            </div>
          </>
        ) : (
          <div className="rounded-2xl border border-dashed border-slate-200 bg-slate-50 px-4 py-8 text-center text-sm text-slate-500">
            Статистика просмотров обновляется.
          </div>
        )}

        <div className="rounded-2xl border border-slate-200 bg-white p-4">
          {activityItems.map((item) => (
            <div key={item} className="border-b border-slate-100 py-2 text-sm text-slate-600 last:border-b-0 last:pb-0 first:pt-0">
              {item}
            </div>
          ))}
        </div>
      </section>
    );
  }

  function renderRightPanel() {
    if (panelCollapsed) {
      return null;
    }

    return (
      <div className="h-full min-h-0 bg-white">
        <Tabs value={activeTab} onValueChange={(value) => setActiveTab(value as ShareTab)} className="flex h-full min-h-0 flex-col">
          <div className="flex items-center border-b border-slate-100">
            <div
              ref={tabsContainerRef}
              className="flex-1 overflow-x-auto"
              onScroll={checkTabsScroll}
              style={{ scrollbarWidth: "none", msOverflowStyle: "none" }}
            >
              <TabsList className="inline-flex h-10 min-w-full rounded-none bg-transparent px-2 py-0">
                <TabsTrigger value="transcript" className="h-full flex-shrink-0 gap-1.5 rounded-none border-b-2 border-transparent px-3 text-xs data-[state=active]:border-primary data-[state=active]:bg-transparent">
                  <FileText className="h-3.5 w-3.5" />
                  Транскрипт
                </TabsTrigger>
                {isOwner ? (
                  <TabsTrigger value="generate" className="h-full flex-shrink-0 gap-1.5 rounded-none border-b-2 border-transparent px-3 text-xs data-[state=active]:border-primary data-[state=active]:bg-transparent">
                    <Sparkles className="h-3.5 w-3.5" />
                    Генерация
                  </TabsTrigger>
                ) : null}
                <TabsTrigger value="documents" className="h-full flex-shrink-0 gap-1.5 rounded-none border-b-2 border-transparent px-3 text-xs data-[state=active]:border-primary data-[state=active]:bg-transparent">
                  <FolderOpen className="h-3.5 w-3.5" />
                  Документы
                </TabsTrigger>
                <TabsTrigger value="comments" className="h-full flex-shrink-0 gap-1.5 rounded-none border-b-2 border-transparent px-3 text-xs data-[state=active]:border-primary data-[state=active]:bg-transparent">
                  <MessageCircle className="h-3.5 w-3.5" />
                  Комментарии {comments.length > 0 ? `(${comments.length})` : ""}
                </TabsTrigger>
                {isOwner ? (
                  <TabsTrigger value="activity" className="h-full flex-shrink-0 gap-1.5 rounded-none border-b-2 border-transparent px-3 text-xs data-[state=active]:border-primary data-[state=active]:bg-transparent">
                    <Activity className="h-3.5 w-3.5" />
                    Активность
                  </TabsTrigger>
                ) : null}
              </TabsList>
            </div>
            {canScrollRight ? (
              <button
                type="button"
                onClick={scrollTabsRight}
                className="flex-shrink-0 border-l bg-gradient-to-l from-white via-white to-transparent p-1.5 text-slate-400 transition-colors hover:text-slate-600"
                title="Ещё вкладки"
              >
                <ChevronRight className="h-4 w-4" />
              </button>
            ) : null}
            <button
              type="button"
              onClick={togglePanel}
              className="flex-shrink-0 p-1.5 text-slate-400 transition-colors hover:text-slate-600"
              title="Скрыть панель"
            >
              <PanelRightClose className="h-4 w-4" />
            </button>
          </div>

          <TabsContent value="transcript" className="m-0 flex-1 overflow-auto p-4">
            {renderTranscriptSection()}
          </TabsContent>

          {isOwner ? (
            <TabsContent value="generate" className="m-0 flex-1 overflow-auto p-4">
              {renderGenerateSection()}
            </TabsContent>
          ) : null}

          <TabsContent value="documents" className="m-0 flex-1 overflow-auto p-4">
            {renderDocumentsSection()}
          </TabsContent>

          <TabsContent value="comments" className="m-0 flex-1 overflow-auto p-4">
            {renderCommentsSection()}
          </TabsContent>

          {isOwner ? (
            <TabsContent value="activity" className="m-0 flex-1 overflow-auto p-4">
              {renderActivitySection()}
            </TabsContent>
          ) : null}
        </Tabs>
      </div>
    );
  }

  if (isLoading) {
    return (
      <div className="min-h-screen bg-background">
        <div className="border-b border-slate-100 bg-white/80 backdrop-blur-xl">
          <div className="container mx-auto px-4 py-4">
            <Skeleton className="h-8 w-56" />
          </div>
        </div>
        <div className="container mx-auto mt-4 px-4">
          <Skeleton className="aspect-video w-full rounded-2xl" />
        </div>
      </div>
    );
  }

  if (!video || error) {
    const isAuthError = error?.includes("Authentication") || error?.includes("UNAUTHORIZED") || error?.includes("401");
    return (
      <div className="flex min-h-screen items-center justify-center bg-gradient-to-b from-slate-50 to-white p-6">
        <div className="max-w-md space-y-4 text-center">
          <div className="mx-auto flex h-16 w-16 items-center justify-center rounded-full bg-slate-100">
            <svg className="h-8 w-8 text-slate-400" fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.5}>
              <path strokeLinecap="round" strokeLinejoin="round" d="M16.5 10.5V6.75a4.5 4.5 0 1 0-9 0v3.75m-.75 11.25h10.5a2.25 2.25 0 0 0 2.25-2.25v-6.75a2.25 2.25 0 0 0-2.25-2.25H6.75a2.25 2.25 0 0 0-2.25 2.25v6.75a2.25 2.25 0 0 0 2.25 2.25Z" />
            </svg>
          </div>
          <h1 className="text-xl font-semibold text-slate-900">
            {isAuthError ? "Требуется доступ" : "Видео не найдено"}
          </h1>
          <p className="text-sm text-slate-500">
            {isAuthError
              ? "Это видео доступно только авторизованным сотрудникам. Обратитесь к человеку, который отправил вам ссылку, чтобы получить доступ."
              : "Проверьте ссылку и попробуйте снова. Возможно, видео было удалено."}
          </p>
          <Link
            href="/auth"
            className="inline-flex items-center justify-center rounded-lg bg-slate-900 px-4 py-2 text-sm font-medium text-white hover:bg-slate-800"
          >
            {isAuthError ? "Войти в аккаунт" : "На главную"}
          </Link>
        </div>
      </div>
    );
  }

  if (video.status !== "ready" || !playbackUrl) {
    return (
      <div className="h-screen bg-background flex flex-col overflow-hidden">
        <header className="flex-shrink-0 bg-white/80 backdrop-blur-xl border-b border-slate-100">
          <div className="container mx-auto px-4">
            <div className="flex h-14 items-center justify-between">
              <Link href={session ? "/my-videos" : "/auth"} className="flex items-center gap-2">
                <img src={branding.logoUrl} alt={branding.productName} width={32} height={32} className="rounded-lg" />
                <span className="text-lg font-semibold text-qreata-dark">{branding.productName}</span>
              </Link>
              <h1 className="max-w-md truncate text-sm font-medium text-qreata-dark">{video.title}</h1>
              <div className="w-24" />
            </div>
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
                Подождите немного, видео скоро будет готово к просмотру. Страница обновится автоматически.
              </p>
            </div>
            <div className="flex items-center justify-center gap-1.5">
              <div className="h-2 w-2 rounded-full bg-rose-400 animate-bounce" style={{ animationDelay: "0ms" }} />
              <div className="h-2 w-2 rounded-full bg-rose-400 animate-bounce" style={{ animationDelay: "150ms" }} />
              <div className="h-2 w-2 rounded-full bg-rose-400 animate-bounce" style={{ animationDelay: "300ms" }} />
            </div>
          </div>
        </div>
      </div>
    );
  }

  if (mode === "embed") {
    return (
      <main className="embed-page">
        <BoxVideoPlayer
          ref={playerRef}
          url={playbackUrl}
          mimeType={video.mimeType}
          title={video.originalFilename}
          videoId={video.id}
          duration={video.durationSeconds}
          posterUrl={video.thumbnailUrl}
          chapters={chapters}
          isOwner={isOwner}
          onTimeUpdate={setCurrentTime}
          onCommentsChange={setComments}
        />
      </main>
    );
  }

  return (
    <div className="h-screen bg-background flex flex-col overflow-hidden">
      <header className="flex-shrink-0 bg-white/80 backdrop-blur-xl border-b border-slate-100">
        <div className="container mx-auto px-3 lg:px-4">
          <div className="flex h-12 items-center justify-between lg:h-14">
            <Link href={session ? "/my-videos" : "/auth"} className="flex items-center gap-2">
              <img src={branding.logoUrl} alt={branding.productName} width={28} height={28} className="rounded-lg lg:w-8 lg:h-8" />
              <span className="hidden text-base font-semibold text-qreata-dark sm:inline lg:text-lg">{branding.productName}</span>
            </Link>

            <div className="flex min-w-0 flex-1 items-center justify-center gap-2 px-2 lg:gap-3">
              {isOwner && editingTitle ? (
                <div className="flex items-center gap-2">
                  <Input
                    value={editedTitle}
                    onChange={(event) => setEditedTitle(event.target.value)}
                    className="h-8 w-32 text-xs font-medium text-qreata-dark sm:w-48 lg:w-64 lg:text-sm"
                    placeholder="Название видео"
                    autoFocus
                    onKeyDown={(event) => {
                      if (event.key === "Enter") {
                        void saveTitle();
                      }
                      if (event.key === "Escape") {
                        setEditingTitle(false);
                        setEditedTitle(video.title);
                      }
                    }}
                  />
                  <Button
                    variant="ghost"
                    size="icon"
                    className="h-7 w-7 text-green-600 hover:bg-green-50 hover:text-green-700"
                    onClick={() => void saveTitle()}
                    disabled={!editedTitle.trim() || savingTitle}
                  >
                    {savingTitle ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Check className="h-3.5 w-3.5" />}
                  </Button>
                  <Button
                    variant="ghost"
                    size="icon"
                    className="h-7 w-7 text-slate-500 hover:text-slate-700"
                    onClick={() => {
                      setEditingTitle(false);
                      setEditedTitle(video.title);
                    }}
                    disabled={savingTitle}
                  >
                    <X className="h-3.5 w-3.5" />
                  </Button>
                </div>
              ) : (
                <>
                  {isOwner ? (
                    <button
                      type="button"
                      onClick={() => setEditingTitle(true)}
                      className="group flex max-w-[150px] items-center gap-1.5 truncate text-xs font-medium text-qreata-dark hover:text-qreata-dark-hover sm:max-w-md lg:text-sm"
                      title="Нажмите чтобы переименовать"
                    >
                      <span className="truncate">{video.title}</span>
                      <Pencil className="h-3 w-3 shrink-0 text-slate-400 opacity-0 transition-opacity group-hover:opacity-100" />
                    </button>
                  ) : (
                    <h1 className="max-w-[150px] truncate text-xs font-medium text-qreata-dark sm:max-w-md lg:text-sm">{video.title}</h1>
                  )}
                </>
              )}

              {isOwner ? (
                <div className="hidden items-center gap-1.5 text-slate-400 sm:flex" title="Уникальные просмотры">
                  <Eye className="h-3.5 w-3.5" />
                  <span className="text-xs">{viewStats?.uniqueViewers ?? 0}</span>
                </div>
              ) : null}

              <Button type="button" variant="ghost" size="sm" onClick={() => void copyLink()} className="h-7 w-7 px-1.5 text-slate-500 lg:w-auto lg:px-2">
                <Copy className="h-3.5 w-3.5" />
              </Button>

              {isOwner ? (
                <Button
                  type="button"
                  variant="ghost"
                  size="sm"
                  onClick={() => void toggleVideoAccess()}
                  disabled={savingAccess}
                  className="h-7 gap-1.5 px-2 text-slate-500"
                  title={video.access === "public" ? "Открыто для всех" : "Только авторизованные"}
                >
                  {savingAccess ? (
                    <Loader2 className="h-3.5 w-3.5 animate-spin" />
                  ) : video.access === "public" ? (
                    <Globe className="h-3.5 w-3.5" />
                  ) : (
                    <Lock className="h-3.5 w-3.5" />
                  )}
                  <span className="hidden text-xs lg:inline">
                    {video.access === "public" ? "Доступно всем" : "Только авторизованные"}
                  </span>
                </Button>
              ) : null}

              <Dialog>
                <DialogTrigger asChild>
                  <Button type="button" variant="ghost" size="sm" className="h-7 w-7 px-1.5 text-slate-500 lg:w-auto lg:px-2">
                    <Code className="h-3.5 w-3.5" />
                  </Button>
                </DialogTrigger>
                <DialogContent className="sm:max-w-lg">
                  <DialogHeader>
                    <DialogTitle>Встроить видео</DialogTitle>
                    <DialogDescription>Скопируйте iframe-код и вставьте на ваш сайт или портал компании.</DialogDescription>
                  </DialogHeader>
                  <div className="space-y-4 pt-2">
                    <div className="grid gap-4 sm:grid-cols-2">
                      <div className="space-y-2">
                        <Label htmlFor="embed-width">Ширина</Label>
                        <Input id="embed-width" value={embedWidth} onChange={(event) => setEmbedWidth(event.target.value)} inputMode="numeric" />
                      </div>
                      <div className="space-y-2">
                        <Label htmlFor="embed-height">Высота</Label>
                        <Input id="embed-height" value={embedHeight} onChange={(event) => setEmbedHeight(event.target.value)} inputMode="numeric" />
                      </div>
                    </div>
                    <div className="space-y-2">
                      <Label htmlFor="embed-code">Код</Label>
                      <Textarea id="embed-code" readOnly value={getEmbedCode()} className="min-h-[140px] font-mono text-xs" />
                    </div>
                    <div className="flex justify-end">
                      <Button type="button" onClick={() => void copyEmbedCode()}>
                        {embedCopied ? <Check className="mr-2 h-4 w-4" /> : <Copy className="mr-2 h-4 w-4" />}
                        {embedCopied ? "Скопировано" : "Скопировать код"}
                      </Button>
                    </div>
                  </div>
                </DialogContent>
              </Dialog>
            </div>

            <div className="flex items-center gap-2 lg:gap-3">
              {session ? (
                <div className="flex items-center gap-2">
                  <Button asChild variant="ghost" size="sm" className="hidden rounded-full sm:inline-flex">
                    <Link href={isOwner ? `/edit/${videoId}` : "/my-videos"}>{isOwner ? "Редактор" : "К библиотеке"}</Link>
                  </Button>
                  <Link
                    href="/account"
                    title={session.user.email}
                    className="flex h-8 w-8 items-center justify-center rounded-full bg-gradient-to-br from-rose-400 to-orange-400 text-xs font-medium text-white"
                  >
                    {session.user.email.slice(0, 2).toUpperCase()}
                  </Link>
                </div>
              ) : (
                <Button asChild className="bg-qreata-dark text-white hover:bg-qreata-dark-hover">
                  <Link href="/auth">Войти</Link>
                </Button>
              )}
            </div>
          </div>
        </div>
      </header>

      <div className="flex-1 min-h-0 flex">
        <ResizablePanelGroup direction="horizontal" className="flex-1" onLayout={handlePanelResize}>
          <ResizablePanel defaultSize={panelCollapsed ? 100 : 100 - panelSize} minSize={50}>
            <div className="h-full flex flex-col overflow-auto">
              <div className="flex-1 flex items-center justify-center p-2 lg:p-4 pb-2 lg:pb-4">
                <div className="w-full max-w-full lg:max-w-none">
                  <BoxVideoPlayer
                    ref={playerRef}
                    url={playbackUrl}
                    mimeType={video.mimeType}
                    title={video.originalFilename}
                    videoId={video.id}
                    duration={video.durationSeconds}
                    posterUrl={video.thumbnailUrl}
                    chapters={chapters}
                    isOwner={isOwner}
                    onTimeUpdate={setCurrentTime}
                    onCommentsChange={handlePlayerCommentsChange}
                  />
                </div>
              </div>

              <div className="flex-shrink-0 border-t bg-slate-50 px-4 py-3">
                <div className="mx-auto flex max-w-5xl items-center justify-between gap-3">
                  <div className="min-w-0">
                    <p className="truncate text-sm font-medium text-qreata-dark">{video.originalFilename}</p>
                    <p className="text-xs text-slate-500">{new Date(video.createdAt).toLocaleString("ru-RU")}</p>
                  </div>
                  <div className="flex flex-wrap gap-2">
                    {panelCollapsed ? (
                      <Button type="button" variant="outline" className="rounded-full" onClick={togglePanel}>
                        Показать панель
                      </Button>
                    ) : null}
                    <Button asChild variant="ghost" className="rounded-full">
                      <Link href="/my-videos">К библиотеке</Link>
                    </Button>
                    {isOwner ? (
                      <Button asChild variant="outline" className="rounded-full">
                        <Link href={`/edit/${videoId}`}>Редактор</Link>
                      </Button>
                    ) : null}
                  </div>
                </div>
              </div>

              {error || status ? (
                <div className={cn("px-4 py-2 text-center text-xs", error ? "text-rose-600" : "text-slate-500")}>{error || status}</div>
              ) : null}
            </div>
          </ResizablePanel>

          {!panelCollapsed ? <ResizableHandle withHandle className="bg-border hover:bg-primary/20 transition-colors hidden lg:flex" /> : null}

          {!panelCollapsed ? (
            <ResizablePanel defaultSize={panelSize} minSize={20} maxSize={50} className="border-l bg-white hidden lg:flex flex-col">
              {renderRightPanel()}
            </ResizablePanel>
          ) : null}
        </ResizablePanelGroup>

        {panelCollapsed ? (
          <button
            type="button"
            onClick={togglePanel}
            className="fixed right-4 top-1/2 hidden -translate-y-1/2 rounded-lg border border-slate-200 bg-white p-2 text-slate-500 shadow-lg transition-colors hover:text-slate-700 lg:block"
            title="Показать панель"
          >
            <PanelRight className="h-5 w-5" />
          </button>
        ) : null}
      </div>

      <div className="fixed inset-x-0 bottom-0 z-30 border-t border-slate-200 bg-white/95 backdrop-blur lg:hidden">
        <div className={`grid h-16 items-center ${isOwner ? "grid-cols-5" : "grid-cols-4"}`}>
          <button type="button" className="flex flex-col items-center justify-center gap-1 text-[10px] text-slate-600" onClick={() => openMobileTab("transcript")}>
            <FileText className="h-5 w-5" />
            <span>Транскрипт</span>
          </button>
          {isOwner ? (
            <button type="button" className="flex flex-col items-center justify-center gap-1 text-[10px] text-slate-600" onClick={() => openMobileTab("generate")}>
              <Sparkles className="h-5 w-5" />
              <span>AI</span>
            </button>
          ) : null}
          <button type="button" className="flex flex-col items-center justify-center gap-1 text-[10px] text-slate-600" onClick={() => openMobileTab("documents")}>
            <FolderOpen className="h-5 w-5" />
            <span>Документы</span>
          </button>
          <button type="button" className="relative flex flex-col items-center justify-center gap-1 text-[10px] text-slate-600" onClick={() => openMobileTab("comments")}>
            <MessageCircle className="h-5 w-5" />
            <span>Комментарии</span>
            {comments.length > 0 ? (
              <span className="absolute right-4 top-2 inline-flex h-4 min-w-4 items-center justify-center rounded-full bg-qreata-dark px-1 text-[9px] text-white">
                {comments.length}
              </span>
            ) : null}
          </button>
          <button
            type="button"
            className="flex flex-col items-center justify-center gap-1 text-[10px] text-slate-600"
            onClick={() => openMobileTab(isOwner ? "activity" : "documents")}
          >
            {isOwner ? <Activity className="h-5 w-5" /> : <Sparkles className="h-5 w-5" />}
            <span>{isOwner ? "Активность" : "Ещё"}</span>
          </button>
        </div>
      </div>

      <Sheet open={mobileSheetOpen} onOpenChange={setMobileSheetOpen}>
        <SheetContent side="bottom" className="h-[78vh] rounded-t-3xl px-0 pb-0">
          <SheetHeader className="px-4 pb-2">
            <SheetTitle>
              {mobileActiveTab === "transcript"
                ? "Транскрипт"
                : mobileActiveTab === "generate"
                  ? "AI-генерация"
                  : mobileActiveTab === "documents"
                    ? "Документы"
                    : mobileActiveTab === "comments"
                      ? `Комментарии${comments.length ? ` (${comments.length})` : ""}`
                      : "Активность"}
            </SheetTitle>
          </SheetHeader>
          <div className="h-[calc(78vh-4rem)] overflow-auto px-4 pb-6">
            {mobileActiveTab === "transcript" ? renderTranscriptSection() : null}
            {mobileActiveTab === "generate" ? renderGenerateSection() : null}
            {mobileActiveTab === "documents" ? renderDocumentsSection() : null}
            {mobileActiveTab === "comments" ? renderCommentsSection() : null}
            {mobileActiveTab === "activity" ? renderActivitySection() : null}
          </div>
        </SheetContent>
      </Sheet>
    </div>
  );
}
