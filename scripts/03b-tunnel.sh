#!/usr/bin/env bash
# =============================================================================
# 03b-tunnel.sh : connecteur Cloudflare Tunnel (le serveur n'a pas d'IP publique)
# =============================================================================
# - installe cloudflared depuis le dépôt officiel signé de Cloudflare
# - range le jeton du tunnel dans /etc/cloudflared/tunnel.env (root seul)
# - lance le service cloudflared-cours : utilisateur temporaire sans droits
#
# À lancer AVANT 04-harden.sh : après le durcissement, l'accès SSH à ce serveur
# passe par ce tunnel.
#
# Usage : bash 03b-tunnel.sh < fichier-du-jeton
#   Le jeton est lu sur l'entrée standard : il n'apparaît ni dans la commande,
#   ni dans l'historique, ni dans « ps ».
# Idempotent : relançable sans risque.
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

install_cloudflared() {
  log "cloudflared (dépôt officiel Cloudflare)"
  if command -v cloudflared >/dev/null; then
    ok "Déjà installé : $(cloudflared --version | head -1)"
    return
  fi
  install -d -m 0755 /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-public-v2.gpg -o /usr/share/keyrings/cloudflare-public-v2.gpg
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-public-v2.gpg] https://pkg.cloudflare.com/cloudflared any main" \
    > /etc/apt/sources.list.d/cloudflared.list
  apt-get update -q
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q cloudflared
  ok "Installé : $(cloudflared --version | head -1)"
}

setup_service() {
  log "Service cloudflared-cours"
  local jeton
  read -r jeton || true
  [[ -n "$jeton" ]] || fail "Jeton vide : bash 03b-tunnel.sh < fichier-du-jeton"
  install -d -m 700 /etc/cloudflared
  (umask 077; printf 'TUNNEL_TOKEN=%s\n' "$jeton" > /etc/cloudflared/tunnel.env)
  unset jeton
  write_if_changed /etc/systemd/system/cloudflared-cours.service 644 <<'UNIT' || true
[Unit]
Description=Tunnel Cloudflare du serveur (connexion sortante uniquement)
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/cloudflared/tunnel.env
ExecStart=/usr/bin/cloudflared --no-autoupdate tunnel run
Restart=always
RestartSec=5
DynamicUser=yes
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable cloudflared-cours >/dev/null 2>&1
  systemctl restart cloudflared-cours
  local i
  for i in $(seq 1 30); do
    if journalctl -u cloudflared-cours --since "-1min" -q | grep -q "Registered tunnel connection"; then
      ok "Tunnel connecté à Cloudflare"
      return
    fi
    sleep 1
  done
  fail "Le tunnel ne s'est pas connecté en 30 s (journalctl -u cloudflared-cours)."
}

main() {
  need_root
  install_cloudflared
  setup_service
  log "Étape 03b terminée"
  echo "  Prochaine étape : bash 04-harden.sh"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
