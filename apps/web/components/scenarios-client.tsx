"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { Loader2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { AppLayout } from "@/components/layout/app-layout";
import { Textarea } from "@/components/ui/textarea";
import { boxApiFetch, getApiErrorMessage } from "@/lib/box-api";
import { cn } from "@/lib/utils";
import type {
  CreateScenarioRequest,
  GenerationScenario,
  ScenariosResponse,
  SessionResponse,
  UpdateScenarioRequest
} from "@qreata-box/contracts";

type ScenarioDrafts = Record<
  string,
  {
    name: string;
    description: string;
    systemPrompt: string;
    modelId: string;
    temperature: string;
    maxTokens: string;
  }
>;

export function ScenariosClient() {
  const router = useRouter();
  const [authenticated, setAuthenticated] = useState(false);
  const [scenarios, setScenarios] = useState<GenerationScenario[]>([]);
  const [drafts, setDrafts] = useState<ScenarioDrafts>({});
  const [status, setStatus] = useState("");
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);
  const [createDraft, setCreateDraft] = useState({
    name: "",
    description: "",
    systemPrompt: "",
    modelId: "gpt-4.1-mini",
    temperature: "0.3",
    maxTokens: "2000"
  });

  function primeDrafts(items: GenerationScenario[]) {
    const next: ScenarioDrafts = {};
    for (const scenario of items) {
      next[scenario.id] = {
        name: scenario.name,
        description: scenario.description ?? "",
        systemPrompt: scenario.systemPrompt,
        modelId: scenario.modelId,
        temperature: String(scenario.temperature),
        maxTokens: String(scenario.maxTokens)
      };
    }
    setDrafts(next);
  }

  async function load() {
    setLoading(true);
    setError("");

    try {
      const session = await boxApiFetch<SessionResponse>("/api/auth/session");
      setAuthenticated(session.authenticated);
      if (!session.authenticated) {
        setScenarios([]);
        setDrafts({});
        router.push("/auth");
        return;
      }

      const response = await boxApiFetch<ScenariosResponse>("/api/ai/scenarios");
      setScenarios(response.scenarios);
      primeDrafts(response.scenarios);
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    void load();
  }, [router]);

  function setDraft(id: string, patch: Partial<ScenarioDrafts[string]>) {
    setDrafts((current) => ({
      ...current,
      [id]: {
        name: current[id]?.name ?? "",
        description: current[id]?.description ?? "",
        systemPrompt: current[id]?.systemPrompt ?? "",
        modelId: current[id]?.modelId ?? "gpt-4.1-mini",
        temperature: current[id]?.temperature ?? "0.3",
        maxTokens: current[id]?.maxTokens ?? "2000",
        ...patch
      }
    }));
  }

  async function createScenario() {
    setError("");
    setStatus("Создаём пользовательский промпт...");

    try {
      await boxApiFetch("/api/ai/scenarios", {
        method: "POST",
        body: JSON.stringify({
          name: createDraft.name,
          description: createDraft.description,
          systemPrompt: createDraft.systemPrompt,
          modelId: createDraft.modelId,
          temperature: Number(createDraft.temperature),
          maxTokens: Number(createDraft.maxTokens)
        } satisfies CreateScenarioRequest)
      });
      setCreateDraft({
        name: "",
        description: "",
        systemPrompt: "",
        modelId: "gpt-4.1-mini",
        temperature: "0.3",
        maxTokens: "2000"
      });
      setStatus("Промпт создан.");
      await load();
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  async function saveScenario(scenario: GenerationScenario) {
    const draft = drafts[scenario.id];
    setError("");
    setStatus(`Сохраняем промпт ${scenario.name}...`);

    try {
      await boxApiFetch(`/api/ai/scenarios/${scenario.id}`, {
        method: "PUT",
        body: JSON.stringify({
          name: draft.name,
          description: draft.description,
          systemPrompt: draft.systemPrompt,
          modelId: draft.modelId,
          temperature: Number(draft.temperature),
          maxTokens: Number(draft.maxTokens)
        } satisfies UpdateScenarioRequest)
      });
      setStatus("Промпт сохранён.");
      await load();
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  async function deleteScenario(id: string) {
    setError("");
    setStatus("Удаляем промпт...");

    try {
      await boxApiFetch(`/api/ai/scenarios/${id}`, { method: "DELETE" });
      setStatus("Промпт удалён.");
      await load();
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  if (loading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-gradient-to-b from-qreata-primary-50 to-white">
        <Loader2 className="h-8 w-8 animate-spin text-rose-400" />
      </div>
    );
  }

  if (!authenticated) {
    return null;
  }

  return (
    <AppLayout>
      <div className="mx-auto max-w-4xl">
        <div className="mb-6 sm:mb-8">
          <h1 className="text-2xl font-bold text-qreata-dark sm:text-3xl">Мои промпты</h1>
          <p className="mt-1 text-sm text-muted-foreground sm:text-base">
            Создавайте и управляйте промптами для AI-генерации контента
          </p>
        </div>

        <div className="overflow-hidden rounded-2xl border border-slate-100 bg-white shadow-lg shadow-slate-100/50">
          <div className="h-[calc(100vh-220px)] overflow-y-auto p-6 sm:h-[calc(100vh-200px)]">
            <div className="space-y-6">
              <section>
                <h2 className="text-lg font-semibold text-qreata-dark">Новый пользовательский промпт</h2>

                <div className="mt-4 grid gap-4 md:grid-cols-2">
                  <div className="space-y-2">
                    <label htmlFor="newScenarioName" className="text-sm font-medium text-slate-700">Название</label>
                    <Input id="newScenarioName" value={createDraft.name} onChange={(event) => setCreateDraft((current) => ({ ...current, name: event.target.value }))} />
                  </div>
                  <div className="space-y-2">
                    <label htmlFor="newScenarioDescription" className="text-sm font-medium text-slate-700">Описание</label>
                    <Input id="newScenarioDescription" value={createDraft.description} onChange={(event) => setCreateDraft((current) => ({ ...current, description: event.target.value }))} />
                  </div>
                </div>

                <div className="mt-4 space-y-2">
                  <label htmlFor="newScenarioPrompt" className="text-sm font-medium text-slate-700">Системный промпт</label>
                  <Textarea
                    id="newScenarioPrompt"
                    className="min-h-40 rounded-2xl px-4 py-3"
                    value={createDraft.systemPrompt}
                    onChange={(event) => setCreateDraft((current) => ({ ...current, systemPrompt: event.target.value }))}
                  />
                </div>

                <Button className="mt-4 bg-qreata-dark text-white hover:bg-qreata-dark-hover" onClick={() => void createScenario()}>
                  Создать промпт
                </Button>
              </section>

              <section>
                <h2 className="text-lg font-semibold text-qreata-dark">Доступные промпты</h2>

                <div className="mt-4 space-y-4">
                  {scenarios.length ? (
                    scenarios.map((scenario) => {
                      const draft = drafts[scenario.id];

                      return (
                        <article key={scenario.id} className="rounded-2xl border border-slate-200 p-4">
                          <div className="mb-4 flex flex-wrap items-start justify-between gap-3">
                            <div>
                              <h3 className="text-base font-semibold text-qreata-dark">{scenario.name}</h3>
                              <div className="mt-1 flex flex-wrap gap-2 text-xs text-slate-500">
                                <span>{scenario.isSystem ? "системный" : "пользовательский"}</span>
                                <span>{scenario.modelId}</span>
                                <span>{new Date(scenario.updatedAt).toLocaleString("ru-RU")}</span>
                              </div>
                            </div>
                            <span className={cn("rounded-full px-3 py-1 text-xs font-medium", scenario.isSystem ? "bg-slate-100 text-slate-600" : "bg-rose-50 text-rose-600")}>
                              {scenario.isSystem ? "системный" : "редактируемый"}
                            </span>
                          </div>

                          <div className="grid gap-4 md:grid-cols-2">
                            <div className="space-y-2">
                              <label htmlFor={`scenario-name-${scenario.id}`} className="text-sm font-medium text-slate-700">Название</label>
                              <Input
                                id={`scenario-name-${scenario.id}`}
                                disabled={scenario.isSystem}
                                value={draft?.name ?? scenario.name}
                                onChange={(event) => setDraft(scenario.id, { name: event.target.value })}
                              />
                            </div>
                            <div className="space-y-2">
                              <label htmlFor={`scenario-description-${scenario.id}`} className="text-sm font-medium text-slate-700">Описание</label>
                              <Input
                                id={`scenario-description-${scenario.id}`}
                                disabled={scenario.isSystem}
                                value={draft?.description ?? scenario.description ?? ""}
                                onChange={(event) => setDraft(scenario.id, { description: event.target.value })}
                              />
                            </div>
                          </div>

                          <div className="mt-4 space-y-2">
                            <label htmlFor={`scenario-prompt-${scenario.id}`} className="text-sm font-medium text-slate-700">Системный промпт</label>
                            <Textarea
                              id={`scenario-prompt-${scenario.id}`}
                              className="min-h-40 rounded-2xl px-4 py-3 disabled:cursor-not-allowed disabled:opacity-60"
                              disabled={scenario.isSystem}
                              value={draft?.systemPrompt ?? scenario.systemPrompt}
                              onChange={(event) => setDraft(scenario.id, { systemPrompt: event.target.value })}
                            />
                          </div>

                          {!scenario.isSystem ? (
                            <div className="mt-4 flex gap-2">
                              <Button className="bg-qreata-dark text-white hover:bg-qreata-dark-hover" onClick={() => void saveScenario(scenario)}>
                                Сохранить
                              </Button>
                              <Button variant="outline" className="text-rose-600 hover:bg-rose-50 hover:text-rose-700" onClick={() => void deleteScenario(scenario.id)}>
                                Удалить
                              </Button>
                            </div>
                          ) : null}
                        </article>
                      );
                    })
                  ) : (
                    <div className="rounded-2xl border border-dashed border-slate-200 p-6 text-sm text-slate-500">
                      Промпты пока не найдены.
                    </div>
                  )}
                </div>
              </section>

              {error || status ? (
                <div className={cn("rounded-2xl border px-4 py-3 text-sm", error ? "border-rose-200 bg-rose-50 text-rose-700" : "border-emerald-200 bg-emerald-50 text-emerald-700")}>
                  {error || status}
                </div>
              ) : null}
            </div>
            </div>
          </div>
        </div>
    </AppLayout>
  );
}
