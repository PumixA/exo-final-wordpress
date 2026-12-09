#!/usr/bin/env bash
# =============================================================================
# 02-admin.sh : utilisateur administrateur (sudo) + sa clé SSH
# =============================================================================
# - crée l'utilisateur ADMIN_USER (nom défini dans server.env)
# - lui donne un mot de passe (demandé à l'écran, utile uniquement pour sudo)
# - l'ajoute au groupe sudo
# - installe sa clé publique : copie de celle de root, ou clé collée à la main
#
# Usage : bash 02-admin.sh        (en root, dans un terminal interactif)
# Variables facultatives : ADMIN_PUBKEY_FILE=/chemin/cle.pub, ADMIN_PUBKEY="ssh-ed25519 ..."
# Idempotent : relançable sans risque.
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

set_password() {
  local user="$1" pw
  ask_secret pw "Mot de passe de $user (pour sudo, 12 caractères minimum)" 12
  printf '%s:%s\n' "$user" "$pw" | chpasswd
  unset pw
  ok "Mot de passe défini pour $user"
}

# Remplit le tableau ADMIN_KEYS avec les clés à installer
collect_admin_keys() {
  ADMIN_KEYS=()
  local line choice default_choice
  local -a root_keys=()

  if [[ -n "${ADMIN_PUBKEY_FILE:-}" ]]; then
    [[ -r "$ADMIN_PUBKEY_FILE" ]] || fail "Fichier de clé illisible : $ADMIN_PUBKEY_FILE"
    mapfile -t ADMIN_KEYS < <(keys_in_file "$ADMIN_PUBKEY_FILE")
  elif [[ -n "${ADMIN_PUBKEY:-}" ]]; then
    valid_pubkey "$ADMIN_PUBKEY" || fail "ADMIN_PUBKEY n'est pas une clé publique valide."
    ADMIN_KEYS=("$ADMIN_PUBKEY")
  else
    mapfile -t root_keys < <(keys_in_file /root/.ssh/authorized_keys)
    if (( ${#root_keys[@]} > 0 )); then default_choice=1; else default_choice=2; fi

    echo "  Source de la clé publique de $ADMIN_USER :"
    echo "    1) copier la/les clé(s) de root (${#root_keys[@]} trouvée(s) dans /root/.ssh/authorized_keys)"
    echo "    2) coller une clé publique"
    choice="$default_choice"
    ask choice "Votre choix" "$default_choice" valid_choice
    if [[ "$choice" == "1" ]]; then
      (( ${#root_keys[@]} > 0 )) || fail "Aucune clé dans /root/.ssh/authorized_keys."
      ADMIN_KEYS=("${root_keys[@]}")
    else
      [[ -t 0 ]] || fail "Pour coller une clé, lancez le script dans un terminal interactif ou utilisez ADMIN_PUBKEY_FILE."
      while true; do
        read -r -p "  Collez la clé publique (ssh-ed25519 AAAA...) : " line
        if valid_pubkey "$line"; then ADMIN_KEYS=("$line"); break; fi
        warn "Clé invalide, recommencez."
      done
    fi
  fi
  (( ${#ADMIN_KEYS[@]} > 0 )) || fail "Aucune clé publique valide pour $ADMIN_USER : on s'enfermerait dehors."
}

main() {
  need_root
  load_env
  valid_user "$ADMIN_USER" || fail "ADMIN_USER invalide : '$ADMIN_USER'"

  log "Utilisateur administrateur : $ADMIN_USER"
  create_user "$ADMIN_USER"

  local status
  status="$(passwd -S "$ADMIN_USER" | awk '{print $2}')"
  if [[ "$status" != "P" ]]; then
    warn "$ADMIN_USER n'a pas encore de mot de passe : il est nécessaire pour utiliser sudo."
    set_password "$ADMIN_USER"
  elif confirm "$ADMIN_USER a déjà un mot de passe. Le changer ?" n; then
    set_password "$ADMIN_USER"
  fi

  usermod -aG sudo "$ADMIN_USER"
  ok "$ADMIN_USER fait partie du groupe sudo"

  if [[ "${ADMIN_IN_DOCKER_GROUP:-no}" == "yes" ]]; then
    if getent group docker >/dev/null; then
      usermod -aG docker "$ADMIN_USER"
      ok "$ADMIN_USER fait partie du groupe docker"
    else
      warn "Le groupe docker n'existe pas encore (lancez 01-base.sh), ADMIN_IN_DOCKER_GROUP ignoré."
    fi
  fi

  log "Clé SSH de $ADMIN_USER"
  collect_admin_keys
  local key
  for key in "${ADMIN_KEYS[@]}"; do
    install_pubkey "$ADMIN_USER" "$key"
  done

  [[ -n "$(keys_in_file "$(user_home "$ADMIN_USER")/.ssh/authorized_keys")" ]] \
    || fail "Aucune clé valide dans authorized_keys de $ADMIN_USER."

  log "Étape 02 terminée"
  echo "  Prochaine étape : bash 03-deploy.sh"
}

main "$@"
