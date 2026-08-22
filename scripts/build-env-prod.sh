#!/usr/bin/env bash
# Génère .env prod depuis Secret Manager + .env.production.example
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
# shellcheck source=/dev/null
source infra/gcp/lib/gcp-env.sh 2>/dev/null || true

PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
OUT="${1:-.env}"

secret() {
  gcloud secrets versions access latest --secret="$1" --project="$PROJECT" 2>/dev/null || echo ""
}

DB_PASS="$(secret taiga-db-password)"
RABBITMQ_PASS="$(secret taiga-rabbitmq-password)"
RABBITMQ_COOKIE="$(secret taiga-rabbitmq-cookie)"
TAIGA_SECRET="$(secret taiga-secret-key)"
SMTP_PASS="$(secret taiga-smtp-password)"
KORE_API_KEY="$(secret kore-taiga-api-key)"
KORE_MAPPING="$(secret taiga-kore-mapping)"

if [[ -z "$DB_PASS" || -z "$TAIGA_SECRET" ]]; then
  echo "ERREUR: lancer ./infra/gcp/predeploy.sh d'abord" >&2
  exit 1
fi

if [[ -z "$KORE_MAPPING" ]]; then
  KORE_MAPPING='{"projects":{"1":{"kore_tenant_id":"00000000-0000-4000-8000-000000000001"}}}'
fi

cat >"$OUT" <<EOF
TAIGA_SITES_DOMAIN=taiga.ll-it-sc.be
TAIGA_SITES_SCHEME=https
TAIGA_SUBPATH=
PUBLIC_REGISTER_ENABLED=False
PUBLIC_REGISTER_ENABLED_FRONT=false
DEFAULT_LANGUAGE=fr
DB_NAME=taiga
DB_USER=taiga_app
DB_PASS=${DB_PASS}
DB_HOST=cloud-sql-proxy
DB_MIGRATE_USER=taiga_migrate
DB_MIGRATE_PASS=$(secret taiga-migrate-db-password)
RABBITMQ_USER=taiga_mq_user
RABBITMQ_PASS=${RABBITMQ_PASS}
RABBITMQ_VHOST=taiga
RABBITMQ_ERLANG_COOKIE=${RABBITMQ_COOKIE}
TAIGA_SECRET_KEY=${TAIGA_SECRET}
CLOUDSQL_INSTANCE=premedica-prod-2025:europe-west9:premedica-db-staging
EMAIL_BACKEND=django.core.mail.backends.smtp.EmailBackend
EMAIL_HOST=pro1.mail.ovh.net
EMAIL_PORT=587
EMAIL_USE_TLS=True
EMAIL_HOST_USER=o.legrand@ll-it-sc.be
EMAIL_HOST_PASSWORD=${SMTP_PASS}
DEFAULT_FROM_EMAIL="Taiga LL-IT <o.legrand@ll-it-sc.be>"
COMPOSE_PROJECT_NAME=taiga
KORE_API_URL=https://kore.ll-it-sc.be/api/v1
KORE_API_KEY=${KORE_API_KEY}
TAIGA_KORE_MAPPING='${KORE_MAPPING}'
EOF

chmod 600 "$OUT"
echo "→ Écrit ${OUT} (secrets depuis Secret Manager)"
