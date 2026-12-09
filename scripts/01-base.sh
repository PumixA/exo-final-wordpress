#!/usr/bin/env bash
# =============================================================================
# 01-base.sh : socle commun + mise à jour + paquets + Docker
# =============================================================================
# Ce fichier joue deux rôles :
#   1. Lancé directement (bash 01-base.sh) : il pose les questions de
#      configuration, enregistre les réponses dans server.env, met le système à
#      jour, active les mises à jour de sécurité automatiques et installe
#      Docker Engine + Docker Compose.
#   2. Chargé par les autres scripts (source 01-base.sh) : il fournit alors
#      uniquement les fonctions communes (affichage, questions, clés SSH...).
#
# Usage (en root, dans un terminal interactif : ssh -t si lancé à distance) :
#   bash 01-base.sh
#   SSH_PORT=3000 bash 01-base.sh        # valeur imposée en ligne de commande
#   ASSUME_YES=1 bash 01-base.sh         # sans question (valeurs de server.env)
#
# Idempotent : peut être relancé autant de fois que nécessaire.
# Systèmes pris en charge : Debian 12 ou plus récent.
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/server.env}"

# Options apt : jamais de question, on garde les fichiers de config existants
APT_OPTS=(-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
export DEBIAN_FRONTEND=noninteractive

# ----------------------------------------------------------------------------
# Affichage
# ----------------------------------------------------------------------------
log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m  ✔ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m  ! %s\033[0m\n' "$*" >&2; }
fail() { printf '\033[1;31mERREUR : %s\033[0m\n' "$*" >&2; exit 1; }

trap 'warn "Échec ligne ${LINENO} : ${BASH_COMMAND}"' ERR

# ----------------------------------------------------------------------------
# Contrôles et configuration
# ----------------------------------------------------------------------------
need_root() { [[ $EUID -eq 0 ]] || fail "Ce script doit être lancé en root (ou avec sudo)."; }

check_os() {
  [[ -r /etc/os-release ]] || fail "Système non identifiable."
  local id version
  id="$(. /etc/os-release && echo "${ID:-}")"
  version="$(. /etc/os-release && echo "${VERSION_ID:-0}")"
  [[ "$id" == "debian" ]] || fail "Ces scripts sont prévus pour Debian (détecté : $id)."
  (( ${version%%.*} >= 12 )) || fail "Debian 12 ou plus récent requis (détecté : $version)."
}

load_env() {
  [[ -f "$ENV_FILE" ]] || fail "Fichier de configuration introuvable : $ENV_FILE"
  set -a
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  set +a
}

# Enregistre (ou met à jour) une variable dans server.env en conservant le
# format NOM="${NOM:-valeur}" pour qu'on puisse toujours la surcharger.
env_set() {
  local key="$1" value="$2" line esc
  line="${key}=\"\${${key}:-${value}}\""
  esc="$(printf '%s' "$line" | sed -e 's/[\\&|]/\\&/g')"
  if grep -q "^${key}=" "$ENV_FILE"; then
    sed -i "s|^${key}=.*|${esc}|" "$ENV_FILE"
  else
    printf '%s\n' "$line" >> "$ENV_FILE"
  fi
}

# ----------------------------------------------------------------------------
# Validateurs
# ----------------------------------------------------------------------------
valid_user()   { [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,30}$ && "$1" != "root" ]]; }
valid_port()   { [[ "$1" =~ ^[1-9][0-9]{3,4}$ ]] && (( $1 >= 1024 && $1 <= 65535 )); }
valid_choice() { [[ "$1" == "1" || "$1" == "2" ]]; }

# Un autre programme que sshd écoute-t-il déjà sur ce port ?
port_busy_by_other() {
  local lines
  lines="$(ss -tlnp 2>/dev/null | awk -v p="$1" '$4 ~ ("[:.]" p "$")')"
  [[ -n "$lines" ]] && ! grep -q 'sshd' <<<"$lines"
}

# ----------------------------------------------------------------------------
# Questions à l'utilisateur
# ----------------------------------------------------------------------------
# ask VARIABLE "Question" "valeur par défaut" [fonction_de_validation]
#   La valeur proposée est celle déjà présente dans l'environnement (server.env
#   ou ligne de commande), sinon la valeur par défaut donnée en argument.
#   Sans terminal interactif ou avec ASSUME_YES=1 : pas de question.
ask() {
  local var="$1" question="$2" default="$3" validator="${4:-}" current answer
  current="${!var:-$default}"
  if [[ "${ASSUME_YES:-0}" == "1" || ! -t 0 ]]; then
    answer="$current"
    if [[ -n "$validator" ]] && ! "$validator" "$answer"; then
      fail "Valeur invalide pour $var : '$answer'"
    fi
  else
    while true; do
      read -r -p "$question [$current] : " answer
      answer="${answer:-$current}"
      if [[ -z "$validator" ]] || "$validator" "$answer"; then break; fi
      warn "Valeur invalide, merci de recommencer."
    done
  fi
  printf -v "$var" '%s' "$answer"
}

