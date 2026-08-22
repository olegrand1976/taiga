#!/usr/bin/env bash
# Prépare Cloud SQL, secrets, SA, Artifact Registry et VM taiga-vm.
# Usage: ./infra/gcp/predeploy.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/gcp-env.sh
source "${SCRIPT_DIR}/lib/gcp-env.sh"

REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

gcloud config set project "$GCP_PROJECT_ID" >/dev/null

echo "=== taiga predeploy — ${GCP_PROJECT_ID} ==="

bash "${SCRIPT_DIR}/setup-nat.sh"

ensure_secret() {
  local name="$1"
  if ! gcloud secrets describe "$name" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
    echo "→ CREATE secret ${name}"
    gcloud secrets create "$name" --replication-policy=automatic --project="$GCP_PROJECT_ID" --quiet
  fi
}

add_secret_version() {
  local name="$1"
  local value="$2"
  ensure_secret "$name"
  echo -n "$value" | gcloud secrets versions add "$name" --data-file=- --project="$GCP_PROJECT_ID" --quiet
}

has_secret_version() {
  local name="$1"
  gcloud secrets versions access latest --secret="$name" --project="$GCP_PROJECT_ID" >/dev/null 2>&1
}

rand_secret() {
  openssl rand -base64 24 | tr -d '/+=' | head -c "${1:-32}"
}

# ---------------------------------------------------------------------------
# Service accounts
# ---------------------------------------------------------------------------
VM_SA="$(vm_sa_email)"
MCP_SA="$(mcp_sa_email)"
CB_SA="$(gcloud projects describe "$GCP_PROJECT_ID" --format='value(projectNumber)')@cloudbuild.gserviceaccount.com"

for sa_name in "$VM_SERVICE_ACCOUNT" "$MCP_SERVICE_ACCOUNT"; do
  sa_email="${sa_name}@${GCP_PROJECT_ID}.iam.gserviceaccount.com"
  if ! gcloud iam service-accounts describe "$sa_email" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
    echo "→ CREATE service account ${sa_name}"
    gcloud iam service-accounts create "$sa_name" \
      --display-name="Taiga ${sa_name}" --project="$GCP_PROJECT_ID" --quiet
  fi
done

echo "→ IAM VM ${VM_SA}"
for role in roles/cloudsql.client roles/logging.logWriter roles/monitoring.metricWriter; do
  gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
    --member="serviceAccount:${VM_SA}" --role="$role" --quiet >/dev/null 2>&1 || true
done

echo "→ IAM MCP ${MCP_SA}"
for role in roles/compute.instanceAdmin.v1 roles/secretmanager.secretAccessor roles/run.invoker; do
  gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
    --member="serviceAccount:${MCP_SA}" --role="$role" --quiet >/dev/null 2>&1 || true
done

for role in roles/run.admin roles/artifactregistry.writer roles/iam.serviceAccountUser roles/secretmanager.secretAccessor; do
  gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
    --member="serviceAccount:${CB_SA}" --role="$role" --quiet >/dev/null 2>&1 || true
done

gcloud iam service-accounts add-iam-policy-binding "$MCP_SA" \
  --member="serviceAccount:${CB_SA}" --role="roles/iam.serviceAccountUser" \
  --quiet >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Artifact Registry
# ---------------------------------------------------------------------------
if ! gcloud artifacts repositories describe "$AR_REPO" \
  --location="$GCP_AR_REGION" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  echo "→ CREATE Artifact Registry ${AR_REPO}"
  gcloud artifacts repositories create "$AR_REPO" \
    --repository-format=docker --location="$GCP_AR_REGION" \
    --project="$GCP_PROJECT_ID" --quiet
fi

# ---------------------------------------------------------------------------
# PostgreSQL
# ---------------------------------------------------------------------------
echo "→ PostgreSQL (${SQL_INSTANCE})"
if ! gcloud sql databases describe "$DB_NAME" \
  --instance="$SQL_INSTANCE" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  gcloud sql databases create "$DB_NAME" \
    --instance="$SQL_INSTANCE" --project="$GCP_PROJECT_ID" --quiet
fi

if ! gcloud sql users list --instance="$SQL_INSTANCE" --project="$GCP_PROJECT_ID" \
  --format='value(name)' | grep -qx "$DB_USER"; then
  DB_PASS="$(rand_secret 32)"
  gcloud sql users create "$DB_USER" \
    --instance="$SQL_INSTANCE" --project="$GCP_PROJECT_ID" --password="$DB_PASS" --quiet
  add_secret_version "taiga-db-password" "$DB_PASS"
else
  echo "  Utilisateur ${DB_USER} existe"
fi

