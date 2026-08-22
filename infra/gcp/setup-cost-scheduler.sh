#!/usr/bin/env bash
# Cloud Scheduler : arrêt VM 22h30, démarrage 8h30 (Europe/Paris).
# Usage: ./infra/gcp/setup-cost-scheduler.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/gcp-env.sh
source "${SCRIPT_DIR}/lib/gcp-env.sh"

gcloud config set project "$GCP_PROJECT_ID" >/dev/null
gcloud services enable cloudscheduler.googleapis.com --quiet 2>/dev/null || true

MCP_SA="$(mcp_sa_email)"

# Cloud Scheduler → Compute REST (OAuth SA MCP)
create_http_scheduler() {
  local name="$1"
  local schedule="$2"
  local method="$3" # stop | start

  local uri="https://compute.googleapis.com/compute/v1/projects/${GCP_PROJECT_ID}/zones/${GCP_ZONE}/instances/${TAIGA_VM_NAME}/${method}"

  if gcloud scheduler jobs describe "$name" \
    --location="$SCHEDULER_REGION" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
    gcloud scheduler jobs update http "$name" \
      --location="$SCHEDULER_REGION" \
      --project="$GCP_PROJECT_ID" \
      --schedule="$schedule" \
      --time-zone="Europe/Paris" \
      --uri="$uri" \
      --http-method=POST \
      --oauth-service-account-email="$MCP_SA" \
      --oauth-token-scope="https://www.googleapis.com/auth/cloud-platform" \
      --quiet
  else
    gcloud scheduler jobs create http "$name" \
      --location="$SCHEDULER_REGION" \
      --project="$GCP_PROJECT_ID" \
      --schedule="$schedule" \
      --time-zone="Europe/Paris" \
      --uri="$uri" \
      --http-method=POST \
      --oauth-service-account-email="$MCP_SA" \
      --oauth-token-scope="https://www.googleapis.com/auth/cloud-platform" \
      --quiet
  fi
}

echo "=== taiga schedulers — stop ${TAIGA_STOP_CRON} / start ${TAIGA_START_CRON} ==="

create_http_scheduler "$TAIGA_STOP_SCHEDULER" "$TAIGA_STOP_CRON" "stop"
create_http_scheduler "$TAIGA_START_SCHEDULER" "$TAIGA_START_CRON" "start"

cat <<EOF

OK — Schedulers actifs (Europe/Paris) :
  ${TAIGA_STOP_SCHEDULER} → stop VM ${TAIGA_VM_NAME} à 22:30
  ${TAIGA_START_SCHEDULER} → start VM ${TAIGA_VM_NAME} à 8:30

Le MCP taiga-mcp peut toujours démarrer la VM la nuit (wake-on-demand).

EOF
