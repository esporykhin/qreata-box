"use client";

import { useEffect } from "react";
import { Suspense } from "react";
import { useRouter } from "next/navigation";
import { Sidebar } from "@/components/layout/sidebar";
import { boxApiFetch } from "@/lib/box-api";
import type { SessionResponse } from "@qreata-box/contracts";

interface AppLayoutProps {
  children: React.ReactNode;
}

export function AppLayout({ children }: AppLayoutProps) {
  const router = useRouter();

  useEffect(() => {
    void (async () => {
      try {
        const session = await boxApiFetch<SessionResponse>("/api/auth/session");
        if (!session.authenticated) {
          router.push("/auth");
        }
      } catch {
        router.push("/auth");
      }
    })();
  }, [router]);

  return (
    <div className="min-h-screen bg-gradient-to-b from-qreata-primary-50 to-white relative">
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        <div className="absolute top-0 right-1/4 w-[500px] h-[500px] bg-qreata-primary-200/30 blur-3xl rounded-full" />
        <div className="absolute bottom-0 left-1/4 w-[400px] h-[400px] bg-blue-100/30 blur-3xl rounded-full" />
      </div>

      <Suspense fallback={null}>
        <Sidebar />
      </Suspense>
      <main className="lg:pl-64 relative z-10">
        <div className="container mx-auto p-4 pt-16 lg:pt-6 lg:p-10">{children}</div>
      </main>
    </div>
  );
}
