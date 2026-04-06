"use client";

import { useTranslations } from "next-intl";
import type { DashboardStats } from "@qreata-box/contracts";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { cn } from "@/lib/utils";

interface ViewsChartProps {
  data: DashboardStats["viewsByDay"];
  className?: string;
}

function formatDate(dateStr: string): string {
  return new Date(dateStr).toLocaleDateString("ru-RU", { day: "numeric", month: "short" });
}

function aggregateData(data: DashboardStats["viewsByDay"], maxPoints = 7) {
  if (data.length <= maxPoints) {
    return data;
  }

  const chunkSize = Math.ceil(data.length / maxPoints);
  const aggregated: DashboardStats["viewsByDay"] = [];

  for (let index = 0; index < data.length; index += chunkSize) {
    const chunk = data.slice(index, index + chunkSize);
    aggregated.push({
      date: chunk[chunk.length - 1].date,
      views: chunk.reduce((sum, item) => sum + item.views, 0),
    });
  }

  return aggregated;
}

export function ViewsChart({ data, className }: ViewsChartProps) {
  const t = useTranslations("dashboard");
  const chartData = aggregateData(data, 7);
  const maxViews = Math.max(...chartData.map((item) => item.views), 1);
  const totalViews = chartData.reduce((sum, item) => sum + item.views, 0);

  return (
    <Card className={cn("border-slate-200 rounded-2xl", className)}>
      <CardHeader>
        <div className="flex items-center justify-between">
          <CardTitle className="text-lg font-semibold text-qreata-dark">{t("viewsForPeriod")}</CardTitle>
          <span className="text-sm text-muted-foreground">{t("total")}: {totalViews}</span>
        </div>
      </CardHeader>
      <CardContent>
        <div className="flex h-40 items-end justify-between gap-3">
          {chartData.map((day) => {
            const heightPercent = maxViews > 0 ? (day.views / maxViews) * 100 : 0;
            return (
              <div key={day.date} className="flex min-w-0 flex-1 flex-col items-center gap-2">
                <span className="text-xs font-medium text-qreata-dark">{day.views}</span>
                <div className="relative w-full max-w-12 rounded-lg bg-muted" style={{ height: "100px" }}>
                  <div
                    className="absolute bottom-0 left-0 right-0 rounded-lg bg-gradient-to-t from-rose-400 to-orange-400 transition-all duration-500"
                    style={{ height: `${Math.max(heightPercent, 4)}%` }}
                  />
                </div>
                <span className="w-full truncate text-center text-xs text-muted-foreground">{formatDate(day.date)}</span>
              </div>
            );
          })}
        </div>
      </CardContent>
    </Card>
  );
}