if ! gcloud sql users list --instance="$SQL_INSTANCE" --project="$GCP_PROJECT_ID" \
  --format='value(name)' | grep -qx "$DB_MIGRATE_USER"; then
  MIGRATE_PASS="$(rand_secret 32)"
  gcloud sql users create "$DB_MIGRATE_USER" \
    --instance="$SQL_INSTANCE" --project="$GCP_PROJECT_ID" --password="$MIGRATE_PASS" --quiet
  add_secret_version "taiga-migrate-db-password" "$MIGRATE_PASS"
fi

# ---------------------------------------------------------------------------
# Secrets applicatifs
# ---------------------------------------------------------------------------
if ! has_secret_version "taiga-secret-key"; then
  add_secret_version "taiga-secret-key" "$(rand_secret 50)"
fi
if ! has_secret_version "taiga-rabbitmq-password"; then
  add_secret_version "taiga-rabbitmq-password" "$(rand_secret 24)"
fi
if ! has_secret_version "taiga-rabbitmq-cookie"; then
  add_secret_version "taiga-rabbitmq-cookie" "$(rand_secret 32)"
fi
if ! has_secret_version "taiga-mcp-api-key"; then
  add_secret_version "taiga-mcp-api-key" "$(rand_secret 48)"
fi

for s in taiga-mcp-taiga-username taiga-mcp-taiga-password taiga-admin-initial-password kore-taiga-api-key taiga-kore-mapping; do
  ensure_secret "$s"
done
if ! has_secret_version "taiga-mcp-taiga-username"; then
  add_secret_version "taiga-mcp-taiga-username" "olegrand"
fi
if ! has_secret_version "taiga-mcp-taiga-password"; then
  echo "  AVERTISSEMENT: taiga-mcp-taiga-password absent — renseigner après create-admin.sh"
fi
if ! has_secret_version "kore-taiga-api-key"; then
  echo "  AVERTISSEMENT: kore-taiga-api-key absent — créer côté Kore puis ajouter version"
fi
if ! has_secret_version "taiga-kore-mapping"; then
  add_secret_version "taiga-kore-mapping" '{"projects":{"1":{"kore_tenant_id":"00000000-0000-4000-8000-000000000001"}}}'
fi
if [[ -n "${TAIGA_SMTP_PASSWORD:-}" ]]; then
  add_secret_version "taiga-smtp-password" "$TAIGA_SMTP_PASSWORD"
elif ! has_secret_version "taiga-smtp-password"; then
  echo "  AVERTISSEMENT: taiga-smtp-password absent — export TAIGA_SMTP_PASSWORD avant deploy mail"
fi

# ---------------------------------------------------------------------------
# VM taiga-vm
# ---------------------------------------------------------------------------
STARTUP="${SCRIPT_DIR}/vm-startup.sh"
if gcloud compute instances describe "$TAIGA_VM_NAME" \
  --zone="$GCP_ZONE" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  echo "→ VM ${TAIGA_VM_NAME} existe — metadata startup script"
  gcloud compute instances add-metadata "$TAIGA_VM_NAME" \
    --zone="$GCP_ZONE" --project="$GCP_PROJECT_ID" \
    --metadata-from-file=startup-script="$STARTUP" --quiet
else
  echo "→ CREATE VM ${TAIGA_VM_NAME} (${TAIGA_VM_MACHINE})"
  gcloud compute instances create "$TAIGA_VM_NAME" \
    --project="$GCP_PROJECT_ID" \
    --zone="$GCP_ZONE" \
    --machine-type="$TAIGA_VM_MACHINE" \
    --boot-disk-size="${TAIGA_VM_DISK_GB}GB" \
    --boot-disk-type=pd-standard \
    --image-family=debian-12 \
    --image-project=debian-cloud \
    --service-account="$VM_SA" \
    --scopes=https://www.googleapis.com/auth/cloud-platform \
    --tags="$TAIGA_NETWORK_TAG" \
    --no-address \
    --labels=app=taiga,env=prod,managed-by=ll-it \
    --metadata-from-file=startup-script="$STARTUP" \
    --quiet
fi

cat <<EOF

OK — predeploy taiga terminé.

Prochaines étapes :
  1. Renseigner secrets manquants (smtp, kore) si besoin
  2. Copier .env sur la VM (scripts/deploy-prod.sh)
  3. ./infra/gcp/setup-custom-domain.sh
  4. ./infra/gcp/setup-cost-scheduler.sh
  5. gcloud builds submit --config=infra/gcp/cloudbuild-mcp.yaml

Secrets :
  gcloud secrets versions access latest --secret=taiga-db-password
  gcloud secrets versions access latest --secret=taiga-mcp-api-key

EOF
