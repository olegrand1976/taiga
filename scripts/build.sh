#!/bin/bash
# Setup + démarrage local de Taiga
set -e
cd "$(dirname "$0")/.." || exit 1

bash scripts/appdata.sh
bash scripts/render-taiga-front-conf.sh
test -f appdata/front/conf.json
docker compose pull
docker compose up -d

# Attend que l'API réponde (les migrations tournent au démarrage de taiga-back)
echo "Attente de l'API..."
for i in $(seq 1 90); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:${TAIGA_PORT:-9000}/api/v1/)" = "200" ] && break
  sleep 5
done

# L'entrypoint amont ne lance pas collectstatic : sans ça l'admin Django est sans CSS
echo "Collecte des fichiers statiques..."
bash scripts/manage.sh collectstatic --noinput

echo "Taiga est disponible sur http://localhost:${TAIGA_PORT:-9000}"
