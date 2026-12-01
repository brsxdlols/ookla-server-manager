#!/usr/bin/env bash
# Bruno Fontes Network Consulting — Ookla Backup 5.0-beta.1
# Full, private, verified backup. Never restores over production.
set -Eeuo pipefail
export LC_ALL=C SYSTEMD_PAGER=cat
umask 077
STATE=/etc/ookla-ssl-manager.conf
DIR=/usr/local/src/ooklaserver
BASE=/root/ookla-manager-backups
LIB=/usr/local/lib/ookla-manager
[[ $(id -u) -eq 0 ]] || { echo "Execute como root."; exit 1; }
[[ -s "$STATE" ]] || { echo "Estado SSL ausente."; exit 1; }
source "$STATE"
[[ "$DOMAIN" =~ ^[a-z0-9.-]+$ && "$CERT_LINEAGE" == "/etc/letsencrypt/live/$DOMAIN" &&
   "$SERVICE" == ooklaserver.service ]] || { echo "Estado invalido."; exit 1; }

exec 8>/run/lock/ookla-manager-operation.lock
flock -n 8 || { echo "Outra operacao Ookla em andamento."; exit 1; }
exec 9>/run/lock/ookla-update.lock
flock -n 9 || { echo "Outra operacao SSL/atualizacao em andamento."; exit 1; }
systemctl is-active --quiet "$SERVICE" || { echo "Ookla nao esta ativo."; exit 1; }
test -s "$CERT_LINEAGE/fullchain.pem"
test -s "$CERT_LINEAGE/privkey.pem"
PID_BEFORE="$(systemctl show "$SERVICE" -p MainPID --value)"

BK=""
VERIFY=""
TIMER_ACTIVE=0
COMPLETED=0
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ -n "$VERIFY" && -d "$VERIFY" ]]; then rm -rf -- "$VERIFY" || rc=1; fi
  if (( TIMER_ACTIVE == 1 )); then systemctl start certbot.timer || rc=1; fi
  if (( COMPLETED == 0 )) && [[ -n "$BK" ]]; then
    echo "ATENCAO: backup incompleto preservado: $BK" >&2
  fi
  exit "$rc"
}
trap cleanup EXIT

echo "=================================================="
echo " BRUNO FONTES - NETWORK CONSULTING"
echo " OOKLA BACKUP 5.0-beta.1"
echo " Dominio: $DOMAIN"
echo "=================================================="

if systemctl is-active --quiet certbot.timer; then
  TIMER_ACTIVE=1
  systemctl stop certbot.timer
fi
if systemctl is-active --quiet certbot.service ||
   pgrep -f '(^|[ /])certbot([[:space:]]|$)' >/dev/null; then
  echo "Certbot em execucao; abortando." >&2
  exit 1
fi
install -d -m 700 "$BASE"
BK="$(mktemp -d "$BASE/backup-$(date +%Y%m%d-%H%M%S).XXXXXX.incomplete")"
mkdir -m 700 "$BK/payload"
echo "Destino temporario: $BK"

tar --exclude='usr/local/src/ooklaserver/OoklaServer.pid' \
  -C / -cpf - \
  usr/local/src/ooklaserver \
  etc/ookla-ssl-manager.conf \
  usr/local/sbin/ookla-manager \
  usr/local/lib/ookla-manager \
  etc/systemd/system/ooklaserver.service \
  etc/letsencrypt \
  | tar -C "$BK/payload" -xpf -

{
  echo "HOSTNAME=$(hostname)"
  echo "DOMAIN=$DOMAIN"
  echo "DATE=$(date -Is)"
  echo "ARCH=$(uname -m)"
  echo "SERVICE=$SERVICE"
  echo "BACKUP_VERSION=5.0-beta.1"
  echo "SERVICE_ENABLED=$(systemctl is-enabled "$SERVICE")"
  echo "CERTBOT_ENABLED=$(systemctl is-enabled certbot.timer)"
  echo "CERTBOT_TIMER_WAS_ACTIVE=$TIMER_ACTIVE"
} > "$BK/payload/backup-info.txt"

(
  cd "$BK/payload"
  find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS
  find . -type l -printf '%p -> %l\n' | sort
) > "$BK/symlinks.txt"

tar -czf "$BK/ookla-backup.tar.gz" -C "$BK/payload" .
(
  cd "$BK"
  sha256sum ookla-backup.tar.gz > archive.sha256
  sha256sum -c archive.sha256
)
gzip -t "$BK/ookla-backup.tar.gz"
VERIFY="$(mktemp -d "$BK/.verify.XXXXXX")"
tar -xzpf "$BK/ookla-backup.tar.gz" -C "$VERIFY"
(
  cd "$VERIFY"
  sha256sum -c SHA256SUMS --quiet
  find . -type l -printf '%p -> %l\n' | sort
) > "$BK/symlinks-restored.txt"
cmp "$BK/symlinks.txt" "$BK/symlinks-restored.txt"
CERT="$VERIFY$CERT_LINEAGE"
openssl x509 -in "$CERT/fullchain.pem" -noout -checkhost "$DOMAIN" -checkend 0
C="$(openssl x509 -in "$CERT/fullchain.pem" -pubkey -noout | sha256sum)"
K="$(openssl pkey -in "$CERT/privkey.pem" -pubout | sha256sum)"
[[ "$C" == "$K" ]] || { echo "Certificado e chave divergem."; exit 1; }
bash -n "$VERIFY/usr/local/sbin/ookla-manager"
bash -n "$VERIFY$LIB/backup.sh"
bash -n "$VERIFY/etc/letsencrypt/renewal-hooks/deploy/99-ooklaserver-restart"
test -x "$VERIFY$DIR/OoklaServer"
test ! -e "$VERIFY$DIR/OoklaServer.pid"
cmp "$DIR/OoklaServer" "$VERIFY$DIR/OoklaServer"
PID_AFTER="$(systemctl show "$SERVICE" -p MainPID --value)"
[[ "$PID_BEFORE" == "$PID_AFTER" ]] || { echo "PID foi alterado."; exit 1; }
systemctl is-active --quiet "$SERVICE"
rm -rf -- "$VERIFY" "$BK/payload"
VERIFY=""
if (( TIMER_ACTIVE == 1 )); then
  systemctl start certbot.timer
  systemctl is-active --quiet certbot.timer
  TIMER_ACTIVE=0
fi
FINAL="${BK%.incomplete}"
[[ "$FINAL" != "$BK" && ! -e "$FINAL" ]] || { echo "Destino final invalido."; exit 1; }
mv -- "$BK" "$FINAL"
BK="$FINAL"
COMPLETED=1
echo "=================================================="
echo " BACKUP VALIDADO; PRODUCAO PRESERVADA"
echo " PID: $PID_AFTER"
echo " DESTINO: $BK"
du -sh "$BK"
echo "=================================================="
