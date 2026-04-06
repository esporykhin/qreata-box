"use client";

import { useLocale } from "next-intl";
import { useRouter } from "next/navigation";
import { Globe } from "lucide-react";
import { Button } from "@/components/ui/button";
import { locales, type Locale } from "@/i18n/config";

const labels: Record<Locale, string> = {
  ru: "RU",
  en: "EN",
};

export function LocaleSwitcher() {
  const locale = useLocale() as Locale;
  const router = useRouter();

  function switchLocale() {
    const currentIndex = locales.indexOf(locale);
    const nextLocale = locales[(currentIndex + 1) % locales.length];
    document.cookie = `locale=${nextLocale};path=/;max-age=${60 * 60 * 24 * 365};samesite=lax`;
    router.refresh();
  }

  return (
    <Button
      variant="ghost"
      size="sm"
      className="gap-1.5 text-slate-500 hover:text-qreata-dark"
      onClick={switchLocale}
    >
      <Globe className="h-4 w-4" />
      {labels[locale]}
    </Button>
  );
}
