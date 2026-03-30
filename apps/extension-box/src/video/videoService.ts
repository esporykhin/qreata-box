import { CONFIG } from '../config.js';
import { getCurrentUser, getStoredSession, getValidAccessToken } from '../auth/supabase.js';

const UPLOAD_SESSION_PREFIX = 'sr_box_upload_session:';

export interface VideoRecord {
  id: string;
  user_id: string;
  filename: string;
  original_filename: string;
  file_size: number;
  mime_type: string;
  duration: number | null;
  width: number | null;
  height: number | null;
  status: 'processing' | 'completed' | 'error';
  error_message: string | null;
  views_count: number;
  created_at: string;
  updated_at: string;
  playback_url?: string | null;
}

export interface UploadResult {
  success: boolean;
  video?: VideoRecord;
  error?: string;
}

interface UploadSessionRecord {
  uploadId: string;
  partSizeBytes: number;
  expiresAt: string;
}

function normalizeError(error: unknown): string {
  if (error instanceof Error && error.message) {
    return error.message;
  }

  return 'Не удалось выполнить запрос';
}

async function getAuthContext(ensureFreshToken = false): Promise<{ token: string; refreshToken: string; userId: string } | null> {
  const session = await getStoredSession();
  const user = await getCurrentUser();

  if (!session?.access_token || !session?.refresh_token || !user?.id) {
    return null;
  }

  const token = ensureFreshToken ? await getValidAccessToken(60) : session.access_token;
  if (!token) {
    return null;
  }

  return {
    token,
    refreshToken: session.refresh_token,
    userId: user.id
  };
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

function toVideoRecord(item: {
  id: string;
  ownerUserId: string;
  originalFilename: string;
  fileSizeBytes: number;
  mimeType: string;
  durationSeconds: number | null;
  status: string;
  createdAt: string;
  updatedAt: string;
  playbackUrl?: string | null;
}): VideoRecord {
  const normalizedStatus = item.status === 'ready' ? 'completed' : item.status === 'failed' ? 'error' : 'processing';

  return {
    id: item.id,
    user_id: item.ownerUserId,
    filename: item.originalFilename,
    original_filename: item.originalFilename,
    file_size: item.fileSizeBytes,
    mime_type: item.mimeType,
    duration: item.durationSeconds,
    width: null,
    height: null,
    status: normalizedStatus,
    error_message: null,
    views_count: 0,
    created_at: item.createdAt,
    updated_at: item.updatedAt,
    playback_url: item.playbackUrl ?? null
  };
}

function uploadSessionKey(videoId: string): string {
  return `${UPLOAD_SESSION_PREFIX}${videoId}`;
}

async function storeUploadSession(videoId: string, session: UploadSessionRecord): Promise<void> {
  await chrome.storage.local.set({ [uploadSessionKey(videoId)]: session });
}

async function readUploadSession(videoId: string): Promise<UploadSessionRecord | null> {
  const stored = await chrome.storage.local.get(uploadSessionKey(videoId));
  return (stored[uploadSessionKey(videoId)] as UploadSessionRecord | undefined) ?? null;
}

async function clearUploadSession(videoId: string): Promise<void> {
  await chrome.storage.local.remove(uploadSessionKey(videoId));
}

async function uploadParts(authToken: string, videoId: string, blob: Blob, partSizeBytes: number): Promise<void> {
  const uploadSession = await readUploadSession(videoId);
  if (!uploadSession) {
    throw new Error('Не найдена upload-сессия для видео');
  }

  const totalParts = Math.max(1, Math.ceil(blob.size / partSizeBytes));

  for (let index = 0; index < totalParts; index += 1) {
    const partNumber = index + 1;
    const chunk = blob.slice(index * partSizeBytes, Math.min(blob.size, (index + 1) * partSizeBytes));
    const response = await fetch(`${CONFIG.BOX_API_URL}/api/extension/uploads/${uploadSession.uploadId}/part?partNumber=${partNumber}`, {
      method: 'PUT',
      headers: {
        Authorization: `Bearer ${authToken}`,
        'Content-Type': 'application/octet-stream'
      },
      body: chunk
    });

    await readJson(response);
  }

  const completeResponse = await fetch(`${CONFIG.BOX_API_URL}/api/extension/uploads/${uploadSession.uploadId}/complete`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${authToken}`,
      'Content-Type': 'application/json'
    },
    body: JSON.stringify({ expectedPartCount: totalParts })
  });

  await readJson(completeResponse);
  await clearUploadSession(videoId);
}

export async function getUploadAuth(forceRefresh = false, videoId?: string): Promise<{
  success: boolean;
  apiBaseUrl?: string;
  webBaseUrl?: string;
  accessToken?: string;
  refreshToken?: string;
  userId?: string;
  uploadId?: string;
  partSizeBytes?: number;
  error?: string;
}> {
  const auth = await getAuthContext(forceRefresh);
  if (!auth) {
    return { success: false, error: 'Не авторизован' };
  }

  const uploadSession = videoId ? await readUploadSession(videoId) : null;

  return {
    success: true,
    apiBaseUrl: CONFIG.BOX_API_URL,
    webBaseUrl: CONFIG.BOX_APP_URL,
    accessToken: auth.token,
    refreshToken: auth.refreshToken,
    userId: auth.userId,
    uploadId: uploadSession?.uploadId,
    partSizeBytes: uploadSession?.partSizeBytes
  };
}

export async function createVideoRecord(data: {
  filename: string;
  original_filename: string;
  file_size: number;
  mime_type: string;
  duration?: number;
}): Promise<{ success: boolean; video?: VideoRecord; error?: string }> {
  const auth = await getAuthContext(true);
  if (!auth) {
    return { success: false, error: 'Не авторизован' };
  }

  try {
    const response = await fetch(`${CONFIG.BOX_API_URL}/api/extension/uploads/init`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${auth.token}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        title: data.original_filename.replace(/\.[^/.]+$/, ''),
        originalFilename: data.original_filename,
        mimeType: data.mime_type || 'video/webm',
        fileSizeBytes: data.file_size,
        durationSeconds: data.duration ?? null,
        source: 'extension'
      })
    });

    const payload = await readJson<{
      uploadId: string;
      partSizeBytes: number;
      expiresAt: string;
      video: {
        id: string;
        ownerUserId: string;
        originalFilename: string;
        fileSizeBytes: number;
        mimeType: string;
        durationSeconds: number | null;
        status: string;
        createdAt: string;
        updatedAt: string;
        playbackUrl?: string | null;
      };
    }>(response);

    await storeUploadSession(payload.video.id, {
      uploadId: payload.uploadId,
      partSizeBytes: payload.partSizeBytes,
      expiresAt: payload.expiresAt
    });

    return { success: true, video: toVideoRecord(payload.video) };
  } catch (error) {
    return { success: false, error: normalizeError(error) };
  }
}

export async function uploadVideoFile(
  blob: Blob,
  filename: string,
  _onProgress?: (progress: number) => void
): Promise<{ success: boolean; path?: string; error?: string }> {
  void blob;
  void filename;

  return {
    success: false,
    error: 'В box-версии загрузка выполняется через полный flow uploadVideo().'
  };
}

export async function updateVideoStatus(
  _videoId: string,
  _status: 'processing' | 'completed' | 'error',
  _errorMessage?: string
): Promise<{ success: boolean; error?: string }> {
  return { success: true };
}

export function getVideoUrl(filename: string, _userId: string): string {
  return `${CONFIG.BOX_API_URL}/${filename.replace(/^\//, '')}`;
}

export async function getUserVideos(): Promise<{ success: boolean; videos?: VideoRecord[]; error?: string }> {
  const auth = await getAuthContext(true);
  if (!auth) {
    return { success: false, error: 'Не авторизован' };
  }

  try {
    const response = await fetch(`${CONFIG.BOX_API_URL}/api/extension/videos`, {
      headers: {
        Authorization: `Bearer ${auth.token}`
      }
    });

    const payload = await readJson<{ items: Array<{
      id: string;
      ownerUserId: string;
      originalFilename: string;
      fileSizeBytes: number;
      mimeType: string;
      durationSeconds: number | null;
      status: string;
      createdAt: string;
      updatedAt: string;
      playbackUrl?: string | null;
    }> }>(response);

    return { success: true, videos: payload.items.map(toVideoRecord) };
  } catch (error) {
    return { success: false, error: normalizeError(error) };
  }
}

export async function getVideoById(videoId: string): Promise<{ success: boolean; video?: VideoRecord; error?: string }> {
  const auth = await getAuthContext(true);
  if (!auth) {
    return { success: false, error: 'Не авторизован' };
  }

  try {
    const response = await fetch(`${CONFIG.BOX_API_URL}/api/extension/videos/${videoId}`, {
      headers: {
        Authorization: `Bearer ${auth.token}`
      }
    });

    const payload = await readJson<{ video: {
      id: string;
      ownerUserId: string;
      originalFilename: string;
      fileSizeBytes: number;
      mimeType: string;
      durationSeconds: number | null;
      status: string;
      createdAt: string;
      updatedAt: string;
      playbackUrl?: string | null;
    } }>(response);

    return { success: true, video: toVideoRecord(payload.video) };
  } catch (error) {
    return { success: false, error: normalizeError(error) };
  }
}

export async function incrementViewCount(_videoId: string): Promise<void> {
  // Box extension не использует этот вызов напрямую.
}

export async function uploadVideo(
  blob: Blob,
  originalFilename: string,
  duration?: number,
  onProgress?: (progress: number) => void
): Promise<UploadResult> {
  const created = await createVideoRecord({
    filename: originalFilename,
    original_filename: originalFilename,
    file_size: blob.size,
    mime_type: blob.type || 'video/webm',
    duration
  });

  if (!created.success || !created.video) {
    return { success: false, error: created.error || 'Не удалось создать запись' };
  }

  const auth = await getAuthContext(true);
  const uploadSession = await readUploadSession(created.video.id);

  if (!auth || !uploadSession) {
    return { success: false, error: 'Не удалось подготовить upload-сессию' };
  }

  try {
    const totalParts = Math.max(1, Math.ceil(blob.size / uploadSession.partSizeBytes));

    for (let index = 0; index < totalParts; index += 1) {
      const partNumber = index + 1;
      const chunk = blob.slice(index * uploadSession.partSizeBytes, Math.min(blob.size, (index + 1) * uploadSession.partSizeBytes));
      const response = await fetch(`${CONFIG.BOX_API_URL}/api/extension/uploads/${uploadSession.uploadId}/part?partNumber=${partNumber}`, {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${auth.token}`,
          'Content-Type': 'application/octet-stream'
        },
        body: chunk
      });

      await readJson(response);
      if (onProgress) {
        onProgress(Math.round((partNumber / totalParts) * 100));
      }
    }

    const completeResponse = await fetch(`${CONFIG.BOX_API_URL}/api/extension/uploads/${uploadSession.uploadId}/complete`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${auth.token}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ expectedPartCount: totalParts })
    });

    const payload = await readJson<{ video: {
      id: string;
      ownerUserId: string;
      originalFilename: string;
      fileSizeBytes: number;
      mimeType: string;
      durationSeconds: number | null;
      status: string;
      createdAt: string;
      updatedAt: string;
      playbackUrl?: string | null;
    } }>(completeResponse);

    await clearUploadSession(created.video.id);
    return { success: true, video: toVideoRecord(payload.video) };
  } catch (error) {
    await clearUploadSession(created.video.id);
    return { success: false, error: normalizeError(error) };
  }
}

export async function isAuthenticated(): Promise<boolean> {
  const auth = await getAuthContext(false);
  return !!auth;
}
