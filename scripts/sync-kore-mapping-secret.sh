#!/usr/bin/env bash
# Met à jour taiga-kore-mapping dans Secret Manager si vide ou {}.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
# shellcheck source=/dev/null
source infra/gcp/lib/gcp-env.sh 2>/dev/null || true

PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
DEFAULT='{"projects":{"1":{"kore_tenant_id":"00000000-0000-4000-8000-000000000001"}}}'

current="$(gcloud secrets versions access latest --secret=taiga-kore-mapping --project="$PROJECT" 2>/dev/null || true)"
if [[ -z "$current" || "$current" == "{}" || "$current" == '{"projects":{}}' ]]; then
  echo -n "$DEFAULT" | gcloud secrets versions add taiga-kore-mapping \
    --data-file=- --project="$PROJECT" --quiet
  echo "→ taiga-kore-mapping mis à jour"
else
  echo "→ taiga-kore-mapping inchangé"
fi
