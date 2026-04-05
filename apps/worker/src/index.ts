import { resolveBoxEnvironment } from "@qreata-box/config";

const environment = resolveBoxEnvironment();
const endpoint = new URL("/api/system/background/run", environment.apiUrl).toString();
let running = false;

async function runCycle() {
  if (running) {
    return;
  }

  running = true;
  try {
    const response = await fetch(endpoint, {
      method: "POST",
      headers: {
        "x-qreata-worker-token": environment.workerToken
      }
    });

    if (!response.ok) {
      const details = await response.text().catch(() => "");
      console.error(JSON.stringify({ service: "qreata-box-worker", ok: false, status: response.status, details }, null, 2));
      return;
    }

    const result = await response.json().catch(() => ({}));
    const processedTotal =
      Number(result?.processedRenderJobs ?? 0) +
      Number(result?.processedTranscriptJobs ?? 0) +
      Number(result?.processedChapterJobs ?? 0);

    if (processedTotal > 0) {
      console.log(JSON.stringify({ service: "qreata-box-worker", ok: true, processed: result }, null, 2));
    }
  } catch (error) {
    const message = error instanceof Error ? error.message : "Unknown worker error";
    console.error(JSON.stringify({ service: "qreata-box-worker", ok: false, message }, null, 2));
  } finally {
    running = false;
  }
}

console.log(
  JSON.stringify(
    {
      service: "qreata-box-worker",
      endpoint,
      pollMs: environment.backgroundPollMs
    },
    null,
    2
  )
);

void runCycle();
setInterval(() => {
  void runCycle();
}, Math.max(500, environment.backgroundPollMs));
