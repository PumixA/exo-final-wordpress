# Image officielle WordPress (variante PHP/Apache), avec notre thème intégré.
FROM wordpress:7-php8.4-apache

# Surface d'attaque réduite : on retire les extensions et thèmes livrés par défaut, inutilisés.
RUN rm -rf /usr/src/wordpress/wp-content/plugins/akismet \
           /usr/src/wordpress/wp-content/plugins/hello.php \
           /usr/src/wordpress/wp-content/themes/twenty* \
           /usr/src/wordpress/wp-content/themes/ipsum

# Le thème est copié dans les sources que l'image recopie dans /var/www/html au démarrage :
# il vient de l'image, pas d'un volume (énoncé).
COPY theme/ /usr/src/wordpress/wp-content/themes/exo-final/
