# NNP — serverga joylash (Docker + nginx + avtomatik SSL)

Domen: **samarqandyoshlari.uz**. Domen faqat `.env` da yoziladi (`DOMAIN`, `ALLOWED_HOSTS`,
`CSRF_TRUSTED_ORIGINS`, botda `WEBAPP_URL`) — kodda hech qayerda yo'q.

Uch qism — uch alohida compose loyiha, hammasi bitta `/opt/nnp` papkasida:

| Papka | Compose nomi | Nima bor |
|---|---|---|
| `parranda_backend_git` | `nnp-backend` | Postgres, Django (gunicorn), rejali ishlar, kunlik backup, **nginx (80/443)**, certbot |
| `parranda_next_git` | `nnp-frontend` | Next.js Web App |
| `parranda_bot_git` | `nnp-bot` | aiogram bot |

```
Internet ──► nginx (80/443) ──► /api/, /admin/  ──► backend (Django) ──► db (Postgres)
                     │                                   ▲
                     └──────► qolgan hammasi ──► frontend (Next.js)
                                                         │
                                       bot ──────────────┘ (ichki tarmoq: http://backend:8000/api)
```

Faqat nginx port ochadi (80, 443). Hamma nom `nnp-*` / `nnp_net` — serverdagi boshqa loyihalar bilan aralashmaydi.

---

## A. Eski serverdan yangi serverga ko'chirish (baza bilan)

### 0. DNS

Domen panelida **A yozuvlari**: `samarqandyoshlari.uz` va `www.samarqandyoshlari.uz` → YANGI server IP.
Tekshirish (bir necha daqiqadan bir necha soatgacha): `ping samarqandyoshlari.uz`.

### 1. Eski serverda — hammasini bitta arxivga yig'ish

```bash
cd /opt/nnp/parranda_backend_git && git pull
bash scripts/export-for-move.sh
scp /root/nnp-move.tgz root@YANGI_SERVER_IP:/root/
```

Skript bazani (pg_dump), rasmlar/hujjatlarni va uchala `.env` ni arxivlaydi. Eski serverda hech narsa
o'chmaydi — baza `nnp-backend_pgdata` volume'ida joyida qoladi.

### 2. Yangi serverda — Docker va kod

```bash
curl -fsSL https://get.docker.com | sh
mkdir -p /opt/nnp && cd /opt/nnp
git clone https://github.com/Nodirbek2000-tat/parranda_backend_git.git
git clone https://github.com/Nodirbek2000-tat/parranda_next_git.git
git clone https://github.com/Nodirbek2000-tat/parranda_bot_git.git
```

### 3. Yangi serverda — arxivdan tiklash va domenni almashtirish

```bash
cd /opt/nnp/parranda_backend_git
bash scripts/import-on-new-server.sh /root/nnp-move.tgz samarqandyoshlari.uz
```

Skript `.env` larni joyiga qo'yadi va domenni almashtiradi, backend image'ni quradi, bazani tiklaydi
(faqat bo'sh bazaga) va rasmlarni qaytaradi.

### 4. SSL va ishga tushirish (tartib: backend → frontend → bot)

```bash
cd /opt/nnp/parranda_backend_git && ./init-ssl.sh && docker compose up -d
cd /opt/nnp/parranda_next_git    && docker compose build && docker compose up -d
cd /opt/nnp/parranda_bot_git     && docker compose build && docker compose up -d
```

`init-ssl.sh` faqat DNS yangi serverga qaragandan keyin ishlaydi (Let's Encrypt domenni tekshiradi).

### 5. Tekshirish

```bash
curl -s https://samarqandyoshlari.uz/api/health        # {"status":"ok","db":"ok",...}
cd /opt/nnp/parranda_backend_git && docker compose ps
cd /opt/nnp/parranda_bot_git && docker compose logs --tail=30
```

Brauzerda `https://samarqandyoshlari.uz`; Telegram'da botga `/start` — «Platforma» tugmasi bot ishga
tushganda yangi domenga o'zi o'tadi.

Bot tokeni ikki serverda bir vaqtda ishlamasin: eski serverdagi bot to'xtatilgan bo'lishi shart.

---

## B. Bazasiz, noldan o'rnatish

2-qadamdagi kabi kodni oling, keyin:

```bash
cd /opt/nnp/parranda_backend_git
cp .env.docker.example .env
nano .env        # SSL_EMAIL, POSTGRES_PASSWORD, SECRET_KEY, BOT_TOKEN, BOT_API_TOKEN
docker compose build && ./init-ssl.sh && docker compose up -d
docker compose exec backend python manage.py createsuperuser

cd /opt/nnp/parranda_bot_git
cp .env.dist .env
nano .env        # BOT_TOKEN, ADMINS, BOT_API_TOKEN (backend .env dagi bilan BIR XIL), WEBAPP_URL=https://samarqandyoshlari.uz
```

So'ng 4-qadamdagi frontend va bot buyruqlari.

Tasodifiy qiymat yaratish: `python3 -c "import secrets; print(secrets.token_urlsafe(50))"`

---

## Yangilash (kod o'zgarganda)

```bash
cd /opt/nnp/parranda_backend_git && git pull && docker compose build && docker compose up -d
cd /opt/nnp/parranda_next_git    && git pull && docker compose build && docker compose up -d
cd /opt/nnp/parranda_bot_git     && git pull && docker compose build && docker compose up -d
```

Migratsiya va statika backend konteyneri ishga tushganda o'zi bajariladi. Bazaga tegilmaydi.

## To'xtatish / butunlay o'chirish

To'xtatish (ma'lumot qoladi, `up -d` bilan qaytadi):

```bash
cd /opt/nnp/parranda_bot_git     && docker compose down
cd /opt/nnp/parranda_next_git    && docker compose down
cd /opt/nnp/parranda_backend_git && docker compose down
```

**Butunlay o'chirish — qaytarib bo'lmaydi** (baza, rasmlar, SSL, image'lar, kod):

```bash
cd /opt/nnp/parranda_bot_git     && docker compose down --rmi local
cd /opt/nnp/parranda_next_git    && docker compose down --rmi local
cd /opt/nnp/parranda_backend_git && docker compose down -v --rmi local
rm -rf /opt/nnp
```

## Avtomatik ishlar (qo'lda hech narsa shart emas)

| Ish | Qayerda | Qachon |
|---|---|---|
| SSL yangilash | `certbot` | har 12 soatda tekshiradi |
| nginx sertifikatni qayta o'qish | `nginx` | har 6 soatda |
| Bazaning zaxira nusxasi (`pg_dump`, 14 kun) | `db-backup` → `backups` volume | kuniga bir marta |
| Eslatmalar (muddat, tashrif, parvarish) | `scheduler` (+ bot) | har 15 daqiqada |
| Bog'lanmagan fayllar, eski tokenlar | `scheduler` | kuniga bir marta |

Zaxira nusxadan tiklash:

```bash
cd /opt/nnp/parranda_backend_git
docker compose exec db-backup ls /backups
docker compose exec -T db-backup sh -c 'gunzip -c /backups/<FAYL>.sql.gz | psql'
```
