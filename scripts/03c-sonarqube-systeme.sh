#!/usr/bin/env bash
# =============================================================================
# 03c-sonarqube-systeme.sh : réglages du noyau exigés par SonarQube (serveur 2)
# =============================================================================
# SonarQube embarque Elasticsearch, qui refuse de démarrer si :
#   vm.max_map_count < 524288   (zones mémoire par processus)
#   fs.file-max      < 131072   (fichiers ouverts sur tout le système)
# Ces réglages se font sur la machine hôte, pas dans le conteneur, et sont
# rendus persistants dans /etc/sysctl.d/.
# Si le système a déjà une valeur plus haute (cas de Debian 13), on la garde :
# baisser une limite n'apporterait rien.
#
# Usage : bash 03c-sonarqube-systeme.sh      (en root, serveur 2 seulement)
# Idempotent : relançable sans risque.
# =============================================================================
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/01-base.sh"

FICHIER=/etc/sysctl.d/99-sonarqube.conf

# valeur à écrire : la plus grande entre l'actuelle et le minimum de SonarQube
valeur() {
  local actuelle minimum="$2"
  actuelle="$(sysctl -n "$1")"
  if (( actuelle > minimum )); then echo "$actuelle"; else echo "$minimum"; fi
}

main() {
  need_root
  log "Réglages du noyau pour SonarQube"
  local map fichiers
  map="$(valeur vm.max_map_count 524288)"
  fichiers="$(valeur fs.file-max 131072)"
  if write_if_changed "$FICHIER" 644 <<CONF
# Géré par 03c-sonarqube-systeme.sh : minimums de SonarQube (Elasticsearch)
vm.max_map_count = $map
fs.file-max = $fichiers
CONF
  then
    sysctl -q -p "$FICHIER"
    ok "Écrit dans $FICHIER et appliqué"
  else
    ok "$FICHIER déjà à jour"
  fi
  (( $(sysctl -n vm.max_map_count) >= 524288 )) || fail "vm.max_map_count trop bas"
  (( $(sysctl -n fs.file-max) >= 131072 ))     || fail "fs.file-max trop bas"
  ok "vm.max_map_count = $(sysctl -n vm.max_map_count) (minimum 524288)"
  ok "fs.file-max = $(sysctl -n fs.file-max) (minimum 131072)"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
