#!/usr/bin/env bash
# Génère appdata/front/conf.json depuis infra/taiga-front/conf.json.template et .env.
# À resynchroniser avec le template de l'image taiga-front lors des upgrades majeures.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

if [[ ! -f .env ]]; then
  echo "ERREUR: .env absent — impossible de générer appdata/front/conf.json" >&2
  exit 1
fi

# shellcheck disable=SC1091
set -a
source .env
set +a

: "${TAIGA_SITES_SCHEME:?TAIGA_SITES_SCHEME requis dans .env}"
: "${TAIGA_SITES_DOMAIN:?TAIGA_SITES_DOMAIN requis dans .env}"

export TAIGA_URL="${TAIGA_SITES_SCHEME}://${TAIGA_SITES_DOMAIN}"
if [[ -n "${TAIGA_WEBSOCKETS_URL:-}" ]]; then
  :
elif [[ "${TAIGA_SITES_SCHEME}" == "https" ]]; then
  export TAIGA_WEBSOCKETS_URL="wss://${TAIGA_SITES_DOMAIN}"
else
  export TAIGA_WEBSOCKETS_URL="${TAIGA_WEBSOCKETS_SCHEME:-ws}://${TAIGA_SITES_DOMAIN}"
fi
export TAIGA_SUBPATH="${TAIGA_SUBPATH:-}"
export DEBUG="${DEBUG:-false}"
export DEFAULT_LANGUAGE="${DEFAULT_LANGUAGE:-fr}"
export PUBLIC_REGISTER_ENABLED="${PUBLIC_REGISTER_ENABLED_FRONT:-false}"
export GITHUB_CLIENT_ID="${GITHUB_CLIENT_ID:-}"
export GITLAB_CLIENT_ID="${GITLAB_CLIENT_ID:-}"
export GITLAB_URL="${GITLAB_URL:-}"
export ENABLE_GITHUB_IMPORTER="${ENABLE_GITHUB_IMPORTER:-false}"
export ENABLE_JIRA_IMPORTER="${ENABLE_JIRA_IMPORTER:-false}"
export ENABLE_TRELLO_IMPORTER="${ENABLE_TRELLO_IMPORTER:-false}"

# Aligné sur docker-entrypoint.d/30_config_env_subst.sh de l'image taiga-front
contrib_items=()
if [[ "${ENABLE_SLACK:-false}" == "true" ]]; then
  contrib_items+=('"plugins/slack/slack.json"')
fi
export CONTRIB_PLUGINS="[$(IFS=,; echo "${contrib_items[*]}")]"

mkdir -p appdata/front
envsubst < infra/taiga-front/conf.json.template > appdata/front/conf.json

if ! python3 -m json.tool appdata/front/conf.json >/dev/null 2>&1; then
  echo "ERREUR: appdata/front/conf.json invalide après génération" >&2
  exit 1
fi

if [[ $EUID -eq 0 ]] && [[ -n "${SUDO_USER:-}" ]]; then
  chown "${SUDO_USER}:${SUDO_USER}" appdata/front/conf.json
fi

echo "OK — appdata/front/conf.json (isSaas=true, modale newsletter désactivée)"
