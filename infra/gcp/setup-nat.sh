#!/usr/bin/env bash
# Cloud NAT pour VMs sans IP publique (apt, docker pull).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/gcp-env.sh
source "${SCRIPT_DIR}/lib/gcp-env.sh"

gcloud config set project "$GCP_PROJECT_ID" >/dev/null

ROUTER="${TAIGA_NAT_ROUTER:-premedica-nat-router}"
NAT="${TAIGA_NAT_NAME:-premedica-nat}"
REGION="${GCP_RUN_REGION:-europe-west9}"
NETWORK="${TAIGA_VM_NETWORK:-default}"

echo "=== Cloud NAT ${NAT} (${REGION}) ==="

if ! gcloud compute routers describe "$ROUTER" \
  --region="$REGION" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  echo "→ CREATE router ${ROUTER}"
  gcloud compute routers create "$ROUTER" \
    --project="$GCP_PROJECT_ID" \
    --region="$REGION" \
    --network="$NETWORK" \
    --quiet
fi

if ! gcloud compute routers nats describe "$NAT" \
  --router="$ROUTER" --region="$REGION" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  echo "→ CREATE NAT ${NAT}"
  gcloud compute routers nats create "$NAT" \
    --project="$GCP_PROJECT_ID" \
    --router="$ROUTER" \
    --region="$REGION" \
    --auto-allocate-nat-external-ips \
    --nat-all-subnet-ip-ranges \
    --quiet
fi

echo "OK — NAT actif pour VMs privées (${NETWORK})"
