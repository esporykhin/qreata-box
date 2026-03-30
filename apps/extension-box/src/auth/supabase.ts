import { CONFIG } from '../config.js';

const SESSION_KEY = 'sr_auth_session';

export interface User {
  id: string;
  email: string;
  created_at?: string;
  is_anonymous?: boolean;
}

export interface AuthState {
  user: User | null;
  isLoading: boolean;
  error: string | null;
}

export interface AuthResponse {
  success: boolean;
  user?: User;
  error?: string;
}

interface StoredSession {
  access_token: string;
  refresh_token: string;
  expires_at: string;
  refresh_expires_at: string;
  user: User;
}

function normalizeError(error: unknown): string {
  if (error instanceof Error && error.message) {
    return error.message;
  }

  return 'Не удалось выполнить запрос';
}

async function readJson<T>(response: Response): Promise<T> {
  const payload = (await response.json().catch(() => ({}))) as Record<string, unknown>;
  if (!response.ok) {
    const message =
      typeof payload.error === 'string'
        ? payload.error
        : typeof payload.message === 'string'
          ? payload.message
          : `HTTP ${response.status}`;
    throw new Error(message);
  }

  return payload as T;
}

async function storeSession(session: StoredSession): Promise<void> {
  await chrome.storage.local.set({ [SESSION_KEY]: session });
}

async function clearSession(): Promise<void> {
  await chrome.storage.local.remove(SESSION_KEY);
}

function toStoredSession(payload: {
  accessToken: string;
  refreshToken: string;
  expiresAt: string;
  refreshExpiresAt: string;
  user: { id: string; email: string; createdAt: string };
}): StoredSession {
  return {
    access_token: payload.accessToken,
    refresh_token: payload.refreshToken,
    expires_at: payload.expiresAt,
    refresh_expires_at: payload.refreshExpiresAt,
    user: {
      id: payload.user.id,
      email: payload.user.email,
      created_at: payload.user.createdAt,
      is_anonymous: false
    }
  };
}

export async function getStoredSession(): Promise<StoredSession | null> {
  const result = await chrome.storage.local.get(SESSION_KEY);
  return (result[SESSION_KEY] as StoredSession | undefined) ?? null;
}

async function authenticate(path: '/api/auth/login' | '/api/auth/register', body: Record<string, unknown>): Promise<AuthResponse> {
  try {
    const response = await fetch(`${CONFIG.BOX_API_URL}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        ...body,
        scope: 'extension'
      })
    });

    const payload = await readJson<{
      session: {
        accessToken: string;
        refreshToken: string;
        expiresAt: string;
        refreshExpiresAt: string;
        user: { id: string; email: string; createdAt: string };
      };
    }>(response);

    const session = toStoredSession(payload.session);
    await storeSession(session);
    return { success: true, user: session.user };
  } catch (error) {
    return { success: false, error: normalizeError(error) };
  }
}

export async function signInAnonymously(): Promise<AuthResponse> {
  return {
    success: false,
    error: 'Анонимный режим в коробочной версии отключён. Войдите в свой аккаунт.'
  };
}

export async function signUp(email: string, password: string): Promise<AuthResponse> {
  return authenticate('/api/auth/register', { email, password });
}

export async function signIn(email: string, password: string): Promise<AuthResponse> {
  return authenticate('/api/auth/login', { email, password });
}

export async function signOut(): Promise<AuthResponse> {
  const session = await getStoredSession();

  try {
    if (session?.access_token) {
      await fetch(`${CONFIG.BOX_API_URL}/api/auth/logout`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${session.access_token}`
        }
      }).catch(() => {});
    }
  } finally {
    await clearSession();
  }

  return { success: true };
}

export async function getCurrentUser(): Promise<User | null> {
  const session = await getStoredSession();

  if (!session?.access_token) {
    return null;
  }

  if (Date.parse(session.expires_at) <= Date.now()) {
    await clearSession();
    return null;
  }

  return session.user;
}

export async function getValidAccessToken(minLifetimeSec = 120): Promise<string | null> {
  const session = await getStoredSession();

  if (!session?.access_token) {
    return null;
  }

  if (Date.parse(session.expires_at) - Date.now() <= Math.max(0, minLifetimeSec) * 1000) {
    return null;
  }

  return session.access_token;
}

export async function checkConnection(): Promise<{ ok: boolean; error?: string }> {
  try {
    const response = await fetch(`${CONFIG.BOX_API_URL}/healthz`);
    return { ok: response.ok };
  } catch (error) {
    return { ok: false, error: normalizeError(error) };
  }
}

export function isConfigured(): boolean {
  return CONFIG.BOX_API_URL.length > 0 && CONFIG.BOX_APP_URL.length > 0;
}
