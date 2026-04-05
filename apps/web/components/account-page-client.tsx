"use client";

import { useBranding } from "@/hooks/use-branding";
import { useEffect, useMemo, useState } from "react";
import {
  Building2,
  Calendar,
  Download,
  HardDrive,
  Loader2,
  LogOut,
  Mail,
  ShieldCheck,
  User2,
  Video
} from "lucide-react";
import { AppLayout } from "@/components/layout/app-layout";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Progress } from "@/components/ui/progress";
import { BOX_API_URL, boxApiFetch, getApiErrorMessage } from "@/lib/box-api";
import type { SessionResponse, VideoListItem } from "@qreata-box/contracts";

interface AccountData {
  session: SessionResponse["session"];
  videos: VideoListItem[];
}

function formatStorage(bytes: number) {
  if (bytes <= 0) {
    return "0 Б";
  }

  const sizes = ["Б", "КБ", "МБ", "ГБ", "ТБ"];
  const index = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), sizes.length - 1);
  const value = bytes / 1024 ** index;
  return `${value.toFixed(value >= 10 || index === 0 ? 0 : 1)} ${sizes[index]}`;
}

export function AccountPageClient() {
  const branding = useBranding();
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [data, setData] = useState<AccountData | null>(null);
  const [loggingOut, setLoggingOut] = useState(false);
  const [showExtensionGuide, setShowExtensionGuide] = useState(false);

  useEffect(() => {
    void (async () => {
      try {
        const [sessionResponse, videosResponse] = await Promise.all([
          boxApiFetch<SessionResponse>("/api/auth/session"),
          boxApiFetch<{ items: VideoListItem[] }>("/api/videos")
        ]);

        setData({
          session: sessionResponse.session,
          videos: videosResponse.items
        });
      } catch (requestError) {
        setError(getApiErrorMessage(requestError));
      } finally {
        setLoading(false);
      }
    })();
  }, []);

  async function handleLogout() {
    setLoggingOut(true);
    try {
      await boxApiFetch("/api/auth/logout", { method: "POST" });
      window.location.href = "/auth";
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
      setLoggingOut(false);
    }
  }

  const stats = useMemo(() => {
    const videos = data?.videos ?? [];
    const totalVideos = videos.length;
    const totalStorageBytes = videos.reduce((sum, item) => sum + item.fileSizeBytes, 0);
    const readyVideos = videos.filter((item) => item.status === "ready").length;
    const extensionVideos = videos.filter((item) => item.source === "extension").length;
    const newestVideo = videos[0] ?? null;
    const storageLimitBytes = 100 * 1024 * 1024 * 1024;

    return {
      totalVideos,
      totalStorageBytes,
      readyVideos,
      extensionVideos,
      newestVideo,
      storageLimitBytes,
      storagePercent: totalStorageBytes > 0 ? Math.min((totalStorageBytes / storageLimitBytes) * 100, 100) : 0
    };
  }, [data?.videos]);

  return (
    <AppLayout>
      <div className="mx-auto max-w-4xl space-y-4 sm:space-y-6">
        <div>
          <h1 className="text-2xl font-bold sm:text-3xl">Мой аккаунт</h1>
          <p className="mt-1 text-sm text-muted-foreground sm:text-base">
            Настройки доступа, информация о self-hosted инсталляции и текущее использование коробки.
          </p>
        </div>

        {loading ? (
          <div className="flex items-center justify-center py-20">
            <Loader2 className="h-8 w-8 animate-spin text-rose-400" />
          </div>
        ) : error ? (
          <div className="rounded-2xl border border-rose-200 bg-rose-50 px-5 py-4 text-sm text-rose-700">{error}</div>
        ) : data?.session ? (
          <>
            <Card className="rounded-2xl border-slate-200 shadow-sm">
              <CardHeader className="p-4 sm:p-6">
                <div className="flex flex-col gap-4 sm:flex-row sm:items-start sm:justify-between">
                  <div className="space-y-2">
                    <div className="flex flex-wrap items-center gap-2">
                      <CardTitle className="text-xl sm:text-2xl text-qreata-dark">{branding.productName}</CardTitle>
                      <Badge variant="secondary" className="rounded-full bg-slate-100 text-slate-700">
                        Self-hosted
                      </Badge>
                    </div>
                    <CardDescription>
                      Коробочная инсталляция без биллинга и анонимных лимитов. Доступ только для зарегистрированных сотрудников.
                    </CardDescription>
                  </div>
                  <div className="flex flex-wrap gap-2">
                    <Button variant="outline" onClick={() => { window.location.href = "/my-videos"; }}>
                      К библиотеке
                    </Button>
                    <Button
                      variant="outline"
                      className="text-destructive hover:bg-destructive/5 hover:text-destructive"
                      onClick={() => void handleLogout()}
                      disabled={loggingOut}
                    >
                      {loggingOut ? <Loader2 className="mr-2 h-4 w-4 animate-spin" /> : <LogOut className="mr-2 h-4 w-4" />}
                      Выйти
                    </Button>
                  </div>
                </div>
              </CardHeader>
              <CardContent className="space-y-4 p-4 pt-0 sm:p-6 sm:pt-0">
                <div className="grid gap-4 md:grid-cols-2">
                  <div>
                    <div className="mb-1 flex items-center justify-between text-sm">
                      <span>Видео</span>
                      <span>
                        {stats.totalVideos} всего, {stats.readyVideos} готовы
                      </span>
                    </div>
                    <Progress value={Math.min((stats.totalVideos / 100) * 100, 100)} className="h-2" />
                  </div>
                  <div>
                    <div className="mb-1 flex items-center justify-between text-sm">
                      <span>Хранилище</span>
                      <span>
                        {formatStorage(stats.totalStorageBytes)} / {formatStorage(stats.storageLimitBytes)}
                      </span>
                    </div>
                    <Progress value={stats.storagePercent} className="h-2" />
                  </div>
                </div>

                <div className="grid gap-4 md:grid-cols-4">
                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <Video className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Всего видео</div>
                        <div className="font-medium text-qreata-dark">{stats.totalVideos}</div>
                      </div>
                    </div>
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <HardDrive className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Хранилище</div>
                        <div className="font-medium text-qreata-dark">{formatStorage(stats.totalStorageBytes)}</div>
                      </div>
                    </div>
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <ShieldCheck className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Scope</div>
                        <div className="font-medium text-qreata-dark capitalize">{data.session.scope}</div>
                      </div>
                    </div>
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <Building2 className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Из расширения</div>
                        <div className="font-medium text-qreata-dark">{stats.extensionVideos}</div>
                      </div>
                    </div>
                  </div>
                </div>
              </CardContent>
            </Card>

            <div className="grid gap-4 lg:grid-cols-[1.1fr_0.9fr]">
              <Card className="rounded-2xl border-slate-200 shadow-sm">
                <CardHeader className="p-4 sm:p-6">
                  <CardTitle className="text-lg">Профиль</CardTitle>
                  <CardDescription>Основные данные владельца текущей box-сессии.</CardDescription>
                </CardHeader>
                <CardContent className="grid gap-4 p-4 pt-0 sm:grid-cols-2 sm:p-6 sm:pt-0">
                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <User2 className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Имя</div>
                        <div className="font-medium text-qreata-dark">{data.session.user.displayName}</div>
                      </div>
                    </div>
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <Mail className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Email</div>
                        <div className="font-medium text-qreata-dark">{data.session.user.email}</div>
                      </div>
                    </div>
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <Building2 className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Организация</div>
                        <div className="font-medium text-qreata-dark">{data.session.user.organizationId}</div>
                      </div>
                    </div>
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="flex items-center gap-3">
                      <div className="rounded-xl bg-white p-2 text-rose-500 shadow-sm">
                        <Calendar className="h-5 w-5" />
                      </div>
                      <div>
                        <div className="text-xs uppercase tracking-wide text-slate-400">Пользователь создан</div>
                        <div className="font-medium text-qreata-dark">
                          {new Date(data.session.user.createdAt).toLocaleDateString("ru-RU")}
                        </div>
                      </div>
                    </div>
                  </div>
                </CardContent>
              </Card>

              <Card className="rounded-2xl border-slate-200 shadow-sm">
                <CardHeader className="p-4 sm:p-6">
                  <CardTitle className="text-lg">Доступ и активность</CardTitle>
                  <CardDescription>Параметры текущей сессии и последнее состояние библиотеки.</CardDescription>
                </CardHeader>
                <CardContent className="space-y-4 p-4 pt-0 sm:p-6 sm:pt-0">
                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="mb-2 text-xs uppercase tracking-wide text-slate-400">Сессия истекает</div>
                    <div className="font-medium text-qreata-dark">
                      {new Date(data.session.expiresAt).toLocaleString("ru-RU")}
                    </div>
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="mb-2 text-xs uppercase tracking-wide text-slate-400">Последнее видео</div>
                    {stats.newestVideo ? (
                      <>
                        <div className="font-medium text-qreata-dark">{stats.newestVideo.title}</div>
                        <div className="mt-1 text-sm text-muted-foreground">
                          {new Date(stats.newestVideo.createdAt).toLocaleString("ru-RU")}
                        </div>
                      </>
                    ) : (
                      <div className="font-medium text-qreata-dark">Видео ещё не загружались</div>
                    )}
                  </div>

                  <div className="rounded-2xl border border-slate-100 bg-slate-50 p-4">
                    <div className="mb-2 text-xs uppercase tracking-wide text-slate-400">Модель доступа</div>
                    <div className="text-sm text-slate-600">
                      Только зарегистрированные пользователи. Анонимный вход и публичные лимиты в коробочной версии отключены.
                    </div>
                  </div>
                </CardContent>
              </Card>
            </div>

            <Card className="rounded-2xl border-slate-200 shadow-sm">
              <CardHeader className="p-4 sm:p-6">
                <CardTitle className="text-lg">Chrome-расширение</CardTitle>
                <CardDescription>
                  Записывайте экран и загружайте видео прямо из браузера. Расширение уже настроено для вашей инсталляции.
                </CardDescription>
              </CardHeader>
              <CardContent className="p-4 pt-0 sm:p-6 sm:pt-0">
                <div className="flex flex-wrap gap-2">
                  <Button
                    onClick={() => {
                      window.location.href = `${BOX_API_URL}/api/extension/download`;
                    }}
                  >
                    <Download className="mr-2 h-4 w-4" />
                    Скачать расширение
                  </Button>
                  <Button variant="outline" onClick={() => setShowExtensionGuide(true)}>
                    Как установить
                  </Button>
                </div>
              </CardContent>
            </Card>

            <Dialog open={showExtensionGuide} onOpenChange={setShowExtensionGuide}>
              <DialogContent className="max-w-lg">
                <DialogHeader>
                  <DialogTitle>Установка расширения</DialogTitle>
                  <DialogDescription>
                    Chrome-расширение для записи экрана и загрузки видео в вашу инсталляцию {branding.productName}.
                  </DialogDescription>
                </DialogHeader>
                <ol className="space-y-3 text-sm text-slate-700">
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-rose-100 text-xs font-medium text-rose-700">1</span>
                    <span>Нажмите "Скачать расширение" и распакуйте скачанный ZIP-архив в любую папку.</span>
                  </li>
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-rose-100 text-xs font-medium text-rose-700">2</span>
                    <span>
                      Откройте в Chrome{" "}
                      <code className="rounded bg-slate-100 px-1.5 py-0.5 text-xs font-mono">chrome://extensions</code>
                    </span>
                  </li>
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-rose-100 text-xs font-medium text-rose-700">3</span>
                    <span>Включите переключатель "Режим разработчика" в правом верхнем углу страницы.</span>
                  </li>
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-rose-100 text-xs font-medium text-rose-700">4</span>
                    <span>Нажмите "Загрузить распакованное расширение" и выберите папку, в которую распаковали архив.</span>
                  </li>
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-rose-100 text-xs font-medium text-rose-700">5</span>
                    <span>Расширение появится на панели Chrome. Нажмите на его иконку и войдите в свой аккаунт.</span>
                  </li>
                </ol>
              </DialogContent>
            </Dialog>
          </>
        ) : (
          <div className="rounded-2xl border border-slate-200 bg-white px-5 py-4 text-sm text-slate-600 shadow-sm">
            Активная сессия не найдена.
          </div>
        )}
      </div>
    </AppLayout>
  );
}
