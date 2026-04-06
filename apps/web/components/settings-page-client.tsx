"use client";

import { useEffect, useRef, useState } from "react";
import { useTranslations } from "next-intl";
import { Eye, EyeOff, Loader2, Mail, Save, Upload } from "lucide-react";
import { AppLayout } from "@/components/layout/app-layout";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Checkbox } from "@/components/ui/checkbox";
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

interface SmtpSettings {
  enabled: boolean;
  host: string;
  port: number;
  encryption: "tls" | "ssl" | "none";
  username: string;
  password: string;
  fromAddress: string;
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
  const t = useTranslations("settings");
  const tc = useTranslations("common");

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

  // SMTP state
  const [smtp, setSmtp] = useState<SmtpSettings>({
    enabled: false,
    host: "",
    port: 587,
    encryption: "tls",
    username: "",
    password: "",
    fromAddress: "",
  });
  const [savingSmtp, setSavingSmtp] = useState(false);
  const [testingSmtp, setTestingSmtp] = useState(false);
  const [showSmtpPassword, setShowSmtpPassword] = useState(false);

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
        const [llmWrapper, brandingWrapper, smtpWrapper] = await Promise.all([
          boxApiFetch<{ settings: LlmSettings }>("/api/settings/llm"),
          boxApiFetch<{ settings: BrandingSettings }>("/api/settings/branding"),
          boxApiFetch<{ settings: Record<string, unknown> }>("/api/settings/smtp").catch(() => null),
        ]);
        const llmResponse = llmWrapper.settings;
        const brandingResponse = brandingWrapper.settings;
        const smtpResponse = smtpWrapper?.settings ?? null;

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

