"use client";

import { useQuery } from "@tanstack/react-query";
import type { DashboardStats } from "@qreata-box/contracts";
import { boxApiFetch } from "@/lib/box-api";

export type DashboardPeriod = 7 | 14 | 30 | 90;

export function useDashboardStats(period: DashboardPeriod = 30) {
  return useQuery({
    queryKey: ["dashboard-stats", period],
    queryFn: () => boxApiFetch<DashboardStats>(`/api/dashboard/stats?period=${period}`),
    staleTime: 60_000,
    refetchInterval: 60_000,
  });
}
