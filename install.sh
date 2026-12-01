#!/usr/bin/env bash
# Bruno Fontes Network Consulting — Ookla Server Installer 5.0-beta.1
# Exclusively for a fresh Debian 12 amd64 dedicated VM.
set -Eeuo pipefail
export LC_ALL=C SYSTEMD_PAGER=cat
umask 077

readonly INSTALLER_VERSION="5.0-beta.1"
readonly ROOT="https://raw.githubusercontent.com/brsxdlols/ookla-server-manager"
readonly REF="${OOKLA_REF:-main}"
readonly DIR="/usr/local/src/ooklaserver"
readonly SERVICE="ooklaserver.service"
readonly STATE="/etc/ookla-ssl-manager.conf"
readonly HOOK="/etc/letsencrypt/renewal-hooks/deploy/99-ooklaserver-restart"
readonly OFFICIAL="https://install.speedtest.net/ooklaserver/stable/OoklaServer-linux-x86_64-static-musl.tgz"
# Official Linux x86_64 build homologated 2026-12-01 (OoklaServer 2.11.5.2).
readonly BIN_SHA256="f19e5ed240dc185bcaf6ca96e0fa40d5ee53e3a543f4c562082ac0d8d92f027a"
WORK=""
cleanup() { [[ -z "$WORK" ]] || rm -rf -- "$WORK"; }
trap cleanup EXIT
trap 'echo "ERRO na linha $LINENO. A instalacao pode estar parcial; verifique logs. Nao reexecute sobre arquivos existentes." >&2' ERR
die() { echo "ERRO: $*" >&2; exit 1; }
say() { printf '\n===== %s =====\n' "$*"; }
require() { command -v "$1" >/dev/null 2>&1 || die "Comando ausente: $1"; }

[[ $(id -u) -eq 0 ]] || die "Execute como root."
[[ -r /etc/os-release ]] || die "Sistema nao identificado."
. /etc/os-release
[[ "$ID" == debian && "$VERSION_ID" == 12 ]] || die "Somente Debian 12."
[[ $(uname -m) == x86_64 ]] || die "Somente x86_64."

# Never modify a deployed instance.
for existing in "$DIR" "$STATE" /usr/local/sbin/ookla-manager /usr/local/lib/ookla-manager /etc/systemd/system/ooklaserver.service; do
  [[ ! -e "$existing" ]] || die "Instalacao existente detectada: $existing. Nao sobrescrever."
done
if systemctl list-unit-files --no-legend 2>/dev/null | grep -Eq '^(ooklaserver|speedtest)\.service[[:space:]]'; then
  die "Servico Ookla/Speedtest existente. Nao sobrescrever."
fi

