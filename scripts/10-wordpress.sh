#!/usr/bin/env bash
# =============================================================================
# 10-wordpress.sh : installe WordPress et active le thème, sans navigateur
# =============================================================================
# À lancer en « deploy » sur le serveur 1, APRÈS le premier passage de la
# pipeline (les conteneurs tournent, mais WordPress n'est pas encore installé).
# Utilise WP-CLI (image officielle wordpress:cli), branché sur le conteneur
# WordPress : mêmes fichiers, même réseau interne vers MariaDB.
#
# Usage : bash 10-wordpress.sh <e-mail-admin> < fichier-du-mot-de-passe
#   Le mot de passe de l'administrateur WordPress est lu sur l'entrée standard.
# Idempotent : si WordPress est déjà installé, seul le thème est vérifié.
# =============================================================================
set -Eeuo pipefail

DOSSIER="$HOME/exo-final-wordpress"
ADMIN="melvin"
TITRE="Exo final - Melvin"
EMAIL="${1:?Usage : bash 10-wordpress.sh <e-mail-admin> < fichier-du-mot-de-passe}"

# Mot de passe lu tout de suite, avant tout appel à Docker (rien d'autre ne doit lire l'entrée).
read -r mdp || true

cd "$DOSSIER"
set -a; . ./.env; set +a                       # DOMAINE_WP, DB_*

conteneur=$(docker compose ps -q wordpress)
[[ -n "$conteneur" ]] || { echo "Le conteneur WordPress ne tourne pas : lancez d'abord la pipeline."; exit 1; }
reseau=$(docker inspect -f '{{range $n, $v := .NetworkSettings.Networks}}{{println $n}}{{end}}' "$conteneur" | grep '_base$')

# WP-CLI dans un conteneur jetable : fichiers du conteneur WordPress (--volumes-from),
# réseau interne (accès à MariaDB), utilisateur www-data (uid 33 de l'image WordPress).
wp() {
  docker run --rm --user 33:33 -e HOME=/tmp \
    --volumes-from "$conteneur" --network "$reseau" \
    -e WORDPRESS_DB_HOST=db -e WORDPRESS_DB_NAME="$DB_NAME" \
    -e WORDPRESS_DB_USER="$DB_USER" -e WORDPRESS_DB_PASSWORD="$DB_PASSWORD" \
    wordpress:cli-php8.4 wp "$@"
}

echo "==> Droits du volume des médias"
# Docker crée le volume nommé « uploads » au nom de root : WordPress (www-data) ne pourrait pas y écrire.
docker compose exec -T -u root wordpress chown www-data:www-data /var/www/html/wp-content/uploads
echo "  ✔ wp-content/uploads appartient à www-data"

echo "==> Installation de WordPress"
if wp core is-installed 2>/dev/null; then
  echo "  ✔ Déjà installé"
else
  [[ ${#mdp} -ge 12 ]] || { echo "Mot de passe absent ou trop court (12 caractères minimum)."; exit 1; }
  wp core install --url="https://$DOMAINE_WP" --title="$TITRE" \
    --admin_user="$ADMIN" --admin_password="$mdp" --admin_email="$EMAIL" \
    --locale=fr_FR --skip-email
  echo "  ✔ Installé (administrateur : $ADMIN)"
fi

unset mdp

echo "==> Langue et thème"
wp site switch-language fr_FR
wp theme activate exo-final

echo "==> Vérification"
if curl -fsS "https://$DOMAINE_WP/" | grep -q "themes/exo-final/"; then
  echo "  ✔ https://$DOMAINE_WP répond avec le thème exo-final"
else
  echo "  ✘ Le site ne répond pas avec le thème"; exit 1
fi
