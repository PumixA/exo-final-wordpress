#!/usr/bin/env bash
# =============================================================================
# 04-harden.sh : renforcement = pare-feu UFW + Fail2ban + SSH (port, root, mots de passe)
# =============================================================================
# ORDRE DES OPÉRATIONS (il est important) :
#   1. UFW        : on ouvre le NOUVEAU port SSH avant de changer quoi que ce soit
#   2. Fail2ban   : il doit surveiller le NOUVEAU port, pas le 22
#   3. SSH        : port, root interdit, mots de passe interdits (étape risquée : en dernier)
#   4. Nettoyage  : fermeture de l'ancien port 22 dans UFW, une fois SSH validé
#
# Garde-fous : refuse de continuer si admin ou deploy n'a pas de clé SSH, si le
# port est invalide ou déjà utilisé, et revient en arrière si SSH ne démarre pas
# correctement avec la nouvelle configuration.
#
# Usage : bash 04-harden.sh       (nécessite 01, 02 et 03)
# Idempotent : relançable sans risque (rien n'est refait si tout est déjà en place).
#
# GARDEZ votre session root ouverte et testez dans un SECOND terminal.
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

SSHD_MAIN="/etc/ssh/sshd_config"
SSHD_DROPIN="/etc/ssh/sshd_config.d/00-hardening.conf"

listening() { ss -tln | grep -qE "[:.]$1[[:space:]]"; }

preflight() {
  log "Contrôles préalables"
  valid_port "$SSH_PORT" || fail "SSH_PORT invalide : '$SSH_PORT' (1024-65535)"
  valid_user "$ADMIN_USER" && valid_user "$DEPLOY_USER" || fail "Noms d'utilisateurs invalides."
  local u
  for u in "$ADMIN_USER" "$DEPLOY_USER"; do
    id "$u" &>/dev/null || fail "L'utilisateur $u n'existe pas (lancez 02-admin.sh puis 03-deploy.sh)."
    [[ -n "$(keys_in_file "$(user_home "$u")/.ssh/authorized_keys")" ]] \
      || fail "$u n'a aucune clé SSH : on s'enfermerait dehors."
  done
  assert_distinct_keys "$ADMIN_USER" "$DEPLOY_USER"
  if port_busy_by_other "$SSH_PORT"; then fail "Le port $SSH_PORT est déjà utilisé par un autre programme."; fi
  if systemctl is-active --quiet ssh.socket 2>/dev/null; then
    fail "ssh.socket est actif : le changement de port passe alors par le socket systemd (cas non géré ici)."
  fi
  command -v ufw >/dev/null       || fail "ufw n'est pas installé (01-base.sh)."
  command -v fail2ban-client >/dev/null || fail "fail2ban n'est pas installé (01-base.sh)."
  ok "Tout est prêt"

  echo
  echo "  Port SSH        : $SSH_PORT  (l'ancien port 22 sera fermé)"
  echo "  Utilisateurs    : $ADMIN_USER, $DEPLOY_USER (root et mots de passe interdits)"
  echo "  Pare-feu        : $SSH_PORT/tcp, HTTP=${ALLOW_HTTP}, HTTPS=${ALLOW_HTTPS}"
  echo "  Fail2ban        : $F2B_MAXRETRY échecs / $F2B_FINDTIME -> ban $F2B_BANTIME"
  warn "Si vous utilisez le Cloud Firewall Linode, ouvrez aussi le port $SSH_PORT dedans."
  confirm "Appliquer le renforcement ?" n o || { echo "  Annulé, rien n'a été modifié."; exit 0; }
}

setup_ufw() {
  log "1/3 Pare-feu UFW"
  ufw default deny incoming  >/dev/null
  ufw default allow outgoing >/dev/null
  ufw allow "${SSH_PORT}/tcp" comment 'SSH' >/dev/null
  if [[ "$ALLOW_HTTP"  == "yes" ]]; then ufw allow 80/tcp  comment 'HTTP'  >/dev/null; fi
  if [[ "$ALLOW_HTTPS" == "yes" ]]; then ufw allow 443/tcp comment 'HTTPS' >/dev/null; fi
  ufw --force enable >/dev/null
  ufw status verbose
  warn "Docker contourne UFW pour les ports publiés par les conteneurs (-p / ports:). Ne publiez que ce qui est voulu."
}

setup_fail2ban() {
  log "2/3 Fail2ban (jail sshd sur le port $SSH_PORT)"
  local changed=1
  if write_if_changed /etc/fail2ban/jail.local 644 <<EOF
# Géré par 04-harden.sh : ne pas modifier à la main (voir server.env)
[DEFAULT]
bantime  = ${F2B_BANTIME}
findtime = ${F2B_FINDTIME}
maxretry = ${F2B_MAXRETRY}

[sshd]
enabled = true
port    = ${SSH_PORT}
EOF
  then changed=0; fi

  systemctl enable fail2ban >/dev/null 2>&1
  if (( changed == 0 )) || ! systemctl is-active --quiet fail2ban; then
    systemctl restart fail2ban
    sleep 2
    ok "Fail2ban (re)démarré"
  else
    ok "Configuration Fail2ban inchangée"
  fi
  fail2ban-client status sshd || warn "Le jail sshd ne répond pas encore : relancez 05-verify.sh dans un instant."
}

