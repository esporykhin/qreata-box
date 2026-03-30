"use client";

import Link from "next/link";
import { Suspense, useMemo, useState } from "react";
import { useSearchParams } from "next/navigation";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Download, Folder, Loader2, Settings2, Tag, Trash2, Video } from "lucide-react";
import type { VideoFolder, VideoListItem, VideoResponse, VideoTag } from "@qreata-box/contracts";
import { AppLayout } from "@/components/layout/app-layout";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
  AlertDialogTrigger,
} from "@/components/ui/alert-dialog";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Checkbox } from "@/components/ui/checkbox";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Skeleton } from "@/components/ui/skeleton";
import { useToast } from "@/components/ui/use-toast";
import { boxApiFetch, boxApiRequest } from "@/lib/box-api";

interface VideoTagItem {
  id: string;
  name: string;
}

interface VideoItem {
  id: string;
  title: string;
  status: string;
  createdAt: string;
  thumbnailUrl: string | null;
  folderId: string | null;
  folderName: string | null;
  tags: VideoTagItem[];
}

interface QueryPayload {
  videos: VideoItem[];
  folders: VideoFolder[];
  tags: VideoTag[];
}

const NO_FOLDER_VALUE = "__none__";

export function MyVideosPageClient() {
  return (
    <Suspense
      fallback={
        <AppLayout>
          <div className="flex items-center justify-center py-20">
            <Loader2 className="h-8 w-8 animate-spin text-rose-400" />
          </div>
        </AppLayout>
      }
    >
      <MyVideosPageContent />
    </Suspense>
  );
}

