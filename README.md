# Exo final : WordPress déployé par pipeline, suivi par Matomo, analysé par SonarQube

Un thème WordPress versionné ici, analysé par SonarQube puis déployé automatiquement sur le serveur 1 à chaque `git push` ; les visites du site sont mesurées par Matomo sur le serveur 2.

- Site : https://wp.melvin-delorme.fr
- Matomo : https://matomo.melvin-delorme.fr
- SonarQube : https://sonar.melvin-delorme.fr

## Schéma

```
  Dépôt GitHub (thème, Dockerfile, docker-compose.yml, Caddyfile)
        │ git push sur main
        ▼
  Pipeline GitHub Actions (runner hébergé par GitHub)
        │   0. analyse du thème ──────────────► SonarQube (serveur 2)
        │      quality gate en échec : la pipeline s'arrête, rien n'est déployé
        │ SSH en « deploy », à travers Cloudflare Tunnel (jeton d'accès Cloudflare + clé dédiée)
        │   1. envoi : docker-compose.yml, Caddyfile, Dockerfile, theme/
        │   2. déploiement : docker compose up -d --build -V
        │   3. vérification : le site répond avec le thème
        ▼
  SERVEUR 1 (srv1)                            SERVEUR 2 (srv2)
  ┌────────────────────────────────┐          ┌──────────────────────────────┐
  │ Caddy (80/443, HTTPS)          │          │ Caddy (80/443, HTTPS)        │
  │  └─ wp.melvin-delorme.fr       │          │  ├─ matomo.melvin-delorme.fr │
  │      WordPress + thème         │          │  │   Matomo + MariaDB        │
  │      MariaDB (réseau interne)  │          │  └─ sonar.melvin-delorme.fr  │
  │                                │          │      SonarQube + PostgreSQL  │
  └────────────────────────────────┘          └──────────────────────────────┘
        ▲                                             ▲
        └──────── Cloudflare (DNS, HTTPS, tunnels) ───┘
                          ▲
             Visiteurs : le navigateur envoie la visite à Matomo (code de suivi du thème)
```

Les deux serveurs sont des VM Debian 13 auto-hébergées, sans IP publique : chacune ouvre un **tunnel Cloudflare** (connexion sortante), aucun port n'est ouvert vers elles. Leur configuration de base (utilisateurs `admin` et `deploy`, SSH sur le port 2847 par clé uniquement, UFW, Fail2ban, Docker) vient des scripts `install_server`.

## Contenu du dépôt

| Fichier | Rôle |
|---|---|
| `theme/` | thème « Exo Final » (`style.css`, `index.php`, `functions.php` avec le code de suivi Matomo) |
| `Dockerfile` | image officielle `wordpress:7-php8.4-apache` + thème + traduction française, sans extensions ni thèmes par défaut |
| `docker-compose.yml` | serveur 1 : Caddy, WordPress, MariaDB |
| `Caddyfile` | serveur 1 : HTTPS, `xmlrpc.php` fermé, mot de passe HTTP devant `/wp-admin` et `/wp-login.php` |
| `.github/workflows/deploy.yml` | la pipeline de déploiement (unique) |
| `sonar-project.properties` | analyse SonarQube : projet `exo-final-theme`, seul le dossier `theme/` est analysé |
| `serveur2/` | serveur 2 : `docker-compose.yml` (Caddy, Matomo + MariaDB, SonarQube Community + PostgreSQL) et `Caddyfile` |
| `.env.exemple`, `serveur2/.env.exemple` | modèles des fichiers `.env`, qui n'existent que sur les serveurs |

## Déploiement

### Serveur 1 : automatique

Chaque `push` sur `main` lance `.github/workflows/deploy.yml` :

0. analyse du thème par SonarQube (scanner officiel en conteneur) : si le quality gate « Exo final » échoue, la pipeline s'arrête là et rien n'est déployé ;
1. installation de `cloudflared` (dépôt officiel Cloudflare) sur le runner ;
2. connexion SSH à `deploy@ssh-srv1.melvin-delorme.fr` à travers le tunnel (empreinte du serveur vérifiée) ;
3. envoi de `docker-compose.yml`, `Caddyfile`, `Dockerfile` et `theme/` dans `~/exo-final-wordpress` (jamais le `.env`) ;
4. `docker compose pull --ignore-buildable`, `docker compose build --pull`, puis `docker compose up -d --build -V` : images à jour, et `-V` recrée le volume anonyme de WordPress pour que le nouveau thème remplace l'ancien ;
5. vérification : `https://wp.melvin-delorme.fr/` doit répondre avec le thème `exo-final`.

Aucune image n'est publiée dans un registry : c'est le Docker du serveur qui construit l'image.

### Serveur 1 : première installation

Sur un serveur neuf, une seule fois : créer `~/exo-final-wordpress/.env` (modèle `.env.exemple`, droits `600`), lancer la pipeline, puis terminer l'installation de WordPress dans le navigateur et activer le thème « Exo Final ».

### Serveur 2 : à la main

