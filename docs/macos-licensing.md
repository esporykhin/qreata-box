# Лицензирование Qreata для macOS

Платные лицензии продаёт и хранит Lemon Squeezy. После покупки Lemon Squeezy создаёт
уникальный ключ, отправляет его в receipt email и показывает в My Orders. Приложение
активирует этот ключ через `https://qreata.cc/api/licenses/activate`.

## Продовая схема

```text
Lemon Squeezy checkout
  → license key в receipt / My Orders
  → Qreata.app отправляет key + device ID в qreata.cc
  → qreata.cc активирует instance через Lemon Squeezy License API
  → qreata.cc проверяет store и variant
  → qreata.cc возвращает подписанную Qreata license + device receipt
  → приложение проверяет подписи локально и продолжает работать офлайн
```

В Lemon Squeezy настроены два one-time variants без срока истечения:

- Personal — $79, до 3 активных Mac;
- Team — $199, до 50 активных Mac.

Повторная активация того же устройства использует сохранённый Lemon Squeezy instance и не
занимает новый слот. Деактивация в приложении вызывает
`https://qreata.cc/api/licenses/deactivate` и освобождает слот у провайдера.

## Формат внутренней лицензии

Lemon Squeezy key не является офлайн-доказательством сам по себе. Gateway преобразует
успешную онлайн-активацию в две подписанные Ed25519 строки:

```text
base64url(JSON payload) + "." + base64url(signature)
```

License payload содержит `product: qreata-macos`, email покупателя, plan и device limit.
Activation receipt содержит fingerprint внутренней лицензии и hash локального device ID.
Обе подписи приложение проверяет публичным ключом из
`Sources/Licensing/ProductionPublicKey.swift`.

## Секреты production

В Railway web service нужны:

```text
LEMONSQUEEZY_API_KEY
LEMONSQUEEZY_STORE_ID
LEMONSQUEEZY_PERSONAL_VARIANT_ID
LEMONSQUEEZY_TEAM_VARIANT_ID
LICENSE_SIGNING_PRIVATE_KEY
DATABASE_URL
NEXT_PUBLIC_COMMERCE_ENABLED=true
```

API key и signing private key нельзя хранить в Git, логах, клиентском приложении или
публичных переменных `NEXT_PUBLIC_*`. В репозитории находится только публичный Ed25519 key.

## Internal и тестовые лицензии

`/admin` на qreata.cc по-прежнему может выпускать собственные подписанные ключи для владельца,
бета-тестеров и партнёров. Они хранятся в PostgreSQL и используют локальную таблицу
`device_activations`; Lemon Squeezy в этом потоке не участвует.

CLI также остаётся доступным для аварийной ручной выдачи:

```bash
cd apps/macos/QreataKit
swift run qreata-license issue --email client@example.com --private-key-file ~/Qreata-keys/qreata-private.key
```

## Отзыв и восстановление

Платный ключ отключается или перевыпускается в Lemon Squeezy Store → Licenses. Internal key
отзывается в `/admin`. При компрометации Ed25519 private key нужно заменить ключ на Railway,
обновить `ProductionLicense.publicKeyBase64` и выпустить новую версию приложения; старые
внутренние лицензии и receipts после этого перестанут проходить проверку.