printf '%s\n' "==================================================" " BRUNO FONTES - NETWORK CONSULTING" " OOKLA SERVER INSTALLER $INSTALLER_VERSION" " INSTALACAO LIMPA - DEBIAN 12" "=================================================="
DOMAIN="${OOKLA_DOMAIN:-}"
EMAIL="${OOKLA_EMAIL:-}"
[[ -n "$DOMAIN" ]] || read -r -p "FQDN publico (ex.: teste.exemplo.com.br): " DOMAIN
[[ -n "$EMAIL" ]] || read -r -p "Email do responsavel Lets Encrypt: " EMAIL
DOMAIN="${DOMAIN,,}"
[[ "$DOMAIN" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]] || die "Dominio invalido."
[[ "$DOMAIN" == *.*.* ]] || die "Use um dominio publico completo."
[[ "$EMAIL" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] || die "Email invalido."
[[ "$REF" =~ ^[a-zA-Z0-9._/-]+$ ]] || die "OOKLA_REF invalida."
[[ ! -e "/etc/letsencrypt/live/$DOMAIN" ]] || die "Ja existe certificado para esse dominio."

cat <<EOF
Dominio: $DOMAIN
Email:   $EMAIL
Ref:     $REF
ATENCAO: exige TCP/80 publico para Certbot e TCP/UDP 5060,8080 para Ookla.
Nao altera roteador, NAT, firewall, DNS ou interfaces de rede.
EOF
read -r -p "Confirmar instalacao na VM NOVA? Digite INSTALAR: " ANSWER
[[ "$ANSWER" == INSTALAR ]] || die "Cancelado."

exec 8>/run/lock/ookla-manager-operation.lock
flock -n 8 || die "Outra operacao Ookla em andamento."
exec 9>/run/lock/ookla-update.lock
flock -n 9 || die "Atualizacao Ookla em andamento."

say "Preparando dependencias"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl certbot openssl dnsutils iproute2 gzip tar coreutils util-linux python3

require curl
require dig
require openssl
require tar
require flock
require sha256sum

say "DNS e portas"
A="$(dig +time=3 +tries=2 +short A "$DOMAIN" @1.1.1.1 | grep -E '^[0-9.]+$' || true)"
[[ -n "$A" ]] || die "Sem registro DNS A publico acessivel via 1.1.1.1."
echo "DNS A: $A"
AAAA="$(dig +time=3 +tries=2 +short AAAA "$DOMAIN" @1.1.1.1 | grep ':' || true)"
IPV6=false
if [[ -n "$AAAA" ]]; then
  echo "DNS AAAA: $AAAA"
  ip -6 route get 2606:4700:4700::1111 >/dev/null 2>&1 || die "AAAA publicado sem rota IPv6 valida na VM."
  IPV6=true
fi
if ss -H -lnt '( sport = :80 )' | grep -q .; then
  die "TCP/80 em uso local; Certbot standalone requer porta 80 livre."
fi
for port in 5060 8080; do
  if ss -H -lnt "( sport = :$port )" | grep -q .; then die "TCP/$port em uso."; fi
  if ss -H -lnu "( sport = :$port )" | grep -q .; then die "UDP/$port em uso."; fi
done

say "Baixando fontes do gerenciador"
WORK="$(mktemp -d /usr/local/src/.ookla-installer.XXXXXX)"
for file in manager.sh backup.sh; do
  curl --fail --location --silent --show-error --retry 3 --connect-timeout 15 --max-time 120 \
    "$ROOT/$REF/$file" -o "$WORK/$file"
  [[ -s "$WORK/$file" ]] || die "Modulo vazio: $file"
  bash -n "$WORK/$file" || die "Modulo invalido: $file"
done

say "Baixando binario oficial"
curl --fail --location --silent --show-error --retry 3 --connect-timeout 15 --max-time 240 "$OFFICIAL" -o "$WORK/OoklaServer.tgz"
gzip -t "$WORK/OoklaServer.tgz"
tar -tzf "$WORK/OoklaServer.tgz" | grep -Fxq 'OoklaServer' || die "Binario nao consta do tar."
tar -tzf "$WORK/OoklaServer.tgz" | grep -Fxq 'OoklaServer.properties.default' || die "Propriedades nao constam do tar."
tar -xOzf "$WORK/OoklaServer.tgz" OoklaServer > "$WORK/OoklaServer"
tar -xOzf "$WORK/OoklaServer.tgz" OoklaServer.properties.default > "$WORK/OoklaServer.properties.default"
echo "$BIN_SHA256  $WORK/OoklaServer" | sha256sum -c - || die "SHA divergente! Versao oficial mudou; exige revisao antes de atualizar."
chmod 755 "$WORK/OoklaServer"
chmod 600 "$WORK/OoklaServer.properties.default"
"$WORK/OoklaServer" --version || die "Binario nao executa."

say "Emissao SSL Let's Encrypt (TCP 80 publico)"
certbot certonly --standalone --preferred-challenges http \
  --non-interactive --agree-tos --email "$EMAIL" --cert-name "$DOMAIN" -d "$DOMAIN" \
  || die "Falha Certbot. Verifique DNS publico e redirecionamento TCP/80."
CERT="/etc/letsencrypt/live/$DOMAIN"
[[ -s "$CERT/fullchain.pem" && -s "$CERT/privkey.pem" ]] || die "Certificado nao encontrado."
openssl x509 -in "$CERT/fullchain.pem" -noout -checkhost "$DOMAIN"
openssl x509 -in "$CERT/fullchain.pem" -noout -checkend 86400

say "Instalando OoklaServer e configuracao"
install -d -m 700 "$DIR"
install -m 755 "$WORK/OoklaServer" "$DIR/OoklaServer"
install -m 600 "$WORK/OoklaServer.properties.default" "$DIR/OoklaServer.properties.default"
# Remove only the active managed keys and append the explicit configuration.
awk '
  /^[[:space:]]*#/ { print; next }
  /^[[:space:]]*(OoklaServer\.tcpPorts|OoklaServer\.udpPorts|OoklaServer\.useIPv6|OoklaServer\.allowedDomains|OoklaServer\.enableAutoUpdate|OoklaServer\.ssl\.useLetsEncrypt|openSSL\.server\.certificateFile|openSSL\.server\.privateKeyFile)[[:space:]]*=/ { next }
  { print }
' "$DIR/OoklaServer.properties.default" > "$WORK/properties"
cat >> "$WORK/properties" <<EOF

# Managed by Bruno Fontes Network Consulting
OoklaServer.tcpPorts = 5060,8080
OoklaServer.udpPorts = 5060,8080
OoklaServer.useIPv6 = $IPV6
OoklaServer.allowedDomains = *.ookla.com, *.speedtest.net, $DOMAIN, *.$DOMAIN, *.speedtestcustom.com
OoklaServer.enableAutoUpdate = false
OoklaServer.ssl.useLetsEncrypt = false
openSSL.server.certificateFile = $CERT/fullchain.pem
openSSL.server.privateKeyFile = $CERT/privkey.pem
EOF
install -m 600 "$WORK/properties" "$DIR/OoklaServer.properties"

install -m 600 /dev/null "$STATE"
printf 'DOMAIN=%q\nCERT_LINEAGE=%q\nSERVICE=%q\n' "$DOMAIN" "$CERT" "$SERVICE" > "$STATE"

install -d -m 700 /usr/local/lib/ookla-manager
install -m 700 "$WORK/backup.sh" /usr/local/lib/ookla-manager/backup.sh
install -m 750 "$WORK/manager.sh" /usr/local/sbin/ookla-manager

cat > /etc/systemd/system/ooklaserver.service <<'UNIT'
[Unit]
Description=Ookla Speedtest Server
Wants=network-online.target
After=network-online.target

[Service]
Type=forking
User=root
Group=root
WorkingDirectory=/usr/local/src/ooklaserver
PIDFile=/usr/local/src/ooklaserver/OoklaServer.pid
ExecStart=/usr/local/src/ooklaserver/OoklaServer --daemon --pidfile=/usr/local/src/ooklaserver/OoklaServer.pid
Restart=on-failure
RestartSec=5
TimeoutStartSec=60
TimeoutStopSec=30
KillMode=control-group
LimitNOFILE=65536
UMask=0077

[Install]
WantedBy=multi-user.target
UNIT
chmod 644 /etc/systemd/system/ooklaserver.service

say "Hook SSL de renovacao"
install -d -m 700 "$(dirname "$HOOK")"
cat > "$HOOK" <<'HOOK_SCRIPT'
#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C
umask 077
source /etc/ookla-ssl-manager.conf
[[ "${RENEWED_LINEAGE:-}" == "$CERT_LINEAGE" ]] || exit 0
exec 9>/run/lock/ookla-update.lock
flock -w 120 9
openssl x509 -in "$CERT_LINEAGE/fullchain.pem" -noout -checkend 86400 -checkhost "$DOMAIN"
C="$(openssl x509 -in "$CERT_LINEAGE/fullchain.pem" -pubkey -noout | sha256sum)"
K="$(openssl pkey -in "$CERT_LINEAGE/privkey.pem" -pubout | sha256sum)"
[[ "$C" == "$K" ]] || exit 1
if systemctl is-active --quiet "$SERVICE"; then
  systemctl restart "$SERVICE"
  systemctl is-active --quiet "$SERVICE"
fi
HOOK_SCRIPT
chmod 700 "$HOOK"
bash -n "$HOOK"

say "Ativando o servico"
systemctl daemon-reload
systemctl enable --now "$SERVICE"
systemctl enable --now certbot.timer
systemctl is-active --quiet "$SERVICE" || die "Ookla nao ficou ativo; verifique journalctl -u ooklaserver.service."
systemctl is-enabled --quiet "$SERVICE" || die "Ookla nao habilitado."
for port in 5060 8080; do
  for proto in t u; do
    ss -4 -H "-ln${proto}p" "( sport = :$port )" | grep -q OoklaServer || die "Socket IPv4 $proto/$port ausente."
    if [[ "$IPV6" == true ]]; then
      ss -6 -H "-ln${proto}p" "( sport = :$port )" | grep -q OoklaServer || die "Socket IPv6 $proto/$port ausente."
    fi
  done
done
curl -fsS --noproxy '*' --connect-timeout 5 --max-time 12 \
  --resolve "$DOMAIN:8080:127.0.0.1" "https://$DOMAIN:8080/" -o /dev/null || die "HTTPS local IPv4 falhou."
if [[ "$IPV6" == true ]]; then
  curl -g -fsS --noproxy '*' --connect-timeout 5 --max-time 12 \
    --resolve "$DOMAIN:8080:[::1]" "https://$DOMAIN:8080/" -o /dev/null || die "HTTPS local IPv6 falhou."
fi

say "INSTALACAO CONCLUIDA"
echo "Dominio: $DOMAIN"
echo "Ookla:   $("$DIR/OoklaServer" --version)"
echo "Menu:    ookla-manager"
echo "Teste:   https://www.ookla.com/host-tester"
echo "ATENCAO: a publicacao no catalogo Ookla depende de cadastro/aprovacao."
