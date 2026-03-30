import type { ExtensionConfigResponse } from "@qreata-box/contracts";
import { createBoxContext } from "./app.js";
export { createBoxContext, createBoxContextFromFoundation } from "./app.js";
export { DomainError } from "./errors.js";
export type * from "./entities.js";
export type * from "./ports.js";

export interface ProviderContracts {
  identityProvider: "required";
  storageProvider: "required";
  queueProvider: "required";
  llmProvider: "openai-compatible";
  transcriptionProvider: "self-hosted-cpu-friendly";
  licenseProvider: "required";
}

export const architectureSummary = {
  services: ["web", "api", "worker"],
  infrastructure: ["postgres", "redis", "s3-compatible-storage"],
  providerContracts: {
    identityProvider: "required",
    storageProvider: "required",
    queueProvider: "required",
    llmProvider: "openai-compatible",
    transcriptionProvider: "self-hosted-cpu-friendly",
    licenseProvider: "required"
  } satisfies ProviderContracts
} as const;

export function createDefaultExtensionConfig(input: {
  apiBaseUrl: string;
  webBaseUrl: string;
  maxPartSizeBytes: number;
  minimumExtensionVersion: string;
}): ExtensionConfigResponse {
  return {
    productName: "Qreata Box",
    apiBaseUrl: input.apiBaseUrl,
    webBaseUrl: input.webBaseUrl,
    extensionLoginPath: "/auth/extension-login",
    auth: {
      supportsPasswordAuth: true,
      supportsAnonymousAuth: false,
      handoffPath: "/api/extension/auth/session"
    },
    uploads: {
      strategy: "multipart-s3-compatible",
      maxPartSizeBytes: input.maxPartSizeBytes
    },
    compatibility: {
      minimumExtensionVersion: input.minimumExtensionVersion,
      currentApiVersion: "2026-03-19"
    }
  };
}

let singletonContext: ReturnType<typeof createBoxContext> | null = null;

export function getBoxContext(input: {
  apiBaseUrl: string;
  webBaseUrl: string;
  maxPartSizeBytes: number;
  minimumExtensionVersion: string;
}) {
  if (!singletonContext) {
    singletonContext = createBoxContext(
      createDefaultExtensionConfig({
        apiBaseUrl: input.apiBaseUrl,
        webBaseUrl: input.webBaseUrl,
        maxPartSizeBytes: input.maxPartSizeBytes,
        minimumExtensionVersion: input.minimumExtensionVersion
      })
    );
  }

  return singletonContext;
}
