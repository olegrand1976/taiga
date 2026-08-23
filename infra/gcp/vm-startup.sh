#!/usr/bin/env bash
# Startup script VM taiga-vm — install Docker + gcloud CLI.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

DEPLOY_USER="${TAIGA_DEPLOY_USER:-olivier}"
DEPLOY_USERS="${TAIGA_DEPLOY_USERS:-${DEPLOY_USER} deploy}"

apt-get update -qq
apt-get install -y -qq ca-certificates curl gnupg lsb-release apt-transport-https

if ! command -v docker >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -qq
  apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-compose-plugin
fi

if ! command -v gcloud >/dev/null 2>&1; then
  install -m 0755 -d /usr/share/keyrings
  curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
    | gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg
  echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
    > /etc/apt/sources.list.d/google-cloud-sdk.list
  apt-get update -qq
  apt-get install -y -qq google-cloud-cli
fi

mkdir -p /opt/taiga

for user in ${DEPLOY_USERS}; do
  if id "$user" >/dev/null 2>&1; then
    usermod -aG docker "$user" 2>/dev/null || true
    echo "taiga-vm: ${user} ajouté au groupe docker"
  fi
done

if id "${DEPLOY_USER}" >/dev/null 2>&1; then
  chown -R "${DEPLOY_USER}:${DEPLOY_USER}" /opt/taiga
  echo "taiga-vm: /opt/taiga → ${DEPLOY_USER}"
fi

cat <<NOTE > /opt/taiga/README-vm.txt
Taiga VM — exécuter depuis votre poste :
  bash scripts/deploy-prod.sh

Utilisateur deploy IAP : ${DEPLOY_USER}
Puis sur la VM :
  cd /opt/taiga && docker compose -f docker-compose.prod.yml ps
NOTE

echo "taiga-vm startup OK — en attente deploy-prod.sh"
