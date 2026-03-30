"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { ChangeEvent, useEffect, useMemo, useState } from "react";
import { AppShell } from "@/components/app-shell";
import { BOX_API_URL, boxApiFetch, boxApiRequest, getApiErrorMessage } from "@/lib/box-api";
import type {
  AuthSession,
  CreateFolderRequest,
  CreateTagRequest,
  DeleteVideoResponse,
  ExtensionUploadCompleteResponse,
  ExtensionUploadInitResponse,
  SessionResponse,
  VideoFolder,
  VideoFoldersResponse,
  VideoListItem,
  VideoListResponse,
  VideoResponse,
  VideoTag,
  VideoTagsResponse
} from "@qreata-box/contracts";

type VideoDrafts = Record<
  string,
  {
    title: string;
    folderId: string;
    tags: string;
  }
>;

function formatFileSize(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} Б`;
  }

  if (bytes < 1024 ** 2) {
    return `${Math.round(bytes / 1024)} КБ`;
  }

  return `${(bytes / 1024 ** 2).toFixed(1)} МБ`;
}

function getStatusLabel(status: VideoListItem["status"]): string {
  if (status === "ready") {
    return "Готово";
  }

  if (status === "processing") {
    return "Обработка";
  }

  return "Ошибка";
}

function getStatusClassName(status: VideoListItem["status"]): string {
  if (status === "ready") {
    return "video-status video-status-ready";
  }

  if (status === "processing") {
    return "video-status video-status-processing";
  }

  return "video-status video-status-error";
}

export function VideoLibraryClient() {
  const router = useRouter();
  const [session, setSession] = useState<AuthSession | null>(null);
  const [videos, setVideos] = useState<VideoListItem[]>([]);
  const [folders, setFolders] = useState<VideoFolder[]>([]);
  const [tags, setTags] = useState<VideoTag[]>([]);
  const [drafts, setDrafts] = useState<VideoDrafts>({});
  const [loading, setLoading] = useState(true);
  const [status, setStatus] = useState("");
  const [error, setError] = useState("");
  const [folderName, setFolderName] = useState("");
  const [tagName, setTagName] = useState("");
  const [uploadTitle, setUploadTitle] = useState("");
  const [uploadFile, setUploadFile] = useState<File | null>(null);
  const [uploading, setUploading] = useState(false);
  const [selectedVideoId, setSelectedVideoId] = useState("");
  const [folderFilter, setFolderFilter] = useState("__all__");
  const [sourceFilter, setSourceFilter] = useState<"all" | "extension" | "web">("all");
  const [downloadingId, setDownloadingId] = useState("");

  function primeDrafts(items: VideoListItem[]) {
    const next: VideoDrafts = {};
    for (const video of items) {
      next[video.id] = {
        title: video.title,
        folderId: video.folderId ?? "",
        tags: video.tags.join(", ")
      };
    }
    setDrafts(next);
  }

  async function load() {
    setLoading(true);
    setError("");

    try {
      const auth = await boxApiFetch<SessionResponse>("/api/auth/session");
      setSession(auth.session);

      if (!auth.authenticated || !auth.session) {
        setVideos([]);
        setFolders([]);
        setTags([]);
        setDrafts({});
        return;
      }

      const [videoList, folderList, tagList] = await Promise.all([
        boxApiFetch<VideoListResponse>("/api/videos"),
        boxApiFetch<VideoFoldersResponse>("/api/video-folders"),
        boxApiFetch<VideoTagsResponse>("/api/video-tags")
      ]);

      setVideos(videoList.items);
      setFolders(folderList.folders);
      setTags(tagList.tags);
      primeDrafts(videoList.items);
    } catch (requestError) {
      setError(getApiErrorMessage(requestError));
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  useEffect(() => {
    if (!videos.length) {
      setSelectedVideoId("");
      return;
    }

    if (!selectedVideoId || !videos.some((video) => video.id === selectedVideoId)) {
      setSelectedVideoId(videos[0]?.id ?? "");
    }
  }, [selectedVideoId, videos]);

  function setVideoDraft(videoId: string, patch: Partial<VideoDrafts[string]>) {
    setDrafts((current) => ({
      ...current,
      [videoId]: {
        title: current[videoId]?.title ?? "",
        folderId: current[videoId]?.folderId ?? "",
        tags: current[videoId]?.tags ?? "",
        ...patch
      }
    }));
  }

  async function createFolder() {
    setError("");
    setStatus("Создаём папку...");

    try {
      const response = await boxApiFetch<{ folder: VideoFolder }>("/api/video-folders", {
        method: "POST",
        body: JSON.stringify({ name: folderName } satisfies CreateFolderRequest)
      });
      const nextFolders = [...folders, response.folder].sort((left, right) => left.name.localeCompare(right.name));
      setFolders(nextFolders);
      setFolderName("");
      setStatus("Папка создана.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  async function createTag() {
    setError("");
    setStatus("Создаём тег...");

    try {
      const response = await boxApiFetch<{ tag: VideoTag }>("/api/video-tags", {
        method: "POST",
        body: JSON.stringify({ name: tagName } satisfies CreateTagRequest)
      });
      const nextTags = [...tags, response.tag].sort((left, right) => left.name.localeCompare(right.name));
      setTags(nextTags);
      setTagName("");
      setStatus("Тег создан.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  async function uploadViaExtensionContract() {
    if (!uploadFile) {
      setError("Сначала выберите файл.");
      return;
    }

    setUploading(true);
    setError("");
    setStatus("Подготавливаем загрузку...");

    try {
      const init = await boxApiFetch<ExtensionUploadInitResponse>("/api/extension/uploads/init", {
        method: "POST",
        body: JSON.stringify({
          title: uploadTitle.trim() || uploadFile.name.replace(/\.[^/.]+$/, ""),
          originalFilename: uploadFile.name,
          mimeType: uploadFile.type || "video/webm",
          fileSizeBytes: uploadFile.size,
          durationSeconds: null,
          source: "extension"
        })
      });

      const partCount = Math.max(1, Math.ceil(uploadFile.size / init.partSizeBytes));

      for (let index = 0; index < partCount; index += 1) {
        const start = index * init.partSizeBytes;
        const end = Math.min(uploadFile.size, start + init.partSizeBytes);
        const chunk = await uploadFile.slice(start, end).arrayBuffer();
        setStatus(`Загружаем часть ${index + 1} из ${partCount}...`);

        const response = await boxApiRequest(`/api/extension/uploads/${init.uploadId}/part?partNumber=${index + 1}`, {
          method: "PUT",
          body: chunk,
          headers: {
            "Content-Type": "application/octet-stream"
          }
        });

        if (!response.ok) {
          const text = await response.text();
          throw new Error(text || `Не удалось загрузить часть файла: ${response.status}`);
        }
      }

      setStatus("Собираем видео...");
      const completed = await boxApiFetch<ExtensionUploadCompleteResponse>(`/api/extension/uploads/${init.uploadId}/complete`, {
        method: "POST",
        body: JSON.stringify({ expectedPartCount: partCount })
      });

      const nextVideos = [completed.video, ...videos.filter((video) => video.id !== completed.video.id)];
      setVideos(nextVideos);
      primeDrafts(nextVideos);
      setSelectedVideoId(completed.video.id);
      setUploadTitle("");
      setUploadFile(null);
      setStatus("Видео загружено.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setUploading(false);
    }
  }

  async function saveVideo(videoId: string) {
    const draft = drafts[videoId];
    const folder = folders.find((item) => item.id === draft.folderId);

    setError("");
    setStatus("Сохраняем метаданные видео...");

    try {
      const response = await boxApiFetch<VideoResponse>(`/api/videos/${videoId}`, {
        method: "PATCH",
        body: JSON.stringify({
          title: draft.title,
          folderId: draft.folderId || null,
          folderName: folder?.name ?? null,
          tags: draft.tags
            .split(",")
            .map((item) => item.trim())
            .filter(Boolean)
        })
      });

      const nextVideos = videos.map((video) => (video.id === videoId ? response.video : video));
      setVideos(nextVideos);
      primeDrafts(nextVideos);
      setStatus("Видео обновлено.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  async function removeVideo(videoId: string) {
    setError("");
    setStatus("Удаляем видео...");

    try {
      await boxApiFetch<DeleteVideoResponse>(`/api/videos/${videoId}`, { method: "DELETE" });
      const next = videos.filter((video) => video.id !== videoId);
      setVideos(next);
      primeDrafts(next);
      setSelectedVideoId(next[0]?.id ?? "");
      setStatus("Видео удалено.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    }
  }

  async function downloadVideo(video: VideoListItem) {
    setDownloadingId(video.id);
    setError("");
    setStatus("Готовим скачивание...");

    try {
      const response = await boxApiRequest(`/api/videos/${video.id}/stream`);
      if (!response.ok) {
        throw new Error(`Не удалось скачать видео: ${response.status}`);
      }

      const blob = await response.blob();
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = video.originalFilename || `${video.title}.mp4`;
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      URL.revokeObjectURL(url);
      setStatus("Скачивание началось.");
    } catch (requestError) {
      setStatus("");
      setError(getApiErrorMessage(requestError));
    } finally {
      setDownloadingId("");
    }
  }

  async function logout() {
    await boxApiFetch("/api/auth/logout", { method: "POST" });
    setSession(null);
    setVideos([]);
    setFolders([]);
    setTags([]);
    setDrafts({});
    setSelectedVideoId("");
    setStatus("Сессия завершена.");
  }

  const filteredVideos = useMemo(() => {
    return videos.filter((video) => {
      const folderMatches = folderFilter === "__all__" || video.folderId === folderFilter;
      const sourceMatches = sourceFilter === "all" || video.source === sourceFilter;
      return folderMatches && sourceMatches;
    });
  }, [folderFilter, sourceFilter, videos]);

  const selectedVideo =
    filteredVideos.find((video) => video.id === selectedVideoId) ??
    videos.find((video) => video.id === selectedVideoId) ??
    filteredVideos[0] ??
    videos[0] ??
    null;

  const selectedDraft = selectedVideo
    ? (drafts[selectedVideo.id] ?? {
        title: selectedVideo.title,
        folderId: selectedVideo.folderId ?? "",
        tags: selectedVideo.tags.join(", ")
      })
    : null;

  const totalStorageBytes = videos.reduce((sum, video) => sum + video.fileSizeBytes, 0);
  const readyCount = videos.filter((video) => video.status === "ready").length;
  const extensionCount = videos.filter((video) => video.source === "extension").length;

  return (
    <AppShell
      eyebrow="Мои видео"
      title="Библиотека видео команды."
      subtitle="Здесь появляются записи из box-расширения, а также все ролики, папки, теги и метаданные вашей коробки."
    >
      <div className="library-layout">
        <section className="panel">
          <div className="toolbar">
            <div>
              <h2 style={{ margin: 0 }}>Моя библиотека</h2>
              <p className="muted" style={{ margin: "6px 0 0" }}>
                {session ? `Сессия активна для ${session.user.displayName} (${session.user.email})` : "Нет активной сессии"}
              </p>
            </div>
            <div className="hero-actions">
              <Link href="/dashboard" className="button button-secondary">
                Дашборд
              </Link>
              <Link href="/scenarios" className="button button-secondary">
                Сценарии
              </Link>
              <Link href="/auth" className="button button-secondary">
                Вход
              </Link>
              {session ? (
                <button type="button" className="button button-ghost" onClick={() => void logout()}>
                  Выйти
                </button>
              ) : null}
            </div>
          </div>

          {!session ? (
            <div className="empty">
              Для просмотра библиотеки сначала откройте <Link href="/auth">вход</Link>.
            </div>
          ) : (
            <div className="stack">
              <div className="section-grid library-stats">
                <div className="metric-card">
                  <strong>{videos.length}</strong>
                  <span className="muted">Всего видео</span>
                </div>
                <div className="metric-card">
                  <strong>{readyCount}</strong>
                  <span className="muted">Готово к просмотру</span>
                </div>
                <div className="metric-card">
                  <strong>{extensionCount}</strong>
                  <span className="muted">Загружено из расширения</span>
                </div>
                <div className="metric-card">
                  <strong>{formatFileSize(totalStorageBytes)}</strong>
                  <span className="muted">Использовано места</span>
                </div>
              </div>

              <div className="panel section-grid">
                <div className="stack">
                  <h3 style={{ margin: 0 }}>Загрузка в формате расширения</h3>
                  <div className="field">
                    <label htmlFor="uploadTitle">Название видео</label>
                    <input id="uploadTitle" value={uploadTitle} onChange={(event) => setUploadTitle(event.target.value)} placeholder="Например, Онбординг клиента" />
                  </div>
                  <div className="field">
                    <label htmlFor="uploadFile">Файл</label>
                    <input
                      id="uploadFile"
                      type="file"
                      accept="video/*"
                      onChange={(event: ChangeEvent<HTMLInputElement>) => setUploadFile(event.target.files?.[0] ?? null)}
                    />
                  </div>
                  <button type="button" className="button button-primary" disabled={uploading} onClick={() => void uploadViaExtensionContract()}>
                    {uploading ? "Загружаем..." : "Загрузить файл"}
                  </button>
                </div>

                <div className="stack">
                  <h3 style={{ margin: 0 }}>Организация библиотеки</h3>
                  <div className="field">
                    <label htmlFor="folderName">Новая папка</label>
                    <input id="folderName" value={folderName} onChange={(event) => setFolderName(event.target.value)} placeholder="Созвоны продаж" />
                  </div>
                  <button type="button" className="button button-secondary" onClick={() => void createFolder()}>
                    Создать папку
                  </button>
                  <div className="field">
                    <label htmlFor="tagName">Новый тег</label>
                    <input id="tagName" value={tagName} onChange={(event) => setTagName(event.target.value)} placeholder="онбординг" />
                  </div>
                  <button type="button" className="button button-secondary" onClick={() => void createTag()}>
                    Создать тег
                  </button>
                </div>
              </div>

              <div className="panel library-filter-bar">
                <div className="field">
                  <label htmlFor="folderFilter">Папка</label>
                  <select
                    id="folderFilter"
                    className="select"
                    value={folderFilter}
                    onChange={(event) => setFolderFilter(event.target.value)}
                  >
                    <option value="__all__">Все папки</option>
                    {folders.map((folder) => (
                      <option key={folder.id} value={folder.id}>
                        {folder.name}
                      </option>
                    ))}
                  </select>
                </div>

                <div className="field">
                  <label htmlFor="sourceFilter">Источник</label>
                  <select
                    id="sourceFilter"
                    className="select"
                    value={sourceFilter}
                    onChange={(event) => setSourceFilter(event.target.value as "all" | "extension" | "web")}
                  >
                    <option value="all">Все источники</option>
                    <option value="extension">Только расширение</option>
                    <option value="web">Только веб</option>
                  </select>
                </div>

                <div className="library-filter-summary">
                  <strong>{filteredVideos.length}</strong>
                  <span className="muted">видео в текущем фильтре</span>
                </div>
              </div>
            </div>
          )}

          <p className={`status ${error ? "error" : status ? "success" : ""}`}>{error || status}</p>

          {loading ? (
            <div className="empty">Загружаем сессию и библиотеку...</div>
          ) : !session ? null : filteredVideos.length === 0 ? (
            <div className="empty">Пока нет видео. Загрузите первый файл или пришлите запись из расширения.</div>
          ) : (
            <div className="stack">
              <div className="video-grid">
                {filteredVideos.map((video) => (
                  <article key={video.id} className={`video-tile ${selectedVideo?.id === video.id ? "active" : ""}`}>
                    <button
                      type="button"
                      className="video-thumb"
                      onClick={() => {
                        if (video.status === "ready" && video.playbackUrl) {
                          router.push(`/share/${video.id}`);
                          return;
                        }

                        setSelectedVideoId(video.id);
                      }}
                    >
                      {video.playbackUrl && video.status === "ready" ? (
                        <video className="video-thumb-media" preload="metadata" muted playsInline src={`${BOX_API_URL}${video.playbackUrl}`} />
                      ) : (
                        <div className="video-thumb-placeholder">
                          <strong>{video.title}</strong>
                          <span>{video.status === "processing" ? "Видео ещё обрабатывается" : "Превью появится после обработки"}</span>
                        </div>
                      )}
                      <span className={getStatusClassName(video.status)}>{getStatusLabel(video.status)}</span>
                    </button>

                    <div className="video-tile-body">
                      <div className="video-card-header">
                        <div>
                          <h3>{video.title}</h3>
                          <div className="video-meta">
                            <span>{video.originalFilename}</span>
                            <span>{video.durationSeconds ? `${video.durationSeconds} сек` : "без длительности"}</span>
                            <span>{formatFileSize(video.fileSizeBytes)}</span>
                          </div>
                        </div>
                        <button type="button" className="button button-ghost" onClick={() => setSelectedVideoId(video.id)}>
                          Настроить
                        </button>
                      </div>

                      <div className="video-chip-row">
                        <span className="pill">{video.source === "extension" ? "Расширение" : "Веб"}</span>
                        {video.folderName ? <span className="pill">{video.folderName}</span> : null}
                        {video.tags.slice(0, 3).map((tag) => (
                          <span key={`${video.id}-${tag}`} className="pill">
                            #{tag}
                          </span>
                        ))}
                      </div>

                      <div className="video-meta">
                        <span>Создано: {new Date(video.createdAt).toLocaleString("ru-RU")}</span>
                      </div>

                      <div className="video-actions">
                        <Link href={`/share/${video.id}`} className="button button-primary">
                          Открыть видео
                        </Link>
                        <Link href={`/edit/${video.id}`} className="button button-secondary">
                          Редактор
                        </Link>
                        <Link href={`/share/${video.id}`} className="button button-ghost">
                          Ссылка
                        </Link>
                        <button
                          type="button"
                          className="button button-ghost"
                          disabled={downloadingId === video.id}
                          onClick={() => void downloadVideo(video)}
                        >
                          {downloadingId === video.id ? "Готовим..." : "Скачать"}
                        </button>
                      </div>
                    </div>
                  </article>
                ))}
              </div>

              {selectedVideo && selectedDraft ? (
                <section className="panel library-detail-panel">
                  <div className="video-card-header">
                    <div>
                      <h2>Настройки видео</h2>
                      <p className="muted" style={{ margin: 0 }}>
                        Выбрано: {selectedVideo.title}
                      </p>
                    </div>
                    <div className="video-actions">
                      <Link href={`/edit/${selectedVideo.id}`} className="button button-secondary">
                        Открыть редактор
                      </Link>
                      <Link href={`/share/${selectedVideo.id}`} className="button button-ghost">
                        Публичная ссылка
                      </Link>
                    </div>
                  </div>

                  <div className="library-detail-grid">
                    <div className="stack">
                      {selectedVideo.playbackUrl ? (
                        <video className="video-preview" controls preload="metadata" src={`${BOX_API_URL}${selectedVideo.playbackUrl}`} />
                      ) : (
                        <div className="empty">Видео ещё не готово к просмотру. Оно появится здесь после обработки.</div>
                      )}

                      <div className="video-meta">
                        <span>Источник: {selectedVideo.source === "extension" ? "расширение" : "веб"}</span>
                        <span>Статус: {getStatusLabel(selectedVideo.status)}</span>
                        <span>Создано: {new Date(selectedVideo.createdAt).toLocaleString("ru-RU")}</span>
                      </div>
                    </div>

                    <div className="stack">
                      <div className="field">
                        <label htmlFor={`title-${selectedVideo.id}`}>Название</label>
                        <input
                          id={`title-${selectedVideo.id}`}
                          value={selectedDraft.title}
                          onChange={(event) => setVideoDraft(selectedVideo.id, { title: event.target.value })}
                        />
                      </div>

                      <div className="field">
                        <label htmlFor={`folder-${selectedVideo.id}`}>Папка</label>
                        <select
                          id={`folder-${selectedVideo.id}`}
                          className="select"
                          value={selectedDraft.folderId}
                          onChange={(event) => setVideoDraft(selectedVideo.id, { folderId: event.target.value })}
                        >
                          <option value="">Без папки</option>
                          {folders.map((folder) => (
                            <option key={folder.id} value={folder.id}>
                              {folder.name}
                            </option>
                          ))}
                        </select>
                      </div>

                      <div className="field">
                        <label htmlFor={`tags-${selectedVideo.id}`}>Теги через запятую</label>
                        <input
                          id={`tags-${selectedVideo.id}`}
                          value={selectedDraft.tags}
                          onChange={(event) => setVideoDraft(selectedVideo.id, { tags: event.target.value })}
                          placeholder="демо, онбординг"
                        />
                      </div>

                      <div className="video-actions">
                        <button type="button" className="button button-primary" onClick={() => void saveVideo(selectedVideo.id)}>
                          Сохранить изменения
                        </button>
                        <button type="button" className="button button-ghost" onClick={() => void downloadVideo(selectedVideo)}>
                          Скачать файл
                        </button>
                        <button type="button" className="button button-ghost" onClick={() => void removeVideo(selectedVideo.id)}>
                          Удалить видео
                        </button>
                      </div>
                    </div>
                  </div>
                </section>
              ) : null}
            </div>
          )}
        </section>
      </div>
    </AppShell>
  );
}
