#!/usr/bin/env bash
# Audit ops prod Taiga (VM, schedulers, backup, MCP, SSL).
# Usage: bash scripts/audit-prod.sh
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

# shellcheck source=../infra/gcp/lib/gcp-env.sh
source infra/gcp/lib/gcp-env.sh

VM="${TAIGA_VM_NAME:-taiga-vm}"
ZONE="${GCP_ZONE:-europe-west9-b}"
PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
PASS=0
FAIL=0
WARN=0

record_pass() { echo "  OK: $1"; PASS=$((PASS + 1)); }
record_fail() { echo "  KO: $1"; FAIL=$((FAIL + 1)); }
record_warn() { echo "  WARN: $1"; WARN=$((WARN + 1)); }

echo "=== Audit prod Taiga — ${TAIGA_PUBLIC_URL} ==="
echo ""

echo "→ [1/6] VM ${VM}"
vm_status="$(gcloud compute instances describe "$VM" \
  --project="$PROJECT" --zone="$ZONE" --format='value(status)' 2>/dev/null || echo UNKNOWN)"
if [[ "$vm_status" == "RUNNING" ]]; then
  record_pass "VM status=${vm_status}"
elif [[ "$vm_status" == "TERMINATED" ]]; then
  record_warn "VM status=${vm_status} (normal si scheduler nocturne actif)"
else
  record_fail "VM status=${vm_status}"
fi
echo ""

echo "→ [2/6] Cloud Scheduler (arrêt/démarrage VM)"
for job in "${TAIGA_STOP_SCHEDULER}" "${TAIGA_START_SCHEDULER}"; do
  if gcloud scheduler jobs describe "$job" \
    --location="${SCHEDULER_REGION}" --project="$PROJECT" >/dev/null 2>&1; then
    schedule="$(gcloud scheduler jobs describe "$job" \
      --location="${SCHEDULER_REGION}" --project="$PROJECT" \
      --format='value(schedule)')"
    record_pass "${job} (${schedule})"
  else
    record_fail "${job} absent — lancer ./infra/gcp/setup-cost-scheduler.sh"
  fi
done
echo ""

echo "→ [3/6] Backup timer VM (taiga-backup.timer)"
if [[ "$vm_status" == "RUNNING" ]]; then
  timer_out="$(gcloud compute ssh "$VM" --tunnel-through-iap \
    --project="$PROJECT" --zone="$ZONE" \
    --command="systemctl is-active taiga-backup.timer 2>/dev/null || echo inactive" 2>/dev/null | tail -1)"
  if [[ "$timer_out" == "active" ]]; then
    record_pass "taiga-backup.timer actif"
  else
    record_warn "taiga-backup.timer absent/inactif — sudo bash scripts/install-vm-backup-timer.sh sur la VM"
  fi
else
  record_warn "VM arrêtée — timer non vérifiable (SSH indisponible)"
fi
echo ""

echo "→ [4/6] MCP Cloud Run (${MCP_SERVICE})"
if mcp_url="$(gcloud run services describe "$MCP_SERVICE" \
  --region="${GCP_RUN_REGION}" --project="$PROJECT" \
  --format='value(status.url)' 2>/dev/null)" && [[ -n "$mcp_url" ]]; then
  record_pass "Service déployé (${mcp_url})"
  hc_code="$(curl -sS -o /dev/null -w '%{http_code}' "${mcp_url}/health" 2>/dev/null || echo 000)"
  if [[ "$hc_code" == "200" ]]; then
    record_pass "GET /health → HTTP 200"
  else
    record_warn "GET /health → HTTP ${hc_code} (VM peut être arrêtée)"
  fi
else
  record_fail "Service ${MCP_SERVICE} absent — gcloud builds submit --config=infra/gcp/cloudbuild-mcp.yaml"
fi
echo ""

echo "→ [5/6] VM startup-script metadata"
startup_hash_local="$(python3 -c "
import hashlib, pathlib
data = pathlib.Path('infra/gcp/vm-startup.sh').read_bytes().rstrip(b'\n\r') + b'\n'
print(hashlib.sha256(data).hexdigest())
")"
remote_startup="$(mktemp)"
gcloud compute instances describe "$VM" \
  --project="$PROJECT" --zone="$ZONE" \
  --format='value(metadata.items[startup-script])' > "$remote_startup"
startup_hash_remote="$(python3 -c "
import hashlib, pathlib, sys
data = pathlib.Path(sys.argv[1]).read_bytes().rstrip(b'\n\r') + b'\n'
print(hashlib.sha256(data).hexdigest())
" "$remote_startup")"
if [[ ! -s "$remote_startup" ]]; then
  record_fail "startup-script absent — relancer ./infra/gcp/predeploy.sh ou mettre à jour metadata"
elif [[ "$startup_hash_local" == "$startup_hash_remote" ]]; then
  record_pass "startup-script metadata aligné sur infra/gcp/vm-startup.sh"
else
  record_fail "startup-script metadata désynchronisé — relancer ./infra/gcp/predeploy.sh"
fi
rm -f "$remote_startup"
echo ""

echo "→ [6/6] SSL / DNS"
if bash infra/gcp/check-taiga-ssl.sh >/tmp/taiga-ssl-audit.txt 2>&1; then
  record_pass "check-taiga-ssl.sh"
else
  record_warn "check-taiga-ssl.sh — voir /tmp/taiga-ssl-audit.txt"
fi
echo ""

echo "=== Bilan audit ==="
echo "  OK: ${PASS}  KO: ${FAIL}  WARN: ${WARN}"
echo ""
if [[ "$FAIL" -eq 0 ]]; then
  echo "VERDICT: OK — audit prod sans blocant"
  exit 0
fi
echo "VERDICT: KO — ${FAIL} point(s) à corriger"
exit 1
