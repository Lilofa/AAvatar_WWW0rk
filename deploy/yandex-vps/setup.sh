#!/usr/bin/env bash
# Сервер «Аватара» на своём VPS (Yandex Cloud, Ubuntu 22.04/24.04) одной командой:
# Supabase (база, вход, файлы, edge-функции) в Docker + HTTPS + наши миграции и функции.
#
# Запуск на сервере под root (или через sudo):
#   curl -fsSL https://raw.githubusercontent.com/Lilofa/AAvatar_WWW0rk/main/deploy/yandex-vps/setup.sh -o setup.sh
#   sudo DOMAIN=api.avagruz.ru bash setup.sh
#
# Повторный запуск безопасен: секреты не пересоздаются, применяются только новые
# миграции, обновляется код функций. Подробности — deploy/yandex-vps/README.md.
set -euo pipefail

DOMAIN="${DOMAIN:-}"
REPO_URL="${REPO_URL:-https://github.com/Lilofa/AAvatar_WWW0rk.git}"
BRANCH="${BRANCH:-main}"
BASE="${BASE:-/opt/avatar}"
STACK="$BASE/stack"     # docker-compose Supabase + наш .env (секреты)
APP="$BASE/app"         # код репозитория (миграции, функции)

say()  { printf '\n\033[1;34m▶ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m⚠ %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Запустите от root: sudo DOMAIN=... bash setup.sh"
[[ -n "$DOMAIN" ]] || die "Укажите домен: sudo DOMAIN=api.avagruz.ru bash setup.sh"
[[ "$DOMAIN" =~ ^[a-z0-9.-]+$ ]] || die "Странный домен: $DOMAIN"

mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
(( mem_mb >= 3500 )) || warn "Памяти ${mem_mb} МБ — Supabase нужно минимум 4 ГБ. Увеличьте VPS в Yandex Cloud."

# ── 1. Пакеты, Docker, файрвол ───────────────────────────────────────────────
say "Пакеты и Docker"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq ca-certificates curl git openssl ufw postgresql-client >/dev/null
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sh
fi
docker compose version >/dev/null || die "Нет docker compose"

say "Файрвол: наружу только SSH и HTTPS"
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw allow 443/udp >/dev/null
ufw --force enable >/dev/null

# ── 2. Код «Аватара» и официальный Supabase docker ───────────────────────────
say "Код приложения ($BRANCH)"
mkdir -p "$BASE"
if [[ -d "$APP/.git" ]]; then
  git -C "$APP" fetch -q --depth 1 origin "$BRANCH"
  git -C "$APP" reset -q --hard FETCH_HEAD
else
  git clone -q --depth 1 -b "$BRANCH" "$REPO_URL" "$APP"
fi

if [[ ! -f "$STACK/.env" ]]; then
  say "Supabase self-hosting (официальный docker-compose)"
  tmp=$(mktemp -d)
  git clone -q --depth 1 --filter=blob:none --sparse https://github.com/supabase/supabase "$tmp/supabase"
  git -C "$tmp/supabase" sparse-checkout set docker
  mkdir -p "$STACK"
  cp -r "$tmp/supabase/docker/." "$STACK/"
  rm -rf "$tmp"
  cp "$STACK/.env.example" "$STACK/.env"
  chmod 600 "$STACK/.env"
  # Пароли и ключи — новые, случайные (не из примера!).
  (cd "$STACK" && sh utils/generate-keys.sh --update-env >/dev/null)
fi

set_env() {  # set_env KEY VALUE — заменить или дописать строку в .env
  local k="$1" v="$2" f="$STACK/.env"
  if grep -q "^${k}=" "$f"; then
    local esc; esc=$(printf '%s' "$v" | sed -e 's/[\/&|]/\\&/g')
    sed -i "s|^${k}=.*|${k}=${esc}|" "$f"
  else
    printf '%s=%s\n' "$k" "$v" >> "$f"
  fi
}
get_env() { grep -m1 "^$1=" "$STACK/.env" | cut -d= -f2- || true; }

say "Настройки: домен, вход только через приложение"
set_env PROXY_DOMAIN "$DOMAIN"
set_env SUPABASE_PUBLIC_URL "https://$DOMAIN"
set_env API_EXTERNAL_URL "https://$DOMAIN/auth/v1"
set_env SITE_URL "https://$DOMAIN"
set_env DISABLE_SIGNUP true            # пользователей создаёт только verify-sms
set_env ENABLE_EMAIL_SIGNUP true       # провайдер нужен для входа по token_hash
set_env ENABLE_EMAIL_AUTOCONFIRM false
set_env ENABLE_PHONE_SIGNUP false
set_env ENABLE_ANONYMOUS_USERS false
set_env DASHBOARD_USERNAME avatar-admin
set_env POOLER_TENANT_ID avatar
set_env COMPOSE_FILE "docker-compose.yml:docker-compose.caddy.yml:docker-compose.avatar.yml"

[[ -n "$(get_env SMS_CODE_PEPPER)" ]] || set_env SMS_CODE_PEPPER "$(openssl rand -hex 32)"
[[ -n "$(get_env SMS_DAILY_LIMIT)" ]] || set_env SMS_DAILY_LIMIT 500
[[ -n "${TEST_LOGIN_PHONES:-}" ]] && set_env TEST_LOGIN_PHONES "$TEST_LOGIN_PHONES"
[[ -n "${TEST_LOGIN_CODE:-}" ]] && set_env TEST_LOGIN_CODE "$TEST_LOGIN_CODE"

if [[ -n "${SMSRU_API_KEY:-}" ]]; then
  set_env SMSRU_API_KEY "$SMSRU_API_KEY"
elif [[ -z "$(get_env SMSRU_API_KEY)" && -t 0 ]]; then
  printf 'Ключ API из личного кабинета SMS.ru (ввод скрыт; Enter — пропустить): '
  read -rs key; echo
  [[ -n "$key" ]] && set_env SMSRU_API_KEY "$key"
fi
[[ -n "$(get_env SMSRU_API_KEY)" ]] || warn "Ключа SMS.ru нет — коды входа не будут приходить. Повторите запуск с ключом."
chmod 600 "$STACK/.env"

say "Надстройка «Аватара», HTTPS и edge-функции"
cp "$APP/deploy/yandex-vps/docker-compose.avatar.yml" "$STACK/"
mkdir -p "$STACK/avatar-proxy"
cp "$APP/deploy/yandex-vps/Caddyfile" "$STACK/avatar-proxy/Caddyfile"
for fn in _shared send-sms verify-sms search-address delete-account; do
  rm -rf "$STACK/volumes/functions/$fn"
  cp -r "$APP/avatar-backend/supabase/functions/$fn" "$STACK/volumes/functions/$fn"
done

# ── 3. Запуск ────────────────────────────────────────────────────────────────
say "Запуск Supabase (первый раз — несколько минут)"
cd "$STACK"
docker compose pull -q
docker compose up -d --remove-orphans

wait_healthy() {
  local name="$1" i
  for i in $(seq 1 90); do
    [[ "$(docker inspect -f '{{.State.Health.Status}}' "$name" 2>/dev/null)" == healthy ]] && return 0
    sleep 5
  done
  die "$name не поднялся. Логи: cd $STACK && docker compose logs $name"
}
wait_healthy supabase-db
wait_healthy supabase-storage
wait_healthy supabase-auth

# ── 4. Миграции «Аватара» (каждая — один раз, в транзакции) ─────────────────
say "Миграции базы"
psql_db() { docker exec -i supabase-db psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q "$@"; }
psql_db -c "CREATE SCHEMA IF NOT EXISTS avatar_meta;
            CREATE TABLE IF NOT EXISTS avatar_meta.applied_migrations (
              name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now());"
applied=0
for f in "$APP"/avatar-backend/supabase/migrations/*.sql; do
  name=$(basename "$f")
  done_already=$(psql_db -tA -c "SELECT 1 FROM avatar_meta.applied_migrations WHERE name = '$name'")
  [[ "$done_already" == 1 ]] && continue
  echo "  → $name"
  { cat "$f"; echo; echo "INSERT INTO avatar_meta.applied_migrations(name) VALUES ('$name');"; } \
    | psql_db --single-transaction -f - \
    || die "Миграция $name не применилась — база осталась как до неё."
  applied=$((applied + 1))
done
echo "  применено новых: $applied"

docker compose up -d --force-recreate functions >/dev/null

# ── 5. Ежедневный бэкап (в России, на этом же сервере; копию — в Object Storage) ─
say "Ежедневный бэкап базы"
install -d -m 700 /var/backups/avatar
cat > /etc/cron.daily/avatar-backup <<'CRON'
#!/bin/sh
set -e
f=/var/backups/avatar/avatar-$(date +%F).dump
docker exec supabase-db pg_dump -U postgres -Fc postgres > "$f"
chmod 600 "$f"
find /var/backups/avatar -name 'avatar-*.dump' -mtime +14 -delete
CRON
chmod 700 /etc/cron.daily/avatar-backup

# ── 6. Проверка ──────────────────────────────────────────────────────────────
say "Проверка (выпуск HTTPS-сертификата может занять до минуты)"
anon=$(get_env ANON_KEY)
ok=0
for i in $(seq 1 12); do
  code=$(curl -s -o /dev/null -w '%{http_code}' "https://$DOMAIN/rest/v1/" -H "apikey: $anon" || true)
  [[ "$code" =~ ^(200|401|404)$ ]] && { ok=1; break; }
  sleep 10
done
if (( ok )); then
  echo "  API: https://$DOMAIN — отвечает"
  body=$(curl -s -X POST "https://$DOMAIN/functions/v1/send-sms" -H "apikey: $anon" \
         -H 'content-type: application/json' -d '{"phone":"123"}' || true)
  echo "  send-sms на неверный номер: $body"
else
  warn "https://$DOMAIN не отвечает. Проверьте, что DNS-запись $DOMAIN указывает на IP этого сервера,"
  warn "и что в группе безопасности Yandex Cloud открыты порты 80 и 443."
fi

cat <<DONE

✅ Готово.

Для сборки приложения (GitHub → Settings → Secrets and variables → Actions):
  SUPABASE_URL      = https://$DOMAIN
  SUPABASE_ANON_KEY = $anon
  (это публичный ключ приложения, его можно передавать)

Секреты сервера: $STACK/.env (только root). Никому не пересылайте.
Панель Studio: ssh -L 3000:127.0.0.1:3000 root@<IP сервера>  →  http://localhost:3000
Бэкапы: /var/backups/avatar (14 дней). Обновление: повторите эту команду.
DONE
