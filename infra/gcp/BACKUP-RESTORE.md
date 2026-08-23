# Taiga — Backup & restauration

## Stratégie

| Composant | Méthode | Fréquence | Rétention |
|-----------|---------|-----------|-----------|
| PostgreSQL (`taiga`) | Export BM via `database-backup-registry` | Quotidien | 30 j (tier daily) |
| Médias (`appdata/back/media`) | `gs://premedica-prod-2025-db-exports/taiga/media/` | Quotidien (timer VM) | 14 j (lifecycle GCS) |
| RabbitMQ | Recréable — pas de backup dédié | — | — |

La base `taiga` est enregistrée dans `business-management/infra/platform/database-backup-registry.yaml`.

## Backup manuel

Sur la VM `taiga-vm` :

```bash
cd /opt/taiga
bash scripts/backup.sh
```

Le script :
1. Exporte la base via Cloud SQL proxy local
2. Compresse et envoie vers GCS (`taiga/backups/`)
3. Synchronise les médias vers `taiga/media/`

## Restauration

```bash
cd /opt/taiga
bash scripts/restore.sh [--date YYYY-MM-DD] [--db-only|--media-only]
```

Sans `--date`, le script prend le backup le plus récent dans GCS.

### Restauration base seule

```bash
bash scripts/restore.sh --date 2026-08-20 --db-only --yes
docker compose -f docker-compose.prod.yml restart taiga-back taiga-async
```

Le script télécharge l'export BM (`postgresql/daily/taiga/`) et restaure via `psql` + Cloud SQL proxy.

### Restauration complète (DB + médias)

```bash
bash scripts/restore.sh --date 2026-08-20 --yes
```

## Timer automatique sur la VM

```bash
bash scripts/install-vm-backup-timer.sh
```

Crée un timer systemd `taiga-backup.timer` (03:30 Europe/Paris).

## Vérification

```bash
gsutil ls gs://premedica-prod-2025-db-exports/taiga/backups/
gsutil ls gs://premedica-prod-2025-db-exports/taiga/media/
```
