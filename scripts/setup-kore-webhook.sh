#!/usr/bin/env bash
# Enregistre le webhook Taiga → Kore sur un ou tous les projets.
#
# Usage:
#   ./scripts/setup-kore-webhook.sh
#   ./scripts/setup-kore-webhook.sh --project-slug mon-projet
#   ./scripts/setup-kore-webhook.sh --dry-run
#
# Prérequis :
#   - Kore : kore-taiga-webhook-secret (./scripts/taiga-setup-gcp.sh côté Kore)
#   - Kore : ./infra/gcp/setup-api-lb-route.sh (route /api/v1/*)
#   - Taiga : WEBHOOKS_ENABLED (infra/taiga-back/local.py monté en prod)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../infra/gcp/lib/gcp-env.sh
source "${ROOT}/infra/gcp/lib/gcp-env.sh"

TAIGA_API="${TAIGA_API_URL:-${TAIGA_PUBLIC_URL}/api/v1}"
KORE_WEBHOOK_URL="${KORE_WEBHOOK_URL:-${KORE_API_URL}/integrations/taiga/webhook}"
TAIGA_USER="${TAIGA_API_USERNAME:-olegrand}"
WEBHOOK_NAME="${KORE_WEBHOOK_NAME:-Kore TMA}"
PROJECT_SLUG="${TAIGA_PROJECT_SLUG:-}"
DRY_RUN=false
RESP_FILE=""

usage() {
  cat <<EOF
Usage: $0 [OPTIONS]

Options:
  --project-slug SLUG   Limiter à un projet Taiga
  --dry-run             Affiche les actions sans modifier Taiga
  -h, --help            Aide
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --project-slug) PROJECT_SLUG="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "Option inconnue: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

cleanup() {
  [[ -n "$RESP_FILE" && -f "$RESP_FILE" ]] && rm -f "$RESP_FILE"
}
trap cleanup EXIT
RESP_FILE="$(mktemp)"

resolve_taiga_password() {
  if [[ -n "${TAIGA_API_PASSWORD:-}" ]]; then
    echo "$TAIGA_API_PASSWORD"
    return 0
  fi
  if command -v gcloud >/dev/null 2>&1; then
    gcloud secrets versions access latest \
      --secret="${TAIGA_MCP_PASSWORD_SECRET:-taiga-mcp-taiga-password}" \
      --project="$GCP_PROJECT_ID" 2>/dev/null && return 0
  fi
  echo "ERREUR: TAIGA_API_PASSWORD absent et secret taiga-mcp-taiga-password inaccessible" >&2
  exit 1
}

resolve_webhook_secret() {
  if [[ -n "${KORE_TAIGA_WEBHOOK_SECRET:-}" ]]; then
    echo "$KORE_TAIGA_WEBHOOK_SECRET"
    return 0
  fi
  if command -v gcloud >/dev/null 2>&1; then
    gcloud secrets versions access latest \
      --secret=kore-taiga-webhook-secret \
      --project="$GCP_PROJECT_ID" 2>/dev/null && return 0
  fi
  echo "ERREUR: secret kore-taiga-webhook-secret absent — lancer kore/scripts/taiga-setup-gcp.sh" >&2
  exit 1
}

taiga_request() {
  local method="$1"
  local path="$2"
  local data="${3:-}"
  local url="${TAIGA_API}${path}"
  local http_code

  if [[ -n "$data" ]]; then
    http_code="$(curl -sS -o "$RESP_FILE" -w '%{http_code}' -X "$method" "$url" \
      -H "Authorization: Bearer ${TAIGA_TOKEN}" \
      -H "Content-Type: application/json" \
      -d "$data")"
  else
    http_code="$(curl -sS -o "$RESP_FILE" -w '%{http_code}' -X "$method" "$url" \
      -H "Authorization: Bearer ${TAIGA_TOKEN}")"
  fi

  if [[ "$http_code" -lt 200 || "$http_code" -ge 300 ]]; then
    echo "ERREUR Taiga ${method} ${path} → HTTP ${http_code}: $(head -c 300 "$RESP_FILE")" >&2
    return 1
  fi
  cat "$RESP_FILE"
}

