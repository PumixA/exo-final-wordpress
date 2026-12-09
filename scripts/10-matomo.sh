#!/usr/bin/env bash
# =============================================================================
# 10-matomo.sh : démarre le serveur 2 (Matomo, SonarQube) et applique le réglage HTTPS de Matomo
# =============================================================================
# À lancer en « deploy » sur le serveur 2, dans ~/matomo (docker-compose.yml,
# Caddyfile et .env déjà présents).
#   1er passage : démarre les conteneurs ; terminer ensuite l'installation dans
#                 le navigateur (https://<domaine>), puis relancer ce script.
#   2e passage  : Matomo est installé : réglages HTTPS derrière Caddy et Cloudflare.
# Idempotent : relançable sans risque.
# =============================================================================
set -Eeuo pipefail
cd "$HOME/matomo"
set -a; . ./.env; set +a                       # DOMAINE_MATOMO

echo "==> Conteneurs"
docker compose pull -q
docker compose up -d
docker compose ps --format '  {{.Service}} : {{.State}}'

console() { docker compose exec -T -u www-data matomo ./console "$@"; }

echo "==> Réglages HTTPS"
if ! docker compose exec -T matomo grep -q '^\[database\]' /var/www/html/config/config.ini.php 2>/dev/null; then
  echo "  ! Matomo n'est pas encore installé : terminez l'installation sur https://$DOMAINE_MATOMO, puis relancez ce script."
  exit 0
fi
console config:set "General.assume_secure_protocol=1"      # Matomo sait qu'il est servi en HTTPS
console config:set "General.force_ssl=1"                   # http:// redirigé vers https://
if ! docker compose exec -T matomo grep -q 'HTTP_CF_CONNECTING_IP' /var/www/html/config/config.ini.php; then
  console config:set 'General.proxy_client_headers[]="HTTP_CF_CONNECTING_IP"'   # vraie adresse du visiteur
fi
echo "  ✔ Matomo prêt sur https://$DOMAINE_MATOMO"
