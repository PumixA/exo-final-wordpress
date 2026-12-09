#!/usr/bin/env bash
# =============================================================================
# 05-verify.sh : vérifie que le serveur est conforme (✔ / ✘)
# =============================================================================
# Lecture seule : ne modifie rien. Retourne un code d'erreur non nul si au
# moins un contrôle échoue (pratique dans un script ou une pipeline).
#
# Usage : sudo bash 05-verify.sh        (à lancer une fois reconnecté en admin)
# Variable : VERIFY_DOCKER_RUN=no pour ne pas lancer le conteneur hello-world
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

PASS=0
FAILED=0

# check "libellé" commande [arguments...]
check() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then
    printf '\033[1;32m  ✔ %s\033[0m\n' "$label"
    PASS=$((PASS + 1))
  else
    printf '\033[1;31m  ✘ %s\033[0m\n' "$label"
    FAILED=$((FAILED + 1))
  fi
}
not() { ! "$@"; }

# --- Petits tests réutilisables ------------------------------------------------
listening()  { ss -tln | grep -qE "[:.]$1[[:space:]]"; }
sshd_val()   { sshd -T 2>/dev/null | awk -v k="$1" '$1==k {$1=""; sub(/^ /,""); print}'; }
in_group()   { id -nG "$1" | tr ' ' '\n' | grep -qx "$2"; }
has_keys()   { [[ -n "$(keys_in_file "$(user_home "$1")/.ssh/authorized_keys")" ]]; }
mode_is()    { [[ "$(stat -c %a "$1")" == "$2" ]]; }
sshd_single_port() { [[ "$(sshd_val port)" == "$SSH_PORT" ]]; }
sshd_root_no()     { [[ "$(sshd_val permitrootlogin)" == "no" ]]; }
sshd_pass_no()     { [[ "$(sshd_val passwordauthentication)" == "no" ]]; }
sshd_allows()      { sshd_val allowusers | tr ' ' '\n' | grep -qx "$1"; }
ufw_active()       { ufw status | grep -q "Status: active"; }
ufw_has_ssh()      { ufw status | awk -v r="${SSH_PORT}/tcp" '$1==r && /ALLOW/ {f=1} END{exit !f}'; }
ufw_old_ssh()      { ufw status | awk '($1=="22" || $1=="22/tcp" || $1=="OpenSSH") && /ALLOW/ {f=1} END{exit !f}'; }
f2b_port_ok()      { grep -qE "^port[[:space:]]*=[[:space:]]*${SSH_PORT}[[:space:]]*$" /etc/fail2ban/jail.local; }
f2b_jail_ok()      { fail2ban-client status sshd; }
sudo_denied()      { sudo -l -U "$1" 2>&1 | grep -qi "not allowed"; }
apt_conf_is()      { local v=""; eval "$(apt-config shell v "$1")"; [[ "$v" == "$2" ]]; }
as_user()          { runuser -u "$1" -- "${@:2}"; }
distinct_keys() {
  local blob
  while IFS= read -r blob; do
    [[ -n "$blob" ]] || continue
    if user_key_blobs "$DEPLOY_USER" | grep -qxF -- "$blob"; then return 1; fi
  done < <(user_key_blobs "$ADMIN_USER")
  return 0
}

main() {
  need_root
  load_env

  log "SSH"
  check "sshd écoute sur le port $SSH_PORT"            listening "$SSH_PORT"
  check "sshd n'écoute plus sur le port 22"             not listening 22
  check "Un seul port SSH configuré ($SSH_PORT)"        sshd_single_port
  check "Connexion root interdite"                      sshd_root_no
  check "Connexion par mot de passe interdite"          sshd_pass_no
  check "$ADMIN_USER autorisé en SSH"                   sshd_allows "$ADMIN_USER"
  check "$DEPLOY_USER autorisé en SSH"                  sshd_allows "$DEPLOY_USER"

  log "Pare-feu UFW"
  check "UFW actif"                                     ufw_active
  check "Port $SSH_PORT/tcp ouvert"                     ufw_has_ssh
  check "Ancien port 22 fermé"                          not ufw_old_ssh

  log "Fail2ban"
  check "Service fail2ban actif"                        systemctl is-active --quiet fail2ban
  check "Jail sshd actif"                               f2b_jail_ok
  check "Jail sshd configuré sur le port $SSH_PORT"     f2b_port_ok

  log "Mises à jour automatiques"
  check "Paquet unattended-upgrades installé"           dpkg -s unattended-upgrades
  check "Mises à jour automatiques activées"            apt_conf_is APT::Periodic::Unattended-Upgrade 1
  check "Timer apt-daily-upgrade actif"                 systemctl is-active --quiet apt-daily-upgrade.timer
  check "Pas de redémarrage automatique"                not apt_conf_is Unattended-Upgrade::Automatic-Reboot true

  log "Docker"
  check "Service docker actif"                          systemctl is-active --quiet docker
  check "docker compose disponible"                     docker compose version

  log "Utilisateur $ADMIN_USER"
  check "$ADMIN_USER existe"                            id "$ADMIN_USER"
  check "$ADMIN_USER est dans le groupe sudo"           in_group "$ADMIN_USER" sudo
  check "$ADMIN_USER a une clé SSH valide"              has_keys "$ADMIN_USER"
  check "Dossier .ssh de $ADMIN_USER en 700"                  mode_is "$(user_home "$ADMIN_USER")/.ssh" 700
  check "authorized_keys de $ADMIN_USER en 600"         mode_is "$(user_home "$ADMIN_USER")/.ssh/authorized_keys" 600

  log "Utilisateur $DEPLOY_USER"
  check "$DEPLOY_USER existe"                           id "$DEPLOY_USER"
  check "$DEPLOY_USER est dans le groupe docker"        in_group "$DEPLOY_USER" docker
  check "$DEPLOY_USER n'est PAS dans le groupe sudo"    not in_group "$DEPLOY_USER" sudo
  check "$DEPLOY_USER n'a aucun droit sudo"             sudo_denied "$DEPLOY_USER"
  check "$DEPLOY_USER a une clé SSH valide"             has_keys "$DEPLOY_USER"
  check "Dossier .ssh de $DEPLOY_USER en 700"                 mode_is "$(user_home "$DEPLOY_USER")/.ssh" 700
  check "authorized_keys de $DEPLOY_USER en 600"        mode_is "$(user_home "$DEPLOY_USER")/.ssh/authorized_keys" 600
  check "$DEPLOY_USER lance docker sans sudo (docker ps)" as_user "$DEPLOY_USER" docker ps
  if [[ "${VERIFY_DOCKER_RUN:-yes}" == "yes" ]]; then
    check "$DEPLOY_USER lance un conteneur (hello-world)" as_user "$DEPLOY_USER" docker run --rm hello-world
  fi

  log "Séparation des clés"
  check "Clés de $ADMIN_USER et $DEPLOY_USER différentes" distinct_keys

  echo
  if (( FAILED == 0 )); then
    printf '\033[1;32mTout est conforme : %d contrôles réussis.\033[0m\n' "$PASS"
  else
    printf '\033[1;31m%d contrôle(s) en échec, %d réussi(s).\033[0m\n' "$FAILED" "$PASS"
    exit 1
  fi
}

main "$@"
