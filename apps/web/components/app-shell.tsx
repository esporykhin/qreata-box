"use client";

import { useTranslations } from "next-intl";
import { useBranding } from "@/hooks/use-branding";
import Link from "next/link";
import { usePathname } from "next/navigation";
import type { ReactNode } from "react";
import { AppLayout } from "@/components/layout/app-layout";

interface AppShellProps {
  eyebrow: string;
  title: string;
  subtitle: string;
  children: ReactNode;
}

export function AppShell({ eyebrow, title, subtitle, children }: AppShellProps) {
  const t = useTranslations("appShell");
  const pathname = usePathname();
  const branding = useBranding();

  const navItems = [
    { href: "/", label: t("overview") },
    { href: "/dashboard", label: t("dashboard") },
    { href: "/my-videos", label: t("myVideos") },
    { href: "/scenarios", label: t("scenarios") },
    { href: "/auth", label: t("signIn") },
  ];
  const useInternalLayout =
    pathname.startsWith("/dashboard") ||
    pathname.startsWith("/my-videos") ||
    pathname.startsWith("/scenarios") ||
    pathname.startsWith("/edit");

  if (useInternalLayout) {
    return (
      <AppLayout>
        <header className="mb-6 sm:mb-8">
          <div className="inline-flex items-center gap-2 rounded-full bg-white/80 px-3 py-1 text-xs font-semibold uppercase tracking-[0.18em] text-rose-500">
            {eyebrow}
          </div>
          <h1 className="mt-4 text-3xl sm:text-4xl font-bold tracking-tight text-qreata-dark">{title}</h1>
          <p className="mt-2 max-w-3xl text-slate-500 text-sm sm:text-base">{subtitle}</p>
        </header>
        {children}
      </AppLayout>
    );
  }

  return (
    <main className="page">
      <div className="app-frame">
        <aside className="sidebar">
          <Link href="/" className="brand">
            <span className="brand-mark">Q</span>
            <span className="brand-copy">
              <strong>{branding.productName}</strong>
              <small>Корпоративная коробка</small>
            </span>
          </Link>

          <nav className="sidebar-nav" aria-label={t("mainNav")}>
            {navItems.map((item) => {
              const active = item.href === "/" ? pathname === "/" : pathname.startsWith(item.href);
              return (
                <Link key={item.href} href={item.href} className={`sidebar-link ${active ? "active" : ""}`}>
                  {item.label}
                </Link>
              );
            })}
          </nav>
        </aside>

        <div className="shell">
          <header className="hero">
            <span className="eyebrow">{eyebrow}</span>
            <h1>{title}</h1>
            <p>{subtitle}</p>
          </header>
          {children}
        </div>
      </div>
    </main>
  );
}
