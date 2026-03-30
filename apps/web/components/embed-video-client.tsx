"use client";

import { useEffect, useState } from "react";
import { Loader2 } from "lucide-react";
import { BOX_API_URL, boxApiFetch, getApiErrorMessage } from "@/lib/box-api";
import type { PublicVideoResponse } from "@qreata-box/contracts";

interface EmbedVideoClientProps {
  videoId: string;
}

export function EmbedVideoClient({ videoId }: EmbedVideoClientProps) {
  const [playbackUrl, setPlaybackUrl] = useState<string | null>(null);
  const [status, setStatus] = useState<"loading" | "ready" | "processing" | "error">("loading");
  const [error, setError] = useState("");

  useEffect(() => {
    void (async () => {
      try {
        const response = await boxApiFetch<PublicVideoResponse>(`/api/public/videos/${videoId}`);
        if (response.video.status !== "ready" || !response.video.playbackUrl) {
          setStatus("processing");
          return;
        }

        setPlaybackUrl(`${BOX_API_URL}${response.video.playbackUrl}`);
        setStatus("ready");
      } catch (requestError) {
        setError(getApiErrorMessage(requestError));
        setStatus("error");
      }
    })();
  }, [videoId]);

  if (status === "loading") {
    return (
      <div className="fixed inset-0 flex items-center justify-center bg-black text-white">
        <div className="flex items-center gap-3 text-sm">
          <Loader2 className="h-5 w-5 animate-spin" />
          <span>Загружаем видео...</span>
        </div>
      </div>
    );
  }

  if (status === "processing") {
    return (
      <div className="fixed inset-0 flex items-center justify-center bg-black px-6 text-center text-white">
        <div className="space-y-2">
          <p className="text-sm font-medium">Видео ещё обрабатывается</p>
          <p className="text-xs text-white/70">Откройте встроенное видео чуть позже.</p>
        </div>
      </div>
    );
  }

  if (status === "error" || !playbackUrl) {
    return (
      <div className="fixed inset-0 flex items-center justify-center bg-black px-6 text-center text-sm text-white">
        {error || "Не удалось подготовить встроенное видео."}
      </div>
    );
  }

  return (
    <div className="fixed inset-0 flex items-center justify-center bg-black">
      <video
        src={playbackUrl}
        controls
        autoPlay
        playsInline
        preload="auto"
        className="h-full w-full object-contain"
      />
    </div>
  );
}
