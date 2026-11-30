# Релиз Android (RuStore и Google Play)

Подписанные APK и AAB собирает GitHub: **Actions → «Android release (stores)» →
Run workflow**. Ничего ставить себе не нужно, кроме одного шага — ключа подписи.

## 1. Ключ подписи — один раз, на своём компьютере

⚠️ **Без этого ключа приложение нельзя будет обновить.** Создайте его один раз,
сохраните файл и пароль в двух надёжных местах (менеджер паролей + флешка у
владельца). Никому не пересылайте в мессенджерах.

Нужна Java (есть в Android Studio; иначе — Temurin JDK 17).

**Windows (PowerShell):**

```powershell
keytool -genkeypair -v -keystore avatar-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias avatar
```

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("avatar-release.jks")) | Set-Clipboard
```

**macOS / Linux:**

```bash
keytool -genkeypair -v -keystore avatar-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias avatar
```

```bash
base64 -i avatar-release.jks | pbcopy
```

`keytool` спросит пароль (придумайте длинный) и имя/организацию (можно «ИП Грищук
А.С.», город Томск). Вторая команда кладёт ключ в буфер обмена текстом — для GitHub.

## 2. Секреты в GitHub — один раз

GitHub → репозиторий → **Settings → Secrets and variables → Actions → New
repository secret**:

| Секрет | Значение |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | вставить из буфера (шаг 1) |
| `ANDROID_KEYSTORE_PASSWORD` | пароль ключа |
| `ANDROID_KEY_ALIAS` | `avatar` |
| `ANDROID_KEY_PASSWORD` | тот же пароль (keytool по умолчанию делает их одинаковыми) |
| `SUPABASE_URL` | `https://api.avagruz.ru` — печатает `deploy/yandex-vps/setup.sh` в конце |
| `SUPABASE_ANON_KEY` | публичный ключ — тоже печатает `setup.sh` |
| `SENTRY_DSN` | необязательно (отчёты о сбоях) |

Сборка **откажется** собирать релиз с адресом `*.supabase.co`: данные должны быть в
России. Для внутреннего теста на старом сервере есть флажок `allow_foreign_server`.

## 3. Сборка

**Actions → Android release (stores) → Run workflow → Run.** Через ~15 минут на
странице запуска в **Artifacts** — архив `avatar-release-<номер>`:

- `avatar-1.0.0-<номер>.apk` — для **RuStore** и установки «из файла»;
- `avatar-1.0.0-<номер>.aab` — для **Google Play**;
- `SHA256SUMS.txt` — контрольные суммы.

Номер сборки (versionCode) растёт сам с каждым запуском — магазины требуют, чтобы он
увеличивался. Версию для людей (`1.0.0`) меняем в `avatar-front/pubspec.yaml`.

## 4. Перед загрузкой в магазин

- Сервер поднят (`deploy/yandex-vps`), вход по SMS работает с телефона.
- Проверить на телефоне: вход, создание заказа, отклик, чат с фото, заявка в
  грузчики, выход, удаление аккаунта.
- Google Play: включить **Play App Signing** (Google хранит копию ключа — это
  страховка от потери).
- В карточке магазина: ссылка на Политику (`legal-site/privacy.html`, выложенная
  на avagruz.ru), тестовый вход для проверяющих (`TEST_LOGIN_PHONES` /
  `TEST_LOGIN_CODE` на сервере).
