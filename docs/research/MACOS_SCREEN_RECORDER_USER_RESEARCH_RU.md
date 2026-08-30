# Исследование рынка приложений для записи экрана на macOS

**Пользовательские жалобы, запрашиваемые функции, сценарии, конкуренты, готовность платить и рекомендации продукту**
Версия: 26 августа 2026 года

> Канонический статус реализации ведётся в
> [roadmap-чеклисте](../MACOS_PRODUCT_ROADMAP_RU.md). Этот документ описывает причины и
> продуктовые гипотезы; roadmap показывает, что фактически сделано в приложении.

---

## 1. Короткий вывод

Рынок macOS-рекордеров не страдает от недостатка приложений. Он страдает от разрыва между тремя классами продуктов:

1. **Быстрые утилиты** вроде QuickTime и CleanShot X запускаются мгновенно, но дают слишком мало контроля после записи.
2. **«Красивые» рекордеры** вроде Screen Studio превращают клики в эффектные зумы и сглаженный курсор, но ограничивают сложный монтаж, работу с несколькими клипами, аудио и повторную запись отдельных фрагментов.
3. **Полноценные редакторы** вроде ScreenFlow, Camtasia и Descript функциональны, но тяжелы, дороги, медленнее осваиваются и нередко вызывают жалобы на стабильность.

Главная возможность для нового macOS-продукта — не «еще один Loom» и не «облегченный Final Cut», а:

> **Нативный Mac-рекордер, которому можно доверить дубль и который превращает сырую запись в готовый понятный ролик без перехода в другой редактор.**

Побеждает не продукт с максимальным числом эффектов, а продукт, который одновременно обеспечивает:

- запись без потери материала;
- раздельные дорожки экрана, камеры, микрофона и системного звука;
- возможность исправить ошибку без полного перезаписывания;
- быстрый монтаж, субтитры, зумы, аннотации и скрытие чувствительных данных;
- предсказуемый экспорт;
- интерфейс, ощущающийся как хорошее нативное macOS-приложение.

### Главные продуктовые ставки

**Ставка №1 — доверие к записи.** Автовосстановление, локальная пофрагментная запись, контроль свободного места, живые индикаторы звука и кадров, предупреждение о проблеме во время записи, а не после нее.

**Ставка №2 — исправление дубля вместо пересъемки.** Pause/resume, restart, дозапись в тот же проект, замена выбранного фрагмента, voice-over после записи, автоматическое выравнивание громкости на стыках.

**Ставка №3 — «готово за минуты».** Автозум как предложение, а не жестко запеченный эффект; умный курсор; удаление тишины и слов-паразитов; субтитры; callout/стрелка/подсветка; пресеты 16:9, 9:16, 1:1 и GIF.

**Ставка №4 — Mac-native скорость.** Меню-бар, глобальные горячие клавиши, быстрый выбор окна/приложения/области, запоминание настроек по сценарию, минимальная нагрузка и отсутствие обязательного аккаунта для локальной записи.

### Чего не стоит делать первым

- Полноценный нелинейный видеоредактор уровня Final Cut.
- Большую библиотеку шаблонов, аватаров и генеративных эффектов до стабилизации записи.
- Обязательную подписку за базовую локальную запись и экспорт.
- «AI ради AI» без измеримой экономии времени.
- Облачную совместную работу как центр продукта: для macOS-приложения сильнее сначала выиграть capture-to-export workflow.

---

## 2. Методика и ограничения

Исследование основано на:

- официальных страницах функций и цен конкурентов;
- официальном публичном feedback hub Screen Studio;
- GitHub issues открытого конкурента Cap;
- агрегированных отзывах G2 по Loom;
- пользовательских обсуждениях Reddit в сообществах macOS, screen recording, Camtasia и Descript;
- официальной документации Apple по Screenshot, QuickTime и ScreenCaptureKit;
- официальной документации OBS.

Сигналы собирались по четырем признакам: повторяемость, серьезность последствий, связь с конкретным сценарием и наличие обходного пути. Публичные отзывы не являются репрезентативным опросом: недовольные пользователи пишут чаще, часть Reddit-тредов содержит саморекламу новых приложений, а функции быстро меняются. Поэтому выводы ниже — **направления для продуктовых гипотез**, а не точные доли рынка.

Готовность платить оценивалась по наблюдаемым ценам успешных продуктов и реакции пользователей на цену. Это надежнее абстрактного вопроса «сколько вы заплатите», но не заменяет ценовой эксперимент.

---

## 3. Для каких задач пользователи нанимают Mac-рекордер

### 3.1. Быстрый баг-репорт или объяснение коллеге

**Ситуация.** Разработчик, дизайнер, QA или менеджер хочет показать проблему быстрее, чем описывать ее текстом.

**Ожидаемый результат.** Нажать горячую клавишу, выбрать окно, проговорить проблему, обрезать начало и конец, скопировать файл или ссылку.

**Что важно.** Скорость старта, запись конкретного окна без посторонних окон и уведомлений, хороший звук, видимый курсор/клики, быстрый trim, небольшой файл.

**Что раздражает.** Лишняя регистрация, долгая обработка, неправильное окно, уведомления в кадре, отсутствие системного звука, невозможность скрыть секреты.

