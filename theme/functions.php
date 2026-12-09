<?php
// Charge la feuille de style du thème.
add_action('wp_enqueue_scripts', function () {
    wp_enqueue_style('exo-final', get_stylesheet_uri(), [], wp_get_theme()->get('Version'));
});

// Code de suivi Matomo (serveur 2), ajouté en bas de chaque page par le hook wp_footer.
add_action('wp_footer', function () {
    ?>
<!-- Matomo -->
<script>
  var _paq = window._paq = window._paq || [];
  _paq.push(['trackPageView']);
  _paq.push(['enableLinkTracking']);
  (function() {
    var u="//matomo.melvin-delorme.fr/";
    _paq.push(['setTrackerUrl', u+'matomo.php']);
    _paq.push(['setSiteId', '1']);
    var d=document, g=d.createElement('script'), s=d.getElementsByTagName('script')[0];
    g.async=true; g.src=u+'matomo.js'; s.parentNode.insertBefore(g,s);
  })();
</script>
<!-- End Matomo Code -->
    <?php
});

// DÉFAUT VOLONTAIRE (démonstration SonarQube) : mot de passe en dur et hachage MD5.
$db_password = 'admin123';
function exo_final_empreinte($texte) {
    return md5($texte);
}
