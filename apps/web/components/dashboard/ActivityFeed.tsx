"use client";

import Link from "next/link";
import { Eye, MessageSquare, Upload } from "lucide-react";
import { useTranslations } from "next-intl";
import type { DashboardStats } from "@qreata-box/contracts";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { cn } from "@/lib/utils";

interface ActivityFeedProps {
  activities: DashboardStats["recentActivity"];
  className?: string;
}

function formatRelativeTime(timestamp: string, t: ReturnType<typeof useTranslations<"dashboard">>): string {
  const now = new Date();
  const date = new Date(timestamp);
  const diffMs = now.getTime() - date.getTime();
  const diffMins = Math.floor(diffMs / 60000);
  const diffHours = Math.floor(diffMs / 3600000);
  const diffDays = Math.floor(diffMs / 86400000);

  if (diffMins < 1) return t("justNow");
  if (diffMins < 60) return t("minutesAgo", { count: diffMins });
  if (diffHours < 24) return t("hoursAgo", { count: diffHours });
  if (diffDays < 7) return t("daysAgo", { count: diffDays });
  return date.toLocaleDateString("ru-RU");
}

export function ActivityFeed({ activities, className }: ActivityFeedProps) {
  const t = useTranslations("dashboard");

  if (!activities.length) {
    return (
      <Card className={cn("border-slate-200 rounded-2xl", className)}>
        <CardHeader>
          <CardTitle className="text-lg font-semibold text-qreata-dark">{t("recentActivity")}</CardTitle>
        </CardHeader>
        <CardContent>
          <p className="py-8 text-center text-muted-foreground">{t("noActivity")}</p>
        </CardContent>
      </Card>
    );
  }

  return (
    <Card className={cn("border-slate-200 rounded-2xl", className)}>
      <CardHeader>
        <CardTitle className="text-lg font-semibold text-qreata-dark">{t("recentActivity")}</CardTitle>
      </CardHeader>
      <CardContent className="space-y-4">
        {activities.map((activity) => (
          <Link
            key={activity.id}
            href={`/share/${activity.videoId}`}
            className="group flex items-center gap-3 rounded-xl p-2 transition-colors hover:bg-slate-50 sm:gap-4 sm:p-3"
          >
            <div
              className={cn(
                "flex h-8 w-8 flex-shrink-0 items-center justify-center rounded-lg sm:h-10 sm:w-10",
                activity.type === "view"
                  ? "bg-blue-100 text-blue-600"
                  : activity.type === "comment"
                    ? "bg-purple-100 text-purple-600"
                    : "bg-green-100 text-green-600"
              )}
            >
              {activity.type === "view" ? (
                <Eye className="h-4 w-4 sm:h-5 sm:w-5" />
              ) : activity.type === "comment" ? (
                <MessageSquare className="h-4 w-4 sm:h-5 sm:w-5" />
              ) : (
                <Upload className="h-4 w-4 sm:h-5 sm:w-5" />
              )}
            </div>
            <div className="min-w-0 flex-1">
              <p className="truncate text-xs font-medium text-qreata-dark transition-colors group-hover:text-rose-500 sm:text-sm">
                {activity.type === "view" ? t("activityView") : activity.type === "comment" ? t("activityComment") : t("activityUpload")}
              </p>
              <p className="truncate text-xs text-muted-foreground sm:text-sm">{activity.videoTitle}</p>
            </div>
            <span className="whitespace-nowrap text-[10px] text-muted-foreground sm:text-xs">{formatRelativeTime(activity.timestamp, t)}</span>
          </Link>
        ))}
      </CardContent>
    </Card>
  );
}
