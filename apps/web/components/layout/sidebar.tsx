"use client";

import { useTranslations } from "next-intl";
import Image from "next/image";
import Link from "next/link";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useEffect, useMemo, useState, type ReactNode, type KeyboardEvent } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  ChevronDown,
  ChevronRight,
  Folder,
  FolderPlus,
  LayoutDashboard,
  LogOut,
  Menu,
  Settings,
  Sparkles,
  Trash2,
  User2,
  Users,
  Video,
} from "lucide-react";
import { cn } from "@/lib/utils";
import { LocaleSwitcher } from "@/components/locale-switcher";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Sheet, SheetContent, SheetTrigger } from "@/components/ui/sheet";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { BOX_API_URL, boxApiFetch } from "@/lib/box-api";
import { useToast } from "@/components/ui/use-toast";
import type { CreateFolderRequest, VideoFolder, VideoFoldersResponse } from "@qreata-box/contracts";

const ROOT_KEY = "__root__";

export function Sidebar() {
  const t = useTranslations("nav");
  const tc = useTranslations("common");
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const router = useRouter();
  const queryClient = useQueryClient();
  const { toast } = useToast();
  const [isOpen, setIsOpen] = useState(false);
  const [foldersOpen, setFoldersOpen] = useState(pathname.startsWith("/my-videos"));
  const [expandedFolderIds, setExpandedFolderIds] = useState<string[]>([]);
  const [isCreatingFolder, setIsCreatingFolder] = useState(false);
  const [newFolderName, setNewFolderName] = useState("");
  const [newFolderParentId, setNewFolderParentId] = useState<string | null>(null);
  const [deletingFolderId, setDeletingFolderId] = useState<string | null>(null);
  const [folderToDelete, setFolderToDelete] = useState<VideoFolder | null>(null);

  useEffect(() => {
    setIsOpen(false);
  }, [pathname, searchParams]);

  const { data: folders = [] } = useQuery({
    queryKey: ["video-folders"],
    queryFn: async () => (await boxApiFetch<VideoFoldersResponse>("/api/video-folders")).folders,
  });

  const { data: sessionData } = useQuery({
    queryKey: ["session-role"],
    queryFn: async () => boxApiFetch<{ role: string | null }>("/api/auth/session"),
    staleTime: 60_000,
  });

  const { data: branding } = useQuery({
    queryKey: ["branding"],
    queryFn: async () => boxApiFetch<{ productName: string; hasLogo: boolean }>("/api/branding"),
    staleTime: 60_000,
  });

  const isAdmin = sessionData?.role === "admin";
  const productName = branding?.productName || "Qreata Box";

  const foldersByParent = useMemo(() => {
    const map = new Map<string, VideoFolder[]>();
    for (const folder of folders) {
      const key = folder.parentId ?? ROOT_KEY;
      const current = map.get(key) ?? [];
      current.push(folder);
      map.set(key, current);
    }
    return map;
  }, [folders]);

  const createFolderMutation = useMutation({
    mutationFn: async (payload: { name: string; parentId: string | null }) => {
      return boxApiFetch<{ folder: VideoFolder }>("/api/video-folders", {
        method: "POST",
        body: JSON.stringify({ name: payload.name, parentId: payload.parentId } satisfies CreateFolderRequest),
      });
    },
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ["video-folders"] });
      await queryClient.invalidateQueries({ queryKey: ["my-videos-data"] });
      setIsCreatingFolder(false);
      setNewFolderName("");
      setNewFolderParentId(null);
      toast({ title: t("folderCreated") });
    },
    onError: (error: Error) => {
      toast({ variant: "destructive", title: tc("error"), description: error.message });
    },
  });

  const deleteFolderMutation = useMutation({
    mutationFn: async (folderId: string) => {
      return boxApiFetch(`/api/video-folders/${folderId}`, {
        method: "DELETE",
      });
    },
    onSuccess: async (_data, deletedFolderId) => {
      await queryClient.invalidateQueries({ queryKey: ["video-folders"] });
      await queryClient.invalidateQueries({ queryKey: ["my-videos-data"] });
      setDeletingFolderId(null);
      setExpandedFolderIds((current) => current.filter((id) => id !== deletedFolderId));
      if (selectedFolderId === deletedFolderId) {
        router.push("/my-videos");
      }
      toast({ title: t("folderDeleted") });
    },
    onError: (error: Error) => {
      setDeletingFolderId(null);
      toast({ variant: "destructive", title: tc("error"), description: error.message });
    },
  });

  const handleSignOut = async () => {
    await boxApiFetch("/api/auth/logout", { method: "POST" });
    router.push("/auth");
  };

  const menuItems = [
    { icon: LayoutDashboard, label: t("dashboard"), path: "/dashboard" },
    { icon: Video, label: t("myVideos"), path: "/my-videos" },
    { icon: Sparkles, label: t("prompts"), path: "/scenarios" },
    ...(isAdmin ? [{ icon: Users, label: t("employees"), path: "/employees" }] : []),
  ];

  const bottomMenuItems = [
    ...(isAdmin ? [{ icon: Settings, label: t("settings"), path: "/settings" }] : []),
    { icon: User2, label: t("account"), path: "/account" },
  ];

  const selectedFolderId = searchParams.get("folder");
  const isVideosPage = pathname.startsWith("/my-videos");

  const isActivePath = (path: string) => {
    if (path === "/") {
      return pathname === "/";
    }

    return pathname.startsWith(path);
  };

  function handleCreateFolder() {
    const name = newFolderName.trim();
    if (!name) {
      return;
    }

    createFolderMutation.mutate({ name, parentId: newFolderParentId });
  }

  function closeFolderCreator() {
    setIsCreatingFolder(false);
    setNewFolderParentId(null);
    setNewFolderName("");
  }

  function openFolderCreator(parentId: string | null) {
    setFoldersOpen(true);
    setIsCreatingFolder(true);
    setNewFolderParentId(parentId);
    setNewFolderName("");
    if (parentId) {
      setExpandedFolderIds((current) => (current.includes(parentId) ? current : [...current, parentId]));
    }
  }

  function handleFolderInputKeyDown(event: KeyboardEvent<HTMLInputElement>) {
    if (event.key === "Enter") {
      event.preventDefault();
      handleCreateFolder();
    }

    if (event.key === "Escape") {
      closeFolderCreator();
    }
  }

  function toggleFolderExpanded(folderId: string) {
    setExpandedFolderIds((current) =>
      current.includes(folderId) ? current.filter((id) => id !== folderId) : [...current, folderId]
    );
  }

  function renderCreateInput(depth: number) {
    return (
      <div className="pt-1" style={{ paddingLeft: `${depth * 14 + 12}px` }}>
        <Input
          autoFocus
        value={newFolderName}
        maxLength={80}
        placeholder={t("newFolder")}
        onChange={(event) => setNewFolderName(event.target.value)}
        onKeyDown={handleFolderInputKeyDown}
        className="h-8"
      />
      <div className="mt-2 flex gap-2">
        <Button size="sm" className="h-7 px-2" onClick={handleCreateFolder} disabled={createFolderMutation.isPending || !newFolderName.trim()}>
          {createFolderMutation.isPending ? "..." : tc("create")}
        </Button>
        <Button
          size="sm"
          variant="ghost"
          className="h-7 px-2"
          onClick={closeFolderCreator}
          disabled={createFolderMutation.isPending}
        >
          {tc("cancel")}
        </Button>
      </div>
    </div>
    );
  }

  function renderFolderTree(parentId: string | null, depth: number): ReactNode[] {
    const children = foldersByParent.get(parentId ?? ROOT_KEY) ?? [];

    return children.flatMap((folder) => {
      const nestedChildren = foldersByParent.get(folder.id) ?? [];
      const hasChildren = nestedChildren.length > 0;
      const isExpanded = expandedFolderIds.includes(folder.id);
      const isSelected = isVideosPage && selectedFolderId === folder.id;

      const nodes: ReactNode[] = [
        <div key={folder.id}>
          <div className="group flex items-center gap-1">
            <div style={{ paddingLeft: `${depth * 14}px` }} className="flex items-center">
              {hasChildren ? (
                <Button type="button" variant="ghost" size="icon" className="h-7 w-7 text-slate-500" onClick={() => toggleFolderExpanded(folder.id)}>
                  {isExpanded ? <ChevronDown className="h-4 w-4" /> : <ChevronRight className="h-4 w-4" />}
                </Button>
              ) : (
                <div className="w-7" />
              )}
            </div>

            <Link href={`/my-videos?folder=${encodeURIComponent(folder.id)}`} className="flex-1 min-w-0">
              <Button
                variant="ghost"
                className={cn(
                  "w-full justify-start gap-2 text-slate-600 rounded-lg h-9 px-3",
                  isSelected && "bg-slate-100 text-qreata-dark font-medium"
                )}
              >
                <Folder className="h-4 w-4" />
                <span className="truncate">{folder.name}</span>
              </Button>
            </Link>

            <Button type="button" variant="ghost" size="icon" className="h-8 w-8 shrink-0 text-slate-400 hover:text-qreata-dark opacity-0 group-hover:opacity-100" onClick={() => openFolderCreator(folder.id)}>
              <FolderPlus className="h-4 w-4" />
            </Button>

            <Button
              type="button"
              variant="ghost"
              size="icon"
              className="h-8 w-8 shrink-0 text-slate-400 hover:text-red-600 opacity-0 group-hover:opacity-100"
              onClick={() => {
                setFolderToDelete(folder);
              }}
              disabled={deleteFolderMutation.isPending}
            >
              {deletingFolderId === folder.id ? <Trash2 className="h-4 w-4 animate-pulse" /> : <Trash2 className="h-4 w-4" />}
            </Button>
          </div>

          {isCreatingFolder && newFolderParentId === folder.id ? renderCreateInput(depth + 1) : null}
        </div>,
      ];

      if (hasChildren && isExpanded) {
        nodes.push(...renderFolderTree(folder.id, depth + 1));
      }

      return nodes;
    });
  }

  const SidebarContent = ({ onItemClick }: { onItemClick?: () => void }) => (
    <div className="flex h-full flex-col px-3 py-6">
      <Link href="/" className="mb-8 px-3" onClick={onItemClick}>
        <div className="flex items-center gap-3">
          <img src={branding?.hasLogo ? "/api/branding/logo" : "/logo.png"} alt={productName} width={40} height={40} className="rounded-xl shadow-lg" />
          <h1 className="text-2xl font-bold text-qreata-dark">{productName}</h1>
        </div>
      </Link>

      <nav className="flex-1 space-y-1 overflow-y-auto pr-1">
        {menuItems.map((item) => (
          <Link key={item.path} href={item.path} onClick={onItemClick}>
            <Button
              variant="ghost"
              className={cn(
                "w-full justify-start gap-3 text-slate-600 hover:text-qreata-dark hover:bg-qreata-primary-50 rounded-xl transition-all",
                isActivePath(item.path) && "bg-gradient-to-r from-rose-50 to-orange-50 text-qreata-dark font-medium border-l-4 border-rose-400"
              )}
            >
              <item.icon className="h-5 w-5" />
              {item.label}
            </Button>
          </Link>
        ))}

        <div className="pt-3 mt-3 border-t border-slate-100">
          <div className="flex items-center justify-between px-3 pb-1">
            <Button
              type="button"
              variant="ghost"
              className="h-8 px-2 gap-2 text-xs uppercase tracking-wide text-slate-400 font-semibold hover:text-slate-600"
              onClick={() => setFoldersOpen((current) => !current)}
            >
              {foldersOpen ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronRight className="h-3.5 w-3.5" />}
              {t("folders")}
            </Button>
            <Button variant="ghost" size="icon" className="h-6 w-6 text-slate-500 hover:text-qreata-dark" onClick={() => openFolderCreator(null)}>
              <FolderPlus className="h-4 w-4" />
            </Button>
          </div>

          {foldersOpen ? (
            <div className="space-y-1">
              <Link href="/my-videos" onClick={onItemClick}>
                <Button
                  variant="ghost"
                  className={cn(
                    "w-full justify-start gap-2 text-slate-600 rounded-lg h-9 px-3",
                    isVideosPage && !selectedFolderId && "bg-slate-100 text-qreata-dark font-medium"
                  )}
                >
                  <Folder className="h-4 w-4" />
                  {t("allVideos")}
                </Button>
              </Link>

              {isCreatingFolder && newFolderParentId === null ? renderCreateInput(0) : null}
              {renderFolderTree(null, 0)}
            </div>
          ) : null}
        </div>
      </nav>

      <div className="space-y-1 pt-4 border-t border-slate-200">
        {bottomMenuItems.map((item) => (
          <Link key={item.path} href={item.path} onClick={onItemClick}>
            <Button variant="ghost" className="w-full justify-start gap-3 text-slate-600 hover:text-qreata-dark hover:bg-qreata-primary-50 rounded-xl transition-all">
              <item.icon className="h-5 w-5" />
              {item.label}
            </Button>
          </Link>
        ))}

        <div className="flex items-center justify-between">
          <Button
            variant="ghost"
            className="flex-1 justify-start gap-3 text-red-500 hover:text-red-600 hover:bg-red-50 rounded-xl transition-all"
            onClick={() => void handleSignOut()}
          >
            <LogOut className="h-5 w-5" />
            {t("signOut")}
          </Button>
          <LocaleSwitcher />
        </div>
      </div>
    </div>
  );

  return (
    <>
      <div className="lg:hidden fixed top-4 left-4 z-50">
        <Sheet open={isOpen} onOpenChange={setIsOpen}>
          <SheetTrigger asChild>
            <Button size="icon" className="rounded-xl bg-white shadow-lg text-qreata-dark hover:bg-white">
              <Menu className="h-5 w-5" />
            </Button>
          </SheetTrigger>
          <SheetContent side="left" className="w-[280px] p-0">
            <SidebarContent onItemClick={() => setIsOpen(false)} />
          </SheetContent>
        </Sheet>
      </div>

      <aside className="hidden lg:block fixed left-0 top-0 h-full w-64 bg-white/80 backdrop-blur-xl border-r border-slate-100 z-40">
        <SidebarContent />
      </aside>

      <AlertDialog open={Boolean(folderToDelete)} onOpenChange={(open) => !open && setFolderToDelete(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{t("deleteFolder")}</AlertDialogTitle>
            <AlertDialogDescription>
              {t("deleteFolderDescription", { name: folderToDelete?.name ?? "" })}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>{tc("cancel")}</AlertDialogCancel>
            <AlertDialogAction
              className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
              onClick={() => {
                if (!folderToDelete) {
                  return;
                }

                setDeletingFolderId(folderToDelete.id);
                deleteFolderMutation.mutate(folderToDelete.id);
                setFolderToDelete(null);
              }}
            >
              {tc("delete")}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </>
  );
}
