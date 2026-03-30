import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');
const distDir = path.join(rootDir, 'dist');

for (const entry of ['popup', 'offscreen', 'assets', 'styles', 'permissions', 'recorder', 'capture', 'camera', 'camera-studio', 'content', 'auth']) {
  copyRecursive(path.join(rootDir, entry), path.join(distDir, entry));
}

const manifestTemplatePath = path.join(rootDir, 'manifest.template.json');
const manifestOutputPath = path.join(distDir, 'manifest.json');
const manifest = JSON.parse(fs.readFileSync(manifestTemplatePath, 'utf8'));
manifest.name = process.env.QREATA_BOX_EXTENSION_PRODUCT_NAME?.trim() || manifest.name;
fs.writeFileSync(manifestOutputPath, `${JSON.stringify(manifest, null, 2)}\n`, 'utf8');

console.log(JSON.stringify({ ok: true, distDir, manifestOutputPath }, null, 2));

function copyRecursive(sourcePath, targetPath) {
  const stats = fs.statSync(sourcePath);

  if (stats.isDirectory()) {
    fs.mkdirSync(targetPath, { recursive: true });
    for (const entry of fs.readdirSync(sourcePath)) {
      copyRecursive(path.join(sourcePath, entry), path.join(targetPath, entry));
    }
    return;
  }

  fs.mkdirSync(path.dirname(targetPath), { recursive: true });
  fs.copyFileSync(sourcePath, targetPath);
}
