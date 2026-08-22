#!/usr/bin/env bash
# Copie local.py (WEBHOOKS_ENABLED) sur taiga-vm et redémarre taiga-back.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT}/infra/gcp/lib/gcp-env.sh" 2>/dev/null || true

VM="${TAIGA_VM_NAME:-taiga-vm}"
ZONE="${GCP_ZONE:-europe-west9-b}"
PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
REMOTE_DIR="/opt/taiga"

echo "→ Copie infra/taiga-back/local.py et docker-compose.prod.yml sur ${VM}"
gcloud compute scp "${ROOT}/infra/taiga-back/local.py" \
  "${ROOT}/docker-compose.prod.yml" \
  "${VM}:${REMOTE_DIR}/" \
  --zone="$ZONE" --project="$PROJECT" --tunnel-through-iap

echo "→ Installation fichiers + recréation taiga-back / taiga-async"
gcloud compute ssh "$VM" --zone="$ZONE" --project="$PROJECT" --tunnel-through-iap --command \
  "set -euo pipefail
   mkdir -p ${REMOTE_DIR}/infra/taiga-back
   mv -f ${REMOTE_DIR}/local.py ${REMOTE_DIR}/infra/taiga-back/local.py
   grep -q 'WEBHOOKS_ENABLED = True' ${REMOTE_DIR}/infra/taiga-back/local.py
   grep -q 'infra/taiga-back/local.py:/taiga-back/settings/local.py' ${REMOTE_DIR}/docker-compose.prod.yml
   cd ${REMOTE_DIR}
   docker compose -f docker-compose.prod.yml up -d taiga-back taiga-async
   docker compose -f docker-compose.prod.yml restart taiga-gateway
   curl -sf http://localhost/api/v1/ >/dev/null
   docker compose -f docker-compose.prod.yml ps taiga-back taiga-async taiga-gateway"

echo "OK — WEBHOOKS_ENABLED actif sur ${VM}"
