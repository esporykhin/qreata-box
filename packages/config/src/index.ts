import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

export interface BoxEnvironmentShape {
  nodeEnv: string;
  appUrl: string;
  apiUrl: string;
  apiPort: number;
  dataDir: string;
  postgresUrl: string;
  redisUrl: string;
  s3Endpoint: string;
  s3Bucket: string;
  llmBaseUrl: string;
  llmApiKey: string;
  sttBaseUrl: string;
  licenseKey?: string;
  sessionCookieName: string;
  accessTokenTtlSeconds: number;
  refreshTokenTtlSeconds: number;
  extensionCodeTtlSeconds: number;
  extensionMaxUploadPartSizeBytes: number;
  minimumExtensionVersion: string;
  corsAllowedOrigins: string[];
  workerToken: string;
  backgroundPollMs: number;
}

export const requiredEnvironmentKeys: Array<keyof BoxEnvironmentShape> = [
  "appUrl",
  "apiUrl",
  "postgresUrl",
  "redisUrl",
  "s3Endpoint",
  "s3Bucket",
  "llmBaseUrl",
  "llmApiKey",
  "sttBaseUrl"
];

function parseEnvFile(content: string): Record<string, string> {
  return Object.fromEntries(
    content
      .split(/\r?\n/)
      .map((line) => line.trim())
      .filter(Boolean)
      .filter((line) => !line.startsWith("#"))
      .map((line) => {
        const separatorIndex = line.indexOf("=");
        if (separatorIndex === -1) {
          return [line, ""];
        }

        const key = line.slice(0, separatorIndex).trim();
        let value = line.slice(separatorIndex + 1).trim();
        if (
          (value.startsWith("\"") && value.endsWith("\"")) ||
          (value.startsWith("'") && value.endsWith("'"))
        ) {
          value = value.slice(1, -1);
        }
        return [key, value];
      })
  );
}

function loadDotEnvFiles(target: NodeJS.ProcessEnv) {
  const cwd = resolve(process.cwd());
  const searchRoots = [
    cwd,
    dirname(cwd),
    dirname(dirname(cwd))
  ];

  const candidates = Array.from(
    new Set(
      searchRoots.flatMap((root) => [
        join(root, ".env"),
        join(root, ".env.local")
      ])
    )
  );

  for (const filePath of candidates) {
    if (!existsSync(filePath)) {
      continue;
    }

    const parsed = parseEnvFile(readFileSync(filePath, "utf8"));
    for (const [key, value] of Object.entries(parsed)) {
      if (target[key] === undefined) {
        target[key] = value;
      }
    }
  }
}

function asNumber(value: string | undefined, fallback: number): number {
  if (!value) {
    return fallback;
  }

  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function asList(value: string | undefined, fallback: string[]): string[] {
  if (!value) {
    return fallback;
  }

  return value
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean);
}

export function resolveBoxEnvironment(env: NodeJS.ProcessEnv = process.env): BoxEnvironmentShape {
  loadDotEnvFiles(env);
  const appUrl = env.QREATA_BOX_APP_URL ?? "http://localhost:3000";
  const apiUrl = env.QREATA_BOX_API_URL ?? "http://localhost:4000";
  const defaultCorsOrigins =
    env.NODE_ENV === "production"
      ? [appUrl]
      : Array.from(
          new Set([
            appUrl,
            "http://localhost:3000",
            "http://localhost:3010",
            "http://127.0.0.1:3000",
            "http://127.0.0.1:3010"
          ])
        );

  return {
    nodeEnv: env.NODE_ENV ?? "development",
    appUrl,
    apiUrl,
    apiPort: asNumber(env.QREATA_BOX_API_PORT, 4000),
    dataDir: env.QREATA_BOX_DATA_DIR ?? ".qreata-box-data",
    postgresUrl: env.QREATA_BOX_POSTGRES_URL ?? "postgres://box:box@localhost:5432/qreata_box",
    redisUrl: env.QREATA_BOX_REDIS_URL ?? "redis://localhost:6379",
    s3Endpoint: env.QREATA_BOX_S3_ENDPOINT ?? "http://localhost:9000",
    s3Bucket: env.QREATA_BOX_S3_BUCKET ?? "qreata-box",
    llmBaseUrl: env.QREATA_BOX_LLM_BASE_URL ?? "http://localhost:11434/v1",
    llmApiKey: env.QREATA_BOX_LLM_API_KEY ?? "dev-key",
    sttBaseUrl: env.QREATA_BOX_STT_BASE_URL ?? "http://localhost:8080",
    licenseKey: env.QREATA_BOX_LICENSE_KEY,
    sessionCookieName: env.QREATA_BOX_SESSION_COOKIE_NAME ?? "qreata_box_session",
    accessTokenTtlSeconds: asNumber(env.QREATA_BOX_ACCESS_TOKEN_TTL_SECONDS, 60 * 60 * 24 * 365),
    refreshTokenTtlSeconds: asNumber(env.QREATA_BOX_REFRESH_TOKEN_TTL_SECONDS, 60 * 60 * 24 * 365),
    extensionCodeTtlSeconds: asNumber(env.QREATA_BOX_EXTENSION_CODE_TTL_SECONDS, 60 * 5),
    extensionMaxUploadPartSizeBytes: asNumber(env.QREATA_BOX_EXTENSION_MAX_PART_SIZE_BYTES, 8 * 1024 * 1024),
    minimumExtensionVersion: env.QREATA_BOX_EXTENSION_MIN_VERSION ?? "0.1.0",
    corsAllowedOrigins: asList(env.QREATA_BOX_CORS_ALLOWED_ORIGINS, defaultCorsOrigins),
    workerToken: env.QREATA_BOX_WORKER_TOKEN ?? "qreata-box-worker",
    backgroundPollMs: asNumber(env.QREATA_BOX_BACKGROUND_POLL_MS, 2000)
  };
}
