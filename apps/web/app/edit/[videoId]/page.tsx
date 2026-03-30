import { EditStateClient } from "@/components/edit-state-client";

export default async function EditVideoPage(props: { params: Promise<{ videoId: string }> }) {
  const { videoId } = await props.params;
  return <EditStateClient videoId={videoId} />;
}
