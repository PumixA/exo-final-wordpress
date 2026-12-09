#!/usr/bin/env bash
# =============================================================================
# 03-deploy.sh : utilisateur de déploiement (SANS sudo, AVEC docker) + sa clé
# =============================================================================
# - crée l'utilisateur DEPLOY_USER (nom défini dans server.env), sans mot de passe
# - l'ajoute au groupe docker, et s'assure qu'il n'est PAS dans le groupe sudo
# - installe SA clé publique, qui doit être DIFFÉRENTE de celle de l'admin
#
# Générer la clé sur votre machine (pas sur le serveur) :
#   ssh-keygen -t ed25519 -C "linode_cours_gitlab" -f ~/.ssh/id_ed25519_linode_deploy -N ""
# puis fournir le contenu du fichier .pub (collé à l'écran) ou DEPLOY_PUBKEY_FILE.
#
# Usage : bash 03-deploy.sh       (nécessite 01-base.sh et 02-admin.sh)
# Idempotent : relançable sans risque.
#
# Rappel : le groupe docker équivaut à root sur la machine. La clé privée de
# deploy ne doit servir qu'à la pipeline (secret CI), jamais à une personne.
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

# Remplit DEPLOY_KEY (une ligne de clé publique) ; vide si aucune n'est fournie
collect_deploy_key() {
  DEPLOY_KEY=""
  local line
  if [[ -n "${DEPLOY_PUBKEY_FILE:-}" ]]; then
    [[ -r "$DEPLOY_PUBKEY_FILE" ]] || fail "Fichier de clé illisible : $DEPLOY_PUBKEY_FILE"
    DEPLOY_KEY="$(keys_in_file "$DEPLOY_PUBKEY_FILE" | head -n1)"
    [[ -n "$DEPLOY_KEY" ]] || fail "Aucune clé publique valide dans $DEPLOY_PUBKEY_FILE"
  elif [[ -n "${DEPLOY_PUBKEY:-}" ]]; then
    valid_pubkey "$DEPLOY_PUBKEY" || fail "DEPLOY_PUBKEY n'est pas une clé publique valide."
    DEPLOY_KEY="$DEPLOY_PUBKEY"
  elif [[ -t 0 && "${ASSUME_YES:-0}" != "1" ]]; then
    if [[ -n "$(keys_in_file "$(user_home "$DEPLOY_USER")/.ssh/authorized_keys")" ]]; then
      if ! confirm "$DEPLOY_USER a déjà une clé SSH. En ajouter une autre ?" n; then return 0; fi
    fi
    echo "  Collez la clé PUBLIQUE de $DEPLOY_USER (différente de celle de $ADMIN_USER)."
    while true; do
      read -r -p "  Clé publique (ssh-ed25519 AAAA...) : " line
      if ! valid_pubkey "$line"; then warn "Clé invalide, recommencez."; continue; fi
      if user_key_blobs "$ADMIN_USER" | grep -qxF -- "$(key_blob "$line")"; then
        warn "Cette clé est celle de $ADMIN_USER. Générez une clé distincte pour $DEPLOY_USER."
        continue
      fi
      DEPLOY_KEY="$line"
      break
    done
  fi
}

main() {
  need_root
  load_env
  valid_user "$DEPLOY_USER" || fail "DEPLOY_USER invalide : '$DEPLOY_USER'"
  [[ "$DEPLOY_USER" != "$ADMIN_USER" ]] || fail "DEPLOY_USER et ADMIN_USER doivent être différents."
  getent group docker >/dev/null || fail "Le groupe docker n'existe pas : lancez d'abord 01-base.sh."
  id "$ADMIN_USER" &>/dev/null || fail "L'utilisateur $ADMIN_USER n'existe pas : lancez d'abord 02-admin.sh."

  log "Utilisateur de déploiement : $DEPLOY_USER"
  create_user "$DEPLOY_USER"

  usermod -aG docker "$DEPLOY_USER"
  ok "$DEPLOY_USER fait partie du groupe docker"

  # Jamais de sudo pour deploy
  if id -nG "$DEPLOY_USER" | tr ' ' '\n' | grep -qx sudo; then
    gpasswd -d "$DEPLOY_USER" sudo >/dev/null
    warn "$DEPLOY_USER a été retiré du groupe sudo"
  fi
  if grep -rqsE "^[[:space:]]*${DEPLOY_USER}[[:space:]]" /etc/sudoers /etc/sudoers.d 2>/dev/null; then
    warn "Une règle sudoers mentionne $DEPLOY_USER : vérifiez /etc/sudoers et /etc/sudoers.d/"
  fi
  ok "$DEPLOY_USER n'a pas de droits sudo"

  log "Clé SSH de $DEPLOY_USER"
  collect_deploy_key
  # Refus AVANT toute installation si la clé fournie est celle de l'admin
  if [[ -n "$DEPLOY_KEY" ]] && user_key_blobs "$ADMIN_USER" | grep -qxF -- "$(key_blob "$DEPLOY_KEY")"; then
    fail "La clé fournie pour $DEPLOY_USER est la même que celle de $ADMIN_USER. Générez une clé distincte."
  fi
  local opts=""
  [[ "${DEPLOY_KEY_RESTRICT:-no}" == "yes" ]] && opts="restrict"

  if [[ -n "$DEPLOY_KEY" ]]; then
    install_pubkey "$DEPLOY_USER" "$DEPLOY_KEY" "$opts"
  else
    ok "Aucune nouvelle clé fournie, on conserve celles déjà installées"
  fi

  [[ -n "$(keys_in_file "$(user_home "$DEPLOY_USER")/.ssh/authorized_keys")" ]] \
    || fail "$DEPLOY_USER n'a aucune clé SSH. Relancez avec DEPLOY_PUBKEY_FILE=/chemin/cle.pub (ou en mode interactif)."

  assert_distinct_keys "$ADMIN_USER" "$DEPLOY_USER"
  ok "Les clés de $ADMIN_USER et $DEPLOY_USER sont bien différentes"

  log "Étape 03 terminée"
  echo "  Prochaine étape : bash 04-harden.sh   (ATTENTION : change le port SSH)"
}

main "$@"