**За что платят.** За экономию нескольких минут много раз в день, стабильность, быстрый drag-and-drop и «оно просто работает». Именно поэтому CleanShot X сохраняет ценность даже рядом с бесплатными средствами macOS.

### 3.2. Продуктовый демо-ролик

**Ситуация.** Founder, product marketer или дизайнер показывает функцию продукта на лендинге, Product Hunt, в релизе или sales-материале.

**Ожидаемый результат.** Визуально дорогой ролик без навыка монтажа: плавный курсор, акцент на кликах, зумы, красивый фон, рамка окна, нужное соотношение сторон.

**Что важно.** Автозум, ручная корректировка каждого зума, сглаживание курсора, motion blur, фон и padding, 4K/60 fps, чистый экспорт.

**Что раздражает.** Слишком агрессивные автоматические зумы, невозможность собрать несколько дублей, отсутствие текста/стрелок/intro/outro, долгий экспорт, подписка при нерегулярном использовании.

**За что платят.** За результат уровня motion designer за 5–15 минут. Screen Studio удерживает пользователей именно качеством автоматических зумов и курсора, даже когда они жалуются на цену.

### 3.3. Обучающее видео, курс или технический туториал

**Ситуация.** Преподаватель, developer advocate, customer education или автор курса записывает последовательное объяснение длиной от нескольких минут до часа.

**Ожидаемый результат.** Ошибки исправляются без полного дубля; можно объединить несколько записей, добавить voice-over, субтитры, музыку, callouts, chapters.

**Что важно.** Pause/resume, дозапись, несколько клипов, раздельные дорожки, waveform, re-record range, captions, шумоподавление, экспорт SRT, пресеты качества.

**Что раздражает.** Потеря длинного дубля, рассинхрон камеры и звука, зависание кадра без предупреждения, плохая транскрипция, необходимость переходить в iMovie/Final Cut/DaVinci для базовой операции.

**За что платят.** За надежность и сокращение времени постпродакшна. Этот сегмент принимает более высокую цену, если инструмент заменяет рекордер плюс простой редактор.

### 3.4. Контент для YouTube и соцсетей

**Ситуация.** Автор превращает запись продукта, кода или презентации в YouTube-видео, Shorts, Reels или GIF.

**Ожидаемый результат.** Один исходник быстро адаптируется в 16:9, 9:16 и 1:1; субтитры читаемы; ключевые моменты не теряются при кропе.

**Что важно.** Canvas presets, авто-перекадрирование, стилизованные субтитры, background music, intro/outro, B-roll/изображения, thumbnail, 4K и 60 fps.

**Что раздражает.** Один клип на проект, невозможность положить звук/изображение отдельным слоем, ограниченные caption styles, низкое качество зума текста, нестабильный экспорт.

**За что платят.** За экономию на внешнем редакторе и регулярный выпуск контента. Наблюдаемый диапазон для creator-продуктов — примерно $9–35 в месяц в зависимости от AI и глубины редактора.

### 3.5. Документация, SOP и служба поддержки

**Ситуация.** Support/operations записывает процедуру, onboarding или ответ клиенту.

**Ожидаемый результат.** Помимо видео получается текстовая инструкция с шагами, скриншотами, заголовком и субтитрами.

**Что важно.** Четкий курсор и клики, автоматические главы, распознавание шагов, экспорт кадров, blur/redact, брендированные пресеты.

**Что раздражает.** Ручное дублирование видео в текст, чувствительные данные в кадре, отсутствие поиска по прошлым записям, неточная транскрипция терминов.

**За что платят.** За сокращение времени создания документации. Это сильная дополнительная ценность, но не должна ухудшать базовую запись.

### 3.6. Запись сложной сцены или стрима

**Ситуация.** Пользователь захватывает несколько источников, камер, приложений или внешнее устройство.

**Ожидаемый результат.** Гибкие сцены, несколько источников, микшер, аппаратное кодирование, постоянный fps.

**Что важно.** Именно здесь силен OBS. Новому продукту невыгодно соревноваться с ним по бесконечной конфигурируемости.

**За что платят.** Скорее за простоту поверх мощности: готовые сцены, автоматический setup и понятный редактор, а не за сам набор источников.

---

## 4. На что жалуются пользователи

<a id="research-reliability"></a>
### 4.1. Потерянная или испорченная запись — критическая проблема №1

Пользователи описывают остановку записи без предупреждения, замерший кадр при продолжающемся звуке, crash, отсутствующий файл и запись без аудио. В Camtasia пользователи сообщали о 20-минутном дубле с замершим экраном и о записях, которые прекращались через несколько минут; в Cap задокументирован баг, при котором после первой записи следующие ролики могли сохраняться без звука, из-за чего пользователю пришлось перезаписывать часы обучающего материала. Descript прямо признает, что любая ошибка рекордера очень быстро разрушает доверие.[S12][S13][S18]

**Вывод.** Reliability — не техническая гигиена, а главная продуктовая функция. Один потерянный длинный дубль способен обнулить ценность всех эффектов и AI.

**Что должно быть в продукте.**