sync_kore_project_slug() {
  local slug="$1"
  [[ -z "$slug" ]] && return 0
  if ! command -v gcloud >/dev/null 2>&1; then
    return 0
  fi
  if ! gcloud secrets describe kore-taiga-project-slug --project="$GCP_PROJECT_ID" >/dev/null 2>&1; then
    return 0
  fi
  current="$(gcloud secrets versions access latest --secret=kore-taiga-project-slug --project="$GCP_PROJECT_ID" 2>/dev/null || true)"
  if [[ "$current" == "$slug" ]]; then
    echo "→ kore-taiga-project-slug déjà à jour (${slug})"
    return 0
  fi
  if $DRY_RUN; then
    echo "→ [dry-run] kore-taiga-project-slug ← ${slug}"
    return 0
  fi
  echo -n "$slug" | gcloud secrets versions add kore-taiga-project-slug \
    --data-file=- --project="$GCP_PROJECT_ID" --quiet
  echo "→ kore-taiga-project-slug mis à jour (${slug})"
}

echo "=== Webhook Taiga → Kore ==="
echo "URL Kore : ${KORE_WEBHOOK_URL}"
echo ""

TAIGA_PASS="$(resolve_taiga_password)"
WEBHOOK_SECRET="$(resolve_webhook_secret)"

echo "→ Auth Taiga (${TAIGA_USER})"
AUTH_RESP="$(curl -sS -X POST "${TAIGA_API}/auth" \
  -H "Content-Type: application/json" \
  -d "{\"type\":\"normal\",\"username\":\"${TAIGA_USER}\",\"password\":\"${TAIGA_PASS}\"}")"
TAIGA_TOKEN="$(echo "$AUTH_RESP" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('auth_token',''))")"
if [[ -z "$TAIGA_TOKEN" ]]; then
  echo "ERREUR: auth Taiga échouée — $(echo "$AUTH_RESP" | head -c 200)" >&2
  exit 1
fi

echo "→ Projets Taiga"
PROJECTS_JSON="$(taiga_request GET "/projects")"
mapfile -t PROJECT_LINES < <(echo "$PROJECTS_JSON" | python3 -c "
import json, sys
slug = sys.argv[1] if len(sys.argv) > 1 else ''
projects = json.load(sys.stdin)
for p in projects:
    if slug and p.get('slug') != slug:
        continue
    print(f\"{p['id']}\t{p.get('slug','')}\t{p.get('name','')}\")
" "$PROJECT_SLUG")

if [[ ${#PROJECT_LINES[@]} -eq 0 ]]; then
  echo "  Aucun projet Taiga — créer un projet puis relancer $0"
  exit 0
fi

FIRST_SLUG=""
for line in "${PROJECT_LINES[@]}"; do
  IFS=$'\t' read -r project_id project_slug project_name <<< "$line"
  [[ -z "$FIRST_SLUG" ]] && FIRST_SLUG="$project_slug"
  echo ""
  echo "→ Projet ${project_slug} (#${project_id}) — ${project_name}"

  EXISTING="$(taiga_request GET "/webhooks?project=${project_id}")"
  webhook_id="$(echo "$EXISTING" | python3 -c "
import json, sys
items = json.load(sys.stdin)
for w in items:
    if w.get('url') == sys.argv[1] or w.get('name') == sys.argv[2]:
        print(w.get('id', ''))
        break
" "$KORE_WEBHOOK_URL" "$WEBHOOK_NAME")"

  payload="$(python3 -c "
import json, sys
print(json.dumps({
    'name': sys.argv[1],
    'url': sys.argv[2],
    'key': sys.argv[3],
    'project': int(sys.argv[4]),
}))
" "$WEBHOOK_NAME" "$KORE_WEBHOOK_URL" "$WEBHOOK_SECRET" "$project_id")"

  if $DRY_RUN; then
    if [[ -n "$webhook_id" ]]; then
      echo "  [dry-run] PATCH /webhooks/${webhook_id} (key=***)"
    else
      echo "  [dry-run] POST /webhooks (key=***)"
    fi
    continue
  fi

  if [[ -n "$webhook_id" ]]; then
    taiga_request PATCH "/webhooks/${webhook_id}" "$payload" >/dev/null
    echo "  Webhook mis à jour (#${webhook_id})"
  else
    resp="$(taiga_request POST "/webhooks" "$payload")"
    new_id="$(echo "$resp" | python3 -c "import json,sys; print(json.load(sys.stdin).get('id',''))" 2>/dev/null || true)"
    echo "  Webhook créé (#${new_id:-?})"
  fi
done

sync_kore_project_slug "${PROJECT_SLUG:-$FIRST_SLUG}"

echo ""
echo "OK — tester côté Kore :"
echo "  cd ../kore && ./scripts/taiga-webhook-smoke.sh"
