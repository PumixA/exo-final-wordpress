<!DOCTYPE html>
<html <?php language_attributes(); ?>>
<head>
    <meta charset="<?php bloginfo('charset'); ?>">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <?php wp_head(); /* obligatoire : WordPress et les extensions y ajoutent leur code */ ?>
</head>
<body <?php body_class(); ?>>
<header>
    <h1><a href="<?php echo esc_url(home_url('/')); ?>"><?php bloginfo('name'); ?></a></h1>
    <p class="bandeau">Version 1 du thème, déployée par la pipeline</p>
</header>
<main>
<?php if (have_posts()) : while (have_posts()) : the_post(); ?>
    <article>
        <h2><a href="<?php the_permalink(); ?>"><?php the_title(); ?></a></h2>
        <?php the_content(); ?>
    </article>
<?php endwhile; else : ?>
    <p>Aucun article pour l'instant.</p>
<?php endif; ?>
</main>
<?php wp_footer(); /* obligatoire : le code de suivi Matomo (étape 2) passera par ici */ ?>
</body>
</html>
