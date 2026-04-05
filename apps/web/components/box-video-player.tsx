"use client";

import Link from "next/link";
import { forwardRef, useCallback, useEffect, useImperativeHandle, useMemo, useRef, useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import {
  Loader2,
  Maximize,
  MessageCircle,
  Minimize,
  Pause,
  Play,
  RotateCcw,
  Scissors,
  Volume2,
  VolumeX,
  X
} from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Slider } from "@/components/ui/slider";
import { useToast } from "@/components/ui/use-toast";
import { boxApiFetch, getApiErrorMessage } from "@/lib/box-api";
import { cn } from "@/lib/utils";
import type {
  CreateVideoCommentRequest,
  VideoChapter,
  VideoComment,
  VideoCommentsResponse
} from "@qreata-box/contracts";

export interface BoxVideoPlayerHandle {
  seekTo: (time: number) => void;
  refreshComments: () => void;
}

interface BoxVideoPlayerProps {
  url: string;
  mimeType?: string | null;
  title: string;
  videoId: string;
  duration?: number | null;
  width?: number;
  height?: number;
  posterUrl?: string | null;
  fallbackUrl?: string | null;
  chapters?: VideoChapter[];
  isOwner?: boolean;
  onTimeUpdate?: (time: number) => void;
  onSeek?: (time: number) => void;
  onCommentsChange?: (comments: VideoComment[]) => void;
}

function formatTime(seconds: number) {
  if (!seconds || Number.isNaN(seconds) || !Number.isFinite(seconds)) {
    return "0:00";
  }

  const minutes = Math.floor(seconds / 60);
  const remainder = Math.floor(seconds % 60);
  return `${minutes}:${String(remainder).padStart(2, "0")}`;
}

