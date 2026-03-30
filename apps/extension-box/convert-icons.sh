#!/bin/bash

# Скрипт для конвертации SVG иконок в PNG
# Требует установленного ImageMagick: brew install imagemagick

echo "🔄 Конвертация SVG иконок в PNG..."

cd "$(dirname "$0")/assets"

# Проверяем наличие ImageMagick
if ! command -v convert &> /dev/null; then
    echo "❌ ImageMagick не установлен!"
    echo "Установите его командой: brew install imagemagick"
    echo ""
    echo "Или используйте онлайн конвертер:"
    echo "https://cloudconvert.com/svg-to-png"
    exit 1
fi

# Конвертируем каждую иконку
echo "Конвертация icon-16.svg → icon-16.png"
convert icon-16.svg -resize 16x16 icon-16.png

echo "Конвертация icon-32.svg → icon-32.png"
convert icon-32.svg -resize 32x32 icon-32.png

echo "Конвертация icon-48.svg → icon-48.png"
convert icon-48.svg -resize 48x48 icon-48.png

echo "Конвертация icon-128.svg → icon-128.png"
convert icon-128.svg -resize 128x128 icon-128.png

echo ""
echo "✅ Конвертация завершена!"
echo ""
echo "Созданные файлы:"
ls -lh icon-*.png

echo ""
echo "Следующие шаги:"
echo "1. Замените эти PNG файлы на логотип Qreata"
echo "2. Запустите: npm run build"
echo "3. Перезагрузите расширение в Chrome"