Pas de pipeline pour Matomo. En `deploy` sur le serveur 2 : copier `serveur2/docker-compose.yml` et `serveur2/Caddyfile` dans `~/matomo`, créer `~/matomo/.env` (modèle `serveur2/.env.exemple`), puis `docker compose up -d`. Après l'installation dans le navigateur :

```bash
docker compose exec -u www-data matomo ./console config:set "General.assume_secure_protocol=1"
docker compose exec -u www-data matomo ./console config:set "General.force_ssl=1"
docker compose exec -u www-data matomo ./console config:set 'General.proxy_client_headers[]="HTTP_CF_CONNECTING_IP"'
```

## Réinitialiser un serveur

Toute la configuration se rejoue depuis un serveur Debian vierge (seul `root` avec une clé SSH), avec les scripts de `scripts/`, dans cet ordre, en root :

| Ordre | Script | Rôle |
|---|---|---|
| 1 | `01-base.sh` | mise à jour, paquets, mises à jour de sécurité automatiques, Docker et Compose |
| 2 | `02-admin.sh` | `admin` (sudo) et sa clé ; demande le mot de passe sudo |
| 3 | `03-deploy.sh` | `deploy` (groupe docker, sans sudo) et sa propre clé |
| 4 | `03a-reseau.sh` | coupe LLMNR et mDNS (port 5355) |
| 4 bis | `03c-sonarqube-systeme.sh` | serveur 2 seulement : `vm.max_map_count` et `fs.file-max` pour SonarQube |
| 5 | `03b-tunnel.sh < jeton` | connecteur Cloudflare Tunnel ; avant 04, car l'accès SSH passe ensuite par le tunnel |
| 6 | `04-harden.sh` | UFW, Fail2ban, SSH sur 2847 (étape la plus risquée, en dernier) |
| 7 | `05-verify.sh` | contrôles (en `admin`, avec sudo) |

Puis, selon le serveur :

- **Serveur 1** : mettre à jour le secret `SRV1_KNOWN_HOSTS` (nouvelle empreinte), créer `~/exo-final-wordpress/.env`, lancer la pipeline, puis en `deploy` : `bash 10-wordpress.sh <e-mail> < mot-de-passe-admin` (installation de WordPress et activation du thème par WP-CLI). Le contenu (articles) est perdu, le thème revient.
- **Serveur 2** : copier `serveur2/` et `.env` dans `~/matomo`, `bash 10-matomo.sh` (démarre Matomo et SonarQube), terminer l'installation de Matomo dans le navigateur, puis relancer `bash 10-matomo.sh` (réglages HTTPS). Ensuite, depuis une machine avec `curl` et `jq` : `SONAR_HOST_URL=… bash 11-sonarqube.sh < mot-de-passe-admin > jeton` (mot de passe admin par défaut changé, projet, quality gate, jeton), puis mettre le jeton dans le secret `SONAR_TOKEN`.

## Secrets

Aucun secret dans ce dépôt.

**Secrets GitHub** (Settings → Secrets and variables → Actions) :

| Nom | Rôle |
|---|---|
| `DEPLOY_SSH_KEY` | clé privée SSH de l'utilisateur `deploy` (dédiée à la pipeline) |
| `SRV1_KNOWN_HOSTS` | empreinte SSH du serveur 1 (refuse un faux serveur) |
| `CF_ACCESS_CLIENT_ID` | identifiant du jeton d'accès Cloudflare de la pipeline |
| `CF_ACCESS_CLIENT_SECRET` | secret du jeton d'accès Cloudflare de la pipeline |
| `SONAR_HOST_URL` | adresse de SonarQube |
| `SONAR_TOKEN` | jeton d'analyse SonarQube, limité au projet du thème |

**Fichiers `.env` sur les serveurs** (droits `600`, jamais versionnés) :

| Serveur | Variables |
|---|---|
| 1 | `DOMAINE_WP`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `DB_ROOT_PASSWORD`, `WP_LOGIN_USER`, `WP_LOGIN_HASH` |
| 2 | `DOMAINE_MATOMO`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `DB_ROOT_PASSWORD`, `DOMAINE_SONAR`, `SONAR_DB_NAME`, `SONAR_DB_USER`, `SONAR_DB_PASSWORD` |

## Sécurité

- Bases de données sur un réseau Docker interne, jamais exposées ; seul Caddy écoute sur 80 et 443.
- SSH : port 2847, clés uniquement, `root` interdit ; `deploy` sans sudo, avec sa propre clé ; le SSH n'est joignable qu'avec un jeton d'accès Cloudflare.
- WordPress : `xmlrpc.php` fermé, mot de passe HTTP devant l'administration, `DISALLOW_FILE_MODS` (le code ne vient que du dépôt), mises à jour par les images.
- Matomo : HTTPS forcé, adresses IP des visiteurs masquées.
- SonarQube : mot de passe administrateur par défaut changé ; quality gate « Exo final » (sécurité A, fiabilité A, 100 % des hotspots revus, plus les conditions « Clean as You Code ») qui bloque le déploiement.
