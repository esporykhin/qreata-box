# Qreata Box Extension

Приватное Chrome-расширение для записи, загрузки и открытия видео внутри `qreata-box`.

## Что делает

- записывает экран, вкладку или окно
- поддерживает камеру и микрофон
- загружает записи в box backend
- открывает веб-продукт с автоматическим session handoff

## Основные команды

Сборка:

```bash
npm run build
```

Режим наблюдения:

```bash
npm run watch
```

Упаковать ZIP:

```bash
npm run package
```

## Конфигурация сборки

Сборка использует:

- `QREATA_BOX_EXTENSION_PRODUCT_NAME`
- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`

Используйте только origin-значения.

Пример для single-domain deployment:

```bash
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Company" \
QREATA_BOX_EXTENSION_APP_URL="https://box.company.com" \
QREATA_BOX_EXTENSION_API_URL="https://box.company.com" \
npm run package
```

## Документация

- запуск веб-продукта: [WEB_APP_SETUP.md](../../docs/WEB_APP_SETUP.md)
- настройка расширения: [EXTENSION_SETUP.md](../../docs/EXTENSION_SETUP.md)
- доступ для сотрудников: [EMPLOYEE_ACCESS.md](../../docs/EMPLOYEE_ACCESS.md)
- иконки: [ICONS-GUIDE.md](ICONS-GUIDE.md)
