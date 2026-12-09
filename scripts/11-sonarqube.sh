#!/usr/bin/env bash
# =============================================================================
# 11-sonarqube.sh : configure SonarQube pour l'analyse du thème (API SonarQube)
# =============================================================================
# À lancer une fois SonarQube démarré (10-matomo.sh démarre tout le serveur 2),
# depuis n'importe quelle machine qui a curl et jq :
#   - change le mot de passe administrateur par défaut (admin/admin) s'il est encore actif
#   - crée le projet « exo-final-theme » et le quality gate « Exo final », et l'attribue
#   - génère le jeton d'analyse de la pipeline (l'ancien du même nom est révoqué)
#     et l'écrit sur la sortie standard : à ranger dans le secret GitHub SONAR_TOKEN
#
# Usage : SONAR_HOST_URL=https://sonar.exemple.fr bash 11-sonarqube.sh < mot-de-passe-admin > jeton
# Idempotent pour le projet et le quality gate.
# =============================================================================
set -Eeuo pipefail
S="${SONAR_HOST_URL:?Variable SONAR_HOST_URL manquante}"
PROJET=exo-final-theme
GATE="Exo final"
JETON=github-actions

info() { echo "$*" >&2; }                      # messages sur la sortie d'erreur : la sortie standard ne contient que le jeton

read -r mdp || true
[[ ${#mdp} -ge 12 ]] || { info "Mot de passe administrateur absent ou trop court."; exit 1; }

info "==> Attente de SonarQube"
until [[ "$(curl -s "$S/api/system/status" | jq -r .status 2>/dev/null)" == "UP" ]]; do sleep 5; done
info "  ✔ $S est prêt"

info "==> Mot de passe administrateur"
if [[ "$(curl -s -u admin:admin "$S/api/authentication/validate" | jq -r .valid)" == "true" ]]; then
  curl -sf -u admin:admin -X POST "$S/api/users/change_password" \
    --data-urlencode login=admin --data-urlencode previousPassword=admin --data-urlencode "password=$mdp"
  info "  ✔ Mot de passe par défaut remplacé"
else
  info "  ✔ Mot de passe par défaut déjà changé"
fi
A=(-sf -u "admin:$mdp")
[[ "$(curl -s -u "admin:$mdp" "$S/api/authentication/validate" | jq -r .valid)" == "true" ]] || { info "Mot de passe administrateur refusé."; exit 1; }

info "==> Projet $PROJET"
if [[ "$(curl "${A[@]}" "$S/api/projects/search?projects=$PROJET" | jq '.components | length')" == "0" ]]; then
  curl "${A[@]}" -X POST "$S/api/projects/create" --data-urlencode "project=$PROJET" \
    --data-urlencode "name=Exo final - thème WordPress" --data-urlencode "mainBranch=main" >/dev/null
  info "  ✔ Créé"
else
  info "  ✔ Existe déjà"
fi

info "==> Quality gate « $GATE »"
if ! curl -s -u "admin:$mdp" "$S/api/qualitygates/show" --get --data-urlencode "name=$GATE" | jq -e .name >/dev/null; then
  curl "${A[@]}" -X POST "$S/api/qualitygates/create" --data-urlencode "name=$GATE" >/dev/null
  info "  ✔ Créé (avec les conditions « Clean as You Code » de SonarQube)"
fi
existantes=$(curl "${A[@]}" "$S/api/qualitygates/show" --get --data-urlencode "name=$GATE" | jq -r '.conditions[].metric')
# Conditions ajoutées sur tout le code : sécurité A, fiabilité A, 100 % des hotspots revus
for c in "software_quality_security_rating GT 1" "software_quality_reliability_rating GT 1" "security_hotspots_reviewed LT 100"; do
  set -- $c
  if ! grep -qx "$1" <<<"$existantes"; then
    curl "${A[@]}" -X POST "$S/api/qualitygates/create_condition" --data-urlencode "gateName=$GATE" \
      --data-urlencode "metric=$1" --data-urlencode "op=$2" --data-urlencode "error=$3" >/dev/null
    info "  ✔ Condition ajoutée : $1 $2 $3"
  fi
done
curl "${A[@]}" -X POST "$S/api/qualitygates/select" --data-urlencode "gateName=$GATE" --data-urlencode "projectKey=$PROJET"
info "  ✔ Attribué au projet"

info "==> Jeton d'analyse « $JETON »"
curl -s -u "admin:$mdp" -X POST "$S/api/user_tokens/revoke" --data-urlencode "name=$JETON" >/dev/null || true
curl "${A[@]}" -X POST "$S/api/user_tokens/generate" --data-urlencode "name=$JETON" \
  --data-urlencode "type=PROJECT_ANALYSIS_TOKEN" --data-urlencode "projectKey=$PROJET" | jq -r .token
info "  ✔ Généré (sortie standard) : à mettre dans le secret GitHub SONAR_TOKEN"
