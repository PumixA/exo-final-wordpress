#!/usr/bin/env bash
# =============================================================================
# 06-maintenance.sh : tâches de maintenance régulières
# =============================================================================
# Usage :
#   sudo bash 06-maintenance.sh            # menu interactif
#   sudo bash 06-maintenance.sh status     # état du serveur
#   sudo bash 06-maintenance.sh update     # mises à jour + nettoyage apt
#   sudo bash 06-maintenance.sh docker     # nettoyage Docker (avec confirmation)
#   sudo bash 06-maintenance.sh keys       # empreintes des clés SSH autorisées
#   sudo bash 06-maintenance.sh unban      # débannir une IP (Fail2ban)
#   sudo bash 06-maintenance.sh all        # update + docker + status
#
# Avec ASSUME_YES=1 (ex. tâche planifiée) : le nettoyage Docker "sûr" est fait
# sans question, mais jamais la suppression de toutes les images inutilisées.
# Les VOLUMES Docker ne sont jamais supprimés par ce script (données !).
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

section() { printf '\n\033[1;36m--- %s ---\033[0m\n' "$*"; }

do_update() {
  log "Mises à jour système"
  apt-get update
  apt-get "${APT_OPTS[@]}" upgrade
  apt-get -y autoremove
  apt-get -y autoclean
  if [[ -f /var/run/reboot-required ]]; then
    warn "Un redémarrage est nécessaire (noyau ou bibliothèques mis à jour) : sudo reboot"
  else
    ok "Aucun redémarrage nécessaire"
  fi
}

do_docker() {
  log "Nettoyage Docker"
  command -v docker >/dev/null 2>&1 || fail "Docker n'est pas installé."
  docker system df
  if confirm "Supprimer conteneurs arrêtés, réseaux inutilisés, images orphelines et cache de build ?" n o; then
    docker system prune -f
  fi
  if confirm "Supprimer AUSSI toutes les images non utilisées par un conteneur ?" n n; then
    docker image prune -a -f
  fi
  ok "Les volumes n'ont pas été touchés"
}

do_status() {
  log "État du serveur"

  section "Système"
  uptime -p
  echo "Charge  : $(cut -d' ' -f1-3 /proc/loadavg)"
  df -h / | awk 'NR==1 || NR==2'
  free -h | awk 'NR==1 || NR==2'
  if [[ -f /var/run/reboot-required ]]; then warn "Redémarrage nécessaire"; fi
  echo "Paquets à mettre à jour : $(apt list --upgradable 2>/dev/null | grep -c upgradable || true)"

  section "Services"
  local svc
  for svc in ssh docker fail2ban; do
    printf '  %-10s %s\n' "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
  done
  printf '  %-10s %s\n' "ufw" "$(ufw status 2>/dev/null | head -n1 || true)"

  section "Fail2ban (sshd)"
  fail2ban-client status sshd 2>/dev/null || warn "Jail sshd indisponible"

  section "Connexions SSH"
  echo "  Échecs aujourd'hui : $(journalctl -u ssh --since today 2>/dev/null | grep -cE 'Failed|Invalid user' || true)"
  echo "  Dernières connexions réussies :"
  last -n 5 -w 2>/dev/null | awk 'NF && !/wtmp begins/' | sed 's/^/    /' || true

  if command -v docker >/dev/null 2>&1; then
    section "Docker"
    docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}' || true
    docker system df || true
  fi
}

do_keys() {
  log "Clés SSH autorisées (empreintes)"
  local user file tmp
  for user in root "$ADMIN_USER" "$DEPLOY_USER"; do
    id "$user" &>/dev/null || continue
    file="$(user_home "$user")/.ssh/authorized_keys"
    section "$user"
    if [[ -n "$(keys_in_file "$file")" ]]; then
      tmp="$(mktemp)"
      keys_in_file "$file" > "$tmp"
      ssh-keygen -l -f "$tmp" | sed 's/^/  /'
      rm -f "$tmp"
    else
      echo "  (aucune clé)"
    fi
  done
  echo
  echo "  Pour révoquer une clé : supprimez sa ligne dans ~/.ssh/authorized_keys de l'utilisateur."
}

do_unban() {
  log "Débannir une adresse IP"
  local ip=""
  [[ -t 0 ]] || fail "Terminal interactif requis."
  fail2ban-client status sshd || true
  read -r -p "Adresse IP à débannir : " ip
  [[ "$ip" =~ ^[0-9a-fA-F:.]+$ ]] || fail "Adresse IP invalide."
  fail2ban-client set sshd unbanip "$ip"
}

menu() {
  [[ -t 0 ]] || fail "Menu interactif : lancez le script dans un terminal, ou passez une action (status, update, docker, keys, unban, all)."
  local choice
  while true; do
    echo
    echo "  1) État du serveur"
    echo "  2) Mises à jour système"
    echo "  3) Nettoyage Docker"
    echo "  4) Clés SSH autorisées"
    echo "  5) Débannir une IP (Fail2ban)"
    echo "  6) Tout (2 + 3 + 1)"
    echo "  0) Quitter"
    read -r -p "Votre choix : " choice
    case "$choice" in
      1) do_status ;;
      2) do_update ;;
      3) do_docker ;;
      4) do_keys ;;
      5) do_unban ;;
      6) do_update; do_docker; do_status ;;
      0) break ;;
      *) warn "Choix inconnu." ;;
    esac
  done
}

main() {
  need_root
  load_env
  case "${1:-menu}" in
    menu)    menu ;;
    status)  do_status ;;
    update)  do_update ;;
    docker)  do_docker ;;
    keys)    do_keys ;;
    unban)   do_unban ;;
    all)     do_update; do_docker; do_status ;;
    *)       fail "Action inconnue : $1 (status | update | docker | keys | unban | all)" ;;
  esac
}

main "$@"
