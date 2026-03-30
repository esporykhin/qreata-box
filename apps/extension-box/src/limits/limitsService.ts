import { CONFIG } from '../config.js';
import { getValidAccessToken } from '../auth/supabase.js';

export interface ExtensionLimitsResponse {
  allowed: boolean;
  reason?: string;
  plan: {
    id: string;
    name: string;
  };
  limits: {
    maxVideos: number | null;          // null = безлимит
    maxDurationSeconds: number | null;
    maxStorageBytes: number | null;
    maxQuality: '720p' | '1080p' | '4k';
  };
  usage: {
    videosCount: number;
    storageUsedBytes: number;
    videosRemaining: number | null;    // null = безлимит
    storageRemainingBytes: number | null;
  };
}

// Кэш лимитов
let limitsCache: { data: ExtensionLimitsResponse; timestamp: number } | null = null;
const CACHE_TTL = 5 * 60 * 1000; // 5 минут

async function fetchLimits(accessToken: string): Promise<Response> {
  return fetch(`${CONFIG.BOX_API_URL}/api/extension/limits`, {
    headers: {
      'Authorization': `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
    },
  });
}

// Проверка лимитов через API
export async function checkLimits(forceRefresh = false): Promise<ExtensionLimitsResponse> {
  let accessToken = await getValidAccessToken(60);
  
  if (!accessToken) {
    throw new Error('NOT_AUTHORIZED');
  }

  // Проверяем кэш
  if (!forceRefresh && limitsCache && Date.now() - limitsCache.timestamp < CACHE_TTL) {
    return limitsCache.data;
  }

  let response = await fetchLimits(accessToken);

  // Однократный retry при 401 после форс-обновления токена.
  if (response.status === 401) {
    const refreshedToken = await getValidAccessToken(0);
    if (refreshedToken && refreshedToken !== accessToken) {
      accessToken = refreshedToken;
      response = await fetchLimits(accessToken);
    }
  }

  if (!response.ok) {
    if (response.status === 401) {
      throw new Error('NOT_AUTHORIZED');
    }
    throw new Error('LIMITS_CHECK_FAILED');
  }

  const data: ExtensionLimitsResponse = await response.json();
  
  // Сохраняем в кэш
  limitsCache = { data, timestamp: Date.now() };
  
  return data;
}

// Сбросить кэш (после загрузки видео)
export function invalidateLimitsCache(): void {
  limitsCache = null;
}

// Форматирование информации о лимитах для UI
export function formatLimitsInfo(limits: ExtensionLimitsResponse): string {
  const parts: string[] = [];

  if (limits.usage.videosRemaining !== null) {
    parts.push(`Видео: ${limits.usage.videosRemaining} осталось`);
  }

  if (limits.usage.storageRemainingBytes !== null) {
    const mb = Math.round(limits.usage.storageRemainingBytes / 1024 / 1024);
    parts.push(`Место: ${mb} МБ`);
  }

  if (limits.limits.maxDurationSeconds !== null) {
    const mins = Math.round(limits.limits.maxDurationSeconds / 60);
    parts.push(`Макс: ${mins} мин`);
  }

  return parts.join(' • ') || 'Без ограничений';
}

// Проверка доступности качества
export function isQualityAllowed(limits: ExtensionLimitsResponse, quality: string): boolean {
  const qualityOrder = ['720p', '1080p', '4k'];
  const maxIndex = qualityOrder.indexOf(limits.limits.maxQuality);
  const normalizedQuality = quality === '4k' ? '4k' : `${quality.replace(/p$/, '')}p`;
  const requestedIndex = qualityOrder.indexOf(normalizedQuality);
  
  if (maxIndex === -1 || requestedIndex === -1) {
    return false;
  }

  return requestedIndex <= maxIndex;
}

// Получить причину отказа на русском
export function getReasonText(reason?: string): string {
  const reasons: Record<string, string> = {
    'VIDEO_LIMIT_REACHED': 'Достигнут лимит видео',
    'STORAGE_LIMIT_REACHED': 'Достигнут лимит хранилища',
    'PLAN_EXPIRED': 'Истёк срок действия конфигурации',
    'NO_ACTIVE_PLAN': 'Конфигурация не активирована',
  };
  
  return reasons[reason || ''] || reason || 'Запись недоступна';
}
