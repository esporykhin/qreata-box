"use client";

import { useEffect, useState } from "react";
import { Copy, Loader2, MailPlus, RefreshCw, Trash2, UserPlus } from "lucide-react";
import { AppLayout } from "@/components/layout/app-layout";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { useToast } from "@/components/ui/use-toast";
import { boxApiFetch, getApiErrorMessage } from "@/lib/box-api";

interface Employee {
  id: string;
  email: string;
  displayName: string | null;
  role: "admin" | "user";
  status: "active" | "invited";
}

interface InviteResponse {
  inviteLink: string;
  message?: string;
}

export function EmployeesPageClient() {
  const { toast } = useToast();

  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [employees, setEmployees] = useState<Employee[]>([]);

  // Invite dialog state
  const [inviteOpen, setInviteOpen] = useState(false);
  const [inviteEmail, setInviteEmail] = useState("");
  const [inviteDisplayName, setInviteDisplayName] = useState("");
  const [inviting, setInviting] = useState(false);
  const [inviteLink, setInviteLink] = useState("");

  // Remove dialog state
  const [removeTarget, setRemoveTarget] = useState<Employee | null>(null);
  const [removing, setRemoving] = useState(false);

  // Resend state
  const [resendingId, setResendingId] = useState<string | null>(null);

  async function fetchEmployees() {
    try {
      const response = await boxApiFetch<{ employees: Employee[] }>("/api/employees");
      setEmployees(response.employees ?? []);
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    void fetchEmployees();
  }, []);

  async function handleInvite() {
    if (!inviteEmail.trim()) return;
    setInviting(true);
    setInviteLink("");
    try {
      const response = await boxApiFetch<InviteResponse>("/api/employees/invite", {
        method: "POST",
        body: JSON.stringify({
          email: inviteEmail.trim(),
          displayName: inviteDisplayName.trim() || undefined,
        }),
      });
      setInviteLink(response.inviteLink || "");
      toast({ title: "Приглашение отправлено" });
      void fetchEmployees();
    } catch (requestError) {
      toast({ variant: "destructive", title: "Ошибка", description: getApiErrorMessage(requestError) });
    } finally {
      setInviting(false);
    }
  }

  function closeInviteDialog() {
    setInviteOpen(false);
    setInviteEmail("");
    setInviteDisplayName("");
    setInviteLink("");
  }

  async function handleRemove(userId: string) {
    setRemoving(true);
    try {
      await boxApiFetch(`/api/employees/${userId}`, { method: "DELETE" });
      toast({ title: "Сотрудник удален" });
      setRemoveTarget(null);
      void fetchEmployees();
    } catch (requestError) {
      toast({ variant: "destructive", title: "Ошибка", description: getApiErrorMessage(requestError) });
    } finally {
      setRemoving(false);
    }
  }

  async function handleResendInvite(userId: string) {
    setResendingId(userId);
    try {
      await boxApiFetch(`/api/employees/${userId}/resend-invite`, { method: "POST" });
      toast({ title: "Приглашение отправлено повторно" });
    } catch (requestError) {
      toast({ variant: "destructive", title: "Ошибка", description: getApiErrorMessage(requestError) });
    } finally {
      setResendingId(null);
    }
  }

  function copyToClipboard(text: string) {
    void navigator.clipboard.writeText(text);
    toast({ title: "Ссылка скопирована" });
  }

  return (
    <AppLayout>
      <div className="mx-auto max-w-4xl space-y-4 sm:space-y-6">
        <div className="flex items-center justify-between">
          <div>
            <h1 className="text-2xl font-bold sm:text-3xl">Сотрудники</h1>
            <p className="mt-1 text-sm text-muted-foreground sm:text-base">
              Управление доступом сотрудников к системе.
            </p>
          </div>
          <Button
            onClick={() => setInviteOpen(true)}
            className="bg-qreata-dark text-white hover:bg-qreata-dark-hover"
          >
            <UserPlus className="mr-2 h-4 w-4" />
            Пригласить
          </Button>
        </div>

        {loading ? (
          <div className="flex items-center justify-center py-20">
            <Loader2 className="h-8 w-8 animate-spin text-rose-400" />
          </div>
        ) : error ? (
          <div className="rounded-2xl border border-rose-200 bg-rose-50 px-5 py-4 text-sm text-rose-700">
            {error}
          </div>
        ) : employees.length === 0 ? (
          <Card className="rounded-2xl border-slate-200 shadow-sm">
            <CardContent className="flex flex-col items-center justify-center py-16 text-center">
              <UserPlus className="mb-4 h-12 w-12 text-slate-300" />
              <p className="text-lg font-medium text-slate-600">Нет сотрудников</p>
              <p className="mt-1 text-sm text-muted-foreground">
                Пригласите первого сотрудника для начала работы.
              </p>
            </CardContent>
          </Card>
        ) : (
          <Card className="rounded-2xl border-slate-200 shadow-sm">
            <CardContent className="p-0">
              <div className="overflow-x-auto">
                <table className="w-full">
                  <thead>
                    <tr className="border-b border-slate-100">
                      <th className="px-4 py-3 text-left text-xs font-medium uppercase tracking-wide text-slate-500 sm:px-6">
                        Имя
                      </th>
                      <th className="px-4 py-3 text-left text-xs font-medium uppercase tracking-wide text-slate-500 sm:px-6">
                        Email
                      </th>
                      <th className="px-4 py-3 text-left text-xs font-medium uppercase tracking-wide text-slate-500 sm:px-6">
                        Роль
                      </th>
                      <th className="px-4 py-3 text-left text-xs font-medium uppercase tracking-wide text-slate-500 sm:px-6">
                        Статус
                      </th>
                      <th className="px-4 py-3 text-right text-xs font-medium uppercase tracking-wide text-slate-500 sm:px-6">
                        Действия
                      </th>
                    </tr>
                  </thead>
                  <tbody>
                    {employees.map((employee) => (
                      <tr key={employee.id} className="border-b border-slate-50 last:border-b-0">
                        <td className="px-4 py-3 text-sm font-medium text-slate-900 sm:px-6">
                          {employee.displayName || "-"}
                        </td>
                        <td className="px-4 py-3 text-sm text-slate-600 sm:px-6">
                          {employee.email}
                        </td>
                        <td className="px-4 py-3 sm:px-6">
                          {employee.role === "admin" ? (
                            <Badge className="bg-violet-100 text-violet-700 hover:bg-violet-100">
                              Администратор
                            </Badge>
                          ) : (
                            <Badge variant="secondary">Пользователь</Badge>
                          )}
                        </td>
                        <td className="px-4 py-3 sm:px-6">
                          {employee.status === "active" ? (
                            <Badge className="bg-emerald-100 text-emerald-700 hover:bg-emerald-100">
                              Активен
                            </Badge>
                          ) : (
                            <Badge className="bg-amber-100 text-amber-700 hover:bg-amber-100">
                              Приглашен
                            </Badge>
                          )}
                        </td>
                        <td className="px-4 py-3 text-right sm:px-6">
                          <div className="flex items-center justify-end gap-1">
                            {employee.status === "invited" && (
                              <Button
                                variant="ghost"
                                size="icon"
                                className="h-8 w-8 text-slate-400 hover:text-slate-600"
                                onClick={() => void handleResendInvite(employee.id)}
                                disabled={resendingId === employee.id}
                                title="Отправить приглашение повторно"
                              >
                                {resendingId === employee.id ? (
                                  <Loader2 className="h-4 w-4 animate-spin" />
                                ) : (
                                  <RefreshCw className="h-4 w-4" />
                                )}
                              </Button>
                            )}
                            {employee.role !== "admin" && (
                              <Button
                                variant="ghost"
                                size="icon"
                                className="h-8 w-8 text-slate-400 hover:text-red-600"
                                onClick={() => setRemoveTarget(employee)}
                                title="Удалить сотрудника"
                              >
                                <Trash2 className="h-4 w-4" />
                              </Button>
                            )}
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </CardContent>
          </Card>
        )}
      </div>

      {/* Invite Dialog */}
      <Dialog open={inviteOpen} onOpenChange={(open) => !open && closeInviteDialog()}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Пригласить сотрудника</DialogTitle>
            <DialogDescription>
              Отправьте приглашение по email. Сотрудник получит ссылку для создания аккаунта.
            </DialogDescription>
          </DialogHeader>

          {inviteLink ? (
            <div className="space-y-3">
              <div className="rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700">
                Приглашение создано. Если email не дошел, передайте ссылку вручную:
              </div>
              <div className="flex items-center gap-2">
                <Input value={inviteLink} readOnly className="text-xs" />
                <Button
                  variant="outline"
                  size="icon"
                  className="shrink-0"
                  onClick={() => copyToClipboard(inviteLink)}
                >
                  <Copy className="h-4 w-4" />
                </Button>
              </div>
              <DialogFooter>
                <Button variant="outline" onClick={closeInviteDialog}>
                  Закрыть
                </Button>
              </DialogFooter>
            </div>
          ) : (
            <form
              className="space-y-4"
              onSubmit={(e) => {
                e.preventDefault();
                void handleInvite();
              }}
            >
              <div className="space-y-2">
                <Label htmlFor="inviteEmail">Email</Label>
                <Input
                  id="inviteEmail"
                  type="email"
                  value={inviteEmail}
                  onChange={(e) => setInviteEmail(e.target.value)}
                  placeholder="colleague@company.com"
                  required
                />
              </div>
              <div className="space-y-2">
                <Label htmlFor="inviteDisplayName">Имя (необязательно)</Label>
                <Input
                  id="inviteDisplayName"
                  value={inviteDisplayName}
                  onChange={(e) => setInviteDisplayName(e.target.value)}
                  placeholder="Иван Петров"
                />
              </div>
              <DialogFooter>
                <Button type="button" variant="outline" onClick={closeInviteDialog}>
                  Отмена
                </Button>
                <Button
                  type="submit"
                  disabled={inviting || !inviteEmail.trim()}
                  className="bg-qreata-dark text-white hover:bg-qreata-dark-hover"
                >
                  {inviting ? (
                    <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                  ) : (
                    <MailPlus className="mr-2 h-4 w-4" />
                  )}
                  Отправить приглашение
                </Button>
              </DialogFooter>
            </form>
          )}
        </DialogContent>
      </Dialog>

      {/* Remove Confirmation Dialog */}
      <AlertDialog open={Boolean(removeTarget)} onOpenChange={(open) => !open && setRemoveTarget(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Удалить сотрудника?</AlertDialogTitle>
            <AlertDialogDescription>
              {removeTarget
                ? `${removeTarget.displayName || removeTarget.email} потеряет доступ к системе. Это действие нельзя отменить.`
                : ""}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={removing}>Отмена</AlertDialogCancel>
            <AlertDialogAction
              className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
              disabled={removing}
              onClick={() => {
                if (removeTarget) {
                  void handleRemove(removeTarget.id);
                }
              }}
            >
              {removing ? <Loader2 className="mr-2 h-4 w-4 animate-spin" /> : null}
              Удалить
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </AppLayout>
  );
}
