# Релизный пакет 14.11.2026 — отчёт по 6 блокам

Ветка: `claude/front-redesign`. Проверка: `flutter analyze` — 0 замечаний,
`flutter test --concurrency=1` — **158/158 passed**.

## Итоговый APK

| Параметр | Значение |
|---|---|
| Путь | `avatar-front/build/app/outputs/flutter-apk/app-release.apk` |
| Размер | 66 073 978 байт (63,0 МБ) |
| SHA-256 | `32C036D69A0DF042D6D6D12470C2DD707DCF9B67C4B7107CBDB0C35AEEC262A7` |
| Package / label | `ru.avatar.avatar_app` / «Аватар» |
| Версия | `1.0.0` (`versionCode 1`) |
| min / target SDK | 24 / 36 |
| Launch activity | `ru.avatar.avatar_app.MainActivity` |
| Подпись | **Android Debug** (`CN=Android Debug`) — см. блокеры |
| Permissions | `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION` |
| Legal-ассеты в APK | `assets/legal/privacy.html`, `terms.html`, `cookies.html` — присутствуют |

Сборка:

```powershell
cd avatar-front
flutter build apk --release `
  --dart-define=SUPABASE_URL=https://qkcxfnfyjdesmaotsmya.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=<publishable-key>
```

## Блок 1. Юридика (152-ФЗ / 436-ФЗ)

- Экран входа: обязательный чекбокс согласия (`login_consent`); без него кнопка
  отправки кода заблокирована, есть валидационный fallback.
- Документы открываются **внутри приложения** из `assets/legal/*.html`
  (копии страниц team-site): политика, пользовательское соглашение, cookie.
  Это убирает зависимость от ещё не задеплоенного лендинга.
- `team-site`: в футер добавлены ссылки на все три документа; добавлена
  cookie-плашка (localStorage `cookie_accepted`), создана `cookies.html`.
- В профиле: возрастная маркировка **12+**, повторный доступ к документам,
  удаление аккаунта с подтверждением.
- Контраст: `muted` → `#4E5D72`, `faint` → `#5F6F86` (WCAG AA).

## Блок 2. Продуктовые функции

- Отмена заказа заказчиком: шторка причин (`cancel_order_sheet.dart`),
  кнопка на карточках в статусах «новая»/«одобрена», причина уходит в
  `cancelOrder(reason)`.
- SOS на активном заказе: диалог с контактом поддержки из `app_settings`,
  переход в чат.
- Звонок клиенту с активного заказа: маскированный номер, `tel:` через
  `url_launcher`, обработка ошибок запуска.
- Диспетчер: схематичная карта грузчиков (`dispatcher_map_screen.dart`) на
  данных `watchPorterLocations`, кнопка карты в карточке заказа.
- Бейджи «Срочно»/«Замена» уже были реализованы — не дублировались.

## Блок 3. Профиль, поддержка, debug-панель

- Вкладка «Профиль» всегда доступна в `HomeShell` (`shell_profile`).
- Профиль: имя, маскированный телефон, роли, статистика грузчика, документы,
  контакт поддержки из `app_settings.support_contact`, версия, 12+,
  удаление аккаунта.
- Debug-панель: открывается **5 тапами по версии** (в live — только admin,
  в mock доступна для тестов); умеет выдать admin, запустить обработку
  дедлайнов через `admin_process_order_deadlines`, показать `audit_log`.
  Прямой `process_order_deadlines` закрыт от `anon/authenticated`, чтобы любой
  пользователь не мог дёргать служебную функцию.
- Новые методы репозитория: `deleteMyAccount`, `appSettings`, `makeAdmin`,
  `processOrderDeadlines`, `recentAuditLog` (+ `AuditEntry`), реализации
  в Supabase и mock.

## Блок 4. Релизная техника

- Sentry: `sentry_flutter ^10.4.0`; инициализация только при заданном
  `--dart-define=SENTRY_DSN`. Без DSN приложение работает как обычно.
- `url_launcher ^6.3.3` для `tel:`.
- Манифест: добавлены coarse/fine location (нужны карте диспетчера).
- Release-сборка: `isMinifyEnabled = false`, `isShrinkResources = false` —
  защита от повторного вырезания `MainActivity` (первопричина прошлого краша
  была в несовпадении namespace/applicationId; она уже исправлена).
- **FCM не подключён**: в проекте нет `google-services.json`/Firebase-проекта.
  Добавлять Firebase-зависимости без конфига нельзя — сборка сломается.
  Функция остаётся заблокированной до получения конфига.

## Блок 5. Доступность

- `semanticLabel` для изображений в чате.
- Повышена непрозрачность белого текста (alpha 0.92) на тёмных поверхностях
  входа, кабинета, активного заказа, рефералов, сплэша и чата.
- У карточек выбора роли добавлены `focusColor`/`canRequestFocus`.
- Контрастные токены темы применены к второстепенному тексту.

## Блок 6. Сборка и проверка

- `flutter analyze` — без замечаний.
- `flutter test --concurrency=1` — 158 тестов, все зелёные (включая сценарии
  входа с обязательным согласием).
- APK собран, package/activity/версия/подпись/разрешения/ассеты проверены
  через `aapt`/`apksigner`.

## Что нужно сделать перед установкой/стором

1. **Применить миграцию** `avatar-backend/supabase/migrations/20261114120000_release_legal_admin.sql`
   (создаёт `app_settings`, `delete_my_account`, `make_admin`,
   `admin_process_order_deadlines`; закрывает прямой вызов
   `process_order_deadlines`). Без неё поддержка покажет пустой контакт,
   удаление аккаунта и кнопка дедлайнов вернут ошибку.
2. **Первого админа назначить SQL-ом** (service_role/SQL Editor): `make_admin`
   намеренно требует, чтобы вызывающий уже был admin. Остальные админы — уже
   из debug-панели.
3. Заменить плейсхолдер `support@avatar-team.ru` в `app_settings` на реальный.
4. Для store-сборки: предоставить рабочий `android/key.properties` и keystore —
   текущий APK подписан debug-ключом. Перед установкой store-версии старую
   debug-подпись придётся удалить (обновление поверх не встанет).
5. Для push: передать `google-services.json` (Android) и Firebase-проект.
6. Для мониторинга: передать `SENTRY_DSN` и собирать с
   `--dart-define=SENTRY_DSN=...`.
7. Юридический блокер: прод живёт в Supabase Cloud (ЕС), а тексты политики
   всё ещё обещают хранение в РФ. Перед подачей в Play/RuStore нужно либо
   привести тексты в соответствие с фактом, либо поднять контур в РФ.