function MyVideosPageContent() {
  const searchParams = useSearchParams();
  const queryClient = useQueryClient();
  const { toast } = useToast();

  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [downloadingId, setDownloadingId] = useState<string | null>(null);
  const [newTagName, setNewTagName] = useState("");
  const [editorOpen, setEditorOpen] = useState(false);
  const [editingVideo, setEditingVideo] = useState<VideoItem | null>(null);
  const [draftFolderId, setDraftFolderId] = useState(NO_FOLDER_VALUE);
  const [draftTagIds, setDraftTagIds] = useState<string[]>([]);

  const { data, isLoading } = useQuery<QueryPayload>({
    queryKey: ["my-videos-data"],
    queryFn: async () => {
      const [videosResponse, foldersResponse, tagsResponse] = await Promise.all([
        boxApiFetch<{ items: VideoListItem[] }>("/api/videos"),
        boxApiFetch<{ folders: VideoFolder[] }>("/api/video-folders"),
        boxApiFetch<{ tags: VideoTag[] }>("/api/video-tags"),
      ]);

      const tagByName = new Map(tagsResponse.tags.map((tag) => [tag.name, tag] as const));

      const videos: VideoItem[] = videosResponse.items.map((video) => ({
        id: video.id,
        title: video.title,
        status: video.status,
        createdAt: new Date(video.createdAt).toLocaleDateString("ru-RU"),
        thumbnailUrl: video.thumbnailUrl,
        folderId: video.folderId,
        folderName: video.folderName,
        tags: video.tags.map((tagName) => {
          const existing = tagByName.get(tagName);
          return existing ? existing : { id: `loose:${tagName}`, name: tagName, createdAt: video.createdAt };
        }),
      }));

      return {
        videos,
        folders: foldersResponse.folders,
        tags: tagsResponse.tags,
      };
    },
  });

  const videos = data?.videos ?? [];
  const folders = data?.folders ?? [];
  const tags = data?.tags ?? [];
  const selectedFolderFromUrl = searchParams.get("folder");

  const activeFolder = useMemo(() => {
    if (!selectedFolderFromUrl) {
      return null;
    }
    return folders.find((folder) => folder.id === selectedFolderFromUrl) ?? null;
  }, [folders, selectedFolderFromUrl]);

  const filteredVideos = useMemo(() => {
    if (!activeFolder) {
      return videos;
    }
    return videos.filter((video) => video.folderId === activeFolder.id);
  }, [activeFolder, videos]);

  const deleteMutation = useMutation({
    mutationFn: async (videoId: string) => boxApiFetch(`/api/videos/${videoId}`, { method: "DELETE" }),
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ["my-videos-data"] });
      toast({ title: "Удалено", description: "Видео успешно удалено" });
      setDeletingId(null);
    },
    onError: (error: Error) => {
      toast({ variant: "destructive", title: "Ошибка", description: error.message });
      setDeletingId(null);
    },
  });

  const createTagMutation = useMutation({
    mutationFn: async (name: string) => boxApiFetch<{ tag: VideoTag }>("/api/video-tags", {
      method: "POST",
      body: JSON.stringify({ name }),
    }),
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ["my-videos-data"] });
      setNewTagName("");
      toast({ title: "Тег создан" });
    },
    onError: (error: Error) => {
      toast({ variant: "destructive", title: "Ошибка", description: error.message });
    },
  });

  const updateMetadataMutation = useMutation({
    mutationFn: async (payload: { videoId: string; folderId: string | null; tagIds: string[] }) => {
      const tagNames = payload.tagIds
        .map((tagId) => {
          const tag = tags.find((item) => item.id === tagId);
          if (tag) return tag.name;
          if (tagId.startsWith("loose:")) return tagId.slice("loose:".length);
          return null;
        })
        .filter((value): value is string => Boolean(value));

      return boxApiFetch<VideoResponse>(`/api/videos/${payload.videoId}`, {
        method: "PATCH",
        body: JSON.stringify({
          folderId: payload.folderId,
          folderName: payload.folderId ? folders.find((item) => item.id === payload.folderId)?.name ?? null : null,
          tags: tagNames,
        }),
      });
    },
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ["my-videos-data"] });
      toast({ title: "Видео обновлено" });
      setEditorOpen(false);
      setEditingVideo(null);
      setDraftTagIds([]);
      setDraftFolderId(NO_FOLDER_VALUE);
    },
    onError: (error: Error) => {
      toast({ variant: "destructive", title: "Ошибка", description: error.message });
    },
  });

  const handleDelete = (videoId: string) => {
    setDeletingId(videoId);
    deleteMutation.mutate(videoId);
  };

  const handleDownload = async (videoId: string, title: string) => {
    setDownloadingId(videoId);

    try {
      const response = await boxApiRequest(`/api/videos/${videoId}/stream`);
      if (!response.ok) {
        throw new Error("Ошибка загрузки");
      }

      const blob = await response.blob();
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = `${title}.mp4`;
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      URL.revokeObjectURL(url);
      toast({ title: "Скачивание началось" });
    } catch {
      toast({ variant: "destructive", title: "Ошибка", description: "Не удалось скачать видео" });
    } finally {
      setDownloadingId(null);
    }
  };

  const openMetadataEditor = (video: VideoItem) => {
    setEditingVideo(video);
    setDraftFolderId(video.folderId ?? NO_FOLDER_VALUE);
    setDraftTagIds(video.tags.map((tag) => tag.id));
    setNewTagName("");
    setEditorOpen(true);
  };

  const handleSaveMetadata = () => {
    if (!editingVideo) {
      return;
    }

    updateMetadataMutation.mutate({
      videoId: editingVideo.id,
      folderId: draftFolderId === NO_FOLDER_VALUE ? null : draftFolderId,
      tagIds: draftTagIds,
    });
  };

  const toggleTagInDraft = (tagId: string, checked: boolean) => {
    setDraftTagIds((current) => {
      if (checked) {
        return current.includes(tagId) ? current : [...current, tagId];
      }
      return current.filter((id) => id !== tagId);
    });
  };

  const getStatusInfo = (status: string) => {
    switch (status) {
      case "ready":
      case "completed":
        return { label: "Готово", classes: "bg-green-100 text-green-800" };
      case "failed":
      case "error":
        return { label: "Ошибка", classes: "bg-red-100 text-red-800" };
      default:
        return { label: "Обработка", classes: "bg-yellow-100 text-yellow-800" };
    }
  };

  return (
    <AppLayout>
      <div className="mb-6 sm:mb-8">
        <h2 className="text-2xl font-bold text-qreata-dark sm:text-3xl">Мои видео</h2>
        <p className="mt-1 text-sm text-slate-500 sm:text-base">
          {activeFolder ? `Папка: ${activeFolder.name}` : "Управляйте своими загруженными видео"}
        </p>
      </div>

      {isLoading ? (
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 sm:gap-6 lg:grid-cols-3">
          {Array.from({ length: 6 }).map((_, index) => (
            <Skeleton key={index} className="h-[200px] rounded-2xl sm:h-[240px]" />
          ))}
        </div>
      ) : filteredVideos.length > 0 ? (
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 sm:gap-6 lg:grid-cols-3">
          {filteredVideos.map((video) => {
            const status = getStatusInfo(video.status);
            const isDeleting = deletingId === video.id;

            return (
              <Card
                key={video.id}
                className="group relative overflow-hidden rounded-2xl border-slate-200 transition-all duration-300 hover:shadow-xl hover:shadow-slate-200/50"
              >
                <Link href={`/share/${video.id}`}>
                  <CardContent className="p-0">
                    <div className="relative aspect-video overflow-hidden bg-gradient-to-br from-slate-100 to-slate-50 transition-all group-hover:from-qreata-primary-50 group-hover:to-qreata-primary-100">
                      {video.thumbnailUrl ? (
                        <>
                          <img src={video.thumbnailUrl} alt={video.title} className="absolute inset-0 h-full w-full object-cover" />
                          <div className="absolute inset-0 flex items-center justify-center bg-black/0 transition-all group-hover:bg-black/20">
                            <div className="ml-1 flex h-12 w-12 items-center justify-center rounded-full bg-white/90 opacity-0 shadow-lg transition-opacity group-hover:opacity-100">
                              <svg width="20" height="20" viewBox="0 0 24 24" fill="none" className="text-rose-500">
                                <path d="M8 5.14v14l11-7-11-7z" fill="currentColor" />
                              </svg>
                            </div>
                          </div>
                        </>
                      ) : (
                        <div className="flex h-full w-full items-center justify-center">
                          <svg width="48" height="48" viewBox="0 0 24 24" fill="none" className="text-slate-300 transition-colors group-hover:text-rose-400">
                            <path d="M8 5.14v14l11-7-11-7z" fill="currentColor" />
                          </svg>
                        </div>
                      )}
                    </div>

                    <div className="space-y-3 p-4">
                      <h3 className="truncate font-semibold text-qreata-dark transition-colors group-hover:text-rose-500">{video.title}</h3>

                      {(video.folderName || video.tags.length > 0) ? (
                        <div className="flex flex-wrap gap-1">
                          {video.folderName ? (
                            <Badge variant="secondary" className="gap-1">
                              <Folder className="size-3" />
                              {video.folderName}
                            </Badge>
                          ) : null}

                          {video.tags.slice(0, 3).map((tagItem) => (
                            <Badge key={tagItem.id} variant="outline">
                              #{tagItem.name}
                            </Badge>
                          ))}

                          {video.tags.length > 3 ? <Badge variant="outline">+{video.tags.length - 3}</Badge> : null}
                        </div>
                      ) : null}

                      <div className="flex items-center justify-between">
                        <p className="text-sm text-slate-500">{video.createdAt}</p>
                        <span className={`rounded-full px-3 py-1 text-xs font-medium ${status.classes}`}>{status.label}</span>
                      </div>
                    </div>
                  </CardContent>
                </Link>

                <div className="absolute right-2 top-2 flex gap-1 opacity-0 transition-opacity group-hover:opacity-100">
                  <Button
                    variant="ghost"
                    size="icon"
                    className="h-8 w-8 rounded-lg bg-white/80 text-slate-600 shadow-sm hover:bg-white hover:text-qreata-dark"
                    onClick={(event) => {
                      event.preventDefault();
                      event.stopPropagation();
                      openMetadataEditor(video);
                    }}
                  >
                    <Settings2 className="size-4" />
                  </Button>

                  <Button
                    variant="ghost"
                    size="icon"
                    className="h-8 w-8 rounded-lg bg-white/80 text-slate-600 shadow-sm hover:bg-white hover:text-qreata-dark"
                    onClick={(event) => {
                      event.preventDefault();
                      event.stopPropagation();
                      void handleDownload(video.id, video.title);
                    }}
                    disabled={downloadingId === video.id}
                  >
                    {downloadingId === video.id ? <Loader2 className="size-4 animate-spin" /> : <Download className="size-4" />}
                  </Button>

                  <AlertDialog>
                    <AlertDialogTrigger asChild>
                      <Button
                        variant="ghost"
                        size="icon"
                        className="h-8 w-8 rounded-lg bg-white/80 shadow-sm hover:bg-destructive hover:text-destructive-foreground"
                        onClick={(event) => {
                          event.preventDefault();
                          event.stopPropagation();
                        }}
                        disabled={isDeleting}
                      >
                        {isDeleting ? <Loader2 className="size-4 animate-spin" /> : <Trash2 className="size-4" />}
                      </Button>
                    </AlertDialogTrigger>
                    <AlertDialogContent>
                      <AlertDialogHeader>
                        <AlertDialogTitle>Удалить видео?</AlertDialogTitle>
                        <AlertDialogDescription>
                          Видео &quot;{video.title}&quot; будет удалено безвозвратно. Это освободит место в вашем хранилище.
                        </AlertDialogDescription>
                      </AlertDialogHeader>
                      <AlertDialogFooter>
                        <AlertDialogCancel>Отмена</AlertDialogCancel>
                        <AlertDialogAction className="bg-destructive text-destructive-foreground hover:bg-destructive/90" onClick={() => handleDelete(video.id)}>
                          Удалить
                        </AlertDialogAction>
                      </AlertDialogFooter>
                    </AlertDialogContent>
                  </AlertDialog>
                </div>
              </Card>
            );
          })}
        </div>
      ) : (
        <div className="py-20 text-center">
          <div className="mx-auto mb-6 flex h-20 w-20 items-center justify-center rounded-2xl bg-gradient-to-br from-slate-200 to-slate-300">
            <Video className="h-10 w-10 text-slate-500" />
          </div>
          {activeFolder ? (
            <>
              <h3 className="mb-2 text-xl font-semibold text-qreata-dark">В папке «{activeFolder.name}» пока нет видео</h3>
              <p className="text-slate-500">Выберите другую папку в левом меню или добавьте видео в эту</p>
            </>
          ) : (
            <>
              <h3 className="mb-2 text-xl font-semibold text-qreata-dark">У вас пока нет видео</h3>
              <p className="text-slate-500">Видео появятся здесь после загрузки через расширение</p>
            </>
          )}
        </div>
      )}

      <Dialog
        open={editorOpen}
        onOpenChange={(open) => {
          setEditorOpen(open);
          if (!open) {
            setEditingVideo(null);
          }
        }}
      >
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Папка и теги</DialogTitle>
            <DialogDescription>Выберите папку и теги для видео {editingVideo ? `«${editingVideo.title}»` : ""}</DialogDescription>
          </DialogHeader>

          <div className="space-y-4 py-1">
            <div className="space-y-2">
              <Label htmlFor="video-folder">Папка</Label>
              <Select value={draftFolderId} onValueChange={setDraftFolderId}>
                <SelectTrigger id="video-folder">
                  <SelectValue placeholder="Выберите папку" />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value={NO_FOLDER_VALUE}>Без папки</SelectItem>
                  {folders.map((folder) => (
                    <SelectItem key={folder.id} value={folder.id}>
                      {folder.name}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>

            <div className="space-y-2">
              <Label>Теги</Label>
              <div className="flex gap-2">
                <Input value={newTagName} placeholder="Новый тег" onChange={(event) => setNewTagName(event.target.value)} maxLength={50} />
                <Button
                  type="button"
                  variant="outline"
                  onClick={() => {
                    const name = newTagName.trim();
                    if (!name) {
                      toast({ variant: "destructive", title: "Ошибка", description: "Введите название тега" });
                      return;
                    }
                    createTagMutation.mutate(name);
                  }}
                  disabled={createTagMutation.isPending}
                  className="shrink-0"
                >
                  {createTagMutation.isPending ? <Loader2 className="size-4 animate-spin" /> : <Tag className="size-4" />}
                </Button>
              </div>

              {!tags.length ? (
                <p className="text-sm text-slate-500">Тегов пока нет</p>
              ) : (
                <div className="max-h-48 space-y-3 overflow-auto rounded-md border p-3">
                  {tags.map((tagItem) => (
                    <label key={tagItem.id} className="flex cursor-pointer items-center gap-2">
                      <Checkbox checked={draftTagIds.includes(tagItem.id)} onCheckedChange={(value) => toggleTagInDraft(tagItem.id, value === true)} />
                      <span className="text-sm">#{tagItem.name}</span>
                    </label>
                  ))}
                </div>
              )}
            </div>
          </div>

          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => setEditorOpen(false)}>
              Отмена
            </Button>
            <Button type="button" onClick={handleSaveMetadata} disabled={updateMetadataMutation.isPending || !editingVideo}>
              {updateMetadataMutation.isPending ? <Loader2 className="mr-2 size-4 animate-spin" /> : null}
              Сохранить
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </AppLayout>
  );
}
