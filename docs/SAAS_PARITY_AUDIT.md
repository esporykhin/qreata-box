# SaaS Parity Audit

Дата: 2026-03-19

Цель: выровнять `qreata-box` с текущим SaaS `qreata` по дизайну и логике, не переписывая SaaS-репозиторий.

## Статус по страницам

### `/dashboard`
- SaaS source: `/Users/evgeny/Desktop/Проекты разработка/qreata/app/dashboard/page.tsx`
- Box target: `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/dashboard-client.tsx`
- Статус: `partially_aligned`
- Уже совпадает:
  - общий layout через sidebar shell
  - структура `metrics -> chart/top videos -> activity`
  - period selector
- Остаётся:
  - довести визуальные детали до полного совпадения с SaaS token-by-token
  - подтянуть полный набор источников activity/comments parity

### `/my-videos`
- SaaS source: `/Users/evgeny/Desktop/Проекты разработка/qreata/app/my-videos/page.tsx`
- Box target: `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/my-videos-page-client.tsx`
- Статус: `partially_aligned`
- Уже совпадает:
  - карточки
  - hover actions
  - metadata dialog
  - folder/tag editing flow
- Остаётся:
  - выровнять данные и сортировки 1:1
  - перенести недостающие visual micro-details
  - проверить все edge cases пустых/processing/error состояний

### `/share/[videoId]`
- SaaS source:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/app/share/[videoId]/page.tsx`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/app/share/[videoId]/ShareVideoClient.tsx`
- Box target:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/share-video-client.tsx`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/box-video-player.tsx`
- Статус: `partially_aligned`
- Главные расхождения:
  - panel composition и owner analytics существенно выровнены, но остаются micro-detail отличия
  - comments/activity не заглушки, но есть точечные расхождения по визуальным токенам
  - metadata/SEO layer из SaaS не перенесён полностью

### `/edit/[videoId]`
- SaaS source: `/Users/evgeny/Desktop/Проекты разработка/qreata/app/edit/[videoId]/page.tsx`
- Box target: `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/edit-state-client.tsx`
- Статус: `partially_aligned`
- Главные расхождения:
  - базовый shell/states/layout выровнены ближе к SaaS, включая processing/error/no-access состояния
  - timeline/transport/effects в целом функциональны, но остаются token-level и interaction-level расхождения
  - требуется финальный полиш под pixel-parity

### `/auth`
- SaaS source: `/Users/evgeny/Desktop/Проекты разработка/qreata/app/auth/page.tsx`
- Box target: `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/auth-form.tsx`
- Статус: `aligned_with_box_constraints`
- Главные расхождения:
  - экран визуально и по структуре приведён к SaaS (tabs + forgot-password view)
  - в box forgot-password реализован как admin-assisted flow (без SaaS email provider)

### `/scenarios`
- SaaS source: `/Users/evgeny/Desktop/Проекты разработка/qreata/app/scenarios/page.tsx`
- Box target: `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/scenarios-client.tsx`
- Статус: `partially_aligned`
- Главные расхождения:
  - page composition и loading/auth states выровнены под SaaS
  - остались micro-detail расхождения внутри карточек/форм

## Ключевые логические расхождения

### Просмотры
- SaaS reference:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/lib/views/client.ts`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/hooks/use-video-views.ts`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/app/api/views/record/route.ts`
- Box target:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/share-video-client.tsx`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/api/src/runtime.ts`
- Проблема:
  - owner/admin open записывался как anonymous view
- Исправлено:
  - owner/internal session больше не пишет view
  - authenticated non-owner now uses `viewerId`
  - добавлен session-level dedupe
  - запись делается с задержкой, как в SaaS-подходе, а не мгновенно при открытии
  - добавлены box API для `views/stats` и `views/viewers`
  - owner analytics panel теперь получает реальные viewer/stats данные, а не локальные суррогаты

### Транскрипт и главы
- SaaS reference:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/app/api/videos/optimize/route.ts`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/lib/transcription/service.ts`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/lib/chapters/service.ts`
- Box target:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/api/src/runtime.ts`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/edit-state-client.tsx`
- Статус:
  - автоматический post-upload flow уже внедрён
  - editor polling на `processing -> completed` уже внедрён
  - публичный share flow теперь тоже видит transcript/chapters через public endpoints, а не только владелец
- Остаётся:
  - перенести более близкую к SaaS orchestration model и final UI states

### Комментарии
- SaaS reference:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/components/VideoPlayer.tsx`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/app/share/[videoId]/ShareVideoClient.tsx`
- Box target:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/share-video-client.tsx`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/api/src/runtime.ts`
- Исправлено:
  - добавлены persistent `video comments` в box runtime
  - добавлены `GET/POST /api/videos/:id/comments`
  - share page больше не показывает comments-tab как пустую заглушку
- Остаётся:
  - перенести comment affordances внутрь самого player/control layer как в SaaS

### Extension flow
- SaaS/extension references:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-chrome-extension`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/app/api/auth/extension-session/route.ts`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata/app/api/auth/exchange-extension-code/route.ts`
- Box target:
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/extension-box`
  - `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/api/src/server.ts`
- Статус:
  - foundation готов
  - нужен полный visual/function parity pass по extension UI и flows

## Следующий порядок работ

1. Финальный visual polish `share` (token-by-token tabs/panel/activity states).
2. Финальный polish `edit` под максимально близкий SaaS look&feel.
3. Full browser E2E для extension (реальная запись в браузере, не только API smoke).
4. Итоговый регрессионный sweep owner/viewer logic на share/embed/dashboard.

## Найденные явные parity-breakers

### Прямые заглушки и неперенесённые состояния
- `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/share-video-client.tsx`
  - activity tab всё ещё не соответствует SaaS owner analytics panel token-by-token
- `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/edit-state-client.tsx`
  - editor всё ещё завязан на упрощённый JSON/state shell вместо SaaS edit workspace
- `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/scenarios-client.tsx`
  - ещё не все empty/loading/edit states совпадают с SaaS
- `/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/web/components/video-library-client.tsx`
  - старый box-specific library client всё ещё лежит в кодовой базе и не должен быть источником дальнейшей parity-логики

### Архитектурная причина большинства расхождений
- До этого часть box UI строилась как самостоятельный продуктовый слой вокруг box contracts.
- Для parity-цели это неверно.
- Нужный режим работы:
  - direct-port SaaS screens/components
  - адаптация только data layer и auth/storage transport
  - запрет на новые UI composition patterns там, где в SaaS уже есть готовый экран
