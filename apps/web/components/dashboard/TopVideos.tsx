"use client";

import Link from "next/link";
import { Eye, MessageSquare, Play } from "lucide-react";
import { useTranslations } from "next-intl";
import type { DashboardStats } from "@qreata-box/contracts";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { cn } from "@/lib/utils";

interface TopVideosProps {
  videos: DashboardStats["topVideos"];
  className?: string;
}

export function TopVideos({ videos, className }: TopVideosProps) {
  const t = useTranslations("dashboard");

  if (!videos.length) {
    return (
      <Card className={cn("border-slate-200 rounded-2xl", className)}>
        <CardHeader>
          <CardTitle className="text-lg font-semibold text-qreata-dark">{t("topVideos")}</CardTitle>
        </CardHeader>
        <CardContent>
          <p className="py-8 text-center text-muted-foreground">{t("noVideosForPeriod")}</p>
        </CardContent>
      </Card>
    );
  }

  return (
    <Card className={cn("border-slate-200 rounded-2xl", className)}>
      <CardHeader>
        <CardTitle className="text-lg font-semibold text-qreata-dark">{t("topVideos")}</CardTitle>
      </CardHeader>
      <CardContent className="space-y-3">
        {videos.map((video, index) => (
          <Link
            key={video.id}
            href={`/share/${video.id}`}
            className="group flex items-center gap-2 rounded-xl p-2 transition-colors hover:bg-slate-50 sm:gap-4 sm:p-3"
          >
            <div
              className={cn(
                "flex h-6 w-6 flex-shrink-0 items-center justify-center rounded-lg text-xs font-bold sm:h-8 sm:w-8 sm:text-sm",
                index === 0 && "bg-gradient-to-br from-yellow-400 to-orange-400 text-white",
                index === 1 && "bg-gradient-to-br from-slate-300 to-slate-400 text-white",
                index === 2 && "bg-gradient-to-br from-amber-600 to-amber-700 text-white",
                index > 2 && "bg-muted text-muted-foreground"
              )}
            >
              {index + 1}
            </div>

            <div className="h-8 w-12 flex-shrink-0 overflow-hidden rounded-lg bg-muted sm:h-10 sm:w-16">
              {video.thumbnailUrl ? (
                <img src={video.thumbnailUrl} alt={video.title} className="h-full w-full object-cover" />
              ) : (
                <div className="flex h-full w-full items-center justify-center">
                  <Play className="h-3 w-3 text-muted-foreground sm:h-4 sm:w-4" />
                </div>
              )}
            </div>

            <div className="min-w-0 flex-1">
              <p className="truncate text-xs font-medium text-qreata-dark transition-colors group-hover:text-rose-500 sm:text-sm">{video.title}</p>
            </div>

            <div className="flex items-center gap-2 text-xs text-muted-foreground sm:gap-4 sm:text-sm">
              <div className="flex items-center gap-1">
                <Eye className="h-3 w-3 sm:h-4 sm:w-4" />
                <span>{video.views}</span>
              </div>
              <div className="hidden items-center gap-1 sm:flex">
                <MessageSquare className="h-4 w-4" />
                <span>{video.comments}</span>
              </div>
            </div>
          </Link>
        ))}
      </CardContent>
    </Card>
  );
}
