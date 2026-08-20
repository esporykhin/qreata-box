# Google Drive для Qreata (macOS)

Экспортированное видео можно загрузить прямо на Google Диск из окна экспорта — без
стороннего SDK, только прямые вызовы Google OAuth 2.0 (PKCE, loopback-редирект) и Drive
API v3 (`drive.file` scope, resumable upload). Функция работает только после того, как
в приложение подставлен OAuth Client ID (см. ниже) — до этого кнопка «Загрузить на
Google Диск» ведёт в настройки с подсказкой «Укажите Client ID».

## 1. Проект в Google Cloud Console

1. https://console.cloud.google.com/ → выбрать/создать проект (например, `qreata-macos`).
2. **APIs & Services → Library** → найти **Google Drive API** → **Enable**.

## 2. OAuth consent screen

**APIs & Services → OAuth consent screen**:

- **User Type**: `External` (обычный Google-аккаунт пользователя Qreata, не Workspace).
- **App name**: `Qreata`, добавить логотип/support email по вкусу.
- **Scopes**: добавить `https://www.googleapis.com/auth/drive.file` — доступ только к
  файлам, созданным самим приложением (не ко всему Диску пользователя). Более широкий
  scope не нужен и не запрашивается кодом.
- **Test users** (пока приложение не прошло верификацию Google — см. ниже): добавить
  сюда email каждого пользователя, который должен иметь возможность подключить Диск.

### Тестовый режим и лимит 100 пользователей

Пока consent screen не опубликован (**Publishing status: Testing**), подключаться могут
**только** аккаунты из списка **Test users** — максимум 100. Это нормальный режим для
раннего доступа/беты: никакой доп. настройки не нужно, просто добавляй email каждого
нового тестировщика в список.

Токен, выданный в тестовом режиме, живёт 7 дней и требует повторного `connect()` —
GoogleDriveController это переживает штатно (`.connected` просто станет
`.disconnected`, пользователь подключается заново).

### Публикация (снятие лимита в 100 пользователей)

Когда нужно открыть доступ всем пользователям без ручного добавления в Test users:

1. **OAuth consent screen → Publishing status → Publish App**.
2. С scope `drive.file` (не sensitive/restricted) Google обычно не требует полной
   верификации с ревью — но потребует базовую проверку домена/бренда. Следуй подсказкам
   в консоли; если Google запросит верификацию — будет отдельная форма с описанием, зачем
   приложению нужен доступ к Диску.
3. После публикации токены не ограничены 7 днями и подключаться может любой пользователь
   Google, без добавления в список.

## 3. OAuth Client ID (Desktop app)

**APIs & Services → Credentials → Create Credentials → OAuth client ID**:

- **Application type**: `Desktop app`.
- **Name**: `Qreata macOS` (произвольно).
- Создать → скопировать **Client ID** (вида
  `1234567890-abc...xyz.apps.googleusercontent.com`). **Client Secret** не нужен — поток
  использует PKCE, а не client secret (native/desktop-приложение не может безопасно
  хранить secret).

Redirect URI настраивать не нужно: приложение поднимает одноразовый HTTP-listener на
`http://127.0.0.1:<случайный порт>` (`LoopbackServer`) и передаёт этот URI в каждом
запросе на авторизацию — Google Desktop-app клиенты разрешают произвольный `127.0.0.1`
редирект без явной регистрации.

## 4. Куда вставить Client ID

Два варианта, оба поддерживаются одним и тем же `clientIDProvider` в `AppDelegate`
(`Sources/QreataApp/Views/Launcher/AppDelegate.swift`) — настройка пользователя всегда
имеет приоритет над зашитым в бандл значением:

### Вариант А — Настройки → Аккаунты (рекомендуется для тестирования)

Qreata → **Настройки… (⌘,) → Аккаунты** → вставить Client ID в поле «Client ID» →
нажать «Подключить Google Диск». Значение хранится в `UserDefaults`
(`settings.googleClientID`, класс `AppSettings`), только на этом Маке.

### Вариант Б — зашить в сборку (для дистрибутива)

`scripts/make-app.sh` кладёт в `Info.plist` ключ `QreataGoogleClientID` с пустой строкой
по умолчанию. Перед сборкой релиза — заполнить его настоящим Client ID:

```xml
<key>QreataGoogleClientID</key>
<string>1234567890-abc...xyz.apps.googleusercontent.com</string>
```

(правь `scripts/make-app.sh` или подставляй значение отдельным шагом сборки — секрет
здесь не хранится, Client ID для Desktop-приложений не является секретным значением).

Если оба источника пусты — состояние подключения `.missingClientID`: вкладка
«Аккаунты» и окно экспорта показывают «Укажите Client ID в настройках» вместо кнопки
подключения/загрузки.

## 5. Где хранятся токены

После успешного `connect()` access/refresh-токены и email сохраняются одной JSON-записью
в Связке ключей (`kSecClassGenericPassword`, service `ru.qreata.google-drive`) —
см. `Sources/QreataApp/GoogleDrive/KeychainTokenStore.swift`. «Отключить» в Настройках
удаляет запись и сбрасывает состояние в «Не подключено».

## 6. Проверка на реальном аккаунте

1. Добавить свой Google-аккаунт в **Test users** (шаг 2).
2. Вставить Client ID (шаг 4, вариант А — быстрее для локальной проверки).
3. Настройки → Аккаунты → «Подключить Google Диск» → в браузере разрешить доступ →
   вкладка должна показать «Подключено как you@gmail.com».
4. Экспортировать любую запись → на экране «Готово!» нажать «Загрузить на Google Диск» →
   дождаться прогресс-бара → «Ссылка скопирована» → «Открыть» должен открыть файл на
   Диске в браузере.
