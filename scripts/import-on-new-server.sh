#!/usr/bin/env bash
#
# YANGI serverda: export-for-move.sh arxividan .env, baza va rasmlarni tiklaydi, domenni almashtiradi.
# Bazani faqat BO'SH bazaga yozadi — bor ma'lumotni hech qachon ustidan yozmaydi.
#
#   cd /opt/nnp/parranda_backend_git
#   bash scripts/import-on-new-server.sh /root/nnp-move.tgz samarqandyoshlari.uz
#
# Keyin: ./init-ssl.sh && docker compose up -d  (DEPLOY.md, 4-qadam)

set -euo pipefail
ARCHIVE="${1:?Arxiv manzilini yozing, masalan /root/nnp-move.tgz}"
DOMAIN="${2:?Domenni yozing, masalan samarqandyoshlari.uz}"
cd "$(dirname "$0")/.."                  # parranda_backend_git
ROOT="$(cd .. && pwd)"                   # /opt/nnp
BOT_DIR="$ROOT/parranda_bot_git"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

tar xzf "$ARCHIVE" -C "$TMP"
[ -f "$TMP/backend.env" ] || { echo "XATO: arxivda backend.env yo'q"; exit 1; }

echo "1/5 Backend .env (domen: $DOMAIN)..."
if [ -f .env ]; then
  echo "    .env allaqachon bor — tegmayman (qaytadan kerak bo'lsa: rm .env)"
else
  cp "$TMP/backend.env" .env
fi
sed -i -E \
  -e "s#^DOMAIN=.*#DOMAIN=$DOMAIN#" \
  -e "s#^ALLOWED_HOSTS=.*#ALLOWED_HOSTS=$DOMAIN,www.$DOMAIN,backend,localhost#" \
  -e "s#^CSRF_TRUSTED_ORIGINS=.*#CSRF_TRUSTED_ORIGINS=https://$DOMAIN,https://www.$DOMAIN#" .env
chmod 600 .env

echo "2/5 Bot .env..."
if [ -d "$BOT_DIR" ] && [ -f "$TMP/bot.env" ]; then
  [ -f "$BOT_DIR/.env" ] || cp "$TMP/bot.env" "$BOT_DIR/.env"
  if grep -q '^WEBAPP_URL=' "$BOT_DIR/.env"; then
    sed -i -E "s#^WEBAPP_URL=.*#WEBAPP_URL=https://$DOMAIN#" "$BOT_DIR/.env"
  else
    echo "WEBAPP_URL=https://$DOMAIN" >> "$BOT_DIR/.env"
  fi
  chmod 600 "$BOT_DIR/.env"
else
  echo "    $BOT_DIR yoki bot.env yo'q — botni keyin qo'lda sozlang"
fi

echo "3/5 Backend image (birinchi marta bir necha daqiqa)..."
docker compose build

echo "4/5 Baza..."
docker compose up -d db
for _ in $(seq 1 60); do
  docker compose exec -T db sh -c 'pg_isready -q -U "$POSTGRES_USER" -d "$POSTGRES_DB"' && break
  sleep 2
done
TABLES="$(docker compose exec -T db sh -c \
  "psql -U \"\$POSTGRES_USER\" -d \"\$POSTGRES_DB\" -tAc \"select count(*) from pg_tables where schemaname='public'\"" | tr -d '[:space:]')"
if [ "$TABLES" != "0" ]; then
  echo "    Baza bo'sh emas ($TABLES jadval) — tiklamadim, eski ma'lumot saqlanib qoldi."
else
  gunzip -c "$TMP/db.sql.gz" \
    | docker compose exec -T db sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >/dev/null
  echo "    tiklandi: $(docker compose exec -T db sh -c \
    "psql -U \"\$POSTGRES_USER\" -d \"\$POSTGRES_DB\" -tAc \"select count(*) from cases_case\"" | tr -d '[:space:]') ta xonadon"
fi

echo "5/5 Rasmlar va hujjatlar..."
if [ -f "$TMP/media.tgz" ]; then
  # root: the temp dir is root-only; the files are then handed to the app user (nnp)
  docker compose run --rm --no-deps -T --user root --entrypoint sh -v "$TMP":/in:ro backend \
    -c 'mkdir -p /app/media && tar xzf /in/media.tgz -C /app/media && chown -R nnp:nnp /app/media \
        && echo "    fayllar: $(find /app/media -type f | wc -l)"'
else
  echo "    arxivda media yo'q"
fi

echo
echo "TAYYOR. Keyingi qadam: DNS ($DOMAIN va www.$DOMAIN) shu serverga qarab turganini tekshiring, so'ng:"
echo "  ./init-ssl.sh && docker compose up -d"
