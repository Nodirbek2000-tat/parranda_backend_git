"""Telegram message to every user linked to the bot (planned maintenance and the like).

  python manage.py broadcast maintenance --wait   # "NNP will not work for a few hours" — waits until the bot sent it
  python manage.py broadcast restored             # "NNP works again"
  python manage.py broadcast --text "<b>…</b>"    # any other text (Telegram HTML)

Messages go through the normal notification queue (the bot delivers them), without a Web App button.
"""

import time

from django.core.management.base import BaseCommand, CommandError
from django.utils import timezone

from accounts.models import User
from notify.models import Notification

PRESETS = {
    "maintenance": (
        "⚠️ <b>Hurmatli foydalanuvchi!</b>\n\n"
        "Texnik ishlar sababli <b>NNP platformasi bir necha soat ishlamaydi</b>.\n"
        "Noqulaylik uchun ming bor uzr so‘raymiz.\n\n"
        "Platforma qayta ishga tushgach, shu bot orqali xabar beramiz."
    ),
    "restored": (
        "✅ <b>NNP platformasi yana ishlayapti!</b>\n\n"
        "Kutganingiz uchun rahmat. Ishni davom ettirishingiz mumkin — /start"
    ),
}
WAIT_SECONDS = 180
POLL_SECONDS = 3


class Command(BaseCommand):
    help = "Bot orqali Telegram’i bog‘langan barcha foydalanuvchilarga xabar yuboradi."

    def add_arguments(self, parser):
        parser.add_argument("preset", nargs="?", choices=sorted(PRESETS), help="Tayyor matn")
        parser.add_argument("--text", help="O‘z matningiz (Telegram HTML)")
        parser.add_argument("--wait", action="store_true", help="Bot hammasini yuborguncha kutish (3 daqiqagacha)")
        parser.add_argument("--dry-run", action="store_true", help="Faqat kimga borishini ko‘rsatish")

    def handle(self, *args, preset=None, text=None, wait=False, dry_run=False, **options):
        if bool(preset) == bool(text):
            raise CommandError("Yoki tayyor matn nomini (maintenance / restored), yoki --text ni bering.")
        body = PRESETS[preset] if preset else text.strip()
        if not body:
            raise CommandError("Matn bo‘sh.")

        users = list(User.objects.alive().filter(is_active=True, telegram_id__isnull=False).order_by("pk"))
        self.stdout.write(f"Telegram’i bog‘langan foydalanuvchilar: {len(users)}")
        if dry_run or not users:
            for user in users:
                self.stdout.write(f"  - {user.username} ({user.full_name})")
            return

        stamp = timezone.now().strftime("%Y%m%d%H%M%S")
        prefix = f"broadcast:{preset or 'text'}:{stamp}"
        Notification.objects.bulk_create(
            [Notification(user=u, text=body, button_path="", event_key=f"{prefix}:u{u.pk}"[:120]) for u in users],
            ignore_conflicts=True,
        )
        self.stdout.write(self.style.SUCCESS(f"Navbatga qo‘yildi: {len(users)} ta xabar (bot bir necha soniyada yuboradi)."))
        if wait:
            self._wait(prefix)

    def _wait(self, prefix):
        rows = Notification.objects.filter(event_key__startswith=prefix)
        deadline = time.monotonic() + WAIT_SECONDS
        while rows.filter(status=Notification.PENDING).exists() and time.monotonic() < deadline:
            time.sleep(POLL_SECONDS)
        sent = rows.filter(status=Notification.SENT).count()
        failed = rows.filter(status=Notification.FAILED).count()
        pending = rows.filter(status=Notification.PENDING).count()
        self.stdout.write(f"Yuborildi: {sent} · yuborilmadi: {failed} · hali navbatda: {pending}")
        if pending:
            self.stdout.write(self.style.WARNING("Bot hali hammasini yubormadi — bot ishlayotganini tekshiring."))
