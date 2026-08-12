# QreataKit

macOS-приложение Qreata (запись экрана + редактор + расшифровка речи). Swift Package
с исполняемым `QreataApp` (собирается в `Qreata.app` через `scripts/make-app.sh`) и
CLI `qreata-smoke` для сквозных проверок без GUI.

## Одноразовая настройка: модель распознавания речи (офлайн)

Расшифровка (`Sources/Transcription/WhisperKitEngineLive.swift`) работает полностью
на устройстве через WhisperKit (CoreML). Чтобы `Qreata.app`, которое уходит пользователям
в виде DMG, никогда не обращалось в сеть за моделью или токенизатором (важно — многие
пользователи в России, где huggingface.co часто недоступен), модель и токенизатор
вшиваются прямо в бандл приложения на этапе сборки:

```sh
./scripts/fetch-model.sh        # один раз: наполняет gitignored Vendor/Models/
./scripts/make-app.sh release   # копирует Vendor/Models/ в Qreata.app/Contents/Resources/Models
```

`fetch-model.sh` сначала пробует взять уже скачанную модель из локального кэша
WhisperKit (`~/Library/Application Support/Qreata/Models`, появляется после первого
запуска приложения/`qreata-smoke transcribe` с доступом в сеть); если кэша нет —
клонирует нужные файлы напрямую с HuggingFace (`argmaxinc/whisperkit-coreml` +
`openai/whisper-base`, требует `git-lfs`).

`Vendor/Models/` не коммитится в git (147MB бинарников) — см. `.gitignore`. Это
разовый шаг на машине, которая собирает дистрибутивный билд; `Qreata.app` в результате
самодостаточен и работает без сети при первом же запуске.

Если `Vendor/Models/` отсутствует на момент `make-app.sh`, приложение всё равно
соберётся, но `WhisperKitEngineLive` откатится на старое поведение — скачает модель
через встроенный HubApi-загрузчик WhisperKit при первой транскрипции (нужна сеть).
Это тот же откат, что автоматически включается для `swift run`/`qreata-smoke` в режиме
разработки — см. `ModelLocationResolver` в `Sources/Transcription/ModelLocation.swift`.

## Сборка и проверки

```sh
swift build
swift test
./scripts/check-coverage.sh
./scripts/make-app.sh [debug|release]
```
