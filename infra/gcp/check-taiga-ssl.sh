#!/usr/bin/env bash
# Vérifie DNS + certificat managé pour taiga.ll-it-sc.be
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/gcp-env.sh
source "${SCRIPT_DIR}/lib/gcp-env.sh"

DOMAIN="${TAIGA_CUSTOM_DOMAIN}"
LB="${LB_IP}"
SAT_CERT="${TAIGA_CERT_NAME}"
BM_CERT="${TAIGA_SSL_CERT}"

gcloud config set project "$GCP_PROJECT_ID" >/dev/null

echo "=== SSL Taiga — ${DOMAIN} ==="
echo ""

dns_ok=false
echo "→ DNS (attendu: ${LB} unique)"
mapfile -t IPS < <(dig +short "${DOMAIN}" A | sort -u)
if [[ ${#IPS[@]} -eq 0 ]]; then
  echo "  ERREUR: aucun enregistrement A"
elif [[ ${#IPS[@]} -eq 1 && "${IPS[0]}" == "${LB}" ]]; then
  echo "  OK: ${IPS[0]}"
  dns_ok=true
else
  echo "  ERREUR: enregistrements A = ${IPS[*]}"
  echo "  Action OVH: supprimer toute IP sauf ${LB}"
fi
echo ""

echo "→ Certificat GCP cible ${BM_CERT}"
BM_STATUS=$(gcloud compute ssl-certificates describe "$BM_CERT" --global \
  --format="value(managed.domainStatus['${DOMAIN}'])" 2>/dev/null || echo "UNKNOWN")
BM_GLOBAL=$(gcloud compute ssl-certificates describe "$BM_CERT" --global \
  --format='value(managed.status)' 2>/dev/null || echo "UNKNOWN")
SAT_STATUS=$(gcloud compute ssl-certificates describe "$SAT_CERT" --global \
  --format="value(managed.domainStatus['${DOMAIN}'])" 2>/dev/null || echo "absent")
echo "  ${DOMAIN} (${BM_CERT}): ${BM_STATUS:-non listé} (global: ${BM_GLOBAL})"
echo "  ${DOMAIN} (${SAT_CERT}, legacy): ${SAT_STATUS}"
echo ""

echo "→ HTTPS (SNI ${DOMAIN} via LB ${LB})"
HTTP_CODE=$(curl -sko /dev/null -w '%{http_code}' \
  --resolve "${DOMAIN}:443:${LB}" "https://${DOMAIN}/api/v1/" || echo "000")
CERT_SUBJECT=$(echo | openssl s_client -connect "${LB}:443" -servername "${DOMAIN}" 2>/dev/null \
  | openssl x509 -noout -subject 2>/dev/null | sed 's/subject=//' || echo "n/a")
CERT_SAN=$(echo | openssl s_client -connect "${LB}:443" -servername "${DOMAIN}" 2>/dev/null \
  | openssl x509 -noout -ext subjectAltName 2>/dev/null \
  | grep -oE 'DNS:[^,]+' | cut -d: -f2 | tr '\n' ' ' || echo "")
echo "  HTTP /api/v1/: ${HTTP_CODE}"
echo "  Subject: ${CERT_SUBJECT}"
[[ -n "$CERT_SAN" ]] && echo "  SAN: ${CERT_SAN}"

cert_serves_taiga=false
if [[ " ${CERT_SAN} " == *" ${DOMAIN} "* ]]; then
  cert_serves_taiga=true
elif [[ "$CERT_SUBJECT" == *"${DOMAIN}"* ]]; then
  cert_serves_taiga=true
fi

echo ""
if $cert_serves_taiga && [[ "$HTTP_CODE" =~ ^[23] ]]; then
  echo "VERDICT: OK — certificat valide pour ${DOMAIN}"
elif [[ "$BM_STATUS" == "PROVISIONING" || "$BM_GLOBAL" == "PROVISIONING" || "$SAT_STATUS" == "PROVISIONING" ]]; then
  echo "VERDICT: EN ATTENTE — cert PROVISIONING"
  if ! $dns_ok; then
    echo "  Corriger DNS (un seul A → ${LB}), puis relancer ./infra/gcp/ensure-taiga-ssl.sh --yes"
  else
    echo "  DNS OK — attendre 15–60 min le provisionnement GCP"
  fi
elif ! $dns_ok; then
  echo "VERDICT: KO — DNS invalide (bloque le certificat)"
else
  echo "VERDICT: KO — certificat incorrect ou pas encore actif"
  echo "  Lancer: ./infra/gcp/ensure-taiga-ssl.sh --yes"
fi
