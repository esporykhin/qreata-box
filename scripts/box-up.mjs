import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import { spawnSync } from "node:child_process";

const rootDir = dirname(dirname(fileURLToPath(import.meta.url)));
const envPath = resolve(rootDir, "deploy/docker/.env");
const envExamplePath = resolve(rootDir, "deploy/docker/.env.example");
const composePath = resolve(rootDir, "deploy/docker/docker-compose.yml");

if (!existsSync(envPath)) {
  const init = spawnSync("node", [resolve(rootDir, "scripts/box-env-init.mjs")], {
    cwd: rootDir,
    stdio: "inherit",
  });

  if (init.status !== 0) {
    process.exit(init.status ?? 1);
  }
}

const result = spawnSync(
  "docker",
  ["compose", "--env-file", existsSync(envPath) ? envPath : envExamplePath, "-f", composePath, "up", "-d", "--build"],
  {
    cwd: rootDir,
    stdio: "inherit",
  },
);

process.exit(result.status ?? 1);
