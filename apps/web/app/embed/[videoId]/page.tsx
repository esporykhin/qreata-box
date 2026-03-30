import { EmbedVideoClient } from "@/components/embed-video-client";

export default async function EmbedVideoPage(props: { params: Promise<{ videoId: string }> }) {
  const { videoId } = await props.params;
  return <EmbedVideoClient videoId={videoId} />;
}
