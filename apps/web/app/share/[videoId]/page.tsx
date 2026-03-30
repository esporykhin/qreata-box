import { ShareVideoClient } from "@/components/share-video-client";

export default async function ShareVideoPage(props: { params: Promise<{ videoId: string }> }) {
  const { videoId } = await props.params;
  return <ShareVideoClient videoId={videoId} mode="share" />;
}