export const BoxVideoPlayer = forwardRef<BoxVideoPlayerHandle, BoxVideoPlayerProps>(function BoxVideoPlayer(
  {
    url,
    mimeType,
    title,
    videoId,
    duration: initialDuration,
    width,
    height,
    posterUrl,
    fallbackUrl,
    chapters = [],
    isOwner = false,
    onTimeUpdate,
    onSeek,
    onCommentsChange
  },
  ref
) {
  const videoRef = useRef<HTMLVideoElement>(null);
  const containerRef = useRef<HTMLDivElement>(null);
  const progressBarRef = useRef<HTMLDivElement>(null);
  const controlsTimeoutRef = useRef<number | null>(null);
  const bufferingTimeoutRef = useRef<number | null>(null);

  const [currentUrl, setCurrentUrl] = useState(url);
  const [triedFallback, setTriedFallback] = useState(false);
  const [isPlaying, setIsPlaying] = useState(false);
  const [currentTime, setCurrentTime] = useState(0);
  const [duration, setDuration] = useState(initialDuration ?? 0);
  const [volume, setVolume] = useState(1);
  const [isMuted, setIsMuted] = useState(false);
  const [isCommentMode, setIsCommentMode] = useState(false);
  const [newComment, setNewComment] = useState("");
  const [isVideoReady, setIsVideoReady] = useState(false);
  const [isDragging, setIsDragging] = useState(false);
  const [activeCommentId, setActiveCommentId] = useState<string | null>(null);
  const [hoveredChapter, setHoveredChapter] = useState<VideoChapter | null>(null);
  const [isBuffering, setIsBuffering] = useState(false);
  const [bufferedPercent, setBufferedPercent] = useState(0);
  const [isFullscreen, setIsFullscreen] = useState(false);
  const [videoError, setVideoError] = useState<string | null>(null);
  const [showControls, setShowControls] = useState(true);
  const [commentError, setCommentError] = useState<string | null>(null);
  const { toast } = useToast();

  const sortedChapters = useMemo(
    () => [...chapters].sort((left, right) => left.startTime - right.startTime),
    [chapters]
  );

  const aspectRatio = width && height ? width / height : 16 / 9;

  useEffect(() => {
    if (url && url !== currentUrl) {
      setCurrentUrl(url);
      setTriedFallback(false);
      setVideoError(null);
      setIsVideoReady(false);
      if (videoRef.current) {
        videoRef.current.load();
      }
    }
  }, [currentUrl, url]);

  useEffect(() => {
    setDuration(initialDuration ?? 0);
    setCurrentTime(0);
    setIsPlaying(false);
    setIsVideoReady(false);
    setBufferedPercent(0);
    setVideoError(null);
  }, [initialDuration, url]);

  const { data: comments = [], refetch: refetchComments } = useQuery<VideoComment[]>({
    queryKey: ["box-video-comments", videoId],
    queryFn: async () => {
      const response = await boxApiFetch<VideoCommentsResponse>(`/api/videos/${videoId}/comments`);
      return response.comments;
    }
  });

  useImperativeHandle(ref, () => ({
    seekTo(time: number) {
      if (!videoRef.current) {
        return;
      }

      videoRef.current.currentTime = time;
      setCurrentTime(time);
      onSeek?.(time);
    },
    refreshComments() {
      void refetchComments();
    }
  }), [onSeek, refetchComments]);

  useEffect(() => {
    onCommentsChange?.(comments);
  }, [comments, onCommentsChange]);

  const addCommentMutation = useMutation({
    mutationFn: async (comment: { content: string; timestamp: number }) =>
      boxApiFetch<{ comment: VideoComment }>(`/api/videos/${videoId}/comments`, {
        method: "POST",
        body: JSON.stringify({
          content: comment.content,
          timestamp: comment.timestamp
        } satisfies CreateVideoCommentRequest)
      }),
    onSuccess: async () => {
      await refetchComments();
      setNewComment("");
      setCommentError(null);
      setIsCommentMode(false);
      toast({ title: "Комментарий добавлен", description: "Комментарий добавлен к текущему таймкоду." });
    },
    onError: (error) => {
      const message = getApiErrorMessage(error);
      setCommentError(message);
      toast({ variant: "destructive", title: "Не удалось добавить комментарий", description: message });
    }
  });

  const resetControlsTimeout = useCallback(() => {
    if (controlsTimeoutRef.current) {
      window.clearTimeout(controlsTimeoutRef.current);
    }

    setShowControls(true);

    if (isPlaying) {
      controlsTimeoutRef.current = window.setTimeout(() => {
        setShowControls(false);
      }, 3000);
    }
  }, [isPlaying]);

  useEffect(() => {
    const video = videoRef.current;
    if (!video) {
      return;
    }

    video.volume = volume;
    video.muted = isMuted;
  }, [isMuted, volume]);

  useEffect(() => {
    const video = videoRef.current;
    if (!video) {
      return;
    }

    const handleTimeUpdate = () => {
      if (!isDragging) {
        setCurrentTime(video.currentTime);
        onTimeUpdate?.(video.currentTime);
      }
      if (isBuffering) {
        setIsBuffering(false);
      }
    };

    const handlePlay = () => {
      setIsPlaying(true);
      resetControlsTimeout();
    };

    const handlePause = () => {
      setIsPlaying(false);
      setShowControls(true);
      if (controlsTimeoutRef.current) {
        window.clearTimeout(controlsTimeoutRef.current);
      }
    };

    const handleLoadedMetadata = () => {
      if (!initialDuration && Number.isFinite(video.duration)) {
        setDuration(video.duration);
      }
      setIsVideoReady(true);
    };

    const handleWaiting = () => {
      setIsBuffering(true);
      if (bufferingTimeoutRef.current) {
        window.clearTimeout(bufferingTimeoutRef.current);
      }
      bufferingTimeoutRef.current = window.setTimeout(() => {
        setIsBuffering(false);
      }, 8000);
    };

    const handleCanPlay = () => {
      setIsBuffering(false);
      if (bufferingTimeoutRef.current) {
        window.clearTimeout(bufferingTimeoutRef.current);
      }
    };

    const handleProgress = () => {
      if (video.buffered.length > 0 && video.duration) {
        const bufferedEnd = video.buffered.end(video.buffered.length - 1);
        setBufferedPercent((bufferedEnd / video.duration) * 100);
      }
    };

    const handleError = () => {
      const error = video.error;
      setIsBuffering(false);

      if (bufferingTimeoutRef.current) {
        window.clearTimeout(bufferingTimeoutRef.current);
      }

      if (error && fallbackUrl && !triedFallback) {
        setTriedFallback(true);
        setCurrentUrl(fallbackUrl);
        setVideoError(null);
        return;
      }

      if (error?.code === 4) {
        const isIOS = /iPad|iPhone|iPod/.test(window.navigator.userAgent);
        const isWebm = currentUrl.toLowerCase().includes(".webm") || mimeType === "video/webm";
        if (isIOS && isWebm) {
          setVideoError("Формат WebM не поддерживается на iOS. Откройте видео на компьютере или Android.");
          return;
        }
        setVideoError("Формат видео не поддерживается вашим браузером.");
        return;
      }

      setVideoError("Видео не удалось загрузить. Попробуйте обновить страницу.");
    };

    video.addEventListener("timeupdate", handleTimeUpdate);
    video.addEventListener("play", handlePlay);
    video.addEventListener("pause", handlePause);
    video.addEventListener("loadedmetadata", handleLoadedMetadata);
    video.addEventListener("waiting", handleWaiting);
    video.addEventListener("canplay", handleCanPlay);
    video.addEventListener("playing", handleCanPlay);
    video.addEventListener("progress", handleProgress);
    video.addEventListener("error", handleError);

    return () => {
      video.removeEventListener("timeupdate", handleTimeUpdate);
      video.removeEventListener("play", handlePlay);
      video.removeEventListener("pause", handlePause);
      video.removeEventListener("loadedmetadata", handleLoadedMetadata);
      video.removeEventListener("waiting", handleWaiting);
      video.removeEventListener("canplay", handleCanPlay);
      video.removeEventListener("playing", handleCanPlay);
      video.removeEventListener("progress", handleProgress);
      video.removeEventListener("error", handleError);
    };
  }, [fallbackUrl, initialDuration, isBuffering, isDragging, mimeType, onTimeUpdate, resetControlsTimeout, triedFallback]);

  useEffect(() => {
    const handleFullscreenChange = () => {
      const webkitDocument = document as Document & { webkitFullscreenElement?: Element };
      setIsFullscreen(Boolean(document.fullscreenElement) || Boolean(webkitDocument.webkitFullscreenElement));
    };

    const handleMouseUp = () => setIsDragging(false);

    document.addEventListener("fullscreenchange", handleFullscreenChange);
    document.addEventListener("webkitfullscreenchange", handleFullscreenChange as EventListener);
    window.addEventListener("mouseup", handleMouseUp);

    return () => {
      document.removeEventListener("fullscreenchange", handleFullscreenChange);
      document.removeEventListener("webkitfullscreenchange", handleFullscreenChange as EventListener);
      window.removeEventListener("mouseup", handleMouseUp);
      if (controlsTimeoutRef.current) {
        window.clearTimeout(controlsTimeoutRef.current);
      }
      if (bufferingTimeoutRef.current) {
        window.clearTimeout(bufferingTimeoutRef.current);
      }
    };
  }, []);

  function handlePlayPause() {
    if (!videoRef.current) {
      return;
    }

    if (isPlaying) {
      videoRef.current.pause();
      return;
    }

    void videoRef.current.play().catch(() => {
      setVideoError("Не удалось начать воспроизведение.");
    });
  }

  function handleVolumeChange([nextVolume]: number[]) {
    if (!videoRef.current) {
      return;
    }

    videoRef.current.volume = nextVolume;
    setVolume(nextVolume);
    setIsMuted(nextVolume === 0);
  }

  function handleMuteToggle() {
    if (!videoRef.current) {
      return;
    }

    const nextMutedState = !isMuted;
    videoRef.current.muted = nextMutedState;
    setIsMuted(nextMutedState);
    if (!nextMutedState) {
      videoRef.current.volume = volume;
    }
  }

  function updateProgress(clientX: number) {
    if (!progressBarRef.current || !videoRef.current || !duration) {
      return;
    }

    const rect = progressBarRef.current.getBoundingClientRect();
    const ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
    const nextTime = ratio * duration;
    videoRef.current.currentTime = nextTime;
    setCurrentTime(nextTime);
    onSeek?.(nextTime);
  }

  function handleCommentClick(timestamp: number) {
    if (!videoRef.current) {
      return;
    }

    videoRef.current.currentTime = timestamp;
    setCurrentTime(timestamp);
    onSeek?.(timestamp);
  }

  async function handleFullscreen() {
    const video = videoRef.current;
    const container = containerRef.current;
    if (!video || !container) {
      return;
    }

    try {
      if ("webkitEnterFullscreen" in video && typeof (video as HTMLVideoElement & { webkitEnterFullscreen?: () => void }).webkitEnterFullscreen === "function") {
        (video as HTMLVideoElement & { webkitEnterFullscreen: () => void }).webkitEnterFullscreen();
        return;
      }

      if (!document.fullscreenElement) {
        await container.requestFullscreen();
        setIsFullscreen(true);
      } else {
        await document.exitFullscreen();
        setIsFullscreen(false);
      }
    } catch {
      setVideoError("Не удалось открыть полноэкранный режим.");
    }
  }

  const activeChapter = sortedChapters.find(
    (chapter) => currentTime >= chapter.startTime && currentTime < chapter.endTime
  );

  return (
    <div
      ref={containerRef}
      className={cn(
        "relative group w-full overflow-hidden rounded-lg bg-black",
        isFullscreen && "flex h-full w-full items-center justify-center rounded-none"
      )}
      style={!isFullscreen ? { aspectRatio, maxHeight: "calc(100vh - 180px)" } : undefined}
      onMouseMove={resetControlsTimeout}
      onTouchStart={resetControlsTimeout}
    >
      <video
        ref={videoRef}
        src={currentUrl}
        poster={posterUrl ?? undefined}
        crossOrigin="use-credentials"
        className={cn("h-full w-full object-contain", isFullscreen && "max-h-full max-w-full")}
        onClick={handlePlayPause}
        preload="metadata"
        playsInline
      />

      {isBuffering && !videoError ? (
        <div className="absolute inset-0 flex items-center justify-center bg-black/20 pointer-events-none">
          <div className="rounded-full bg-black/60 p-4">
            <Loader2 className="h-8 w-8 animate-spin text-white" />
          </div>
        </div>
      ) : null}

      {videoError ? (
        <div className="absolute inset-0 flex items-center justify-center bg-black/60">
          <div className="space-y-2 p-4 text-center text-white">
            <p className="text-sm">{videoError}</p>
            <button
              className="text-xs underline"
              onClick={() => {
                setVideoError(null);
                videoRef.current?.load();
              }}
            >
              Попробовать снова
            </button>
          </div>
        </div>
      ) : null}

      {!isPlaying && !isBuffering && !videoError ? (
        <div className="absolute inset-0 flex cursor-pointer items-center justify-center" onClick={handlePlayPause}>
          <div className="rounded-full bg-black/40 p-4 transition-colors hover:bg-black/60">
            <Play className="h-12 w-12 fill-white text-white" />
          </div>
        </div>
      ) : null}

      {isVideoReady ? (
        <div
          className={cn(
            "absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/80 via-black/40 to-transparent transition-opacity duration-300",
            showControls ? "opacity-100" : "opacity-0",
            "group-hover:opacity-100"
          )}
        >
          {isCommentMode ? (
            <div className="absolute bottom-20 left-0 right-0 mb-2 px-4">
              <div className="flex gap-2 rounded-lg border bg-background/95 p-3 backdrop-blur-sm">
                <Input
                  value={newComment}
                  onChange={(event) => {
                    setNewComment(event.target.value);
                    if (commentError) {
                      setCommentError(null);
                    }
                  }}
                  placeholder="Добавить комментарий..."
                  className="flex-1"
                  onKeyDown={(event) => {
                    if (event.key === "Enter" && !event.shiftKey) {
                      event.preventDefault();
                      if (!newComment.trim() || addCommentMutation.isPending) {
                        return;
                      }
                      addCommentMutation.mutate({ content: newComment.trim(), timestamp: currentTime });
                    }
                    if (event.key === "Escape") {
                      setIsCommentMode(false);
                      setCommentError(null);
                    }
                  }}
                />
                <Button
                  onClick={() => addCommentMutation.mutate({ content: newComment.trim(), timestamp: currentTime })}
                  disabled={!newComment.trim() || addCommentMutation.isPending}
                >
                  {addCommentMutation.isPending ? "Сохраняем..." : "Добавить"}
                </Button>
              </div>
              {commentError ? (
                <p className="mt-2 rounded-md border border-rose-200 bg-rose-50 px-3 py-2 text-xs text-rose-700">{commentError}</p>
              ) : null}
            </div>
          ) : null}

          <div className="relative mb-1 h-8 px-4">
            {comments.map((comment) => {
              const position = (comment.timestamp / (duration || 1)) * 100;
              if (position < 0 || position > 100) {
                return null;
              }

              const isActive = activeCommentId === comment.id;
              return (
                <div
                  key={comment.id}
                  className="absolute top-0"
                  style={{ left: `${position}%`, transform: "translateX(-50%)" }}
                >
                  <button
                    className={cn(
                      "flex h-6 w-6 items-center justify-center rounded-full transition-all",
                      isActive
                        ? "scale-110 bg-primary text-primary-foreground"
                        : "bg-primary/80 text-primary-foreground hover:scale-110 hover:bg-primary"
                    )}
                    onClick={(event) => {
                      event.stopPropagation();
                      if (isActive) {
                        setActiveCommentId(null);
                        return;
                      }
                      setActiveCommentId(comment.id);
                      handleCommentClick(comment.timestamp);
                    }}
                  >
                    <MessageCircle className="h-3.5 w-3.5" />
                  </button>
                  {isActive ? (
                    <div className="absolute bottom-full left-1/2 z-50 mb-2 -translate-x-1/2">
                      <div className="min-w-[200px] max-w-[300px] rounded-lg border bg-background p-3 shadow-lg">
                        <div className="flex items-start justify-between gap-2">
                          <p className="text-sm text-foreground">{comment.content}</p>
                          <button
                            className="shrink-0 text-muted-foreground hover:text-foreground"
                            onClick={(event) => {
                              event.stopPropagation();
                              setActiveCommentId(null);
                            }}
                          >
                            <X className="h-4 w-4" />
                          </button>
                        </div>
                        <p className="mt-1 text-xs text-muted-foreground">{formatTime(comment.timestamp)}</p>
                      </div>
                      <div className="absolute -bottom-1.5 left-1/2 h-3 w-3 -translate-x-1/2 rotate-45 border-b border-r bg-background" />
                    </div>
                  ) : null}
                </div>
              );
            })}
          </div>

          {activeChapter ? (
            <div className="mb-1 px-4">
              <span className="text-xs font-medium text-white/90">{activeChapter.title}</span>
            </div>
          ) : null}

          <div className="mb-2 px-4">
            {sortedChapters.length > 1 && duration > 0 ? (
              <div
                ref={progressBarRef}
                className="relative flex h-1.5 cursor-pointer items-center gap-0.5"
                onClick={(event) => updateProgress(event.clientX)}
                onMouseDown={() => setIsDragging(true)}
                onMouseMove={(event) => {
                  if (isDragging) {
                    updateProgress(event.clientX);
                  }
                }}
              >
                {sortedChapters.map((chapter, index) => {
                  const segmentStart = chapter.startTime / duration;
                  const segmentEnd = (sortedChapters[index + 1]?.startTime ?? duration) / duration;
                  const segmentWidth = (segmentEnd - segmentStart) * 100;
                  const segmentDuration = (segmentEnd * duration) - chapter.startTime;
                  const progressInSegment =
                    currentTime <= chapter.startTime
                      ? 0
                      : currentTime >= segmentEnd * duration
                        ? 100
                        : ((currentTime - chapter.startTime) / segmentDuration) * 100;

                  return (
                    <div key={chapter.id} className="group/segment relative h-full rounded-full" style={{ width: `${segmentWidth}%` }}>
                      <div
                        className="absolute inset-0 rounded-full bg-white/20 transition-colors group-hover/segment:bg-white/40"
                        onMouseEnter={() => setHoveredChapter(chapter)}
                        onMouseLeave={() => setHoveredChapter(null)}
                      >
                        <div
                          className="absolute h-full rounded-full bg-white/30"
                          style={{
                            width: `${Math.min(
                              100,
                              Math.max(0, (((bufferedPercent / 100) * duration - chapter.startTime) / segmentDuration) * 100)
                            )}%`
                          }}
                        />
                        <div className="absolute h-full rounded-full bg-primary" style={{ width: `${progressInSegment}%` }} />
                      </div>

                      {hoveredChapter?.id === chapter.id ? (
                        <div className="absolute bottom-full left-1/2 z-50 mb-3 -translate-x-1/2">
                          <div className="rounded-lg border bg-background/95 px-3 py-2 shadow-lg backdrop-blur-sm">
                            <p className="text-xs font-medium text-foreground">{chapter.title}</p>
                            <p className="text-xs text-muted-foreground">{formatTime(chapter.startTime)}</p>
                          </div>
                        </div>
                      ) : null}
                    </div>
                  );
                })}
              </div>
            ) : (
              <div
                ref={progressBarRef}
                className="relative h-1.5 cursor-pointer rounded-full bg-white/30"
                onClick={(event) => updateProgress(event.clientX)}
                onMouseDown={() => setIsDragging(true)}
                onMouseMove={(event) => {
                  if (isDragging) {
                    updateProgress(event.clientX);
                  }
                }}
              >
                <div className="absolute h-full rounded-full bg-white/40" style={{ width: `${bufferedPercent}%` }} />
                <div className="absolute h-full rounded-full bg-primary" style={{ width: `${(currentTime / (duration || 1)) * 100}%` }} />
              </div>
            )}
          </div>

          <div className="flex items-center gap-4 px-4 pb-4">
            <Button variant="ghost" size="icon" className="text-white hover:bg-white/20" onClick={handlePlayPause}>
              {isPlaying ? <Pause className="h-5 w-5" /> : <Play className="h-5 w-5" />}
            </Button>
            <Button
              variant="ghost"
              size="icon"
              className="text-white hover:bg-white/20"
              onClick={() => {
                if (!videoRef.current) {
                  return;
                }
                videoRef.current.currentTime = Math.max(0, currentTime - 5);
              }}
            >
              <RotateCcw className="h-5 w-5" />
            </Button>

            <div className="flex items-center gap-2">
              <Button variant="ghost" size="icon" className="text-white hover:bg-white/20" onClick={handleMuteToggle}>
                {isMuted ? <VolumeX className="h-5 w-5" /> : <Volume2 className="h-5 w-5" />}
              </Button>
              <div className="w-24">
                <Slider value={[isMuted ? 0 : volume]} max={1} step={0.1} onValueChange={handleVolumeChange} className="relative z-10" />
              </div>
            </div>

            <span className="text-sm text-white">
              {formatTime(currentTime)} / {formatTime(duration)}
            </span>

            <div className="flex-1" />

            <Button
              variant="ghost"
              size="icon"
              className={cn("text-white hover:bg-white/20", isCommentMode && "bg-white/20")}
              onClick={() => {
                setVideoError(null);
                setIsCommentMode((current) => !current);
              }}
            >
              <MessageCircle className="h-5 w-5" />
            </Button>

            {isOwner ? (
              <Link href={`/edit/${videoId}`}>
                <Button variant="ghost" size="icon" className="text-white hover:bg-white/20">
                  <Scissors className="h-5 w-5" />
                </Button>
              </Link>
            ) : null}

            <Button variant="ghost" size="icon" className="text-white hover:bg-white/20" onClick={handleFullscreen}>
              {isFullscreen ? <Minimize className="h-5 w-5" /> : <Maximize className="h-5 w-5" />}
            </Button>
          </div>
        </div>
      ) : null}

      <div className="absolute left-4 top-4 rounded-full bg-black/55 px-3 py-1 text-xs font-medium text-white/85 shadow-sm">
        {title}
      </div>

      {addCommentMutation.error ? (
        <div className="absolute right-4 top-4 max-w-xs rounded-lg bg-destructive/90 px-3 py-2 text-xs text-destructive-foreground shadow-lg">
          {getApiErrorMessage(addCommentMutation.error)}
        </div>
      ) : null}
    </div>
  );
});
