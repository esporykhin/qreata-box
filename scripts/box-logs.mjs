import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import { spawnSync } from "node:child_process";

const rootDir = dirname(dirname(fileURLToPath(import.meta.url)));
const envPath = resolve(rootDir, "deploy/docker/.env");
const envExamplePath = resolve(rootDir, "deploy/docker/.env.example");
const composePath = resolve(rootDir, "deploy/docker/docker-compose.yml");

const result = spawnSync(
  "docker",
  ["compose", "--env-file", existsSync(envPath) ? envPath : envExamplePath, "-f", composePath, "logs", "-f", "--tail", "200"],
  {
    cwd: rootDir,
    stdio: "inherit",
  },
);

process.exit(result.status ?? 1);