- запись фрагментами по 2–5 секунд в recoverable project package;
- атомарная фиксация манифеста и дорожек;
- восстановление после crash/reboot;
- health monitor кадров, audio buffers и доступного места;
- предупреждение при dropped frames, отключении микрофона или остановке stream;
- возможность открыть уже записанную часть до финализации;
- короткий preflight-тест перед длинным дублем.

<a id="research-audio"></a>
### 4.2. Звук: тихий, «жестяной», пропавший или несинхронный

В feedback hub Screen Studio одна из заметных тем — низкое качество микрофона, слишком тихий системный звук, невозможность независимо править system audio и voice-over, а также разрушительное «улучшение» микрофона. Запрашиваются mute по участкам, импорт отредактированного аудио и lossless export. Аналогичные жалобы встречаются у Cap, Camtasia и Descript.[S6][S7][S13][S18]

**Вывод.** Нужны не только шумоподавление и «Enhance», а прозрачный, проверяемый audio pipeline.

**Что должно быть в продукте.**

- отдельные дорожки mic и system audio;
- meters до и во время записи;
- выбор sample rate и канала без скрытого downsample;
- независимый gain, mute, fade и normalization;
- bypass для любой AI/audio enhancement;
- loudness matching при перезаписи фразы;
- предупреждение о Bluetooth latency и смене устройства;
- экспорт отдельных WAV/AIFF-дорожек.

<a id="research-editor"></a>
### 4.3. Слишком мало возможностей после записи

Loom высоко оценивают за простоту и быстрый sharing, но в агрегате G2 повторяется ограниченность редактора: сложный проект с экраном, слайдами и отдельной озвучкой приходится завершать во внешнем приложении. Пользователи Screen Studio запрашивают background music, импорт аудио, несколько дорожек, voice-over после монтажа, повторную запись камеры, несколько окон и более удобное редактирование captions.[S3][S8][S9][S10][S11]

**Вывод.** Пользователю не нужен Final Cut внутри рекордера. Ему нужен закрытый набор операций, из-за отсутствия которых он сегодня уходит в Final Cut, iMovie или DaVinci.

Минимальный закрытый набор:

- split/trim/ripple delete;
- несколько клипов в одном проекте;
- запись продолжения;
- замена выбранного диапазона;
- отдельная voice-over дорожка;
- текст, стрелка, рамка, spotlight и blur;
- subtitles прямо на timeline;
- intro/outro как простые сцены;
- экспорт raw tracks.

<a id="research-automation"></a>
### 4.4. Автоматизация часто слишком агрессивна

Автозум и сглаженный курсор продают Screen Studio, но пользователи также просили возможность начать без автоматических зумов, потому что для простого туториала они отвлекают. Whisper-подобные модели могут «галлюцинировать» текст на длинных паузах. Text-based editing иногда обрезает часть слова или делает неестественный склейку.[S5][S16][S19]

**Вывод.** AI и automation должны создавать редактируемые предложения, а не необратимо менять исходник.

Принцип: **оригинал неизменен; каждый автоматический эффект видим на timeline, отключаем и настраиваем пакетно или поштучно.**

<a id="research-performance"></a>
### 4.5. Производительность, нагрев и долгий экспорт

Пользователи Camtasia жалуются на лаги timeline, высокую нагрузку, crash и медленную обработку даже на мощных машинах. CleanShot X в отдельных конфигурациях дает лаги, а open-source альтернативы пропускают кадры на Intel Mac. Пользовательские сравнения часто противопоставляют «быстро начать в CleanShot» необходимости ждать post-export в Screen Studio.[S12][S14][S20][S21]

**Вывод.** Нативность должна быть видимой пользователю: мгновенный старт, низкий CPU, background export, честная оценка времени и возможность продолжать работу.

<a id="research-capture-semantics"></a>
### 4.6. Захват окна ведет себя не так, как ожидается

Пользователи ожидают, что режим Window будет захватывать само окно независимо от его положения и не покажет перекрывающее его чужое окно. В Screen Studio это стало отдельным feature request. Также запрашиваются несколько окон рядом — например, браузер плюс терминал — и корректная работа с дочерними окнами/диалогами.[S4][S10][S11]

Apple ScreenCaptureKit позволяет выбирать дисплеи, приложения и окна и обновлять content filter во время активной записи. Значит, техническая база для настоящего app/window capture существует.[S23][S24]

**Вывод.** Следует явно различать:

- Area — пиксели в фиксированной области дисплея;
- Window — конкретное окно, без перекрытий;
- App — все выбранные окна приложения;
- Scene — несколько выбранных окон с компоновкой.

<a id="research-permissions"></a>
### 4.7. Разрешения macOS и неочевидный старт

macOS требует разрешений на Screen Recording, Microphone и Camera. Пользователи сталкиваются с повторными запросами и ситуациями, когда кнопка записи неактивна, но причина неясна. Apple рекомендует системный content picker и явно требует permission prompt.[S22][S23]

**Вывод.** Permission onboarding — часть основного UX, а не справочная статья.

Нужны: пошаговая диагностика, визуальный статус каждой capability, кнопка открытия нужного раздела System Settings, автоматическая повторная проверка и пробная пятисекундная запись.

### 4.8. Цена и усталость от подписок

