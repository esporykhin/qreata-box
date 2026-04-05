"use client";

import { useBranding } from "@/hooks/use-branding";
import Image from "next/image";
import { useRouter, useSearchParams } from "next/navigation";
import { startTransition, useEffect, useState } from "react";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { boxApiFetch, getApiErrorMessage } from "@/lib/box-api";
import type { ExtensionBridgeExchangeResponse } from "@qreata-box/contracts";

export function ExtensionLoginClient() {
  const router = useRouter();
  const branding = useBranding();
  const searchParams = useSearchParams();
  const [status, setStatus] = useState("Подключаем вход из расширения...");
  const [error, setError] = useState("");

  useEffect(() => {
    const code = searchParams.get("code");
    const next = searchParams.get("next") || "/my-videos";

    if (!code) {
      setError("Отсутствует код авторизации");
      return;
    }

    void (async () => {
      try {
        const response = await boxApiFetch<ExtensionBridgeExchangeResponse>("/api/extension/auth/exchange", {
          method: "POST",
          body: JSON.stringify({ code })
        });
        setStatus(`Сессия для ${response.session.user.displayName} установлена. Открываем рабочее пространство...`);
        startTransition(() => {
          router.replace(next);
        });
      } catch (requestError) {
        setError(getApiErrorMessage(requestError));
      }
    })();
  }, [router, searchParams]);

  return (
    <div className="relative flex min-h-screen items-center justify-center overflow-hidden bg-gradient-to-b from-qreata-primary-50 via-qreata-primary-100 to-white p-4">
      <div className="pointer-events-none absolute inset-0 overflow-hidden">
        <div className="absolute right-0 top-20 h-[600px] w-[600px] rounded-full bg-qreata-primary-200/40 blur-3xl" />
        <div className="absolute left-0 top-40 h-[400px] w-[400px] rounded-full bg-blue-100/40 blur-3xl" />
      </div>

      <Card className="relative z-10 w-full max-w-md border-slate-200 shadow-xl">
        <CardHeader className="space-y-3">
          <div className="mb-2 flex justify-center">
            <Image src={branding.logoUrl} alt={branding.productName} width={48} height={48} className="rounded-xl" />
          </div>
          <CardTitle className={`text-center text-xl ${error ? "text-red-600" : "text-qreata-dark"}`}>
            {error ? "Ошибка входа из расширения" : "Вход из расширения..."}
          </CardTitle>
        </CardHeader>

        <CardContent>
          <p className={`text-center text-sm ${error ? "text-red-600" : "text-slate-500"}`}>
            {error || status}
          </p>
        </CardContent>
      </Card>
    </div>
  );
}
