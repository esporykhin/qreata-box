export interface RouteParityItem {
  sourcePath: string;
  targetPath: string;
  owner: "web" | "api" | "worker";
  status: "planned" | "in_progress" | "done";
}

export const routeParityMatrix: RouteParityItem[] = [
  { sourcePath: "/", targetPath: "/", owner: "web", status: "in_progress" },
  { sourcePath: "/auth", targetPath: "/auth", owner: "web", status: "in_progress" },
  { sourcePath: "/dashboard", targetPath: "/dashboard", owner: "web", status: "planned" },
  { sourcePath: "/my-videos", targetPath: "/my-videos", owner: "web", status: "in_progress" },
  { sourcePath: "/edit/[videoId]", targetPath: "/edit/[videoId]", owner: "web", status: "planned" },
  { sourcePath: "/share/[videoId]", targetPath: "/share/[videoId]", owner: "web", status: "planned" },
  { sourcePath: "/embed/[videoId]", targetPath: "/embed/[videoId]", owner: "web", status: "planned" },
  { sourcePath: "/scenarios", targetPath: "/scenarios", owner: "web", status: "planned" },
  { sourcePath: "/account", targetPath: "/account", owner: "web", status: "planned" }
];

export const apiManifest = {
  auth: [
    "/api/auth/register",
    "/api/auth/login",
    "/api/auth/forgot-password",
    "/api/auth/session",
    "/api/auth/logout"
  ],
  extension: [
    "/api/extension/auth/session",
    "/api/extension/auth/exchange",
    "/api/extension/config",
    "/api/extension/limits",
    "/api/extension/uploads/init",
    "/api/extension/uploads/:uploadId/part",
    "/api/extension/uploads/:uploadId/complete",
    "/api/extension/videos",
    "/api/extension/videos/:id"
  ],
  media: [
    "/api/videos",
    "/api/videos/:id",
    "/api/videos/:id/edit-state",
    "/api/videos/:id/transcript",
    "/api/videos/:id/chapters",
    "/api/videos/:id/ensure-compatible",
    "/api/videos/render",
    "/api/videos/render/:jobId"
  ],
  ai: [
    "/api/ai/scenarios",
    "/api/ai/scenarios/:id",
    "/api/ai/documents",
    "/api/ai/documents/:id",
    "/api/ai/generate"
  ]
} as const;

export const workerQueues = [
  "video.optimize",
  "video.ensure-compatible",
  "video.render",
  "video.transcribe",
  "video.generate-chapters",
  "ai.generate-document"
] as const;
