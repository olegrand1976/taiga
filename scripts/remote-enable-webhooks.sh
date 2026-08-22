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

echo "→ Prépare répertoire infra/taiga-back sur ${VM}"
gcloud compute ssh "$VM" --zone="$ZONE" --project="$PROJECT" --tunnel-through-iap --command \
  "mkdir -p ${REMOTE_DIR}/infra/taiga-back"

echo "→ Copie infra/taiga-back/local.py vers ${VM}:${REMOTE_DIR}"
gcloud compute scp "${ROOT}/infra/taiga-back/local.py" \
  "${VM}:${REMOTE_DIR}/infra/taiga-back/local.py" \
  --zone="$ZONE" --project="$PROJECT" --tunnel-through-iap

echo "→ Redémarrage taiga-back + taiga-async"
gcloud compute ssh "$VM" --zone="$ZONE" --project="$PROJECT" --tunnel-through-iap --command \
  "cd ${REMOTE_DIR} && docker compose -f docker-compose.prod.yml restart taiga-back taiga-async"

echo "OK — WEBHOOKS_ENABLED actif sur ${VM}"
