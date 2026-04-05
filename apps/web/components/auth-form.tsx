"use client";

import { useBranding } from "@/hooks/use-branding";
import Image from "next/image";
import { useRouter, useSearchParams } from "next/navigation";
import { startTransition, useMemo, useState } from "react";
import { Alert, AlertDescription } from "@/components/ui/alert";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { boxApiFetch, getApiErrorMessage } from "@/lib/box-api";
import type {
  AuthSuccessResponse,
  ForgotPasswordRequest,
  ForgotPasswordResponse,
  LoginRequest,
  RegisterRequest,
  ResetPasswordRequest,
  ResetPasswordResponse
} from "@qreata-box/contracts";

type Mode = "signin" | "signup";
type AuthView = "auth" | "forgot-password";

export function AuthForm() {
  const router = useRouter();
  const branding = useBranding();
  const searchParams = useSearchParams();

  const signupPreferred = searchParams.get("signup") === "1";
  const anonymousRedirect = searchParams.get("reason") === "anonymous";
  const nextPath = searchParams.get("next") || "/my-videos";

  const [mode, setMode] = useState<Mode>(signupPreferred ? "signup" : "signin");
  const [view, setView] = useState<AuthView>("auth");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [status, setStatus] = useState("");
  const [error, setError] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [resetToken, setResetToken] = useState("");
  const [newPassword, setNewPassword] = useState("");
  const [resetReady, setResetReady] = useState(false);

  const subtitle = useMemo(() => {
    if (view === "forgot-password") {
      return "Введите email для сброса пароля";
    }

    return "Войдите или создайте аккаунт для начала работы";
  }, [view]);

  async function submitAuth(currentMode: Mode) {
    setSubmitting(true);
    setError("");
    setStatus(currentMode === "signin" ? "Входим в аккаунт..." : "Создаём аккаунт...");

    try {
      const endpoint = currentMode === "signin" ? "/api/auth/login" : "/api/auth/register";
      const payload: LoginRequest | RegisterRequest =
        currentMode === "signin"
          ? { email, password, scope: "web" }
          : { email, password, scope: "web" };

      const response = await boxApiFetch<AuthSuccessResponse>(endpoint, {
        method: "POST",
        body: JSON.stringify(payload)
      });

      setStatus(`Сессия установлена для ${response.session.user.displayName}.`);
      startTransition(() => {
        router.push(nextPath);
      });
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setSubmitting(false);
    }
  }

  async function handleForgotPassword() {
    setSubmitting(true);
    setError("");
    setStatus("Создаём код сброса...");

    try {
      const payload: ForgotPasswordRequest = { email };
      const response = await boxApiFetch<ForgotPasswordResponse>("/api/auth/forgot-password", {
        method: "POST",
        body: JSON.stringify(payload)
      });

      setStatus(response.message || "Если аккаунт с таким email существует, инструкция отправлена.");
      setResetReady(true);
      if (response.resetToken) {
        setResetToken(response.resetToken);
      }
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setSubmitting(false);
    }
  }

  async function handleResetPassword() {
    setSubmitting(true);
    setError("");
    setStatus("Обновляем пароль...");

    try {
      const payload: ResetPasswordRequest = { token: resetToken, newPassword };
      const response = await boxApiFetch<ResetPasswordResponse>("/api/auth/reset-password", {
        method: "POST",
        body: JSON.stringify(payload)
      });
      setStatus(response.message || "Пароль успешно обновлён.");
      setView("auth");
      setMode("signin");
      setPassword("");
      setNewPassword("");
      setResetToken("");
      setResetReady(false);
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="relative flex min-h-screen items-center justify-center overflow-hidden bg-gradient-to-b from-qreata-primary-50 via-qreata-primary-100 to-white p-4">
      <div className="pointer-events-none absolute inset-0 overflow-hidden">
        <div className="absolute right-0 top-20 h-[600px] w-[600px] rounded-full bg-qreata-primary-200/40 blur-3xl" />
        <div className="absolute left-0 top-40 h-[400px] w-[400px] rounded-full bg-blue-100/40 blur-3xl" />
      </div>

      <Card className="relative z-10 w-full max-w-md border-slate-200 shadow-xl">
        {anonymousRedirect ? (
          <Alert className="m-6 mb-0 border-amber-200 bg-amber-50">
            <AlertDescription className="text-sm text-amber-800">
              Для доступа к личному кабинету необходима регистрация
            </AlertDescription>
          </Alert>
        ) : null}

        <CardHeader className="space-y-3">
          <div className="mb-2 flex justify-center">
            <Image src={branding.logoUrl} alt={branding.productName} width={48} height={48} className="rounded-xl" />
          </div>
          <CardTitle className="text-center text-3xl font-bold text-qreata-dark">{branding.productName}</CardTitle>
          <CardDescription className="text-center text-slate-500">{subtitle}</CardDescription>
        </CardHeader>

        <CardContent>
          {view === "forgot-password" ? (
            <div className="space-y-6">
              <form
                className="space-y-4"
                onSubmit={(event) => {
                  event.preventDefault();
                  void handleForgotPassword();
                }}
              >
                <Input
                  type="email"
                  placeholder="Email"
                  value={email}
                  onChange={(event) => setEmail(event.target.value)}
                  required
                  className="border-slate-200 focus-visible:ring-qreata-dark"
                />
                <Button
                  type="submit"
                  className="w-full bg-qreata-dark text-white hover:bg-qreata-dark-hover"
                  disabled={submitting}
                >
                  {submitting ? "Создаём код..." : "Получить код сброса"}
                </Button>
              </form>

              {resetReady ? (
                <form
                  className="space-y-4"
                  onSubmit={(event) => {
                    event.preventDefault();
                    void handleResetPassword();
                  }}
                >
                  <Input
                    type="text"
                    placeholder="Код сброса"
                    value={resetToken}
                    onChange={(event) => setResetToken(event.target.value)}
                    required
                    className="border-slate-200 focus-visible:ring-qreata-dark"
                  />
                  <Input
                    type="password"
                    placeholder="Новый пароль (минимум 8 символов)"
                    value={newPassword}
                    onChange={(event) => setNewPassword(event.target.value)}
                    minLength={8}
                    required
                    className="border-slate-200 focus-visible:ring-qreata-dark"
                  />
                  <Button
                    type="submit"
                    className="w-full bg-qreata-dark text-white hover:bg-qreata-dark-hover"
                    disabled={submitting}
                  >
                    {submitting ? "Сохраняем..." : "Сбросить пароль"}
                  </Button>
                </form>
              ) : null}

              <button
                type="button"
                onClick={() => {
                  setView("auth");
                  setError("");
                  setStatus("");
                  setResetReady(false);
                }}
                className="w-full text-sm text-slate-500 transition-colors hover:text-qreata-dark"
              >
                Вернуться ко входу
              </button>
            </div>
          ) : (
            <Tabs
              value={mode}
              onValueChange={(value) => {
                setMode(value as Mode);
                setError("");
                setStatus("");
              }}
            >
              <TabsList className="grid w-full grid-cols-2 bg-slate-100">
                <TabsTrigger value="signin" className="data-[state=active]:bg-white">
                  Вход
                </TabsTrigger>
                <TabsTrigger value="signup" className="data-[state=active]:bg-white">
                  Регистрация
                </TabsTrigger>
              </TabsList>

              <TabsContent value="signin">
                <form
                  className="mt-4 space-y-4"
                  onSubmit={(event) => {
                    event.preventDefault();
                    void submitAuth("signin");
                  }}
                >
                  <Input
                    type="email"
                    placeholder="Email"
                    value={email}
                    onChange={(event) => setEmail(event.target.value)}
                    required
                    className="border-slate-200 focus-visible:ring-qreata-dark"
                  />
                  <Input
                    type="password"
                    placeholder="Пароль"
                    value={password}
                    onChange={(event) => setPassword(event.target.value)}
                    required
                    className="border-slate-200 focus-visible:ring-qreata-dark"
                  />
                  <Button
                    type="submit"
                    className="w-full bg-qreata-dark text-white hover:bg-qreata-dark-hover"
                    disabled={submitting}
                  >
                    {submitting ? "Загрузка..." : "Войти"}
                  </Button>
                  <button
                    type="button"
                    onClick={() => {
                      setView("forgot-password");
                      setError("");
                      setStatus("");
                    }}
                    className="w-full text-sm text-slate-500 transition-colors hover:text-qreata-dark"
                  >
                    Забыли пароль?
                  </button>
                </form>
              </TabsContent>

              <TabsContent value="signup">
                <form
                  className="mt-4 space-y-4"
                  onSubmit={(event) => {
                    event.preventDefault();
                    void submitAuth("signup");
                  }}
                >
                  <Input
                    type="email"
                    placeholder="Email"
                    value={email}
                    onChange={(event) => setEmail(event.target.value)}
                    required
                    className="border-slate-200 focus-visible:ring-qreata-dark"
                  />
                  <Input
                    type="password"
                    placeholder="Пароль (минимум 8 символов)"
                    value={password}
                    onChange={(event) => setPassword(event.target.value)}
                    required
                    minLength={8}
                    className="border-slate-200 focus-visible:ring-qreata-dark"
                  />
                  <Button
                    type="submit"
                    className="w-full bg-gradient-to-br from-rose-400 to-orange-400 text-white hover:from-rose-500 hover:to-orange-500"
                    disabled={submitting}
                  >
                    {submitting ? "Загрузка..." : "Зарегистрироваться"}
                  </Button>
                </form>
              </TabsContent>
            </Tabs>
          )}

          {error ? (
            <div className="mt-4 rounded-xl border border-rose-200 bg-rose-50 px-4 py-3 text-sm text-rose-700">{error}</div>
          ) : null}
          {!error && status ? (
            <div className="mt-4 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700">{status}</div>
          ) : null}
        </CardContent>
      </Card>
    </div>
  );
}