Цена — повторяющийся мотив в обсуждениях Screen Studio, CleanShot X, Loom и ScreenFlow. Пользователи готовы платить за polish и экономию времени, но сопротивляются подписке за нерегулярно используемую локальную утилиту. Особенно негативно воспринимаются bait-and-switch trial, отсутствие экспорта без оплаты и повышение цены без заметного темпа обновлений.[S15][S20][S21]

**Вывод.** Локальный capture/editor лучше продавать perpetual-лицензией с годом обновлений. Подписка оправдана только переменными расходами или постоянно поставляемой ценностью: облаком, AI credits, командными функциями, stock assets.

<a id="research-privacy"></a>
### 4.9. Нужна защита чувствительных данных

В реальных продуктовых walkthrough встречаются HRIS, payroll, токены, email, личные сообщения и уведомления. Пользователи ценят blur во время записи, поскольку он спасает от пересъемки. Новые Mac-утилиты уже экспериментируют с автоматическим обнаружением email, телефонов, API keys и других чувствительных строк.[S3][S25]

**Вывод.** Privacy — конкретный workflow:

- Do Not Disturb перед стартом;
- исключение выбранных приложений и окон;
- live blur region;
- post-record tracked blur;
- автоматические предложения redaction для email, keys и уведомлений;
- финальный privacy check перед export.

---

<a id="research-feature-demand"></a>
## 5. Какие функции запрашивают и для каких кейсов

| Запрос | Основной кейс | Почему нужен | Приоритет |
|---|---|---|---|
| Pause/resume и продолжение записи в том же проекте | Туториалы, курсы | Не искать и не вырезать длинные паузы | P0 |
| Re-record выбранного диапазона | Демо, обучение | Исправить ошибку без полного дубля | P0 — ключевая |
| Раздельные mic/system/camera/screen tracks | Обучение, YouTube | Независимый монтаж и спасение проблемной дорожки | P0 |
| Recovery после crash | Любая длинная запись | Не потерять работу | P0 |
| Настоящий Window/App capture | Баг-репорты, демо | Не записать уведомления и чужие окна | P0 |
| Live meters и health warnings | Любой кейс | Узнать о проблеме до окончания дубля | P0 |
| Несколько клипов в проекте | Туториалы, демо | Собрать лучший результат из коротких дублей | P1 |
| Voice-over после записи | Туториалы, локализация | Сначала сделать чистое действие, потом объяснить | P1 |
| Импорт музыки и аудио | YouTube, соцсети | Не уходить во внешний редактор | P1 |
| Auto-zoom с ручной правкой | Product demo | Быстро получить профессиональную подачу | P1 |
| Cursor smoothing и click emphasis | Product demo, обучение | Направлять внимание зрителя | P1 |
| Text, arrows, spotlight, blur | Support, обучение | Объяснять и защищать данные | P1 |
| Captions на timeline + SRT | Обучение, соцсети | Доступность и просмотр без звука | P1 |
| Silence/filler removal | Туториалы | Сократить ролик без ручного поиска | P1 |
| Пресеты canvas/region | Social, marketing | Быстро делать 16:9, 9:16, 1:1 | P1 |
| Intro/outro и простые сцены | YouTube, курсы | Законченный ролик без NLE | P2 |
| Несколько окон в scene | Coding, comparisons | Браузер + терминал, before/after | P2 |
| Facecam после монтажа | Обучение, commentary | Синхронизировать объяснение с готовым темпом | P2 |
| Автодокумент из записи | SOP, support | Получить текстовые шаги и кадры | P2 |
| Bug-report mode с метаданными | QA, developers | Передать контекст, а не только пиксели | P2 |

Самый сильный незакрытый запрос — не отдельный эффект, а **repairable recording**: записывать короткими безопасными сегментами, продолжать проект, заменять неудачный диапазон и сводить звук без заметного стыка.

---

## 6. Конкурентная карта

### QuickTime / Screenshot.app

**Позиция.** Бесплатный базовый стандарт macOS.
**Сильные стороны.** Нулевой порог входа, системный интерфейс, экран/окно/область, микрофон, клики, HDR/SDR на новых версиях macOS.[S22]
**Чего не хватает.** Системный звук в понятном пользовательском workflow, камера, раздельные дорожки, зумы, captions, аннотации, нормальный timeline.
**Угроза.** Любой платный продукт обязан быть заметно быстрее или полезнее уже через первую минуту.

### CleanShot X

**Позиция.** Лучшая быстрая Mac-утилита «скриншот + простая запись».
**Сильные стороны.** Скорость, polish, floating thumbnail, аннотации, GIF, cloud sharing; $29 one-time с годом обновлений и optional renewal $19/год.[S1]
**Жалобы/пробелы.** Базовый видеоредактор, возможные лаги/конфликты, отдельные проблемы с permissions; слабее для многоклиповых туториалов и сложного аудио.[S14][S21]
**Урок.** Ежедневная микрофрикция важнее длинного feature list.

### Screen Studio

