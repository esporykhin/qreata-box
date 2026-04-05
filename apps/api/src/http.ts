import type { IncomingMessage, ServerResponse } from "node:http";
import { DomainError } from "@qreata-box/domain";
import type { ApiErrorResponse } from "@qreata-box/contracts";

export async function readJson<T>(request: IncomingMessage): Promise<T> {
  const buffer = await readBuffer(request);
  if (buffer.byteLength === 0) {
    return {} as T;
  }

  return JSON.parse(buffer.toString("utf8")) as T;
}

export async function readBuffer(request: IncomingMessage): Promise<Buffer> {
  const chunks: Buffer[] = [];

  for await (const chunk of request) {
    chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
  }

  if (chunks.length === 0) {
    return Buffer.alloc(0);
  }

  return Buffer.concat(chunks);
}

export function writeJson(response: ServerResponse, status: number, body: unknown): void {
  response.statusCode = status;
  response.setHeader("Content-Type", "application/json; charset=utf-8");
  response.end(JSON.stringify(body));
}

export function parseCookies(request: IncomingMessage): Map<string, string> {
  const header = request.headers.cookie;
  const cookies = new Map<string, string>();

  if (!header) {
    return cookies;
  }

  for (const chunk of header.split(";")) {
    const [name, ...rest] = chunk.trim().split("=");
    if (!name) {
      continue;
    }

    cookies.set(name, decodeURIComponent(rest.join("=")));
  }

  return cookies;
}

export function setCookie(
  response: ServerResponse,
  input: {
    name: string;
    value: string;
    maxAgeSeconds: number;
    httpOnly?: boolean;
    sameSite?: "Lax" | "Strict" | "None";
    secure?: boolean;
    path?: string;
  }
): void {
  const existing = response.getHeader("Set-Cookie");
  const serialized = [
    `${input.name}=${encodeURIComponent(input.value)}`,
    `Max-Age=${input.maxAgeSeconds}`,
    `Path=${input.path ?? "/"}`,
    input.httpOnly === false ? "" : "HttpOnly",
    `SameSite=${input.sameSite ?? "Lax"}`,
    input.secure ? "Secure" : ""
  ]
    .filter(Boolean)
    .join("; ");

  if (!existing) {
    response.setHeader("Set-Cookie", serialized);
    return;
  }

  const next = Array.isArray(existing) ? [...existing, serialized] : [String(existing), serialized];
  response.setHeader("Set-Cookie", next);
}

export function clearCookie(response: ServerResponse, name: string): void {
  setCookie(response, {
    name,
    value: "",
    maxAgeSeconds: 0
  });
}

export function getAccessToken(request: IncomingMessage, cookieName: string): string | null {
  const header = request.headers.authorization;
  if (header?.startsWith("Bearer ")) {
    return header.slice("Bearer ".length).trim();
  }

  return parseCookies(request).get(cookieName) ?? null;
}

export function setCorsHeaders(
  request: IncomingMessage,
  response: ServerResponse,
  allowedOrigins: string[]
): void {
  const origin = request.headers.origin;
  const allowOrigin = origin && allowedOrigins.includes(origin) ? origin : allowedOrigins[0] ?? "*";

  response.setHeader("Access-Control-Allow-Origin", allowOrigin);
  response.setHeader("Vary", "Origin");
  response.setHeader("Access-Control-Allow-Credentials", "true");
  response.setHeader("Access-Control-Allow-Headers", "Authorization, Content-Type, Range");
  response.setHeader("Access-Control-Expose-Headers", "Accept-Ranges, Content-Length, Content-Range");
  response.setHeader("Access-Control-Allow-Methods", "GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS");
}

export function handleError(response: ServerResponse, error: unknown): void {
  if (error instanceof DomainError) {
    const body: ApiErrorResponse = {
      error: error.message,
      code: error.code
    };

    writeJson(response, error.status, body);
    return;
  }

  const body: ApiErrorResponse = {
    error: error instanceof Error ? error.message : "Unexpected server error.",
    code: "INTERNAL_ERROR"
  };

  writeJson(response, 500, body);
}
