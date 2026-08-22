#!/usr/bin/env bash
# Restauration depuis export GCS (DB BM + médias).
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

# shellcheck source=/dev/null
[[ -f infra/gcp/lib/gcp-env.sh ]] && source infra/gcp/lib/gcp-env.sh

YES=false
MEDIA_ONLY=false
DB_ONLY=false
DRY_RUN=false
GCS_PATH=""
RESTORE_DATE=""

BUCKET="${EXPORT_BUCKET:-premedica-prod-2025-db-exports}"
PREFIX="${TAIGA_BACKUP_PREFIX:-taiga}"
DB_DAILY_PREFIX="postgresql/daily/${DB_NAME:-taiga}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=true ;;
    --media-only) MEDIA_ONLY=true; DB_ONLY=false ;;
    --db-only) DB_ONLY=true; MEDIA_ONLY=false ;;
    --dry-run) DRY_RUN=true ;;
    --date) shift; RESTORE_DATE="${1:-}" ;;
    --date=*) RESTORE_DATE="${1#*=}" ;;
    --list)
      echo "Exports PostgreSQL BM :"
      gcloud storage ls "gs://${BUCKET}/${DB_DAILY_PREFIX}/" 2>/dev/null || true
      echo "Médias :"
      gcloud storage ls "gs://${BUCKET}/${PREFIX}/media/" 2>/dev/null || true
      exit 0
      ;;
    gs://*) GCS_PATH="$1" ;;
    *)
      echo "Usage: $0 [--list|--yes|--media-only|--db-only|--dry-run] [--date YYYY-MM-DD] [gs://...]" >&2
      exit 1
      ;;
  esac
  shift
done

if ! $YES && ! $DRY_RUN; then
  echo "Confirmation requise — relancer avec --yes"
  exit 1
fi

COMPOSE="docker compose -f docker-compose.prod.yml"
STAMP="${RESTORE_DATE:-$(date +%Y-%m-%d)}"
DB_NAME_LOCAL="${DB_NAME:-taiga}"
DB_MIGRATE_USER="${DB_MIGRATE_USER:-$(grep '^DB_MIGRATE_USER=' .env 2>/dev/null | cut -d= -f2-)}"
DB_MIGRATE_USER="${DB_MIGRATE_USER:-taiga_migrate}"
DB_MIGRATE_PASS="${DB_MIGRATE_PASS:-$(grep '^DB_MIGRATE_PASS=' .env 2>/dev/null | cut -d= -f2-)}"

restore_media() {
  local src="$1"
  echo "→ Restore médias depuis ${src}"
  $DRY_RUN && return 0
  mkdir -p appdata/back/media
  gcloud storage cat "$src" | tar xzf - -C appdata/back
}

find_db_dump() {
  if [[ -n "$GCS_PATH" ]]; then
    echo "$GCS_PATH"
    return
  fi
  local candidates=(
    "gs://${BUCKET}/${DB_DAILY_PREFIX}/${STAMP}/${DB_NAME_LOCAL}.sql.gz"
    "gs://${BUCKET}/${DB_DAILY_PREFIX}/${STAMP}/${DB_NAME_LOCAL}.dump.gz"
    "gs://${BUCKET}/${DB_DAILY_PREFIX}/${STAMP}/dump.sql.gz"
  )
  for path in "${candidates[@]}"; do
    if gcloud storage ls "$path" >/dev/null 2>&1; then
      echo "$path"
      return
    fi
  done
  local latest
  latest="$(gcloud storage ls "gs://${BUCKET}/${DB_DAILY_PREFIX}/**" 2>/dev/null | grep -E '\.(sql|dump)\.gz$' | sort | tail -1 || true)"
  echo "$latest"
}

restore_db() {
  local src="$1"
  echo "→ Restore DB depuis ${src}"
  $DRY_RUN && return 0

  if [[ -z "$DB_MIGRATE_PASS" ]]; then
    echo "ERREUR: DB_MIGRATE_PASS absent (.env)" >&2
    exit 1
  fi

  $COMPOSE up -d cloud-sql-proxy
  sleep 3

  gcloud storage cat "$src" | gunzip | docker run --rm -i \
    --network "container:taiga-cloud-sql-proxy" \
    -e PGPASSWORD="$DB_MIGRATE_PASS" \
    postgres:15-alpine \
    psql -h 127.0.0.1 -U "$DB_MIGRATE_USER" -d "$DB_NAME_LOCAL" --single-transaction
}

if $MEDIA_ONLY; then
  MEDIA_SRC="${GCS_PATH:-gs://${BUCKET}/${PREFIX}/media/${STAMP}/media.tar.gz}"
  restore_media "$MEDIA_SRC"
  echo "OK — médias restaurés"
  exit 0
fi

if $DB_ONLY; then
  DB_SRC="$(find_db_dump)"
  if [[ -z "$DB_SRC" ]]; then
    echo "ERREUR: export DB introuvable pour ${STAMP}" >&2
    exit 1
  fi
  echo "→ Arrêt services applicatifs"
  $DRY_RUN || $COMPOSE stop taiga-back taiga-async taiga-events taiga-front taiga-gateway
  restore_db "$DB_SRC"
  $DRY_RUN || $COMPOSE up -d
  echo "OK — base restaurée (vérifier API /api/v1/)"
  exit 0
fi

echo "→ Arrêt services applicatifs"
$DRY_RUN || $COMPOSE stop taiga-back taiga-async taiga-events taiga-front taiga-gateway

DB_SRC="$(find_db_dump)"
if [[ -n "$DB_SRC" ]]; then
  restore_db "$DB_SRC"
else
  echo "  (pas d'export DB BM pour ${STAMP})"
fi

MEDIA_SRC="gs://${BUCKET}/${PREFIX}/media/${STAMP}/media.tar.gz"
restore_media "$MEDIA_SRC" 2>/dev/null || echo "  (pas de backup médias du jour)"

$DRY_RUN || $COMPOSE up -d
echo "OK — restore terminé (vérifier API /api/v1/)"
