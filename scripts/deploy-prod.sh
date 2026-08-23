#!/usr/bin/env bash
# Déploie Taiga sur taiga-vm (tarball staging + compose prod + collectstatic).
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

# shellcheck source=/dev/null
source infra/gcp/lib/gcp-env.sh 2>/dev/null || true

VM="${TAIGA_VM_NAME:-taiga-vm}"
ZONE="${GCP_ZONE:-europe-west9-b}"
PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
REMOTE="${TAIGA_REMOTE_DIR:-/opt/taiga}"
DEPLOY_USER="${TAIGA_DEPLOY_USER:-olivier}"
PROD_COMPOSE="-f docker-compose.prod.yml -f docker-compose-inits.prod.yml"
TMP_ARCHIVE="$(mktemp /tmp/taiga-deploy.XXXXXX.tgz)"

cleanup() {
  rm -f "$TMP_ARCHIVE"
}
trap cleanup EXIT

echo "=== deploy-prod → ${VM} (user: ${DEPLOY_USER}) ==="

if [[ ! -f .env ]]; then
  echo "ERREUR: .env absent — copier .env.production.example et renseigner les secrets" >&2
  exit 1
fi

echo "→ Archive locale"
tar czf "$TMP_ARCHIVE" \
  docker-compose.prod.yml \
  docker-compose-inits.prod.yml \
  taiga.conf \
  scripts \
  infra

echo "→ Upload vers ${VM}:/tmp"
gcloud compute scp --tunnel-through-iap \
  --project="$PROJECT" --zone="$ZONE" \
  "$TMP_ARCHIVE" "${VM}:/tmp/taiga-deploy.tgz"

gcloud compute scp --tunnel-through-iap \
  --project="$PROJECT" --zone="$ZONE" \
  .env "${VM}:/tmp/taiga.env"

REMOTE_SYNC=$(cat <<EOF
set -euo pipefail
REMOTE="${REMOTE}"
DEPLOY_USER="${DEPLOY_USER}"

if ! id "\${DEPLOY_USER}" >/dev/null 2>&1; then
  echo "ERREUR: utilisateur \${DEPLOY_USER} absent sur la VM" >&2
  exit 1
fi

sudo mkdir -p "\${REMOTE}"
sudo usermod -aG docker "\${DEPLOY_USER}" 2>/dev/null || true
sudo tar xzf /tmp/taiga-deploy.tgz -C "\${REMOTE}"
for item in docker-compose.prod.yml docker-compose-inits.prod.yml taiga.conf scripts infra; do
  if [[ -e "\${REMOTE}/\${item}" ]]; then
    sudo chown -R "\${DEPLOY_USER}:\${DEPLOY_USER}" "\${REMOTE}/\${item}"
  fi
done
sudo install -m 640 -o root -g "\${DEPLOY_USER}" /tmp/taiga.env "\${REMOTE}/.env"
sudo chmod +x "\${REMOTE}"/scripts/*.sh 2>/dev/null || true
rm -f /tmp/taiga-deploy.tgz /tmp/taiga.env
echo "Sync OK — code synced (appdata/ inchangé), .env root:\${DEPLOY_USER} 640"
EOF
)

REMOTE_CMD=$(cat <<EOF
set -euo pipefail
cd ${REMOTE}
bash scripts/appdata.sh
bash scripts/render-taiga-front-conf.sh
test -f appdata/front/conf.json
docker compose ${PROD_COMPOSE} pull
docker compose ${PROD_COMPOSE} up -d
docker compose ${PROD_COMPOSE} restart taiga-gateway
echo 'Attente API...'
for i in \$(seq 1 60); do
  curl -sf http://localhost/api/v1/ >/dev/null && break
  sleep 5
done
curl -sf http://localhost/api/v1/ >/dev/null
docker compose ${PROD_COMPOSE} run --rm taiga-manage migrate --noinput
docker compose ${PROD_COMPOSE} run --rm taiga-manage collectstatic --noinput
EOF
)

gcloud compute ssh "$VM" --tunnel-through-iap \
  --project="$PROJECT" --zone="$ZONE" \
  --command="$REMOTE_SYNC"

gcloud compute ssh "$VM" --tunnel-through-iap \
  --project="$PROJECT" --zone="$ZONE" \
  --command="$REMOTE_CMD"

TAIGA_URL="${TAIGA_PUBLIC_URL:-https://taiga.ll-it-sc.be}"
echo "→ Vérifications HTTPS publiques"
curl -sf "${TAIGA_URL}/api/v1/" >/dev/null
curl -sf "${TAIGA_URL}/conf.json" | python3 -c "
import json, sys
c = json.load(sys.stdin)
assert c.get('isSaas') is True, 'isSaas doit être true'
events = c.get('eventsUrl', '')
assert events.startswith('wss://'), f'eventsUrl doit être wss://, got {events!r}'
print(f'  conf.json OK (isSaas=true, eventsUrl={events})')
"

echo "→ Contrôles intégration Kore"
bash scripts/check-kore-integration.sh

echo "OK — Taiga prod sur ${VM}"
