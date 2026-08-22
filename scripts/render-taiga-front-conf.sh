#!/usr/bin/env bash
# Génère appdata/front/conf.json depuis infra/taiga-front/conf.json.template et .env
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

if [[ -f .env ]]; then
  # shellcheck disable=SC1091
  set -a
  source .env
  set +a
fi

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
export CONTRIB_PLUGINS="${CONTRIB_PLUGINS:-[]}"
export GITHUB_CLIENT_ID="${GITHUB_CLIENT_ID:-}"
export GITLAB_CLIENT_ID="${GITLAB_CLIENT_ID:-}"
export GITLAB_URL="${GITLAB_URL:-}"
export ENABLE_GITHUB_IMPORTER="${ENABLE_GITHUB_IMPORTER:-false}"
export ENABLE_JIRA_IMPORTER="${ENABLE_JIRA_IMPORTER:-false}"
export ENABLE_TRELLO_IMPORTER="${ENABLE_TRELLO_IMPORTER:-false}"

mkdir -p appdata/front
envsubst < infra/taiga-front/conf.json.template > appdata/front/conf.json

echo "OK — appdata/front/conf.json (isSaas=true, modale newsletter désactivée)"
