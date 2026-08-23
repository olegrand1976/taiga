#!/usr/bin/env bash
# Exécute une commande avec les variables de .env chargées.
# En prod : .env est root:DEPLOY_USER mode 640 (installé par deploy-prod.sh).
# Fallback sudo si .env illisible (ancienne VM ou permissions cassées).
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <commande> [args...]" >&2
  exit 1
fi

if [[ ! -f .env ]]; then
  echo "ERREUR: .env absent" >&2
  exit 1
fi

if [[ -r .env ]]; then
  # shellcheck disable=SC1091
  set -a
  source .env
  set +a
  exec "$@"
fi

exec sudo bash -c 'set -a; source .env; set +a; exec "$@"' bash "$@"
