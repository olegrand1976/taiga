#!/usr/bin/env bash
# Ajoute taiga.ll-it-sc.be au LB partagé (backend instance group → taiga-vm).
# Usage: ./infra/gcp/setup-custom-domain.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/gcp-env.sh
source "${SCRIPT_DIR}/lib/gcp-env.sh"

gcloud config set project "$GCP_PROJECT_ID" >/dev/null

echo "=== taiga — domaine ${TAIGA_CUSTOM_DOMAIN} ==="

if ! gcloud compute instances describe "$TAIGA_VM_NAME" \
  --zone="$GCP_ZONE" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  echo "ERREUR: VM ${TAIGA_VM_NAME} introuvable — lancer predeploy.sh d'abord" >&2
  exit 1
fi

echo "→ Health check HTTP ${TAIGA_HC_NAME}"
if ! gcloud compute health-checks describe "$TAIGA_HC_NAME" \
  --global --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  gcloud compute health-checks create http "$TAIGA_HC_NAME" \
    --global \
    --port=80 \
    --request-path=/api/v1/ \
    --check-interval=30s \
    --timeout=10s \
    --healthy-threshold=2 \
    --unhealthy-threshold=3 \
    --project="$GCP_PROJECT_ID"
fi

echo "→ Instance group ${TAIGA_IG_NAME}"
if ! gcloud compute instance-groups unmanaged describe "$TAIGA_IG_NAME" \
  --zone="$GCP_ZONE" --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  gcloud compute instance-groups unmanaged create "$TAIGA_IG_NAME" \
    --zone="$GCP_ZONE" --project="$GCP_PROJECT_ID"
fi

gcloud compute instance-groups unmanaged add-instances "$TAIGA_IG_NAME" \
  --zone="$GCP_ZONE" --project="$GCP_PROJECT_ID" \
  --instances="$TAIGA_VM_NAME" 2>/dev/null || true

gcloud compute instance-groups unmanaged set-named-ports "$TAIGA_IG_NAME" \
  --zone="$GCP_ZONE" --project="$GCP_PROJECT_ID" \
  --named-ports=http:80

echo "→ Backend service ${TAIGA_BACKEND_NAME}"
if ! gcloud compute backend-services describe "$TAIGA_BACKEND_NAME" \
  --global --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  gcloud compute backend-services create "$TAIGA_BACKEND_NAME" \
    --global \
    --load-balancing-scheme=EXTERNAL \
    --protocol=HTTP \
    --port-name=http \
    --health-checks="$TAIGA_HC_NAME" \
    --project="$GCP_PROJECT_ID"
  gcloud compute backend-services add-backend "$TAIGA_BACKEND_NAME" \
    --global \
    --instance-group="$TAIGA_IG_NAME" \
    --instance-group-zone="$GCP_ZONE" \
    --project="$GCP_PROJECT_ID"
fi

echo "→ Firewall LB → tag ${TAIGA_NETWORK_TAG}"
if ! gcloud compute firewall-rules describe taiga-allow-lb-http \
  --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  gcloud compute firewall-rules create taiga-allow-lb-http \
    --project="$GCP_PROJECT_ID" \
    --direction=INGRESS \
    --priority=1000 \
    --network=default \
    --action=ALLOW \
    --rules=tcp:80 \
    --source-ranges=130.211.0.0/22,35.191.0.0/16 \
    --target-tags="$TAIGA_NETWORK_TAG" \
    --quiet
fi

echo "→ Règle hôte ${TAIGA_CUSTOM_DOMAIN} sur ${URL_MAP}"
if ! gcloud compute url-maps describe "$URL_MAP" --global --project="$GCP_PROJECT_ID" \
  --format='value(pathMatchers.name)' | tr ';' '\n' | grep -qx "$TAIGA_PATH_MATCHER"; then
  gcloud compute url-maps add-path-matcher "$URL_MAP" \
    --global \
    --path-matcher-name="$TAIGA_PATH_MATCHER" \
    --default-service="$TAIGA_BACKEND_NAME" \
    --new-hosts="$TAIGA_CUSTOM_DOMAIN" \
    --project="$GCP_PROJECT_ID"
else
  gcloud compute url-maps add-host-rule "$URL_MAP" \
    --global \
    --hosts="$TAIGA_CUSTOM_DOMAIN" \
    --path-matcher-name="$TAIGA_PATH_MATCHER" \
    --project="$GCP_PROJECT_ID" 2>/dev/null \
    || echo "  (hôte ${TAIGA_CUSTOM_DOMAIN} déjà présent)"
fi

echo "→ Certificat managé ${TAIGA_CERT_NAME}"
if ! gcloud compute ssl-certificates describe "$TAIGA_CERT_NAME" \
  --global --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
  gcloud compute ssl-certificates create "$TAIGA_CERT_NAME" \
    --domains="$TAIGA_CUSTOM_DOMAIN" \
    --global \
    --project="$GCP_PROJECT_ID"
fi

echo "→ Ajout certificat au proxy HTTPS ${HTTPS_PROXY}"
EXISTING_CERTS="$(gcloud compute target-https-proxies describe "$HTTPS_PROXY" \
  --global --project="$GCP_PROJECT_ID" \
  --format='value(sslCertificates.basename())' | tr ';' '\n' | tr ',' '\n' | sed '/^$/d' | sort -u)"
UPDATED_CERTS="$(printf '%s\n' "$EXISTING_CERTS" "$TAIGA_CERT_NAME" | sed '/^$/d' | sort -u | paste -sd, -)"
gcloud compute target-https-proxies update "$HTTPS_PROXY" \
  --global \
  --ssl-certificates="${UPDATED_CERTS}" \
  --project="$GCP_PROJECT_ID"

cat <<EOF

OK — DNS OVH (zone ll-it-sc.be) :

  taiga    A    ${LB_IP}

Vérifier certificat ACTIVE :
  gcloud compute ssl-certificates describe ${TAIGA_CERT_NAME} --global --format='yaml(managed.domainStatus)'

Tester :
  curl -I https://${TAIGA_CUSTOM_DOMAIN}/api/v1/

EOF
