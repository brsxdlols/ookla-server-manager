#!/usr/bin/env bash
# Bruno Fontes Network Consulting — Ookla Server Manager 5.0-beta.1
set -Eeuo pipefail
export LC_ALL=C SYSTEMD_PAGER=cat
umask 077
VERSION="5.0-beta.1"
STATE=/etc/ookla-ssl-manager.conf
DIR=/usr/local/src/ooklaserver
BIN="$DIR/OoklaServer"
SERVICE=ooklaserver.service
BACKUP=/usr/local/lib/ookla-manager/backup.sh
OFFICIAL=https://install.speedtest.net/ooklaserver/stable/OoklaServer-linux-x86_64-static-musl.tgz
[[ $(id -u) -eq 0 ]] || { echo "Execute como root."; exit 1; }
[[ -r "$STATE" ]] || { echo "Estado Ookla nao encontrado."; exit 1; }
source "$STATE"
[[ "$DOMAIN" =~ ^[a-z0-9.-]+$ && "$CERT_LINEAGE" == "/etc/letsencrypt/live/$DOMAIN" && "$SERVICE" == ooklaserver.service ]] || {
  echo "Estado inconsistente."; exit 1;
}
pause() { read -r -p "Pressione ENTER para continuar..." _ || true; }
confirm() { local ans; read -r -p "$1 Digite SIM: " ans; [[ "$ans" == SIM ]]; }
status() {
  if systemctl is-active --quiet "$SERVICE"; then echo "SERVICO: ONLINE"; else echo "SERVICO: OFFLINE"; fi
  if [[ -s "$CERT_LINEAGE/fullchain.pem" ]] &&
     openssl x509 -in "$CERT_LINEAGE/fullchain.pem" -noout -checkhost "$DOMAIN" -checkend 86400 >/dev/null 2>&1; then
    echo "SSL:     CERTIFICADO DENTRO DA VALIDADE"
  else echo "SSL:     VERIFICAR"; fi
}
header() {
  clear 2>/dev/null || true
  printf '%s\n' "==================================================" \
    " BRUNO FONTES - NETWORK CONSULTING" \
    " OOKLA SERVER MANAGER $VERSION" \
    "=================================================="
  echo "Servidor: $(hostname)"
  echo "Dominio:  $DOMAIN"
  echo "Data:     $(date '+%d/%m/%Y %H:%M:%S')"
  status
  echo "=================================================="
}
ssl_test() {
  echo "===== SSL EM DISCO ====="
  openssl x509 -in "$CERT_LINEAGE/fullchain.pem" -noout -subject -issuer -dates -checkhost "$DOMAIN" -checkend 86400 || return 1
  local c k
  c=$(openssl x509 -in "$CERT_LINEAGE/fullchain.pem" -pubkey -noout | sha256sum)
  k=$(openssl pkey -in "$CERT_LINEAGE/privkey.pem" -pubout | sha256sum)
  [[ "$c" == "$k" ]] || { echo "ERRO: chave nao combina."; return 1; }
  echo "===== HTTPS LOCAL IPv4 ====="
  curl -fsS --noproxy '*' --connect-timeout 5 --max-time 12 \
    --resolve "$DOMAIN:8080:127.0.0.1" "https://$DOMAIN:8080/" -o /dev/null
  if ip -6 addr show scope global | grep -q 'inet6'; then
    echo "===== HTTPS LOCAL IPv6 ====="
    curl -g -fsS --noproxy '*' --connect-timeout 5 --max-time 12 \
      --resolve "$DOMAIN:8080:[::1]" "https://$DOMAIN:8080/" -o /dev/null
  fi
  echo "HTTPS local validado."
}
diagnostic() {
  echo "===== HOST / SO ====="; hostname; uname -a
  echo "===== CAPACIDADE ====="; free -h; df -h /; uptime
  echo "===== ENDERECOS / ROTAS ====="; ip -br addr; ip route; ip -6 route || true
  echo "===== DNS PUBLICO ====="
  dig +short A "$DOMAIN" @1.1.1.1 || true
  dig +short AAAA "$DOMAIN" @1.1.1.1 || true
  echo "===== SERVICO ====="
  systemctl --no-pager -l status "$SERVICE" || true
  systemctl show "$SERVICE" -p MainPID -p NRestarts -p ActiveState -p UnitFileState
  echo "===== SOCKETS TCP/UDP IPv4/IPv6 ====="
  local family type port
  for family in -4 -6; do
    for type in t u; do
      for port in 5060 8080; do
        if ss "$family" -H "-ln${type}p" "( sport = :$port )" | grep -q "OoklaServer"; then
          echo "OK   $family $type/$port"
        else echo "AVISO $family $type/$port sem socket Ookla"; fi
      done
    done
  done
  echo "===== CERTBOT ====="
  systemctl is-active certbot.timer || true
  systemctl is-enabled certbot.timer || true
  ssl_test || echo "AVISO: validacao SSL local falhou."
}
ssl_menu() {
  echo "01 - Inspecionar certificado"
  echo "02 - Simular renovacao (dry-run)"
  echo "00 - Voltar"
  local a; read -r -p "Opcao: " a
  case "$a" in
    1|01) ssl_test ;;
    2|02)
      if confirm "Executar Certbot dry-run?"; then
        (
          exec 8>/run/lock/ookla-manager-operation.lock
          flock -n 8
          certbot renew --cert-name "$DOMAIN" --dry-run
        )
      fi ;;
    0|00) : ;;
    *) echo "Opcao invalida." ;;
  esac
}
service_menu() {
  echo "01 - Status"
  echo "02 - Reiniciar"
  echo "03 - Iniciar"
  echo "04 - Parar"
  echo "00 - Voltar"
  local a; read -r -p "Opcao: " a
  case "$a" in
    1|01) systemctl --no-pager -l status "$SERVICE" || true ;;
    2|02|3|03|4|04)
      if confirm "Essa acao pode interromper testes. Confirmar?"; then
        (
          exec 8>/run/lock/ookla-manager-operation.lock
          flock -n 8
          exec 9>/run/lock/ookla-update.lock
          flock -n 9
          case "$a" in
            2|02) systemctl restart "$SERVICE" ;;
            3|03) systemctl start "$SERVICE" ;;
            4|04) systemctl stop "$SERVICE" ;;
          esac
          systemctl show "$SERVICE" -p ActiveState -p MainPID -p NRestarts
        )
      fi ;;
    0|00) : ;;
    *) echo "Opcao invalida." ;;
  esac
}
check_update() {
  local tmp newhash oldhash
  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' RETURN
  echo "Consultando binario oficial (somente leitura)..."
  curl -fLsS --retry 2 --max-time 240 "$OFFICIAL" -o "$tmp/ookla.tgz"
  gzip -t "$tmp/ookla.tgz"
  tar -xOzf "$tmp/ookla.tgz" OoklaServer > "$tmp/OoklaServer"
  newhash=$(sha256sum "$tmp/OoklaServer" | awk '{print $1}')
  oldhash=$(sha256sum "$BIN" | awk '{print $1}')
  echo "Instalado: $oldhash"
  echo "Oficial:   $newhash"
  if [[ "$newhash" == "$oldhash" ]]; then echo "Mesma compilacao."; else echo "Nova compilacao detectada; atualizacao automatica bloqueada."; fi
  rm -rf -- "$tmp"
  trap - RETURN
}
if [[ "${1:-}" == --version ]]; then echo "OOKLA SERVER MANAGER $VERSION"; exit 0; fi
if [[ "${1:-}" == --diagnostic ]]; then diagnostic; exit; fi
while :; do
  header
  cat <<'MENU'
