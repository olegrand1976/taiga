#!/usr/bin/env bash
# Installe le timer systemd backup médias sur taiga-vm.
set -euo pipefail

REPO="${1:-/opt/taiga}"

cat > /etc/systemd/system/taiga-backup.service <<EOF
[Unit]
Description=Taiga media backup to GCS

[Service]
Type=oneshot
WorkingDirectory=${REPO}
ExecStart=/bin/bash ${REPO}/scripts/backup.sh
EOF

cat > /etc/systemd/system/taiga-backup.timer <<EOF
[Unit]
Description=Taiga daily media backup 03:30 Paris

[Timer]
OnCalendar=*-*-* 03:30:00
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now taiga-backup.timer
systemctl status taiga-backup.timer --no-pager || true
