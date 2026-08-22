#!/bin/bash
# Exécute manage.py — local ou prod.
cd "$(dirname "$0")/.." || exit 1

if [[ -n "${TAIGA_COMPOSE_FILES:-}" ]]; then
  # shellcheck disable=SC2086
  docker compose $TAIGA_COMPOSE_FILES -f docker-compose-inits.yml run --rm taiga-manage "$@"
else
  docker compose -f docker-compose.yml -f docker-compose-inits.yml run --rm taiga-manage "$@"
fi
