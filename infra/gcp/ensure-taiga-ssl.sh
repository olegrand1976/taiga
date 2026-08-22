#!/usr/bin/env bash
# Provisionne le certificat SSL pour taiga.ll-it-sc.be (cert managé GCP).
# Stratégie : ajouter taiga au cert ${TAIGA_SSL_CERT} (business-management-domains-cert).
# Prérequis DNS : un seul A → LB partagé (34.54.99.89).
#
# Usage:
#   ./ensure-taiga-ssl.sh              # diagnostic seul
#   ./ensure-taiga-ssl.sh --dry-run    # affiche les actions sans les exécuter
#   ./ensure-taiga-ssl.sh --yes        # ajoute le domaine au cert BM
#   ./ensure-taiga-ssl.sh --yes --fix-satellite  # retire aussi taiga du cert satellite
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/gcp-env.sh
source "${SCRIPT_DIR}/lib/gcp-env.sh"

DOMAIN="${TAIGA_CUSTOM_DOMAIN}"
LB="${LB_IP}"
BM_CERT="${TAIGA_SSL_CERT}"
SAT_CERT="${TAIGA_CERT_NAME}"
PROXY="${HTTPS_PROXY}"

DRY_RUN=false
AUTO_YES=false
FIX_SATELLITE=false

usage() {
  cat <<EOF
Usage: $0 [OPTIONS]

Ajoute ${DOMAIN} au certificat managé ${BM_CERT} sur le LB partagé.

Options:
  --dry-run         Affiche les actions sans modifier GCP
  --yes             Confirme les opérations destructives (recréation cert)
  --fix-satellite   Retire ${DOMAIN} du cert legacy ${SAT_CERT} (optionnel)
  -h, --help        Affiche cette aide

Sans --yes : diagnostic uniquement (aucune modification).
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=true; shift ;;
    --yes) AUTO_YES=true; shift ;;
    --fix-satellite) FIX_SATELLITE=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "Option inconnue: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

gcloud config set project "$GCP_PROJECT_ID" >/dev/null

run_cmd() {
  if $DRY_RUN; then
    echo "  [dry-run] $*"
    return 0
  fi
  "$@"
}

require_yes() {
  if ! $AUTO_YES; then
    echo ""
    echo "Opération destructive : $1"
    echo "Relancer avec --yes pour confirmer (ajouter --dry-run pour prévisualiser)."
    exit 1
  fi
}