**Позиция.** Эталон красивого product demo без навыков монтажа.
**Сильные стороны.** Лучшие в категории автоматические зумы, курсор, фон, framing и быстрый polished output. Цена на публичной странице: $29 помесячно или $9/месяц при годовой оплате.[S2]
**Жалобы/пробелы.** Цена; исторически медленный ответ на часть feature requests; запросы на качественное и раздельное аудио, импорт музыки, voice-over после записи, несколько окон, многоклиповость, captions на timeline.[S4][S6–S11]
**Урок.** Один выдающийся автоматизированный результат создает willingness to pay, но пользователи быстро упираются в границы editor model.

### ScreenFlow

**Позиция.** Классический Mac-first recorder + понятный редактор для обучения.
**Сильные стороны.** Запись и редактирование в одном приложении, несколько дорожек, удобнее профессиональных NLE для screencast.
**Цена.** $199 one-time; отдельные пакеты со stock media и support.[S26]
**Жалобы/пробелы.** Ощущение замедлившегося развития, рост цены и отдельная плата за будущие major upgrades.[S15]
**Урок.** Пользователи ценят простой multitrack editor, но ждут видимого темпа развития за premium price.

### Camtasia for Mac

**Позиция.** Корпоративное обучение и продвинутый screencast editor.
**Сильные стороны.** Multitrack, cursor effects, text-based editing, captions, quizzes/SCORM, AI-аудио. Essentials стоит $179.88/год; более дорогие планы добавляют voice generation, avatars и assets.[S27]
**Жалобы/пробелы.** Crash, медленный timeline/export, высокая нагрузка, проблемы 60 fps, рассинхрон и плохая транскрипция; сложность и цена.[S12][S14]
**Урок.** Feature breadth не компенсирует недоверие к capture engine.

### OBS Studio

**Позиция.** Бесплатный open-source стандарт для сложных сцен и стриминга.
**Сильные стороны.** Несколько источников, сцены, микшер, плагины, desktop audio на macOS 13+ через ScreenCaptureKit.[S28][S29]
**Жалобы/пробелы.** Перегруженный setup, «лишний клик» почти в каждом действии, нет простого post-record editor и мгновенного polished output.
**Урок.** Не пытаться обогнать OBS в настройках; превзойти его в defaults, onboarding и time-to-finished-video.

### Cap

**Позиция.** Быстро развивающийся open-source конкурент Loom/Screen Studio.
**Сильные стороны.** Instant и Studio modes, local editing, 4K/60, auto-zoom, отдельные screen/camera tracks, $29/год за Desktop License и $12/месяц Pro.[S17]
**Жалобы/пробелы.** Молодой продукт: баги записи/звука, recovery и export pipeline; открытый issue tracker показывает типичные проблемы зрелости.[S18]
**Урок.** Комбинация instant + studio становится новой нормой. Дифференциация должна идти через надежность и repair workflow.

### Tella

**Позиция.** Creator-first рекордер, редактор и публикация.
**Сильные стороны.** Клиповые проекты, transcript editing, auto layouts/zoom, subtitles, music, analytics, AI documents, native macOS recorder. Цена $13/месяц Pro и $19/месяц Premium.[S30]
**Жалобы/пробелы.** Более облачный и creator-oriented workflow; подписка; избыток функций для человека, которому нужен локальный быстрый файл.
**Урок.** Рынок уже считает captions, transcript editing и несколько клипов частью modern creator workflow.

### Descript

**Позиция.** AI/text-based editor, в котором screen recording — один из input modes.
**Сильные стороны.** Транскрипция, text editing, captions, filler removal, Studio Sound; $16–24/месяц Hobbyist и $24–35/месяц Creator в зависимости от биллинга.[S31]
**Жалобы/пробелы.** Нестабильный recorder, camera disconnect, sluggish UI, неестественные текстовые склейки и необходимость записывать в другом приложении, затем импортировать.[S13][S19]
**Урок.** Text-based editing ценно, но capture должен быть отдельным безусловно надежным фундаментом.

### Loom desktop app

**Позиция.** Быстрое async video сообщение и sharing.
**Сильные стороны.** Ссылка, комментарии, реакции, viewer insights, transcript, AI summaries/chapters. Business стоит $18/user/month, Business + AI — $24/user/month.[S3][S32]
**Жалобы/пробелы.** Recording issues, slow loading, ограниченный редактор, free limit 5 минут/25 видео, растущая цена; локальному Mac-пользователю продукт может казаться дорогим, если sharing не нужен.[S3]
**Урок.** Платят не за пиксели записи, а за скорость коммуникации. Для локального macOS-продукта аналогичная ценность — скорость от идеи до готового файла.

---

## 7. Где остается свободное место на рынке

### 7.1. «Screen Studio polish + ScreenFlow control + CleanShot speed»

Ни один заметный продукт не соединяет полностью:

- мгновенный Mac-native старт;
- безусловно надежную локальную запись;
- лучшие автоматические zoom/cursor эффекты;
- repairable multi-clip workflow;
- раздельное профессиональное аудио;
- достаточный, но не перегруженный editor;
- perpetual pricing для локального core.

Это и есть наиболее привлекательная позиция.

<a id="research-editable-model"></a>
### 7.2. Запись как редактируемая модель, а не готовый плоский видеофайл

Нужно сохранять не только видео, но и события:

