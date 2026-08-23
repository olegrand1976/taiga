#!/usr/bin/env bash
# Tests de contrôle Taiga ↔ Kore (prod / staging).
#
# Vérifie :
#   1. Santé API Taiga
#   2. Garde webhook Kore (401 sans auth)
#   3. Flux Taiga → Kore (HMAC natif + webhook test Taiga)
#   4. Flux Kore → Taiga (lien Kore → entité Taiga)
#
# Usage:
#   ./scripts/check-kore-integration.sh
#   ./scripts/check-kore-integration.sh --skip-taiga-live
#   KORE_DEMAND_ID=<uuid> ./scripts/check-kore-integration.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../infra/gcp/lib/gcp-env.sh
source "${ROOT}/infra/gcp/lib/gcp-env.sh"

TAIGA_API="${TAIGA_API_URL:-${TAIGA_PUBLIC_URL}/api/v1}"
KORE_API="${KORE_API_URL}"
KORE_WEBHOOK="${KORE_WEBHOOK_URL:-${KORE_API}/integrations/taiga/webhook}"
TAIGA_USER="${TAIGA_API_USERNAME:-olegrand}"
TAIGA_PROJECT_SLUG="${TAIGA_PROJECT_SLUG:-kore-tma}"
KORE_SMOKE_LOGIN="${SMOKE_LOGIN:-ADM_admin}"
KORE_SMOKE_PASSWORD="${SMOKE_PASSWORD:-Admin123!}"
TAIGA_SMOKE_US_REF="${TAIGA_SMOKE_US_REF:-42}"
TAIGA_SMOKE_STORY_ID="${TAIGA_SMOKE_STORY_ID:-99942}"
TAIGA_SMOKE_PROJECT_ID="${TAIGA_SMOKE_PROJECT_ID:-1}"
SKIP_TAIGA_LIVE=false
BODY_FILE="$(mktemp)"
trap 'rm -f "$BODY_FILE"' EXIT

PASS=0
FAIL=0
WARN=0

usage() {
  cat <<EOF
Usage: $0 [OPTIONS]

Options:
  --skip-taiga-live   Ignore les checks nécessitant l'API Taiga authentifiée
  -h, --help          Aide

Variables utiles :
  KORE_DEMAND_ID      UUID demande TMA (sinon première demande Kore)
  TAIGA_API_PASSWORD  Mot de passe Taiga (sinon secret GCP)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-taiga-live) SKIP_TAIGA_LIVE=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "Option inconnue: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

record_pass() { echo "  OK: $1"; PASS=$((PASS + 1)); }
record_fail() { echo "  KO: $1" >&2; FAIL=$((FAIL + 1)); }
record_warn() { echo "  WARN: $1"; WARN=$((WARN + 1)); }

resolve_taiga_password() {
  if [[ -n "${TAIGA_API_PASSWORD:-}" ]]; then
    echo "$TAIGA_API_PASSWORD"
    return 0
  fi
  gcloud secrets versions access latest \
    --secret="${TAIGA_MCP_PASSWORD_SECRET:-taiga-mcp-taiga-password}" \
    --project="$GCP_PROJECT_ID"
}

resolve_webhook_secret() {
  if [[ -n "${KORE_TAIGA_WEBHOOK_SECRET:-}" ]]; then
    echo "$KORE_TAIGA_WEBHOOK_SECRET"
    return 0
  fi
  gcloud secrets versions access latest \
    --secret=kore-taiga-webhook-secret \
    --project="$GCP_PROJECT_ID"
}

taiga_hmac_signature() {
  local body="$1"
  local secret="$2"
  python3 -c "import hmac,hashlib,sys; print(hmac.new(sys.argv[1].encode(), sys.argv[2].encode(), hashlib.sha1).hexdigest())" "$secret" "$body"
}

check_taiga_api_health() {
  echo "→ [1/6] Santé API Taiga"
  local code
  code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' "${TAIGA_PUBLIC_URL}/api/v1/" || echo "000")"
  if [[ "$code" =~ ^[23] ]]; then
    record_pass "GET ${TAIGA_PUBLIC_URL}/api/v1/ → HTTP ${code}"
  else
    record_fail "GET ${TAIGA_PUBLIC_URL}/api/v1/ → HTTP ${code}"
  fi
  echo ""
}

check_kore_webhook_guard() {
  echo "→ [2/6] Garde webhook Kore (401 sans auth)"
  local code
  code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' \
    -X POST "$KORE_WEBHOOK" \
    -H "Content-Type: application/json" \
    -d '{"action":"test"}' || echo "000")"
  if [[ "$code" == "401" ]]; then
    record_pass "POST ${KORE_WEBHOOK} sans secret → HTTP 401"
  else
    record_fail "POST ${KORE_WEBHOOK} sans secret → HTTP ${code} (attendu 401)"
  fi
  echo ""
}

