#!/usr/bin/env bash
#
# ESKI serverda: NNP bazasi, yuklangan rasmlar/hujjatlar va .env fayllarini BITTA arxivga yig'adi.
# Hech narsani o'chirmaydi: eski baza volume'da joyida qoladi.
#
#   cd /opt/nnp/parranda_backend_git && git pull
#   bash scripts/export-for-move.sh                # -> /root/nnp-move.tgz
#
# Arxivda maxfiy ma'lumot bor (.env: parollar, bot tokeni) — faqat yangi serverga scp qiling.

set -euo pipefail
cd "$(dirname "$0")/.."                  # parranda_backend_git
ROOT="$(cd .. && pwd)"                   # /opt/nnp
OUT="${1:-/root/nnp-move.tgz}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

[ -f .env ] || { echo "XATO: $(pwd)/.env topilmadi"; exit 1; }

echo "1/4 Bazani ishga tushiryapman (faqat db, port ochilmaydi)..."
docker compose up -d db
for _ in $(seq 1 60); do
  docker compose exec -T db sh -c 'pg_isready -q -U "$POSTGRES_USER" -d "$POSTGRES_DB"' && break
  sleep 2
done

echo "2/4 Baza nusxasi (pg_dump)..."
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges' \
  | gzip > "$TMP/db.sql.gz"
echo "    jadvallar: $(gunzip -c "$TMP/db.sql.gz" | grep -c '^CREATE TABLE' || true)"

echo "3/4 Rasmlar va hujjatlar (media)..."
if docker volume inspect nnp-backend_media >/dev/null 2>&1; then
  docker run --rm -v nnp-backend_media:/media:ro -v "$TMP":/out alpine tar czf /out/media.tgz -C /media .
else
  echo "    media volume yo'q — o'tkazib yuborildi"
fi

echo "4/4 .env fayllari..."
cp .env "$TMP/backend.env"
if [ -f "$ROOT/parranda_bot_git/.env" ]; then cp "$ROOT/parranda_bot_git/.env" "$TMP/bot.env"; else echo "    bot .env topilmadi"; fi

docker compose down                      # -v YO'Q: baza volume'da qoladi
tar czf "$OUT" -C "$TMP" .
chmod 600 "$OUT"
echo
echo "TAYYOR: $OUT ($(du -h "$OUT" | cut -f1))"
echo "Yangi serverga yuborish:  scp $OUT root@YANGI_SERVER_IP:/root/"
