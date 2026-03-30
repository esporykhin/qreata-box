// Скрипт для генерации иконок
// Запустите: node scripts/generate-icons.js

import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const sizes = [16, 32, 48, 128];

// Простая SVG иконка (красный круг для записи)
const createSvg = (size, isRecording = false) => {
  const color = isRecording ? '#ef4444' : '#6366f1';
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 ${size} ${size}">
  <circle cx="${size/2}" cy="${size/2}" r="${size/2 - 2}" fill="${color}"/>
  <circle cx="${size/2}" cy="${size/2}" r="${size/4}" fill="white"/>
</svg>`;
};

const assetsDir = path.join(__dirname, '..', 'assets');

// Создаём директорию если не существует
if (!fs.existsSync(assetsDir)) {
  fs.mkdirSync(assetsDir, { recursive: true });
}

sizes.forEach(size => {
  // Обычная иконка
  fs.writeFileSync(
    path.join(assetsDir, `icon-${size}.svg`),
    createSvg(size, false)
  );
  
  // Иконка записи
  fs.writeFileSync(
    path.join(assetsDir, `icon-recording-${size}.svg`),
    createSvg(size, true)
  );
});

console.log('Icons generated successfully!');
console.log('Note: For production, convert SVG to PNG using a tool like sharp or imagemagick');
