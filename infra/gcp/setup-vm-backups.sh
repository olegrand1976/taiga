#!/usr/bin/env bash
# Backup médias quotidien VM → GCS (prefix taiga/media/).
# Usage: ./infra/gcp/setup-vm-backups.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/gcp-env.sh
source "${SCRIPT_DIR}/lib/gcp-env.sh"

gcloud config set project "$GCP_PROJECT_ID" >/dev/null

echo "=== taiga VM backups — gs://${EXPORT_BUCKET}/${TAIGA_BACKUP_PREFIX}/ ==="

if ! gcloud storage buckets describe "gs://${EXPORT_BUCKET}" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  echo "ERREUR: bucket ${EXPORT_BUCKET} introuvable" >&2
  exit 1
fi

VM_SA="$(vm_sa_email)"
gcloud storage buckets add-iam-policy-binding "gs://${EXPORT_BUCKET}" \
  --member="serviceAccount:${VM_SA}" \
  --role=roles/storage.objectAdmin \
  --quiet 2>/dev/null || true

MEDIA_PREFIX="${TAIGA_BACKUP_PREFIX}/media/"
echo "→ Lifecycle 14j sur prefix ${MEDIA_PREFIX} (merge — bucket partagé)"

python3 - "$EXPORT_BUCKET" "$MEDIA_PREFIX" <<'PY'
import json
import subprocess
import sys
import tempfile

bucket, media_prefix = sys.argv[1], sys.argv[2]
target_prefixes = [media_prefix]

result = subprocess.run(
    [
        "gcloud", "storage", "buckets", "describe", f"gs://{bucket}",
        "--format=json",
    ],
    capture_output=True,
    text=True,
    check=True,
)
data = json.loads(result.stdout)
lifecycle = data.get("lifecycle_config") or data.get("lifecycle") or {}
rules = list(lifecycle.get("rule") or [])

def rule_matches(rule: dict) -> bool:
    prefixes = rule.get("condition", {}).get("matchesPrefix") or []
    return any(p in target_prefixes or p.rstrip("/") + "/" == media_prefix for p in prefixes)

if any(rule_matches(r) for r in rules):
    print(f"  Règle lifecycle déjà présente pour {media_prefix} — skip")
    sys.exit(0)

rules.append(
    {
        "action": {"type": "Delete"},
        "condition": {"age": 14, "matchesPrefix": [media_prefix]},
    }
)

with tempfile.NamedTemporaryFile(mode="w", suffix=".json", delete=False) as handle:
    json.dump({"rule": rules}, handle)
    lifecycle_path = handle.name

subprocess.run(
    [
        "gcloud", "storage", "buckets", "update", f"gs://{bucket}",
        f"--lifecycle-file={lifecycle_path}",
    ],
    check=True,
)
print(f"  Règle lifecycle ajoutée ({len(rules)} règles au total)")
PY

INSTALL_HINT="${SCRIPT_DIR}/../../scripts/install-vm-backup-timer.sh"

cat <<EOF

OK — IAM VM configuré sur gs://${EXPORT_BUCKET}/${TAIGA_BACKUP_PREFIX}/

Sur la VM taiga-vm, installer le timer :
  sudo bash ${INSTALL_HINT}

Ou manuellement :
  bash scripts/backup.sh   # depuis /opt/taiga

EOF
