"use client";

import { useEffect, useRef, useState } from "react";
import { Eye, EyeOff, Loader2, Save, Upload } from "lucide-react";
import { AppLayout } from "@/components/layout/app-layout";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { useToast } from "@/components/ui/use-toast";
import { BOX_API_URL, boxApiFetch, boxApiRequest, getApiErrorMessage } from "@/lib/box-api";

interface LlmSettings {
  provider: string;
  baseUrl: string;
  apiKey: string;
  chaptersModel: string;
  documentsModel: string;
}

interface BrandingSettings {
  productName: string;
  hasLogo: boolean;
}

interface ModelOption {
  id: string;
  name: string;
}

const PROVIDER_PRESETS: Record<string, string> = {
  openrouter: "https://openrouter.ai/api/v1",
  openai: "https://api.openai.com/v1",
  custom: "",
};

export function SettingsPageClient() {
  const { toast } = useToast();

  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  // LLM state
  const [llm, setLlm] = useState<LlmSettings>({
    provider: "openrouter",
    baseUrl: PROVIDER_PRESETS.openrouter,
    apiKey: "",
    chaptersModel: "",
    documentsModel: "",
  });
  const [models, setModels] = useState<ModelOption[]>([]);
  const [modelsLoading, setModelsLoading] = useState(false);
  const [showApiKey, setShowApiKey] = useState(false);
  const [savingLlm, setSavingLlm] = useState(false);

  // Branding state
  const [branding, setBranding] = useState<BrandingSettings>({ productName: "Qreata Box", hasLogo: false });
  const [savingBranding, setSavingBranding] = useState(false);
  const [uploadingLogo, setUploadingLogo] = useState(false);
  const [logoPreviewUrl, setLogoPreviewUrl] = useState<string | null>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  async function fetchModels(baseUrl?: string, apiKey?: string) {
    setModelsLoading(true);
    try {
      const params = new URLSearchParams();
      if (baseUrl) params.set("baseUrl", baseUrl);
      if (apiKey) params.set("apiKey", apiKey);
      const query = params.toString();
      const url = `/api/settings/llm/models${query ? `?${query}` : ""}`;
      const response = await boxApiFetch<{ models: ModelOption[] }>(url);
      setModels(response.models ?? []);
    } catch {
      setModels([]);
    } finally {
      setModelsLoading(false);
    }
  }

  useEffect(() => {
    void (async () => {
      try {
        const [llmResponse, brandingResponse] = await Promise.all([
          boxApiFetch<LlmSettings>("/api/settings/llm"),
          boxApiFetch<BrandingSettings>("/api/settings/branding"),
        ]);

        setLlm({
          provider: llmResponse.provider || "openrouter",
          baseUrl: llmResponse.baseUrl || PROVIDER_PRESETS[llmResponse.provider] || "",
          apiKey: llmResponse.apiKey || "",
          chaptersModel: llmResponse.chaptersModel || "",
          documentsModel: llmResponse.documentsModel || "",
        });

        setBranding({
          productName: brandingResponse.productName || "Qreata Box",
          hasLogo: brandingResponse.hasLogo ?? false,
        });

        if (brandingResponse.hasLogo) {
          setLogoPreviewUrl(`${BOX_API_URL}/api/branding/logo`);
        }

        await fetchModels(llmResponse.baseUrl, llmResponse.apiKey);
      } catch (requestError) {
        setError(getApiErrorMessage(requestError));
      } finally {
        setLoading(false);
      }
    })();
  }, []);

  function handleProviderChange(value: string) {
    const baseUrl = PROVIDER_PRESETS[value] ?? "";
    setLlm((current) => ({ ...current, provider: value, baseUrl }));
    void fetchModels(baseUrl, llm.apiKey);
  }

  async function saveLlmSettings() {
    setSavingLlm(true);
    try {
      await boxApiFetch("/api/settings/llm", {
        method: "PUT",
        body: JSON.stringify(llm),
      });
      toast({ title: "Настройки LLM сохранены" });
    } catch (requestError) {
      toast({ variant: "destructive", title: "Ошибка", description: getApiErrorMessage(requestError) });
    } finally {
      setSavingLlm(false);
    }
  }

  async function saveBrandingSettings() {
    setSavingBranding(true);
    try {
      await boxApiFetch("/api/settings/branding", {
        method: "PUT",
        body: JSON.stringify({ productName: branding.productName }),
      });
      toast({ title: "Настройки брендинга сохранены" });
    } catch (requestError) {
      toast({ variant: "destructive", title: "Ошибка", description: getApiErrorMessage(requestError) });
    } finally {
      setSavingBranding(false);
    }
  }

  async function handleLogoUpload(event: React.ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    if (!file) return;

    setUploadingLogo(true);
    try {
      const buffer = await file.arrayBuffer();
      const response = await boxApiRequest("/api/settings/branding/logo", {
        method: "POST",
        headers: { "Content-Type": file.type },
        body: buffer,
      });

      if (!response.ok) {
        const text = await response.text();
        const data = text ? JSON.parse(text) : {};
        throw new Error((data as { error?: string }).error ?? `Ошибка загрузки: ${response.status}`);
      }

      setBranding((current) => ({ ...current, hasLogo: true }));
      setLogoPreviewUrl(`${BOX_API_URL}/api/branding/logo?t=${Date.now()}`);
      toast({ title: "Логотип загружен" });
    } catch (requestError) {
      toast({ variant: "destructive", title: "Ошибка", description: getApiErrorMessage(requestError) });
    } finally {
      setUploadingLogo(false);
      if (fileInputRef.current) {
        fileInputRef.current.value = "";
      }
    }
  }

  function renderModelSelect(
    label: string,
    value: string,
    onChange: (value: string) => void,
    id: string
  ) {
    if (modelsLoading) {
      return (
        <div className="space-y-2">
          <Label htmlFor={id}>{label}</Label>
          <div className="flex h-10 items-center rounded-md border border-input px-3 text-sm text-muted-foreground">
            <Loader2 className="mr-2 h-4 w-4 animate-spin" />
            Загрузка моделей...
          </div>
        </div>
      );
    }

    if (models.length > 0) {
      return (
        <div className="space-y-2">
          <Label htmlFor={id}>{label}</Label>
          <Select value={value} onValueChange={onChange}>
            <SelectTrigger id={id}>
              <SelectValue placeholder="Выберите модель" />
            </SelectTrigger>
            <SelectContent>
              {models.map((model) => (
                <SelectItem key={model.id} value={model.id}>
                  {model.name || model.id}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>
      );
    }

    return (
      <div className="space-y-2">
        <Label htmlFor={id}>{label}</Label>
        <Input
          id={id}
          value={value}
          onChange={(e) => onChange(e.target.value)}
          placeholder="Введите ID модели"
        />
      </div>
    );
  }

  return (
    <AppLayout>
      <div className="mx-auto max-w-4xl space-y-4 sm:space-y-6">
        <div>
          <h1 className="text-2xl font-bold sm:text-3xl">Настройки</h1>
          <p className="mt-1 text-sm text-muted-foreground sm:text-base">
            Конфигурация LLM-провайдера и брендинга инсталляции.
          </p>
        </div>

        {loading ? (
          <div className="flex items-center justify-center py-20">
            <Loader2 className="h-8 w-8 animate-spin text-rose-400" />
          </div>
        ) : error ? (
          <div className="rounded-2xl border border-rose-200 bg-rose-50 px-5 py-4 text-sm text-rose-700">
            {error}
          </div>
        ) : (
          <>
            {/* LLM Settings */}
            <Card className="rounded-2xl border-slate-200 shadow-sm">
              <CardHeader className="p-4 sm:p-6">
                <CardTitle className="text-lg">Настройки LLM</CardTitle>
                <CardDescription>
                  Провайдер, ключ доступа и модели для генерации глав и документов.
                </CardDescription>
              </CardHeader>
              <CardContent className="space-y-4 p-4 pt-0 sm:p-6 sm:pt-0">
                <div className="grid gap-4 md:grid-cols-2">
                  <div className="space-y-2">
                    <Label htmlFor="provider">Провайдер</Label>
                    <Select value={llm.provider} onValueChange={handleProviderChange}>
                      <SelectTrigger id="provider">
                        <SelectValue placeholder="Выберите провайдера" />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="openrouter">OpenRouter</SelectItem>
                        <SelectItem value="openai">OpenAI</SelectItem>
                        <SelectItem value="custom">Свой URL</SelectItem>
                      </SelectContent>
                    </Select>
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="baseUrl">Base URL</Label>
                    <Input
                      id="baseUrl"
                      value={llm.baseUrl}
                      onChange={(e) => setLlm((current) => ({ ...current, baseUrl: e.target.value }))}
                      placeholder="https://..."
                    />
                  </div>
                </div>

                <div className="space-y-2">
                  <Label htmlFor="apiKey">API-ключ</Label>
                  <div className="relative">
                    <Input
                      id="apiKey"
                      type={showApiKey ? "text" : "password"}
                      value={llm.apiKey}
                      onChange={(e) => setLlm((current) => ({ ...current, apiKey: e.target.value }))}
                      placeholder="sk-..."
                      className="pr-10"
                    />
                    <Button
                      type="button"
                      variant="ghost"
                      size="icon"
                      className="absolute right-0 top-0 h-full px-3 text-slate-400 hover:text-slate-600"
                      onClick={() => setShowApiKey((current) => !current)}
                    >
                      {showApiKey ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                    </Button>
                  </div>
                </div>

                <div className="grid gap-4 md:grid-cols-2">
                  {renderModelSelect(
                    "Модель для глав",
                    llm.chaptersModel,
                    (value) => setLlm((current) => ({ ...current, chaptersModel: value })),
                    "chaptersModel"
                  )}
                  {renderModelSelect(
                    "Модель для документов",
                    llm.documentsModel,
                    (value) => setLlm((current) => ({ ...current, documentsModel: value })),
                    "documentsModel"
                  )}
                </div>

                <div className="flex justify-end pt-2">
                  <Button
                    onClick={() => void saveLlmSettings()}
                    disabled={savingLlm}
                    className="bg-qreata-dark text-white hover:bg-qreata-dark-hover"
                  >
                    {savingLlm ? (
                      <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                    ) : (
                      <Save className="mr-2 h-4 w-4" />
                    )}
                    Сохранить
                  </Button>
                </div>
              </CardContent>
            </Card>

            {/* Branding Settings */}
            <Card className="rounded-2xl border-slate-200 shadow-sm">
              <CardHeader className="p-4 sm:p-6">
                <CardTitle className="text-lg">Брендинг</CardTitle>
                <CardDescription>
                  Название продукта и логотип для вашей инсталляции.
                </CardDescription>
              </CardHeader>
              <CardContent className="space-y-4 p-4 pt-0 sm:p-6 sm:pt-0">
                <div className="space-y-2">
                  <Label htmlFor="productName">Название продукта</Label>
                  <Input
                    id="productName"
                    value={branding.productName}
                    onChange={(e) => setBranding((current) => ({ ...current, productName: e.target.value }))}
                    placeholder="Qreata Box"
                  />
                </div>

                <div className="space-y-2">
                  <Label>Логотип</Label>
                  <div className="flex items-center gap-4">
                    {logoPreviewUrl ? (
                      <img
                        src={logoPreviewUrl}
                        alt="Логотип"
                        className="h-16 w-16 rounded-xl border border-slate-200 object-contain"
                      />
                    ) : (
                      <div className="flex h-16 w-16 items-center justify-center rounded-xl border border-dashed border-slate-300 text-xs text-slate-400">
                        Нет
                      </div>
                    )}
                    <div>
                      <input
                        ref={fileInputRef}
                        type="file"
                        accept="image/*"
                        className="hidden"
                        onChange={(e) => void handleLogoUpload(e)}
                      />
                      <Button
                        variant="outline"
                        onClick={() => fileInputRef.current?.click()}
                        disabled={uploadingLogo}
                      >
                        {uploadingLogo ? (
                          <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                        ) : (
                          <Upload className="mr-2 h-4 w-4" />
                        )}
                        Загрузить логотип
                      </Button>
                    </div>
                  </div>
                </div>

                <div className="flex justify-end pt-2">
                  <Button
                    onClick={() => void saveBrandingSettings()}
                    disabled={savingBranding}
                    className="bg-qreata-dark text-white hover:bg-qreata-dark-hover"
                  >
                    {savingBranding ? (
                      <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                    ) : (
                      <Save className="mr-2 h-4 w-4" />
                    )}
                    Сохранить
                  </Button>
                </div>
              </CardContent>
            </Card>
          </>
        )}
      </div>
    </AppLayout>
  );
}