rollback_ssh() {
  local backup="$1" had_previous="$2"
  warn "Retour à la configuration SSH précédente"
  if [[ "$had_previous" == "yes" ]]; then cp "$backup" "$SSHD_DROPIN"; else rm -f "$SSHD_DROPIN"; fi
  systemctl restart ssh || true
}

setup_ssh() {
  log "3/3 Durcissement SSH"
  mkdir -p /etc/ssh/sshd_config.d

  # Le fichier principal doit charger sshd_config.d/ EN PREMIER (la 1re valeur lue l'emporte)
  if ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$SSHD_MAIN"; then
    [[ -e "${SSHD_MAIN}.bak-harden" ]] || cp "$SSHD_MAIN" "${SSHD_MAIN}.bak-harden"
    sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' "$SSHD_MAIN"
    ok "Directive Include ajoutée en tête de $SSHD_MAIN"
  fi
  # Un "Port" actif dans le fichier principal s'ajouterait au nôtre : on le commente
  if grep -qE '^[[:space:]]*Port[[:space:]]+[0-9]+' "$SSHD_MAIN"; then
    [[ -e "${SSHD_MAIN}.bak-harden" ]] || cp "$SSHD_MAIN" "${SSHD_MAIN}.bak-harden"
    sed -i -E 's/^[[:space:]]*(Port[[:space:]]+[0-9]+)/#\1/' "$SSHD_MAIN"
    ok "Directive Port désactivée dans $SSHD_MAIN"
  fi

  local backup had_previous="no"
  backup="$(mktemp)"
  if [[ -f "$SSHD_DROPIN" ]]; then cp "$SSHD_DROPIN" "$backup"; had_previous="yes"; fi

  local changed=1
  # Nommé 00-... : sshd garde la PREMIÈRE valeur rencontrée, la nôtre passe avant celles du fournisseur
  if write_if_changed "$SSHD_DROPIN" 644 <<EOF
# Géré par 04-harden.sh : ne pas modifier à la main (voir server.env)
Port ${SSH_PORT}
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
MaxAuthTries ${SSH_MAX_AUTH_TRIES}
AllowUsers ${ADMIN_USER} ${DEPLOY_USER}
EOF
  then changed=0; fi

  if ! sshd -t; then
    rollback_ssh "$backup" "$had_previous"
    rm -f "$backup"
    fail "La configuration SSH est invalide : modifications annulées."
  fi

  if (( changed == 0 )) || ! listening "$SSH_PORT"; then
    systemctl restart ssh
    sleep 1
  else
    ok "Configuration SSH inchangée"
  fi

  # Vérification de ce qui est RÉELLEMENT appliqué
  local ports
  ports="$(sshd -T | awk '$1=="port"{print $2}' | tr '\n' ' ')"
  if [[ "${ports% }" != "$SSH_PORT" ]] || ! listening "$SSH_PORT"; then
    rollback_ssh "$backup" "$had_previous"
    rm -f "$backup"
    fail "sshd n'écoute pas (uniquement) sur le port $SSH_PORT (ports configurés : ${ports:-aucun}). Retour arrière effectué."
  fi
  rm -f "$backup"
  sshd -T | grep -Ei '^(port|permitrootlogin|passwordauthentication|allowusers) ' || true
  ok "SSH écoute sur le port $SSH_PORT"
}

close_old_ssh_port() {
  log "Nettoyage : fermeture de l'ancien port 22 dans UFW"
  local rule
  for rule in "22/tcp" "22" "ssh" "OpenSSH"; do
    ufw delete allow "$rule" >/dev/null 2>&1 || true
  done
  ufw status | sed 's/^/    /'
}

main() {
  need_root
  check_os
  load_env
  preflight
  setup_ufw
  setup_fail2ban
  setup_ssh
  close_old_ssh_port

  local ip
  ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  log "Étape 04 terminée"
  echo "  ✅ NE FERMEZ PAS cette session. Dans un SECOND terminal, testez :"
  echo "     ssh -p ${SSH_PORT} -i ~/.ssh/CLE_ADMIN  ${ADMIN_USER}@${ip:-IP_SERVEUR}"
  echo "     ssh -p ${SSH_PORT} -i ~/.ssh/CLE_DEPLOY ${DEPLOY_USER}@${ip:-IP_SERVEUR} docker ps"
  echo "  Puis, connecté en ${ADMIN_USER} : sudo bash 05-verify.sh"
  echo "  En cas de blocage : console LISH du Linode, ou Rebuild."
}

main "$@"
