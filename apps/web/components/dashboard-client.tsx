"use client";

import { useTranslations } from "next-intl";
import { useState } from "react";
import { Eye, HardDrive, MessageSquare, Users, Video } from "lucide-react";
import { ActivityFeed, PeriodSelector, StatCard, TopVideos, ViewsChart } from "@/components/dashboard";
import { AppLayout } from "@/components/layout/app-layout";
import { Skeleton } from "@/components/ui/skeleton";
import { useDashboardStats, type DashboardPeriod } from "@/hooks/use-dashboard-stats";

function formatStorage(bytes: number): string {
  if (bytes === 0) return "0 Б";
  const k = 1024;
  const sizes = ["Б", "КБ", "МБ", "ГБ"];
  const index = Math.floor(Math.log(bytes) / Math.log(k));
  return `${Number.parseFloat((bytes / Math.pow(k, index)).toFixed(1))} ${sizes[index]}`;
}

function DashboardSkeleton() {
  return (
    <div className="space-y-6">
      <div className="grid grid-cols-2 gap-4 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-5 lg:gap-6">
        {Array.from({ length: 5 }).map((_, index) => (
          <Skeleton key={index} className="h-[120px] rounded-2xl sm:h-[140px]" />
        ))}
      </div>
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2 lg:gap-6">
        <Skeleton className="h-[250px] rounded-2xl sm:h-[300px]" />
        <Skeleton className="h-[250px] rounded-2xl sm:h-[300px]" />
      </div>
      <Skeleton className="h-[300px] rounded-2xl sm:h-[350px]" />
    </div>
  );
}

export function DashboardClient() {
  const t = useTranslations("dashboard");
  const [period, setPeriod] = useState<DashboardPeriod>(30);
  const { data: stats, isLoading, error } = useDashboardStats(period);

  return (
    <AppLayout>
      <div className="mb-8 flex flex-col justify-between gap-4 sm:flex-row sm:items-center">
        <div>
          <h2 className="text-2xl font-bold text-qreata-dark sm:text-3xl">{t("title")}</h2>
          <p className="mt-1 text-muted-foreground">{t("subtitle")}</p>
        </div>
        <PeriodSelector value={period} onChange={setPeriod} />
      </div>

      {isLoading ? (
        <DashboardSkeleton />
      ) : error ? (
        <div className="py-20 text-center">
          <p className="text-destructive">{t("loadError")}</p>
        </div>
      ) : stats ? (
        <div className="space-y-4 lg:space-y-6">
          <div className="grid grid-cols-2 gap-4 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-5 lg:gap-6">
            <StatCard title={t("totalVideos")} value={stats.totalVideos} icon={Video} />
            <StatCard title={t("views")} value={stats.totalViews} icon={Eye} />
            <StatCard title={t("uniqueViewers")} value={stats.uniqueViewers} icon={Users} />
            <StatCard title={t("comments")} value={stats.totalComments} icon={MessageSquare} />
            <StatCard title={t("storage")} value={formatStorage(stats.totalStorageBytes)} icon={HardDrive} className="col-span-2 sm:col-span-1" />
          </div>

          <div className="grid grid-cols-1 gap-4 lg:grid-cols-2 lg:gap-6">
            <ViewsChart data={stats.viewsByDay} />
            <TopVideos videos={stats.topVideos} />
          </div>

          <ActivityFeed activities={stats.recentActivity} />
        </div>
      ) : null}
    </AppLayout>
  );
}
