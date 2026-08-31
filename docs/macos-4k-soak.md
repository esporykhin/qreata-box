# 4K длительный тест записи

`apps/macos/QreataKit/scripts/run-4k-soak.sh` — внешний acceptance-harness для
реального `qreata-smoke`. Он не создаёт второй capture-сеанс: один процесс пишет
экран, камеру и микрофон в 4K, а harness раз в 10 секунд снимает RSS процесса,
свободное место и доступные thermal limits macOS. В отчёт также попадают лог
рекордера (dropped frames, stall, restart, recovery и ошибки), итоговый проект и
результат `qreata-smoke validate`.

## Подготовка

- macOS 14+, Apple Silicon, доступ Screen Recording/Camera/Microphone для
  `qreata-smoke` (первый запуск выдаст системные запросы);
- подключённое питание и минимум 100 GB свободного места для часового 4K-профиля;
- закрыть другие тяжёлые приложения и не переводить Mac в сон;
- собрать CLI из корня репозитория:

```sh
swift build --package-path apps/macos/QreataKit --product qreata-smoke
```

## Запуск

Короткий smoke для проверки разрешений и отчёта:

```sh
apps/macos/QreataKit/scripts/run-4k-soak.sh 60
```

Канонический acceptance-run (1 час):

```sh
apps/macos/QreataKit/scripts/run-4k-soak.sh 3600 "$PWD/soak-reports/$(date +%Y%m%d-%H%M%S)-4k"
```

`QREATA_SOAK_INTERVAL=5` уменьшает интервал семплирования. `QREATA_SMOKE_BIN`
позволяет указать бинарник из другого build-каталога. По завершении harness
печатает `report.md`; каталог содержит также `recorder.log`, runtime-срез
`~/Library/Logs/Qreata/qreata.log`, `health.tsv`, отдельные `validate.log` и
`sync-check.log`, и сохранённый `.qreataproj`. Скрипт можно запускать из любого
каталога: путь к package и бинарнику вычисляется относительно самого скрипта.
Harness по умолчанию требует минимум 10 GiB свободного места;
`QREATA_SOAK_MIN_FREE_BYTES` позволяет снизить порог только для короткой диагностики.

## Критерии приёмки

Тест считается пройденным, если процесс завершился с кодом 0, длительность не
меньше запрошенной, проект прошёл `validate` и chunk-aware `sync-check` (нет
нечитаемых/коротких chunks и разрывов больше 250 ms), а в `recorder.log`
и runtime-срезе нет необъяснённых stall/restart/error событий. Числа RSS, disk и dropped samples фиксируются как
наблюдения и сравниваются между машинами; harness не подменяет ручную проверку
воспроизводимости проигрывания и drift аудио/видео.
