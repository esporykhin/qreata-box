import { copyFileSync, existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";

const rootDir = dirname(dirname(fileURLToPath(import.meta.url)));
const envExamplePath = resolve(rootDir, "deploy/docker/.env.example");
const envPath = resolve(rootDir, "deploy/docker/.env");

if (existsSync(envPath)) {
  console.log(`Using existing env file: ${envPath}`);
  process.exit(0);
}

copyFileSync(envExamplePath, envPath);
console.log(`Created env file: ${envPath}`);
console.log("If you want AI generation, set QREATA_BOX_LLM_API_KEY there.");
