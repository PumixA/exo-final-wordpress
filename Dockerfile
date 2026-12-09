# Image officielle WordPress (variante PHP/Apache), avec notre thème intégré.
FROM wordpress:7-php8.4-apache

# Le thème est copié dans les sources que l'image recopie dans /var/www/html au démarrage :
# il vient de l'image, pas d'un volume (énoncé).
COPY theme/ /usr/src/wordpress/wp-content/themes/exo-final/