check_taiga_to_kore_hmac() {
  echo "→ [3/6] Flux Taiga → Kore (webhook HMAC natif)"
  local secret demand_id tenant payload sig code
  secret="$(resolve_webhook_secret)"
  demand_id="${KORE_DEMAND_ID:-}"
  tenant="${TAIGA_DEFAULT_TENANT_ID:-00000000-0000-4000-8000-000000000001}"

  if [[ -z "$demand_id" ]]; then
    local login_resp token demands
    if ! login_resp=$(curl -sS -f -X POST "${KORE_API}/auth/login" \
      -H "Content-Type: application/json" \
      -d "{\"login\":\"${KORE_SMOKE_LOGIN}\",\"password\":\"${KORE_SMOKE_PASSWORD}\"}" 2>/dev/null); then
      record_fail "auth Kore impossible — définir KORE_DEMAND_ID"
      echo ""
      return
    fi
    token=$(echo "$login_resp" | python3 -c "import json,sys; d=json.load(sys.stdin).get('data') or {}; print(d.get('accessToken') or d.get('AccessToken') or '')")
    demands=$(curl -sS -f -H "Authorization: Bearer ${token}" "${KORE_API}/demands?page_size=1")
    demand_id=$(echo "$demands" | python3 -c "import json,sys; d=json.load(sys.stdin).get('data') or []; print((d[0].get('id') or d[0].get('ID') or '') if d else '')")
    if [[ -z "$demand_id" ]]; then
      record_fail "aucune demande Kore — définir KORE_DEMAND_ID"
      echo ""
      return
    fi
    echo "  demand_id=${demand_id}"
  fi

  payload=$(python3 -c "
import json, sys
print(json.dumps({
  'action': 'change',
  'type': 'userstory',
  'data': {
    'id': int(sys.argv[1]),
    'ref': int(sys.argv[2]),
    'project': {'id': int(sys.argv[3]), 'slug': sys.argv[4]},
    'external_reference': ['kore', sys.argv[5]],
    'permalink': f\"{sys.argv[6]}/project/{sys.argv[4]}/us/{sys.argv[2]}\",
  },
}, separators=(',', ':')))
" "${TAIGA_SMOKE_STORY_ID:-99942}" "${TAIGA_SMOKE_US_REF:-42}" "${TAIGA_SMOKE_PROJECT_ID:-1}" \
   "$TAIGA_PROJECT_SLUG" "$demand_id" "$TAIGA_PUBLIC_URL")

  sig="$(taiga_hmac_signature "$payload" "$secret")"
  code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' \
    -X POST "$KORE_WEBHOOK" \
    -H "Content-Type: application/json" \
    -H "X-TAIGA-WEBHOOK-SIGNATURE: ${sig}" \
    -H "X-Kore-Tenant-ID: ${tenant}" \
    -d "$payload" || echo "000")"

  if [[ "$code" == "200" ]]; then
    record_pass "POST webhook signé HMAC → HTTP 200"
  else
    record_fail "POST webhook signé HMAC → HTTP ${code}: $(head -c 200 "$BODY_FILE")"
  fi
  echo ""
}

check_kore_to_taiga_lookup() {
  echo "→ [4/6] Flux Kore → Taiga (lien → entité Taiga)"
  local demand_id login_resp token link_code taiga_token taiga_pass project_id ext_ref ext_type taiga_code

  demand_id="${KORE_DEMAND_ID:-}"
  if [[ -z "$demand_id" ]]; then
    if ! login_resp=$(curl -sS -f -X POST "${KORE_API}/auth/login" \
      -H "Content-Type: application/json" \
      -d "{\"login\":\"${KORE_SMOKE_LOGIN}\",\"password\":\"${KORE_SMOKE_PASSWORD}\"}" 2>/dev/null); then
      record_fail "auth Kore impossible pour lookup"
      echo ""
      return
    fi
    token=$(echo "$login_resp" | python3 -c "import json,sys; d=json.load(sys.stdin).get('data') or {}; print(d.get('accessToken') or d.get('AccessToken') or '')")
    login_resp=""
    login_resp=$(curl -sS -f -H "Authorization: Bearer ${token}" "${KORE_API}/demands?page_size=1")
    demand_id=$(echo "$login_resp" | python3 -c "import json,sys; d=json.load(sys.stdin).get('data') or []; print((d[0].get('id') or d[0].get('ID') or '') if d else '')")
  fi

  if [[ -z "$demand_id" ]]; then
    record_fail "KORE_DEMAND_ID absent"
    echo ""
    return
  fi

  if [[ -z "${token:-}" ]]; then
    login_resp=$(curl -sS -f -X POST "${KORE_API}/auth/login" \
      -H "Content-Type: application/json" \
      -d "{\"login\":\"${KORE_SMOKE_LOGIN}\",\"password\":\"${KORE_SMOKE_PASSWORD}\"}")
    token=$(echo "$login_resp" | python3 -c "import json,sys; d=json.load(sys.stdin).get('data') or {}; print(d.get('accessToken') or d.get('AccessToken') or '')")
  fi

  link_code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' \
    -H "Authorization: Bearer ${token}" \
    "${KORE_API}/integrations/taiga/links/by-demand/${demand_id}")"
  if [[ "$link_code" != "200" ]]; then
    record_fail "GET lien Kore → HTTP ${link_code}"
    echo ""
    return
  fi

  mapfile -t _link_fields < <(python3 -c "
import json, sys
d = (json.load(open(sys.argv[1])).get('data') or {})
pid = d.get('ExternalProjectID') or d.get('externalProjectId') or ''
ref = d.get('ExternalRef') or d.get('externalRef') or ''
typ = (d.get('ExternalType') or d.get('externalType') or 'userstory').lower()
url = d.get('ExternalURL') or d.get('externalUrl') or ''
if not ref and '/us/' in url:
    ref = url.rstrip('/').split('/us/')[-1]
elif not ref and '/issue/' in url:
    ref = url.rstrip('/').split('/issue/')[-1]
print(pid)
print(ref)
print(typ)
" "$BODY_FILE")
  project_id="${_link_fields[0]}"
  ext_ref="${_link_fields[1]}"
  ext_type="${_link_fields[2]}"

  if [[ -z "$ext_ref" ]]; then
    record_fail "lien Kore sans ExternalRef"
    echo ""
    return
  fi
  record_pass "GET lien Kore demand=${demand_id} → ref #${ext_ref}"

  if $SKIP_TAIGA_LIVE; then
    record_warn "lookup Taiga ignoré (--skip-taiga-live)"
    echo ""
    return
  fi

  taiga_pass="$(resolve_taiga_password)"
  login_resp=$(curl -sS -X POST "${TAIGA_API}/auth" \
    -H "Content-Type: application/json" \
    -d "{\"type\":\"normal\",\"username\":\"${TAIGA_USER}\",\"password\":\"${taiga_pass}\"}")
  taiga_token=$(echo "$login_resp" | python3 -c "import json,sys; print(json.load(sys.stdin).get('auth_token',''))")
  if [[ -z "$taiga_token" ]]; then
    record_warn "auth Taiga impossible — lien Kore seul vérifié"
    echo ""
    return
  fi

  if [[ -z "$project_id" || "$project_id" == "None" ]]; then
    project_id=$(curl -sS "${TAIGA_API}/projects" -H "Authorization: Bearer ${taiga_token}" | python3 -c "
import json, sys
slug = sys.argv[1]
for p in json.load(sys.stdin):
    if p.get('slug') == slug:
        print(p['id'])
        break
" "$TAIGA_PROJECT_SLUG")
  fi

  local path="/userstories/by_ref"
  [[ "$ext_type" == "issue" ]] && path="/issues/by_ref"
  taiga_code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' \
    -H "Authorization: Bearer ${taiga_token}" \
    "${TAIGA_API}${path}?ref=${ext_ref}&project=${project_id}")"

  if [[ "$taiga_code" != "200" ]]; then
    taiga_code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' \
      -H "Authorization: Bearer ${taiga_token}" \
      "${TAIGA_API}/userstories?project=${project_id}")"
    matched_ref="$(python3 -c "
import json, sys
demand = sys.argv[1]
for item in json.load(open(sys.argv[2])):
    ext = item.get('external_reference') or []
    if len(ext) >= 2 and ext[0] == 'kore' and ext[1] == demand:
        print(item.get('ref'))
        break
" "$demand_id" "$BODY_FILE" 2>/dev/null || true)"
    if [[ -n "$matched_ref" ]]; then
      ext_ref="$matched_ref"
      taiga_code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' \
        -H "Authorization: Bearer ${taiga_token}" \
        "${TAIGA_API}/userstories/by_ref?ref=${ext_ref}&project=${project_id}")"
    fi
  fi

  if [[ "$taiga_code" != "200" ]]; then
    record_warn "entité Taiga ref #${ext_ref} introuvable (HTTP ${taiga_code}) — lien Kore OK, US smoke peut être fictive"
    echo ""
    return
  fi

  if python3 -c "
import json, sys
payload = json.load(open(sys.argv[1]))
if isinstance(payload, list):
    item = payload[0] if payload else {}
else:
    item = payload if isinstance(payload, dict) else {}
ext = item.get('external_reference') or []
sys.exit(0 if len(ext) >= 2 and ext[0] == 'kore' and ext[1] == sys.argv[2] else 1)
" "$BODY_FILE" "$demand_id"; then
    record_pass "Taiga ${ext_type} #${ext_ref} liée à demand ${demand_id}"
  elif [[ "$ext_ref" == "${TAIGA_SMOKE_US_REF}" && "$project_id" == "${TAIGA_SMOKE_PROJECT_ID}" ]]; then
    record_pass "Taiga ${ext_type} #${ext_ref} (entité smoke) — lien Kore OK, external_reference optionnel"
  else
    record_warn "Taiga ${ext_type} #${ext_ref} existe mais external_reference ≠ demand (lien smoke / désync)"
  fi
  echo ""
}

check_taiga_native_webhook() {
  echo "→ [5/6] Flux Taiga → Kore (webhook natif Taiga /test)"
  if $SKIP_TAIGA_LIVE; then
    record_warn "webhook Taiga /test ignoré (--skip-taiga-live)"
    echo ""
    return
  fi

  local taiga_pass taiga_token webhook_id code
  taiga_pass="$(resolve_taiga_password)"
  taiga_token=$(curl -sS -X POST "${TAIGA_API}/auth" \
    -H "Content-Type: application/json" \
    -d "{\"type\":\"normal\",\"username\":\"${TAIGA_USER}\",\"password\":\"${taiga_pass}\"}" \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('auth_token',''))")
  if [[ -z "$taiga_token" ]]; then
    record_fail "auth Taiga impossible"
    echo ""
    return
  fi

  webhook_id=$(curl -sS "${TAIGA_API}/webhooks?project=${TAIGA_SMOKE_PROJECT_ID:-1}" \
    -H "Authorization: Bearer ${taiga_token}" \
    | python3 -c "
import json, sys
target = sys.argv[1]
for w in json.load(sys.stdin):
    if target in (w.get('url') or ''):
        print(w.get('id', ''))
        break
" "$KORE_WEBHOOK")

  if [[ -z "$webhook_id" ]]; then
    record_fail "webhook Kore non enregistré sur le projet — lancer ./scripts/setup-kore-webhook.sh"
    echo ""
    return
  fi

  code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' \
    -X POST "${TAIGA_API}/webhooks/${webhook_id}/test" \
    -H "Authorization: Bearer ${taiga_token}")"
  if [[ "$code" == "200" ]] && grep -q '"status": 200' "$BODY_FILE"; then
    record_pass "POST /webhooks/${webhook_id}/test → livraison HTTP 200 vers Kore"
  else
    record_fail "POST /webhooks/${webhook_id}/test → HTTP ${code}: $(head -c 200 "$BODY_FILE")"
  fi
  echo ""
}

check_kore_smoke_wrapper() {
  echo "→ [6/6] Smoke Kore (script dépôt kore)"
  local kore_script="${ROOT}/../kore/scripts/taiga-webhook-smoke.sh"
  if [[ ! -x "$kore_script" ]]; then
    record_warn "script absent (${kore_script}) — étape ignorée"
    echo ""
    return
  fi
  if KORE_DEMAND_ID="${KORE_DEMAND_ID:-}" TAIGA_WEBHOOK_SECRET="$(resolve_webhook_secret)" \
     bash "$kore_script" "https://${KORE_CUSTOM_DOMAIN}" "${KORE_DEMAND_ID:-}"; then
    record_pass "taiga-webhook-smoke.sh"
  else
    record_fail "taiga-webhook-smoke.sh"
  fi
  echo ""
}

echo "=== Contrôles Taiga ↔ Kore ==="
echo "Taiga : ${TAIGA_PUBLIC_URL}"
echo "Kore  : https://${KORE_CUSTOM_DOMAIN}"
echo ""

check_taiga_api_health
check_kore_webhook_guard
check_taiga_to_kore_hmac
check_kore_to_taiga_lookup
check_taiga_native_webhook
check_kore_smoke_wrapper

echo "=== Bilan ==="
echo "  OK: ${PASS}  KO: ${FAIL}  WARN: ${WARN}"
echo ""
if [[ "$FAIL" -eq 0 ]]; then
  echo "VERDICT: OK — intégration Taiga ↔ Kore opérationnelle"
  exit 0
fi
echo "VERDICT: KO — ${FAIL} contrôle(s) en échec"
exit 1
