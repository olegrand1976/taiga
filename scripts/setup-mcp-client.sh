#!/usr/bin/env bash
# Génère .mcp.json local pour Cursor.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
# shellcheck source=/dev/null
source infra/gcp/lib/gcp-env.sh 2>/dev/null || true

PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
REGION="${GCP_RUN_REGION:-europe-west9}"
SERVICE="${MCP_SERVICE:-taiga-mcp}"
SECRET="${TAIGA_MCP_API_KEY_SECRET:-taiga-mcp-api-key}"
OUT="${1:-.mcp.json}"

URL="$(gcloud run services describe "$SERVICE" \
  --region="$REGION" --project="$PROJECT" \
  --format='value(status.url)' 2>/dev/null)" || URL="https://taiga-mcp-REPLACE.run.app"

KEY="$(gcloud secrets versions access latest \
  --secret="$SECRET" --project="$PROJECT" 2>/dev/null)" || KEY="REPLACE_ME"

cat >"$OUT" <<EOF
{
  "mcpServers": {
    "taiga": {
      "url": "${URL}/mcp/",
      "headers": {
        "Authorization": "Bearer ${KEY}"
      }
    }
  }
}
EOF

echo "→ Écrit ${OUT} (url=${URL}/mcp/)"
echo "→ Cursor : Settings → MCP → coller ou symlink ce fichier"
