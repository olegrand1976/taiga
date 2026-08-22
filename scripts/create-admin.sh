#!/usr/bin/env bash
# Crée le superuser olegrand (non-interactif).
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

COMPOSE="${TAIGA_COMPOSE:-docker compose -f docker-compose.prod.yml -f docker-compose-inits.prod.yml}"
ADMIN_USER="${TAIGA_ADMIN_USER:-olegrand}"
ADMIN_EMAIL="${TAIGA_ADMIN_EMAIL:-o.legrand1976@gmail.com}"

ADMIN_PASS="${TAIGA_ADMIN_PASSWORD:-$(openssl rand -base64 18 | tr -d '/+=' | head -c 16)}"

echo "→ Création superuser ${ADMIN_USER} (${ADMIN_EMAIL})"

EXISTS=$($COMPOSE run --rm taiga-manage shell -c \
  "from django.contrib.auth import get_user_model; print(get_user_model().objects.filter(username='${ADMIN_USER}').exists())" 2>/dev/null \
  | tail -1 | tr -d '[:space:]')

if [[ "$EXISTS" == "True" ]]; then
  echo "  Utilisateur ${ADMIN_USER} existe déjà — skip"
  exit 0
fi

$COMPOSE run --rm \
  -e DJANGO_SUPERUSER_USERNAME="$ADMIN_USER" \
  -e DJANGO_SUPERUSER_EMAIL="$ADMIN_EMAIL" \
  -e DJANGO_SUPERUSER_PASSWORD="$ADMIN_PASS" \
  taiga-manage createsuperuser --noinput

echo "$ADMIN_PASS" > .admin_password
chmod 600 .admin_password

echo ""
echo "=========================================="
echo "  Admin Taiga — CONSERVER CE MOT DE PASSE"
echo "  URL      : https://taiga.ll-it-sc.be/login"
echo "  Username : ${ADMIN_USER}"
echo "  Email    : ${ADMIN_EMAIL}"
echo "  Password : ${ADMIN_PASS}"
echo "=========================================="
echo ""
echo "Copie locale : .admin_password (gitignored)"

if command -v gcloud >/dev/null 2>&1; then
  PROJECT="${GCP_PROJECT_ID:-premedica-prod-2025}"
  if gcloud secrets describe taiga-admin-initial-password --project="$PROJECT" >/dev/null 2>&1; then
    echo -n "$ADMIN_PASS" | gcloud secrets versions add taiga-admin-initial-password \
      --data-file=- --project="$PROJECT" --quiet 2>/dev/null || true
  fi
  if gcloud secrets describe taiga-mcp-taiga-password --project="$PROJECT" >/dev/null 2>&1; then
    echo -n "$ADMIN_PASS" | gcloud secrets versions add taiga-mcp-taiga-password \
      --data-file=- --project="$PROJECT" --quiet 2>/dev/null || true
    echo "→ Secret taiga-mcp-taiga-password synchronisé"
  fi
fi
