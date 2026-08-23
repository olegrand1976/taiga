# Defaults GCP — Taiga LL-IT (premedica-prod-2025)

GCP_PROJECT_ID="${GCP_PROJECT_ID:-premedica-prod-2025}"
GCP_RUN_REGION="${GCP_RUN_REGION:-europe-west9}"
GCP_AR_REGION="${GCP_AR_REGION:-europe-west1}"
GCP_ZONE="${GCP_ZONE:-europe-west9-b}"

VPC_CONNECTOR="${VPC_CONNECTOR:-premedica-connector}"
CLOUDSQL_INSTANCE="${CLOUDSQL_INSTANCE:-premedica-prod-2025:europe-west9:premedica-db-staging}"
SQL_INSTANCE="${SQL_INSTANCE:-premedica-db-staging}"

AR_REPO="${AR_REPO:-taiga}"
VM_SERVICE_ACCOUNT="${VM_SERVICE_ACCOUNT:-taiga-vm}"
MCP_SERVICE_ACCOUNT="${MCP_SERVICE_ACCOUNT:-taiga-mcp-run}"
WEB_SERVICE="${WEB_SERVICE:-taiga-mcp}"
MCP_SERVICE="${MCP_SERVICE:-taiga-mcp}"

DB_NAME="${DB_NAME:-taiga}"
DB_USER="${DB_USER:-taiga_app}"
DB_MIGRATE_USER="${DB_MIGRATE_USER:-taiga_migrate}"

TAIGA_CUSTOM_DOMAIN="${TAIGA_CUSTOM_DOMAIN:-taiga.ll-it-sc.be}"
TAIGA_PUBLIC_URL="${TAIGA_PUBLIC_URL:-https://${TAIGA_CUSTOM_DOMAIN}}"

KORE_API_URL="${KORE_API_URL:-https://kore.ll-it-sc.be/api/v1}"
KORE_WEBHOOK_URL="${KORE_WEBHOOK_URL:-${KORE_API_URL}/integrations/taiga/webhook}"
KORE_CUSTOM_DOMAIN="${KORE_CUSTOM_DOMAIN:-kore.ll-it-sc.be}"

# Load Balancer partagé Premedica
LB_IP="${LB_IP:-34.54.99.89}"
URL_MAP="${URL_MAP:-staging-premedica-care-urlmap}"
HTTPS_PROXY="${HTTPS_PROXY:-staging-premedica-care-proxy}"

# VM Taiga
TAIGA_VM_NAME="${TAIGA_VM_NAME:-taiga-vm}"
TAIGA_VM_MACHINE="${TAIGA_VM_MACHINE:-e2-small}"
TAIGA_VM_DISK_GB="${TAIGA_VM_DISK_GB:-20}"
TAIGA_IG_NAME="${TAIGA_IG_NAME:-taiga-ig}"
TAIGA_BACKEND_NAME="${TAIGA_BACKEND_NAME:-taiga-web-backend}"
TAIGA_PATH_MATCHER="${TAIGA_PATH_MATCHER:-taiga}"
# Certificat SSL cible pour taiga.ll-it-sc.be (LB partagé Premedica)
TAIGA_SSL_CERT="${TAIGA_SSL_CERT:-business-management-domains-cert}"
# Ancien cert satellite (diagnostic uniquement — ne plus y ajouter Taiga)
TAIGA_CERT_NAME="${TAIGA_CERT_NAME:-ll-it-sc-satellite-cert}"
TAIGA_HC_NAME="${TAIGA_HC_NAME:-taiga-http-hc}"
TAIGA_NETWORK_TAG="${TAIGA_NETWORK_TAG:-taiga}"

# SMTP OVH (partagé LL-IT)
SMTP_HOST="${SMTP_HOST:-pro1.mail.ovh.net}"
SMTP_PORT="${SMTP_PORT:-587}"
SMTP_USER="${SMTP_USER:-o.legrand@ll-it-sc.be}"
SMTP_FROM="${SMTP_FROM:-Taiga LL-IT <o.legrand@ll-it-sc.be>}"

# Schedulers arrêt nocturne (Europe/Paris)
TAIGA_STOP_SCHEDULER="${TAIGA_STOP_SCHEDULER:-taiga-vm-stop}"
TAIGA_START_SCHEDULER="${TAIGA_START_SCHEDULER:-taiga-vm-start}"
TAIGA_STOP_CRON="${TAIGA_STOP_CRON:-30 22 * * *}"
TAIGA_START_CRON="${TAIGA_START_CRON:-30 8 * * *}"
SCHEDULER_REGION="${SCHEDULER_REGION:-europe-west1}"

# MCP wake idle (minutes)
TAIGA_MCP_IDLE_MINUTES="${TAIGA_MCP_IDLE_MINUTES:-15}"

# Backups GCS
EXPORT_BUCKET="${EXPORT_BUCKET:-premedica-prod-2025-db-exports}"
TAIGA_BACKUP_PREFIX="${TAIGA_BACKUP_PREFIX:-taiga}"

GITHUB_DEPLOY_SA="${GITHUB_DEPLOY_SA:-github-taiga-deploy}"

# Utilisateur IAP/OS Login pour gcloud compute scp/ssh (deploy-prod.sh)
TAIGA_DEPLOY_USER="${TAIGA_DEPLOY_USER:-olivier}"

connector_path() {
  echo "projects/${GCP_PROJECT_ID}/locations/${GCP_RUN_REGION}/connectors/${VPC_CONNECTOR}"
}

ar_image() {
  local name="$1"
  local tag="${2:-latest}"
  echo "${GCP_AR_REGION}-docker.pkg.dev/${GCP_PROJECT_ID}/${AR_REPO}/${name}:${tag}"
}

vm_sa_email() {
  echo "${VM_SERVICE_ACCOUNT}@${GCP_PROJECT_ID}.iam.gserviceaccount.com"
}

mcp_sa_email() {
  echo "${MCP_SERVICE_ACCOUNT}@${GCP_PROJECT_ID}.iam.gserviceaccount.com"
}
