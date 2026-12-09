# Image officielle WordPress (variante PHP/Apache), avec notre thème intégré.
FROM wordpress:7-php8.4-apache

# Surface d'attaque réduite : on retire les extensions et thèmes livrés par défaut, inutilisés.
RUN rm -rf /usr/src/wordpress/wp-content/plugins/akismet \
           /usr/src/wordpress/wp-content/plugins/hello.php \
           /usr/src/wordpress/wp-content/themes/twenty* \
           /usr/src/wordpress/wp-content/themes/ipsum

# Traduction française officielle, pour la version exacte de WordPress de l'image :
# elle doit venir de l'image, comme tout le code (DISALLOW_FILE_MODS, volume recréé à chaque déploiement).
RUN set -eux; \
    version=$(php -r 'include "/usr/src/wordpress/wp-includes/version.php"; echo $wp_version;'); \
    curl -fsSL -o /tmp/fr_FR.zip "https://downloads.wordpress.org/translation/core/${version}/fr_FR.zip"; \
    mkdir -p /usr/src/wordpress/wp-content/languages; \
    php -r '$z = new ZipArchive(); $z->open("/tmp/fr_FR.zip") === true || exit(1); $z->extractTo("/usr/src/wordpress/wp-content/languages"); $z->close();'; \
    rm /tmp/fr_FR.zip; \
    chown -R www-data:www-data /usr/src/wordpress/wp-content/languages

# Le thème est copié dans les sources que l'image recopie dans /var/www/html au démarrage :
# il vient de l'image, pas d'un volume (énoncé).
COPY theme/ /usr/src/wordpress/wp-content/themes/exo-final/