- координаты и тип клика;
- положение курсора;
- активное окно и его геометрию;
- app/window identity;
- отдельные audio/video tracks;
- паузы, смены фокуса и markers пользователя.

Тогда зумы, курсор, blur, reframing и даже изменение canvas можно пересчитать после записи без ухудшения качества.

<a id="research-replace-take"></a>
### 7.3. «Исправить дубль» как hero feature

Пользователь выделяет неудачный диапазон, нажимает **Replace take**, приложение ставит короткий preroll, записывает только этот фрагмент и автоматически:

- вставляет новую screen track;
- сохраняет или заменяет voice-over по выбору;
- выравнивает loudness на стыках;
- сглаживает курсор и переход;
- сохраняет старую версию для undo.

Это экономит больше времени, чем очередной набор фонов, и напрямую отвечает самой болезненной причине пересъемки.

### 7.4. Privacy cleanup как часть экспорта

Перед export приложение показывает «проверку безопасности»: возможные email, API keys, уведомления, лица, номера карт и выбранные приложения. Пользователь одним кликом применяет tracked blur. Для developer/support аудитории это сильнее декоративного AI.

### 7.5. Режимы вместо сложного универсального setup

Предложить 4 понятных режима с запоминаемыми настройками:

1. **Quick Explain** — окно + mic, быстрый trim, copy/share.
2. **Product Demo** — screen events, auto-zoom, cursor smoothing, 16:9.
3. **Tutorial** — screen + camera + separate tracks, pause, multi-clip, captions.
4. **Bug Report** — app/window capture, keystrokes, markers, optional technical context.

---

## 8. Рекомендованный продукт

### Позиционирование

**Для кого.** Mac-пользователи, которые регулярно записывают продуктовые демо, туториалы и объяснения, но не хотят изучать профессиональный видеоредактор.

**Обещание.**

> Запишите один раз. Исправьте только ошибку. Получите готовый ролик за минуты.

**Главный контраст.** Быстрее и проще ScreenFlow/Camtasia; надежнее и глубже молодых Screen Studio-клонов; заметно мощнее CleanShot/QuickTime; менее перегружено, чем OBS/Descript.

<a id="research-product-principles"></a>
### Продуктовые принципы

1. **Never lose a take.** Сохранение начинается до нажатия Stop.
2. **Everything remains editable.** Эффекты, курсор и crop не запекаются до export.
3. **Automation proposes, user decides.** Любую автоматику можно просмотреть и отменить.
4. **No external editor for common jobs.** Закрыть 90% screencast edits, не строя NLE.
5. **Native defaults beat settings.** Хороший результат без предварительной настройки.
6. **Local-first core.** Аккаунт не нужен для записи, монтажа и экспорта.
7. **Explain problems while they are fixable.** Предупреждать во время записи.

---

## 9. Приоритизированный roadmap

<a id="research-roadmap-p0"></a>
### P0 — фундамент доверия

**Capture engine**

- ScreenCaptureKit, hardware encoding через VideoToolbox.
- Display, Window, App и Area capture с четкой семантикой.
- 1080p/4K, 30/60 fps, constant-timeline output.
- Отдельные screen, camera, mic и system audio tracks.
- Cursor/click event stream независимо от видео.
- Chunked local recording и crash recovery.
- Pause/resume, restart и add next clip.

**Preflight и контроль**

- Permission center для Screen/Mic/Camera.
- Выбор и тест источников.
- Audio meters и monitor.
- Проверка свободного места и оценки размера.
- Health indicator: fps, dropped frames, active audio tracks.
- Do Not Disturb prompt и исключение приложений.

**Минимальный editor**

- Trim, split, delete, undo/redo.
- Несколько клипов в одном проекте.
- Независимые gain/mute для mic/system.
- MP4/MOV export, H.264/HEVC, quality presets.
- Background export с progress/ETA.

**Критерии готовности P0**

- После принудительного завершения приложения восстанавливается запись до последнего chunk.
- Отключение mic/system stream видно пользователю максимум за 2 секунды.
- Часовая 4K-запись проходит на поддерживаемых Apple Silicon Mac без audio drift.
- Window capture не показывает перекрывающие окна.
- Все дорожки можно экспортировать отдельно.

<a id="research-roadmap-p1"></a>
### P1 — «готовый ролик за минуты»

- Auto-zoom по кликам с editable segments.
- Ручной zoom/pan и smart framing.
- Cursor smoothing, hide idle cursor, click emphasis.
- Фоны, padding, radius, shadow, device/window frames.
- Text, arrow, box, spotlight, blur/pixelate.
- Voice-over track после записи.
- Auto captions с редактированием на timeline и SRT export.
- Silence/filler suggestions с preview.
- Noise reduction, normalization и loudness target.
- Canvas presets 16:9, 9:16, 1:1, custom.
- GIF export и social quality presets.
- Replace take для выбранного диапазона.

**Критерии готовности P1**

- Типовой 3-минутный demo можно довести до export без другого приложения.
- Пользователь может отключить все автоматические эффекты одним действием.
- Replace take не создает заметный скачок громкости или cursor position.
- Caption timing правится непосредственно на timeline.

