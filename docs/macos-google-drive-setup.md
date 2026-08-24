# Google Drive для Qreata (macOS)

Экспортированное видео можно загрузить прямо на Google Диск из окна экспорта — без
стороннего SDK, только прямые вызовы Google OAuth 2.0 (PKCE, loopback-редирект) и Drive
API v3 (`drive.file` scope, resumable upload). Google Drive — приложенческая интеграция
Qreata: OAuth-клиент один на все установки, создаётся один раз нами (см. ниже) и
запекается в сборку при билде. Пользователь ничего не настраивает — никаких полей Client
ID/Secret в UI нет. Пока сборка собрана без Client ID, экран «Аккаунты» просто пишет
«Интеграция с Google Диском появится в ближайшем обновлении.».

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
  `1234567890-abc...xyz.apps.googleusercontent.com`) **и Client Secret**.

### Client Secret — нужен, несмотря на PKCE

Поток использует PKCE (native/desktop-приложение не может безопасно хранить secret), но
Google's token endpoint всё равно **требует** параметр `client_secret` при обмене
authorization code (и при refresh) для клиентов типа `Desktop app` — даже когда запрос
уже содержит `code_verifier`. Без него `POST /token` вернёт `invalid_client`. Важно:
Google не считает это значение секретным для installed-приложений (в отличие от web-
клиентов) — но обязателен как параметр запроса, поэтому Qreata его отправляет, если он
задан (см. `OAuthConfig.clientSecret` в `Sources/CloudUpload/OAuthFlow.swift`).

Скопировать Client Secret там же, на экране создания OAuth client ID (или **Credentials
→ [твой Desktop-клиент] → Client secret** позже).

Redirect URI настраивать не нужно: приложение поднимает одноразовый HTTP-listener на
`http://127.0.0.1:<случайный порт>` (`LoopbackServer`) и передаёт этот URI в каждом
запросе на авторизацию — Google Desktop-app клиенты разрешают произвольный `127.0.0.1`
редирект без явной регистрации.

## 4. Куда вставить Client ID и Client Secret

Оба значения читаются **только** из `Info.plist` (ключи `QreataGoogleClientID` /
`QreataGoogleClientSecret`) той же парой провайдеров в `AppDelegate`
(`Sources/QreataApp/Views/Launcher/AppDelegate.swift`, `clientIDProvider` +
`clientSecretProvider`) — никакого пользовательского оверрайда в UI нет. Client Secret
необязателен: если он не задан, `OAuthFlow` просто не включает `client_secret` в запрос (и
обмен кода/refresh с реальным Google Desktop-клиентом упадёт с `invalid_client` — см.
выше).

### Как задать значения — переменные окружения для `make-app.sh`

`scripts/make-app.sh` кладёт в `Info.plist` значения переменных окружения
`QREATA_GOOGLE_CLIENT_ID` и `QREATA_GOOGLE_CLIENT_SECRET` (пустая строка, если переменная
не задана — фича при этом просто отключена, экран «Аккаунты» показывает «Интеграция с
Google Диском появится в ближайшем обновлении.»):

```bash
QREATA_GOOGLE_CLIENT_ID="1234567890-abc...xyz.apps.googleusercontent.com" \
QREATA_GOOGLE_CLIENT_SECRET="GOCSPX-..." \
  ./scripts/make-app.sh release
```

Значения задаются один раз для дистрибутивной сборки (CI-секреты/переменные окружения на
машине сборки) — конечный пользователь их никогда не вводит и не видит.

Если Client ID пуст — состояние подключения `.missingClientID`: экран «Аккаунты» и окно
экспорта показывают сообщение «Интеграция с Google Диском появится в ближайшем
обновлении.» вместо кнопки подключения/загрузки. Client Secret такой проверки не имеет —
его отсутствие проявится позже, конкретной ошибкой `invalid_client` от Google при первом
обмене кода.

## 5. Где хранятся токены

После успешного `connect()` access/refresh-токены и email сохраняются одной JSON-записью
в Связке ключей (`kSecClassGenericPassword`, service `ru.qreata.google-drive`) —
см. `Sources/QreataApp/GoogleDrive/KeychainTokenStore.swift`. «Отключить» в Настройках
удаляет запись и сбрасывает состояние в «Не подключено».

## 6. Проверка на реальном аккаунте

1. Добавить свой Google-аккаунт в **Test users** (шаг 2).
2. Собрать приложение с `QREATA_GOOGLE_CLIENT_ID`/`QREATA_GOOGLE_CLIENT_SECRET` (шаг 4).
3. Аккаунты → «Подключить Google Диск» → в браузере разрешить доступ →
   вкладка должна показать «Подключено как you@gmail.com».
4. Экспортировать любую запись → на экране «Готово!» нажать «Загрузить на Google Диск» →
   дождаться прогресс-бара → «Ссылка скопирована» → «Открыть» должен открыть файл на
   Диске в браузере.
