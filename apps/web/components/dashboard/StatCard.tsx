"use client";

import type { LucideIcon } from "lucide-react";
import { Card, CardContent } from "@/components/ui/card";
import { cn } from "@/lib/utils";

interface StatCardProps {
  title: string;
  value: string | number;
  subtitle?: string;
  icon: LucideIcon;
  trend?: {
    value: number;
    isPositive: boolean;
  };
  className?: string;
}

export function StatCard({ title, value, subtitle, icon: Icon, trend, className }: StatCardProps) {
  return (
    <Card className={cn("border-slate-200 rounded-2xl hover:shadow-lg hover:shadow-slate-200/50 transition-all duration-300", className)}>
      <CardContent className="p-4 sm:p-6">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0 space-y-1 sm:space-y-2">
            <p className="truncate text-xs font-medium text-muted-foreground sm:text-sm">{title}</p>
            <p className="text-xl font-bold text-qreata-dark sm:text-3xl">{value}</p>
            {subtitle ? <p className="text-sm text-muted-foreground">{subtitle}</p> : null}
            {trend ? (
              <p className={cn("text-sm font-medium", trend.isPositive ? "text-green-600" : "text-red-600")}>
                {trend.isPositive ? "+" : ""}
                {trend.value}% за неделю
              </p>
            ) : null}
          </div>
          <div className="flex h-10 w-10 flex-shrink-0 items-center justify-center rounded-xl bg-gradient-to-br from-rose-400 to-orange-400 sm:h-12 sm:w-12">
            <Icon className="h-5 w-5 text-white sm:h-6 sm:w-6" />
          </div>
        </div>
      </CardContent>
    </Card>
  );
}
