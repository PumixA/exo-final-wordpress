<?php
// Charge la feuille de style du thème.
add_action('wp_enqueue_scripts', function () {
    wp_enqueue_style('exo-final', get_stylesheet_uri(), [], wp_get_theme()->get('Version'));
});
