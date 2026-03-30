export interface DashboardActivityItem {
  id: string;
  type: "view" | "upload" | "comment";
  videoTitle: string;
  videoId: string;
  timestamp: string;
}

export interface DashboardViewsByDay {
  date: string;
  views: number;
}

export interface DashboardTopVideo {
  id: string;
  title: string;
  views: number;
  comments: number;
  thumbnailUrl: string | null;
}

export interface DashboardStats {
  totalVideos: number;
  totalViews: number;
  uniqueViewers: number;
  totalComments: number;
  totalStorageBytes: number;
  recentActivity: DashboardActivityItem[];
  viewsByDay: DashboardViewsByDay[];
  topVideos: DashboardTopVideo[];
  period: number;
}