        if (smtpResponse) {
          const r = smtpResponse;
          setSmtp({
            enabled: (r.enabled as boolean) ?? false,
            host: (r.host as string) || "",
            port: (r.port as number) || 587,
            encryption: r.secure ? "ssl" : (r.port === 587 ? "tls" : "none"),
            username: (r.user as string) || "",
            password: (r.pass as string) || "",
            fromAddress: (r.from as string) || "",
          });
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
      toast({ title: t("llmSaved") });
    } catch (requestError) {
      toast({ variant: "destructive", title: tc("error"), description: getApiErrorMessage(requestError) });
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
      toast({ title: t("brandingSaved") });
    } catch (requestError) {
      toast({ variant: "destructive", title: tc("error"), description: getApiErrorMessage(requestError) });
    } finally {
      setSavingBranding(false);
    }
  }

  function handleEncryptionChange(value: string) {
    const encryption = value as SmtpSettings["encryption"];
    const portMap: Record<string, number> = { tls: 587, ssl: 465, none: 25 };
    setSmtp((current) => ({ ...current, encryption, port: portMap[encryption] ?? current.port }));
  }

  async function saveSmtpSettings() {
    setSavingSmtp(true);
    try {
      await boxApiFetch("/api/settings/smtp", {
        method: "PUT",
        body: JSON.stringify({
          enabled: smtp.enabled,
          host: smtp.host,
          port: smtp.port,
          secure: smtp.encryption === "ssl",
          user: smtp.username,
          pass: smtp.password,
          from: smtp.fromAddress,
        }),
      });
      toast({ title: t("smtpSaved") });
    } catch (requestError) {
      toast({ variant: "destructive", title: tc("error"), description: getApiErrorMessage(requestError) });
    } finally {
      setSavingSmtp(false);
    }
  }

  async function testSmtpConnection() {
    setTestingSmtp(true);
    try {
      const result = await boxApiFetch<{ success: boolean; error?: string }>("/api/settings/smtp/test", {
        method: "POST",
      });
      toast({ title: result.success ? t("connectionSuccess") : t("connectionError"), description: result.error });
    } catch (requestError) {
      toast({ variant: "destructive", title: t("testError"), description: getApiErrorMessage(requestError) });
    } finally {
      setTestingSmtp(false);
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
        throw new Error((data as { error?: string }).error ?? t("uploadError", { status: response.status }));
      }

      setBranding((current) => ({ ...current, hasLogo: true }));
      setLogoPreviewUrl(`${BOX_API_URL}/api/branding/logo?t=${Date.now()}`);
      toast({ title: t("logoUploaded") });
    } catch (requestError) {
      toast({ variant: "destructive", title: tc("error"), description: getApiErrorMessage(requestError) });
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
            {t("loadingModels")}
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
              <SelectValue placeholder={t("selectModel")} />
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
          placeholder={t("enterModelId")}
        />
      </div>
    );
  }

  return (
    <AppLayout>
      <div className="mx-auto max-w-4xl space-y-4 sm:space-y-6">
        <div>
          <h1 className="text-2xl font-bold sm:text-3xl">{t("title")}</h1>
          <p className="mt-1 text-sm text-muted-foreground sm:text-base">
            {t("subtitle")}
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
                <CardTitle className="text-lg">{t("llmTitle")}</CardTitle>
                <CardDescription>
                  {t("llmDescription")}
                </CardDescription>
              </CardHeader>
              <CardContent className="space-y-4 p-4 pt-0 sm:p-6 sm:pt-0">
                <div className="grid gap-4 md:grid-cols-2">
                  <div className="space-y-2">
                    <Label htmlFor="provider">{t("provider")}</Label>
                    <Select value={llm.provider} onValueChange={handleProviderChange}>
                      <SelectTrigger id="provider">
                        <SelectValue placeholder={t("selectProvider")} />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="openrouter">OpenRouter</SelectItem>
                        <SelectItem value="openai">OpenAI</SelectItem>
                        <SelectItem value="custom">{t("customUrl")}</SelectItem>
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
                  <Label htmlFor="apiKey">{t("apiKey")}</Label>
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
                    t("chaptersModel"),
                    llm.chaptersModel,
                    (value) => setLlm((current) => ({ ...current, chaptersModel: value })),
                    "chaptersModel"
                  )}
                  {renderModelSelect(
                    t("documentsModel"),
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
                    {tc("save")}
                  </Button>
                </div>
              </CardContent>
            </Card>

            {/* Branding Settings */}
            <Card className="rounded-2xl border-slate-200 shadow-sm">
              <CardHeader className="p-4 sm:p-6">
                <CardTitle className="text-lg">{t("brandingTitle")}</CardTitle>
                <CardDescription>
                  {t("brandingDescription")}
                </CardDescription>
              </CardHeader>
              <CardContent className="space-y-4 p-4 pt-0 sm:p-6 sm:pt-0">
                <div className="space-y-2">
                  <Label htmlFor="productName">{t("productName")}</Label>
                  <Input
                    id="productName"
                    value={branding.productName}
                    onChange={(e) => setBranding((current) => ({ ...current, productName: e.target.value }))}
                    placeholder="Qreata Box"
                  />
                </div>

                <div className="space-y-2">
                  <Label>{t("logo")}</Label>
                  <div className="flex items-center gap-4">
                    {logoPreviewUrl ? (
                      <img
                        src={logoPreviewUrl}
                        alt={t("logoAlt")}
                        className="h-16 w-16 rounded-xl border border-slate-200 object-contain"
                      />
                    ) : (
                      <div className="flex h-16 w-16 items-center justify-center rounded-xl border border-dashed border-slate-300 text-xs text-slate-400">
                        {tc("noData")}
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
                        {t("uploadLogo")}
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
                    {tc("save")}
                  </Button>
                </div>
              </CardContent>
            </Card>

            {/* SMTP Settings */}
            <Card className="rounded-2xl border-slate-200 shadow-sm">
              <CardHeader className="p-4 sm:p-6">
                <CardTitle className="text-lg">{t("smtpTitle")}</CardTitle>
                <CardDescription>
                  {t("smtpDescription")}
                </CardDescription>
              </CardHeader>
              <CardContent className="space-y-4 p-4 pt-0 sm:p-6 sm:pt-0">
                <div className="flex items-center gap-3">
                  <Checkbox
                    id="smtpEnabled"
                    checked={smtp.enabled}
                    onCheckedChange={(checked) =>
                      setSmtp((current) => ({ ...current, enabled: checked === true }))
                    }
                  />
                  <Label htmlFor="smtpEnabled" className="cursor-pointer">
                    {t("enableEmail")}
                  </Label>
                </div>

                <div className="grid gap-4 md:grid-cols-3">
                  <div className="space-y-2 md:col-span-1">
                    <Label htmlFor="smtpHost">{t("smtpHost")}</Label>
                    <Input
                      id="smtpHost"
                      value={smtp.host}
                      onChange={(e) => setSmtp((current) => ({ ...current, host: e.target.value }))}
                      placeholder="smtp.example.com"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="smtpPort">{t("port")}</Label>
                    <Input
                      id="smtpPort"
                      type="number"
                      value={smtp.port}
                      onChange={(e) => setSmtp((current) => ({ ...current, port: Number(e.target.value) }))}
                      placeholder="587"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="smtpEncryption">{t("encryption")}</Label>
                    <Select value={smtp.encryption} onValueChange={handleEncryptionChange}>
                      <SelectTrigger id="smtpEncryption">
                        <SelectValue placeholder={t("encryption")} />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="tls">TLS (587)</SelectItem>
                        <SelectItem value="ssl">SSL (465)</SelectItem>
                        <SelectItem value="none">{t("noEncryption")}</SelectItem>
                      </SelectContent>
                    </Select>
                  </div>
                </div>

                <div className="grid gap-4 md:grid-cols-2">
                  <div className="space-y-2">
                    <Label htmlFor="smtpUsername">{t("username")}</Label>
                    <Input
                      id="smtpUsername"
                      value={smtp.username}
                      onChange={(e) => setSmtp((current) => ({ ...current, username: e.target.value }))}
                      placeholder="user@example.com"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="smtpPassword">{t("smtpPassword")}</Label>
                    <div className="relative">
                      <Input
                        id="smtpPassword"
                        type={showSmtpPassword ? "text" : "password"}
                        value={smtp.password}
                        onChange={(e) => setSmtp((current) => ({ ...current, password: e.target.value }))}
                        placeholder="..."
                        className="pr-10"
                      />
                      <Button
                        type="button"
                        variant="ghost"
                        size="icon"
                        className="absolute right-0 top-0 h-full px-3 text-slate-400 hover:text-slate-600"
                        onClick={() => setShowSmtpPassword((current) => !current)}
                      >
                        {showSmtpPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                      </Button>
                    </div>
                  </div>
                </div>

                <div className="space-y-2">
                  <Label htmlFor="smtpFrom">{t("senderAddress")}</Label>
                  <Input
                    id="smtpFrom"
                    type="email"
                    value={smtp.fromAddress}
                    onChange={(e) => setSmtp((current) => ({ ...current, fromAddress: e.target.value }))}
                    placeholder="noreply@company.com"
                  />
                </div>

                <div className="flex justify-end gap-3 pt-2">
                  <Button
                    variant="outline"
                    onClick={() => void testSmtpConnection()}
                    disabled={testingSmtp || !smtp.host}
                  >
                    {testingSmtp ? (
                      <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                    ) : (
                      <Mail className="mr-2 h-4 w-4" />
                    )}
                    {t("testConnection")}
                  </Button>
                  <Button
                    onClick={() => void saveSmtpSettings()}
                    disabled={savingSmtp}
                    className="bg-qreata-dark text-white hover:bg-qreata-dark-hover"
                  >
                    {savingSmtp ? (
                      <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                    ) : (
                      <Save className="mr-2 h-4 w-4" />
                    )}
                    {tc("save")}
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
