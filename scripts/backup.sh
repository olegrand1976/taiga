#!/usr/bin/env bash
# Backup manuel : archive médias → GCS (+ dump SQL optionnel avec --with-sql).
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

# shellcheck source=/dev/null
[[ -f infra/gcp/lib/gcp-env.sh ]] && source infra/gcp/lib/gcp-env.sh

SQL_DUMP=false
for arg in "$@"; do
  case "$arg" in
    --with-sql) SQL_DUMP=true ;;
  esac
done

STAMP="$(date +%Y-%m-%d)"
PREFIX="${TAIGA_BACKUP_PREFIX:-taiga}"
BUCKET="${EXPORT_BUCKET:-premedica-prod-2025-db-exports}"
DEST="gs://${BUCKET}/${PREFIX}/media/${STAMP}"
COMPOSE="docker compose -f docker-compose.prod.yml"

if [[ ! -d appdata/back/media ]]; then
  echo "ERREUR: appdata/back/media absent" >&2
  exit 1
fi

echo "→ Archive médias → ${DEST}/media.tar.gz"
tar czf - -C appdata/back media | gcloud storage cp - "${DEST}/media.tar.gz"

if $SQL_DUMP; then
  DB_PASS="${DB_PASS:-$(grep '^DB_PASS=' .env 2>/dev/null | cut -d= -f2-)}"
  DB_USER="${DB_USER:-taiga_app}"
  DB_NAME_LOCAL="${DB_NAME:-taiga}"
  MANUAL_DEST="gs://${BUCKET}/${PREFIX}/manual/${STAMP}-$(date +%H%M)"
  echo "→ Dump SQL → ${MANUAL_DEST}/taiga.sql.gz"

  if [[ -z "$DB_PASS" ]]; then
    echo "  ERREUR: DB_PASS absent (.env)" >&2
    exit 1
  fi

  $COMPOSE up -d cloud-sql-proxy
  sleep 3

  docker run --rm \
    --network "container:taiga-cloud-sql-proxy" \
    -e PGPASSWORD="$DB_PASS" \
    postgres:15-alpine \
    pg_dump -h 127.0.0.1 -U "$DB_USER" "$DB_NAME_LOCAL" \
    | gzip | gcloud storage cp - "${MANUAL_DEST}/taiga.sql.gz"
fi

echo "OK — backup terminé (${DEST})"