<a id="research-roadmap-p2"></a>
### P2 — дифференциация и расширение сценариев

- Несколько окон как scene и переключение focus layout.
- Intro/outro scenes, изображения, музыка и простые transitions.
- Facecam recording после screen edit.
- Automatic privacy scan и tracked redaction.
- Auto reframe для вертикального видео.
- Step-by-step document с кадрами из записи.
- Bug-report package: системная информация, markers и optional browser context.
- Project templates для Demo/Tutorial/Support/Bug Report.
- Batch export разных aspect ratios.

### Не включать до подтверждения спроса

- livestreaming;
- сложный color grading;
- marketplace плагинов;
- AI avatars;
- stock library;
- многопользовательский cloud editor;
- мобильные приложения.

---

## 10. За что готовы платить и как упаковать цену

### Наблюдаемые ценовые уровни

| Уровень | Примеры | Наблюдаемая цена | Что покупают на самом деле |
|---|---|---:|---|
| Бесплатный baseline | QuickTime, OBS | $0 | Базовую запись или максимальную настройку своими силами |
| Mac utility | CleanShot X, Cap Desktop | около $29 one-time/год | Скорость, polish, локальный workflow, отсутствие лишних шагов |
| Polished creator recorder | Screen Studio, Tella | около $9–29/месяц | Автоматический красивый результат, captions, clips, sharing |
| AI editor | Descript | около $16–35/месяц | Транскрипцию, text editing, AI cleanup и контентные инструменты |
| Профессиональный screencast editor | ScreenFlow, Camtasia | $179–199 и выше | Надежный многодорожечный production workflow, обучение, enterprise use |

### Что повышает willingness to pay

- доказуемая экономия времени на каждом ролике;
- отсутствие пересъемки из-за ошибки;
- качество auto-zoom/cursor, которое заметно зрителю;
- один продукт вместо recorder + iMovie/Final Cut/Descript;
- раздельное профессиональное аудио;
- 4K/60 и предсказуемый экспорт;
- отсутствие watermark;
- perpetual access к локальной функциональности.

### Что снижает willingness to pay

- нерегулярное использование;
- обязательный аккаунт;
- подписка только ради локального export;
- неясный trial или невозможность проверить качество экспорта;
- нестабильность;
- AI-кредиты, сгорающие без использования;
- платные обновления без заметного прогресса.

### Рекомендуемая ценовая гипотеза

**Не считать ее финальным прайсом без теста.**

- **Free trial:** все функции 7 дней или 5 экспортов, без ограничения качества preview; watermark допустим только в trial export.
- **Standard — $59 one-time:** local capture, multi-track, trim/split, 4K, cursor/clicks, basic annotations, perpetual use текущей версии, 1 год обновлений.
- **Creator — $99 one-time:** auto-zoom, captions, voice-over, replace take, advanced audio, social presets, 1 год обновлений.
- **Renewal updates — $29–39/год, опционально:** пользователь сохраняет последнюю доступную версию навсегда.
- **AI usage:** локальные модели там, где качество приемлемо; для дорогих моделей — BYOK или прозрачные credit packs, а не обязательная подписка.
- **Team packs:** скидка на 5/10/25 Mac-лицензий, централизованный license management как платная надстройка, но не как условие работы приложения.

Почему не подписка для core: публичные обсуждения Mac-утилит показывают устойчивое предпочтение one-time purchase, особенно при эпизодическом использовании. Почему не $29: продукт с полноценным repairable multitrack editor создает больше ценности, чем простая capture utility. Почему не сразу $199: на старте отсутствует доверие и глубина ScreenFlow/Camtasia.

---

## 11. Проверка гипотез до большой разработки

### 11.1. Интервью

Провести 15–20 интервью по трем равным группам:

- product/founder/marketing demo creators;
- educators/developer advocates/course creators;
- support/QA/design/engineering для быстрых объяснений.

Просить показать последний реальный проект и весь workflow, включая внешние приложения. Не спрашивать только желаемые функции.

### 11.2. Прототипные тесты

Проверить четыре концепта:

1. Replace take на выбранном диапазоне.
2. Timeline с отдельными mic/system/camera tracks, но без сложности NLE.
3. Auto-zoom как редактируемые suggestions.
4. Preflight/health monitor и recovery после имитации crash.

### 11.3. Ценовой тест

Landing page с тремя вариантами:

- $49 one-time Core;
- $79 one-time Complete;
- $8/month с постоянными обновлениями и AI.

Измерять не только клики, а готовность оставить карту/депозит или купить early access. Отдельно показать annual update model.

<a id="research-product-metrics"></a>
### 11.4. Метрики продукта

- Record start success rate.
- Доля сессий с active mic/system audio именно по выбору пользователя.
- Recovered sessions после interruption.
- Доля записей, экспортированных без внешнего editor round-trip.
- Median time stop-to-export.
- Доля проектов с re-record range вместо полного restart.
- Export failure rate.
- Повторная запись в течение 7 дней.

Главная north-star metric для раннего продукта: **доля начатых записей, которые успешно дошли до готового экспорта без полного пересъемки и внешнего редактора.**

---

## 12. Финальная рекомендация

Строить продукт вокруг **надежной, исправляемой записи**, а не вокруг каталога эффектов.

