"use client";

import { useTranslations } from "next-intl";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import type { DashboardPeriod } from "@/hooks/use-dashboard-stats";

interface PeriodSelectorProps {
  value: DashboardPeriod;
  onChange: (value: DashboardPeriod) => void;
}

export function PeriodSelector({ value, onChange }: PeriodSelectorProps) {
  const t = useTranslations("dashboard");
  const periodOptions: Array<{ value: DashboardPeriod; label: string }> = [
    { value: 7, label: t("period7") },
    { value: 14, label: t("period14") },
    { value: 30, label: t("period30") },
    { value: 90, label: t("period90") },
  ];

  return (
    <Select value={value.toString()} onValueChange={(nextValue) => onChange(Number.parseInt(nextValue, 10) as DashboardPeriod)}>
      <SelectTrigger className="w-[140px]">
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {periodOptions.map((option) => (
          <SelectItem key={option.value} value={option.value.toString()}>
            {option.label}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  );
}
