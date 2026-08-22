#!/usr/bin/env bash
# Déploie Taiga sur taiga-vm (scp + compose prod + collectstatic).
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

# shellcheck source=/dev/null
source infra/gcp/lib/gcp-env.sh 2>/dev/null || true

VM="${TAIGA_VM_NAME:-taiga-vm}"
ZONE="${GCP_ZONE:-europe-west9-b}"
PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
REMOTE="/opt/taiga"
PROD_COMPOSE="-f docker-compose.prod.yml -f docker-compose-inits.prod.yml"

echo "=== deploy-prod → ${VM} ==="

if [[ ! -f .env ]] && [[ -f .env.production.example ]]; then
  echo "AVERTISSEMENT: .env absent — copier .env.production.example et renseigner secrets"
  exit 1
fi

echo "→ Sync fichiers vers ${VM}"
gcloud compute scp --recurse --tunnel-through-iap \
  --project="$PROJECT" --zone="$ZONE" \
  docker-compose.prod.yml docker-compose-inits.prod.yml \
  taiga.conf scripts infra \
  "${VM}:${REMOTE}/"

gcloud compute scp --tunnel-through-iap \
  --project="$PROJECT" --zone="$ZONE" \
  .env "${VM}:${REMOTE}/.env"

REMOTE_CMD="
set -e
cd ${REMOTE}
bash scripts/appdata.sh
bash scripts/run-with-env.sh bash scripts/render-taiga-front-conf.sh
test -f appdata/front/conf.json
bash scripts/run-with-env.sh docker compose ${PROD_COMPOSE} pull
bash scripts/run-with-env.sh docker compose ${PROD_COMPOSE} up -d
bash scripts/run-with-env.sh docker compose ${PROD_COMPOSE} restart taiga-gateway
echo 'Attente API...'
for i in \$(seq 1 60); do
  curl -sf http://localhost/api/v1/ >/dev/null && break
  sleep 5
done
bash scripts/run-with-env.sh docker compose ${PROD_COMPOSE} run --rm taiga-manage migrate --noinput
bash scripts/run-with-env.sh docker compose ${PROD_COMPOSE} run --rm taiga-manage collectstatic --noinput
"

gcloud compute ssh "$VM" --tunnel-through-iap \
  --project="$PROJECT" --zone="$ZONE" \
  --command="$REMOTE_CMD"

echo "OK — Taiga prod sur ${VM}"
echo "Vérifier : curl -I https://taiga.ll-it-sc.be/api/v1/"
