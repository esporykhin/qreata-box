export const BOX_API_URL = process.env.NEXT_PUBLIC_BOX_API_URL ?? "http://localhost:4000";

export class BoxApiError extends Error {
  constructor(
    message: string,
    readonly code?: string,
    readonly status?: number
  ) {
    super(message);
    this.name = "BoxApiError";
  }
}

export async function boxApiFetch<T = unknown>(path: string, init: RequestInit = {}): Promise<T> {
  const response = await fetch(`${BOX_API_URL}${path}`, {
    ...init,
    headers: {
      "Content-Type": "application/json",
      ...(init.headers ?? {})
    },
    credentials: "include",
    cache: "no-store"
  });

  const text = await response.text();
  const data = text ? (JSON.parse(text) as T & { error?: string; code?: string }) : ({} as T);

  if (!response.ok) {
    throw new BoxApiError(
      (data as { error?: string }).error ?? `Запрос завершился ошибкой: ${response.status}`,
      (data as { code?: string }).code,
      response.status
    );
  }

  return data as T;
}

export async function boxApiRequest(path: string, init: RequestInit = {}): Promise<Response> {
  return fetch(`${BOX_API_URL}${path}`, {
    ...init,
    credentials: "include",
    cache: "no-store"
  });
}

export function getApiErrorMessage(error: unknown): string {
  if (error instanceof BoxApiError) {
    return error.message;
  }

  if (error instanceof Error) {
    return error.message;
  }

  return "Не удалось выполнить запрос к коробочному API.";
}