# ask_secret VARIABLE "Question" [longueur_minimale]   (saisie masquée)
ask_secret() {
  local var="$1" question="$2" min="${3:-12}" p1 p2
  [[ -t 0 ]] || fail "Une saisie de mot de passe est nécessaire : lancez le script dans un terminal interactif (ssh -t)."
  while true; do
    read -r -s -p "$question : " p1; echo
    read -r -s -p "Confirmez : " p2; echo
    if [[ "$p1" != "$p2" ]]; then
      warn "Les deux saisies sont différentes."
    elif (( ${#p1} < min )); then
      warn "Mot de passe trop court (minimum $min caractères)."
    else
      break
    fi
  done
  printf -v "$var" '%s' "$p1"
}

# confirm "Question" DEFAUT(o|n) [RESULTAT_SI_ASSUME_YES(o|n)]
#   Retourne 0 si la réponse est "oui".
#   ASSUME_YES=1 : renvoie le 3e argument (par défaut = DEFAUT).
#   Sans terminal : renvoie DEFAUT.
confirm() {
  local question="$1" default="${2:-n}" assume="${3:-${2:-n}}" answer hint
  if [[ "${ASSUME_YES:-0}" == "1" ]]; then
    if [[ "$assume" == "o" ]]; then return 0; else return 1; fi
  fi
  if [[ ! -t 0 ]]; then
    if [[ "$default" == "o" ]]; then return 0; else return 1; fi
  fi
  if [[ "$default" == "o" ]]; then hint="[O/n]"; else hint="[o/N]"; fi
  read -r -p "$question $hint " answer
  answer="${answer:-$default}"
  if [[ "${answer,,}" =~ ^(o|oui|y|yes)$ ]]; then return 0; else return 1; fi
}

# ----------------------------------------------------------------------------
# Fichiers
# ----------------------------------------------------------------------------
# write_if_changed DESTINATION [MODE] < contenu
#   Écrit le fichier seulement s'il est différent. Retourne 0 si modifié,
#   1 si identique (à utiliser dans un "if").
write_if_changed() {
  local dest="$1" mode="${2:-644}" tmp
  tmp="$(mktemp)"
  cat > "$tmp"
  if [[ -f "$dest" ]] && cmp -s "$tmp" "$dest"; then
    rm -f "$tmp"
    return 1
  fi
  install -m "$mode" "$tmp" "$dest"
  rm -f "$tmp"
  return 0
}

# ----------------------------------------------------------------------------
# Utilisateurs et clés SSH
# ----------------------------------------------------------------------------
create_user() {
  local user="$1"
  if id "$user" &>/dev/null; then
    ok "L'utilisateur $user existe déjà"
  else
    adduser --disabled-password --gecos "" "$user" >/dev/null
    ok "Utilisateur $user créé"
  fi
}

user_home() { getent passwd "$1" | cut -d: -f6; }

# Extrait le type + la clé + le commentaire d'une ligne (ignore les options)
key_clean() {
  awk '{for(i=1;i<NF;i++) if ($i ~ /^(ssh-|ecdsa-|sk-)/) {
         o=$i; for(j=i+1;j<=NF;j++) o=o" "$j; print o; exit}}' <<<"$1"
}
# Extrait uniquement la partie base64 de la clé (sert d'identifiant)
key_blob() {
  awk '{for(i=1;i<NF;i++) if ($i ~ /^(ssh-|ecdsa-|sk-)/) {print $(i+1); exit}}' <<<"$1"
}
valid_pubkey() {
  local clean tmp rc=0
  clean="$(key_clean "$1")"
  [[ -n "$clean" ]] || return 1
  tmp="$(mktemp)"
  printf '%s\n' "$clean" > "$tmp"
  ssh-keygen -l -f "$tmp" >/dev/null 2>&1 || rc=1
  rm -f "$tmp"
  return $rc
}
key_fingerprint() {
  local tmp
  tmp="$(mktemp)"
  key_clean "$1" > "$tmp"
  ssh-keygen -l -f "$tmp" 2>/dev/null | awk '{print $2}'
  rm -f "$tmp"
}

# Affiche les clés valides d'un fichier authorized_keys (une par ligne)
keys_in_file() {
  local file="$1" line
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ -z "${line//[[:space:]]/}" || "$line" =~ ^[[:space:]]*# ]]; then continue; fi
    if valid_pubkey "$line"; then key_clean "$line"; fi
  done < "$file"
}

# Parties base64 de toutes les clés d'un utilisateur
user_key_blobs() {
  local user="$1" line
  keys_in_file "$(user_home "$user")/.ssh/authorized_keys" | while IFS= read -r line; do
    key_blob "$line"
  done
}

# install_pubkey UTILISATEUR "ligne de clé publique" [options]
#   Ajoute la clé à ~/.ssh/authorized_keys si elle n'y est pas déjà.
install_pubkey() {
  local user="$1" line="$2" opts="${3:-}" home group file blob clean
  home="$(user_home "$user")"
  group="$(id -gn "$user")"
  file="$home/.ssh/authorized_keys"
  install -d -m 700 -o "$user" -g "$group" "$home/.ssh"
  [[ -f "$file" ]] || install -m 600 -o "$user" -g "$group" /dev/null "$file"
  # garantit un retour à la ligne final avant d'ajouter
  if [[ -s "$file" && -n "$(tail -c1 "$file")" ]]; then echo >> "$file"; fi
  clean="$(key_clean "$line")"
  blob="$(key_blob "$line")"
  if grep -qF -- "$blob" "$file"; then
    ok "Clé déjà présente pour $user"
  else
    printf '%s%s\n' "${opts:+$opts }" "$clean" >> "$file"
    ok "Clé ajoutée pour $user ($(key_fingerprint "$clean"))"
  fi
  chown "$user:$group" "$file"
  chmod 600 "$file"
}

# Refuse que deux utilisateurs partagent une clé
assert_distinct_keys() {
  local u1="$1" u2="$2" blob
  while IFS= read -r blob; do
    [[ -n "$blob" ]] || continue
    if user_key_blobs "$u2" | grep -qxF -- "$blob"; then
      fail "Une même clé SSH est autorisée pour $u1 ET $u2. Chaque utilisateur doit avoir sa propre clé."
    fi
  done < <(user_key_blobs "$u1")
}

# ============================================================================
# À partir d'ici : étapes exécutées seulement si le fichier est lancé
# directement (pas lorsqu'il est chargé par un autre script).
# ============================================================================
configure() {
  log "Configuration (Entrée = valeur proposée entre crochets)"
  ask ADMIN_USER  "Nom de l'utilisateur administrateur"      "admin"  valid_user
  ask DEPLOY_USER "Nom de l'utilisateur de déploiement"      "deploy" valid_user
  [[ "$ADMIN_USER" != "$DEPLOY_USER" ]] || fail "Les noms admin et deploy doivent être différents."
  ask SSH_PORT    "Port SSH (1024-65535, pas 22)"            "2847"   valid_port
  if port_busy_by_other "$SSH_PORT"; then
    fail "Le port $SSH_PORT est déjà utilisé par un autre programme."
  fi

  env_set ADMIN_USER  "$ADMIN_USER"
  env_set DEPLOY_USER "$DEPLOY_USER"
  env_set SSH_PORT    "$SSH_PORT"

  echo
  echo "  Administrateur : $ADMIN_USER"
  echo "  Déploiement    : $DEPLOY_USER"
  echo "  Port SSH       : $SSH_PORT"
  echo "  (enregistré dans $ENV_FILE)"
  confirm "Continuer avec cette configuration ?" o || fail "Annulé. Relancez le script pour reconfigurer."
}

update_system() {
  log "Mise à jour du système"
  apt-get update
  apt-get "${APT_OPTS[@]}" upgrade
}

install_packages() {
  log "Installation des paquets de base"
  apt-get "${APT_OPTS[@]}" install sudo curl ca-certificates gnupg ufw fail2ban
}

# Mises à jour de sécurité automatiques (paquets Debian-Security uniquement,
# règle par défaut de /etc/apt/apt.conf.d/50unattended-upgrades).
# Pas de redémarrage automatique : 06-maintenance.sh signale quand il en faut un.
# Les images Docker ne sont PAS concernées (docker compose pull à la main).
setup_auto_updates() {
  log "Mises à jour de sécurité automatiques (unattended-upgrades)"
  apt-get "${APT_OPTS[@]}" install unattended-upgrades apt-listchanges

  write_if_changed /etc/apt/apt.conf.d/20auto-upgrades <<'EOF' || true
// Géré par 01-base.sh
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF

  write_if_changed /etc/apt/apt.conf.d/52unattended-upgrades-local <<'EOF' || true
// Géré par 01-base.sh : jamais de redémarrage automatique
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
EOF

  systemctl enable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades >/dev/null 2>&1
  ok "Mises à jour de sécurité installées chaque jour (sans redémarrage automatique)"
}

# Installation d'après la documentation officielle :
# https://docs.docker.com/engine/install/debian/
install_docker() {
  log "Docker Engine et Docker Compose"
  if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
    ok "Déjà installés : $(docker --version) / $(docker compose version)"
  else
    local codename
    codename="$(. /etc/os-release && echo "${VERSION_CODENAME}")"
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian ${codename} stable" \
      > /etc/apt/sources.list.d/docker.list
    apt-get update
    apt-get "${APT_OPTS[@]}" install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
  systemctl enable --now docker
  ok "$(docker --version)"
  ok "$(docker compose version)"
}

main() {
  need_root
  check_os
  load_env
  configure
  update_system
  install_packages
  setup_auto_updates
  install_docker
  log "Étape 01 terminée"
  echo "  Prochaine étape : bash 02-admin.sh"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