check_dns() {
  mapfile -t IPS < <(dig +short "${DOMAIN}" A | sort -u)
  if [[ ${#IPS[@]} -eq 1 && "${IPS[0]}" == "${LB}" ]]; then
    echo "DNS OK — ${DOMAIN} → ${LB}"
    return 0
  fi
  echo "ERREUR DNS: ${DOMAIN} → ${IPS[*]:-(aucun)}"
  echo "Attendu: ${LB} unique"
  echo ""
  echo "OVH (zone ll-it-sc.be) :"
  echo "  1. Supprimer tout enregistrement A ${DOMAIN} pointant vers une autre IP"
  echo "  2. Conserver uniquement : taiga  A  ${LB}"
  echo "  3. Relancer : $0 --yes"
  return 1
}

cert_has_taiga() {
  gcloud compute ssl-certificates describe "$BM_CERT" --global \
    --format='value(managed.domains)' 2>/dev/null | tr ';' '\n' | grep -qx "${DOMAIN}"
}

get_proxy_certs_without() {
  local exclude="$1"
  gcloud compute target-https-proxies describe "$PROXY" --global \
    --format='value(sslCertificates.basename())' | tr ';' '\n' | grep -vx "$exclude" | paste -sd, -
}

expand_bm_cert() {
  echo "→ Extension ${BM_CERT} avec ${DOMAIN}"
  local domains
  domains="$(gcloud compute ssl-certificates describe "$BM_CERT" --global \
    --format='value(managed.domains)' | tr ';' ',')"
  if echo "$domains" | tr ',' '\n' | grep -qx "${DOMAIN}"; then
    echo "  ${DOMAIN} déjà présent"
    return 0
  fi
  domains="${domains},${DOMAIN}"

  local proxy_certs
  proxy_certs="$(get_proxy_certs_without "$BM_CERT")"

  require_yes "recréer ${BM_CERT} (impact TLS bm/documenso pendant le reprovisionnement)"

  echo "→ Détachement temporaire ${BM_CERT} du proxy"
  if [[ -n "$proxy_certs" ]]; then
    run_cmd gcloud compute target-https-proxies update "$PROXY" --global \
      --ssl-certificates="$proxy_certs" --quiet
  else
    echo "  AVERTISSEMENT: ${BM_CERT} est le seul cert sur le proxy"
    run_cmd gcloud compute target-https-proxies update "$PROXY" --global \
      --clear-ssl-certificates --quiet
  fi

  echo "→ Recréation ${BM_CERT}"
  run_cmd gcloud compute ssl-certificates delete "$BM_CERT" --global --quiet
  run_cmd gcloud compute ssl-certificates create "$BM_CERT" \
    --global --domains="$domains"

  echo "→ Réattachement au proxy"
  if [[ -n "$proxy_certs" ]]; then
    run_cmd gcloud compute target-https-proxies update "$PROXY" --global \
      --ssl-certificates="${proxy_certs},${BM_CERT}" --quiet
  else
    run_cmd gcloud compute target-https-proxies update "$PROXY" --global \
      --ssl-certificates="${BM_CERT}" --quiet
  fi
}

remove_taiga_from_satellite() {
  if [[ "$SAT_CERT" != "ll-it-sc-satellite-cert" ]]; then
    return 0
  fi
  if ! gcloud compute ssl-certificates describe "$SAT_CERT" --global >/dev/null 2>&1; then
    echo "→ Cert ${SAT_CERT} absent — rien à faire"
    return 0
  fi

  local current_domains sat_domains
  current_domains="$(gcloud compute ssl-certificates describe "$SAT_CERT" --global \
    --format='value(managed.domains)' | tr ';' '\n')"
  if ! echo "$current_domains" | grep -qx "${DOMAIN}"; then
    echo "→ ${DOMAIN} absent de ${SAT_CERT} — rien à faire"
    return 0
  fi

  local status
  status="$(gcloud compute ssl-certificates describe "$SAT_CERT" --global \
    --format="value(managed.domainStatus['${DOMAIN}'])" 2>/dev/null || true)"
  if [[ "$status" == "ACTIVE" ]]; then
    echo "→ ${DOMAIN} ACTIVE sur ${SAT_CERT} — conservation (utiliser le cert BM en priorité)"
    return 0
  fi

  require_yes "recréer ${SAT_CERT} sans ${DOMAIN} (impact TLS services satellite)"

  sat_domains="$(echo "$current_domains" | grep -vx "${DOMAIN}" | paste -sd, -)"
  if [[ -z "$sat_domains" ]]; then
    echo "ERREUR: impossible de retirer ${DOMAIN} — seul domaine du cert" >&2
    return 1
  fi

  echo "→ Retrait ${DOMAIN} de ${SAT_CERT}"
  local proxy_certs
  proxy_certs="$(get_proxy_certs_without "$SAT_CERT")"

  if [[ -n "$proxy_certs" ]]; then
    run_cmd gcloud compute target-https-proxies update "$PROXY" --global \
      --ssl-certificates="$proxy_certs" --quiet
  fi
  run_cmd gcloud compute ssl-certificates delete "$SAT_CERT" --global --quiet
  run_cmd gcloud compute ssl-certificates create "$SAT_CERT" --global --domains="$sat_domains"
  if [[ -n "$proxy_certs" ]]; then
    run_cmd gcloud compute target-https-proxies update "$PROXY" --global \
      --ssl-certificates="${proxy_certs},${SAT_CERT}" --quiet
  else
    run_cmd gcloud compute target-https-proxies update "$PROXY" --global \
      --ssl-certificates="${SAT_CERT}" --quiet
  fi
}

wait_cert_active() {
  if $DRY_RUN; then
    echo "→ [dry-run] attente certificat ACTIVE ignorée"
    return 0
  fi
  local cert="$1"
  local i
  echo "→ Attente certificat ACTIVE (${cert})…"
  for i in $(seq 1 36); do
    local taiga_status
    taiga_status="$(gcloud compute ssl-certificates describe "$cert" --global \
      --format="value(managed.domainStatus['${DOMAIN}'])" 2>/dev/null || echo "")"
    if [[ "$taiga_status" == "ACTIVE" ]]; then
      echo "  OK — ${DOMAIN} ACTIVE (${i}×30s)"
      return 0
    fi
    echo "  … ${taiga_status:-PENDING} (${i}/36)"
    sleep 30
  done
  return 1
}

verify_https() {
  local san code
  san=$(echo | openssl s_client -connect "${LB}:443" -servername "${DOMAIN}" 2>/dev/null \
    | openssl x509 -noout -ext subjectAltName 2>/dev/null \
    | grep -oE 'DNS:[^,]+' | cut -d: -f2 | tr '\n' ' ' || echo "")
  code=$(curl -sko /dev/null -w '%{http_code}' --resolve "${DOMAIN}:443:${LB}" "https://${DOMAIN}/api/v1/")
  echo ""
  echo "HTTPS /api/v1/ : ${code}"
  echo "SAN certificat : ${san:-n/a}"
  if [[ " ${san} " == *" ${DOMAIN} "* ]]; then
    echo "VERDICT: OK"
    return 0
  fi
  echo "VERDICT: EN ATTENTE ou KO"
  return 1
}

echo "=== ensure-taiga-ssl — ${DOMAIN} ==="
check_dns

if cert_has_taiga; then
  echo "→ ${DOMAIN} déjà dans ${BM_CERT}"
else
  if $AUTO_YES; then
    expand_bm_cert
  else
    echo "→ ${DOMAIN} absent de ${BM_CERT}"
    echo "  Lancer: $0 --yes  (ou --dry-run --yes pour prévisualiser)"
  fi
fi

if $FIX_SATELLITE; then
  remove_taiga_from_satellite
elif cert_has_taiga || $AUTO_YES; then
  : # skip satellite cleanup unless requested
else
  echo "→ Option --fix-satellite non utilisée (retrait legacy ignoré)"
fi

if $AUTO_YES && ! $DRY_RUN; then
  wait_cert_active "$BM_CERT" || true
  verify_https
else
  echo ""
  echo "Diagnostic terminé — aucune modification GCP."
  echo "Vérifier l'état : ./infra/gcp/check-taiga-ssl.sh"
fi