01 - Instalacao completa        [INSTALADOR EXTERNO]
02 - Gerenciamento SSL
03 - Atualizar OoklaServer      [PENDENTE]
04 - Diagnostico completo
05 - Testar certificado SSL
06 - Visualizar logs
07 - Gerenciar servico
08 - Backup completo
09 - Restaurar backup           [PENDENTE]
10 - Reinstalacao segura        [PENDENTE]
11 - Desinstalacao controlada   [PENDENTE]
12 - Verificar atualizacoes
00 - Sair
==================================================
MENU
  read -r -p "Selecione uma opcao: " opt || exit 0
  case "$opt" in
    1|01) echo "Instalacao disponivel via install.sh SOMENTE em nova VM." ;;
    2|02) ssl_menu || echo "ERRO na operacao SSL." ;;
    3|03|9|09|10|11) echo "Operacao bloqueada ate homologacao transacional em clone." ;;
    4|04) diagnostic || echo "Diagnostico registrou alertas." ;;
    5|05) ssl_test || echo "Falha SSL local." ;;
    6|06)
      echo "01 - Logs recentes  02 - Acompanhar em tempo real"
      read -r -p "Opcao: " logopt
      case "$logopt" in
        1|01) journalctl --no-pager -u "$SERVICE" -n 100 ;;
        2|02) journalctl --no-pager -u "$SERVICE" -f ;;
      esac ;;
    7|07) service_menu || echo "Falha na operacao do servico." ;;
    8|08) "$BACKUP" || echo "Falha no backup. Verifique os avisos." ;;
    12) check_update || echo "Falha ao consultar versao oficial." ;;
    0|00) exit 0 ;;
    *) echo "Opcao invalida." ;;
  esac
  pause
done