Порядок выигрыша:

1. Пользователь всегда получает запись и понимает, что все дорожки работают.
2. Ошибку можно исправить локально, не переснимая весь ролик.
3. Базовый монтаж закрывается в приложении.
4. Автоматические зумы, курсор, captions и privacy cleanup сокращают время до готового результата.
5. Цена ощущается как покупка хорошего Mac-инструмента, а не аренда кнопки Record.

Если выполнить только один необычный элемент, им должен стать **Replace Take** с автоматическим сохранением синхронизации и громкости. Если выполнить только один невидимый элемент, им должна стать **невозможность потерять дубль**. Вместе они дают более сильное и защищаемое обещание, чем «делаем красивые зумы».

---

## Источники

**[S1]** CleanShot X — Pricing. https://cleanshot.com/pricing
**[S2]** Screen Studio — product and pricing page. https://screen.studio/
**[S3]** Loom Reviews, G2: aggregate themes, ratings and selected reviews. https://www.g2.com/products/atlassian-loom/reviews
**[S4]** Screen Studio Feedback Hub — Support recording multiple windows. https://hub.screen.studio/p/support-recording-multiple-windows-on-same-screen
**[S5]** Screen Studio Feedback Hub — Start recording without animations/zooms. https://hub.screen.studio/p/start-recording-without-animations-zooms
**[S6]** Screen Studio Feedback Hub — Audio Improvement Request. https://hub.screen.studio/p/audio-improvement-request
**[S7]** Screen Studio Feedback Hub — Audio Improvements Requests. https://hub.screen.studio/p/audio-improvements-requests
**[S8]** Screen Studio Feedback Hub — Voiceover support. https://hub.screen.studio/p/voiceover-support
**[S9]** Screen Studio Feedback Hub — Add audio tracks/music. https://hub.screen.studio/p/add-audio-tracksmusic-to-the-video-editor
**[S10]** Screen Studio Feedback Hub — Add facecam after editing. https://hub.screen.studio/p/add-recording-of-facecam-after-editing-screen-recording
**[S11]** Screen Studio Feedback Hub — Window movement and overlapping windows. https://hub.screen.studio/p/follow-window-movement-and-ignore-other-windows
**[S12]** Reddit / CamtasiaStudio — Camtasia is getting worse and worse. https://www.reddit.com/r/CamtasiaStudio/comments/1bnz93i/
**[S13]** Reddit / Descript — Descript Recorder is unstable. https://www.reddit.com/r/Descript/comments/1ryt2dr/descript_recorder_is_horrible_is_it_me_or_everyone/
**[S14]** Reddit / CamtasiaStudio — performance and recording freezes. https://www.reddit.com/r/CamtasiaStudio/comments/1fsoy9p/anyone_else_find_camtasia_unreasonably_slow/
**[S15]** Reddit / macapps — ScreenFlow price and update cadence. https://www.reddit.com/r/macapps/comments/1s84870/screenflow_feels_dead_no_updates_no_new_features/
**[S16]** Reddit / macapps — open-source Screen Studio alternative and missing annotation workflow. https://www.reddit.com/r/macapps/comments/1vqyywe/os_capptivo_opensource_alternative_to_screen/
**[S17]** Cap — product features and pricing. https://cap.so/
**[S18]** Cap GitHub issue #1817 — missing audio after subsequent recordings. https://github.com/CapSoftware/cap/issues/1817
**[S19]** Reddit / Descript — why a user cancelled Pro. https://www.reddit.com/r/Descript/comments/17z5bkh/an_honest_review_of_descript_and_why_i_cancelled/
**[S20]** Reddit / macapps — what users seek in a Mac screen recorder. https://www.reddit.com/r/macapps/comments/1rhrcg8/screen_recording_apps_what_are_you_actually_using/
**[S21]** Reddit / macapps — Screen Studio vs CleanShot workflow. https://www.reddit.com/r/macapps/comments/1m53p8p/is_screenstudio_still_the_best_screen_capture_app/
**[S22]** Apple Support — How to record the screen on Mac. https://support.apple.com/en-us/102618
**[S23]** Apple Developer — ScreenCaptureKit. https://developer.apple.com/documentation/ScreenCaptureKit
**[S24]** Apple Developer — Capturing screen content in macOS. https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos
**[S25]** Reddit / MacOSApps — recording, auto-redact and editing feature set. https://www.reddit.com/r/MacOSApps/comments/1t1pg8c/free_cleanshot_alternative_with_all_the_main/
**[S26]** Telestream — ScreenFlow store and pricing. https://www.telestream.net/screenflow/store.asp
**[S27]** TechSmith — Camtasia pricing. https://www.techsmith.com/store/camtasia
**[S28]** OBS — macOS Screen Capture Source. https://obsproject.com/kb/macos-screen-capture-source
**[S29]** OBS — Quick Start Guide. https://obsproject.com/kb/quick-start-guide
**[S30]** Tella — pricing and feature comparison. https://www.tella.com/pricing
**[S31]** Descript — pricing and feature comparison. https://www.descript.com/pricing
**[S32]** Loom — pricing and plan comparison. https://www.loom.com/pricing
