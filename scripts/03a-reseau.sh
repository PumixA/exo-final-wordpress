#!/usr/bin/env bash
# =============================================================================
# 03a-reseau.sh : ferme les services réseau inutiles sur un serveur
# =============================================================================
# systemd-resolved écoute par défaut sur le port 5355 (LLMNR) de toutes les
# interfaces : un protocole de résolution de noms du réseau local, inutile sur
# un serveur et connu pour les attaques par usurpation de nom.
#
# Usage : bash 03a-reseau.sh        (en root, après 03-deploy.sh)
# Idempotent : relançable sans risque.
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

main() {
  need_root
  log "Services réseau inutiles (LLMNR, mDNS)"
  install -d -m 755 /etc/systemd/resolved.conf.d
  if write_if_changed /etc/systemd/resolved.conf.d/10-sans-llmnr.conf 644 <<'CONF'
# Géré par 03a-reseau.sh : un serveur n'a pas à résoudre les noms du réseau local
[Resolve]
LLMNR=no
MulticastDNS=no
CONF
  then
    systemctl restart systemd-resolved
    ok "LLMNR et mDNS désactivés"
  else
    ok "LLMNR et mDNS déjà désactivés"
  fi
  sleep 1
  if ss -tuln | grep -qE '[:.]5355[[:space:]]'; then
    fail "Le port 5355 (LLMNR) écoute encore."
  fi
  ok "Plus rien n'écoute sur le port 5355"
  log "Étape 03a terminée"
  echo "  Prochaine étape : bash 03b-tunnel.sh < jeton-du-tunnel"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
