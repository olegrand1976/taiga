# Taiga (Project Management Tool) — Self-Hosted

[Taiga](https://www.taiga.io) est un outil open source de gestion de projet (Scrum / Kanban), auto-hébergé.

Ce dépôt propose trois configurations :

| Fichier | Usage |
|---|---|
| `docker-compose.yml` | **Local** — gateway nginx sur `http://localhost:9000`, sans TLS |
| `docker-compose.traefik.yml` | **Cloud DigitalOcean** — Traefik + Let's Encrypt |
| `docker-compose.prod.yml` | **Production GCP** — VM + Cloud SQL + LB partagé |

---

## Production GCP (`taiga.ll-it-sc.be`)

Stack : VM `e2-small` (sans IP publique) + Cloud SQL partagé + LB Premedica + MCP Cloud Run.

| Doc | Contenu |
|-----|---------|
| [infra/gcp/BACKUP-RESTORE.md](infra/gcp/BACKUP-RESTORE.md) | Backup / restauration |
| [infra/gcp/COSTS.md](infra/gcp/COSTS.md) | FinOps (~8–15 €/mois) |
| [MCP.md](MCP.md) | Gateway Cursor |
| [KORE-INTEGRATION.md](KORE-INTEGRATION.md) | Traçabilité Kore |

### Déploiement initial

```bash
# 1. Infra GCP (SQL, secrets, SA, VM)
./infra/gcp/predeploy.sh

# 2. Configurer .env depuis le modèle
cp .env.production.example .env
# Renseigner secrets depuis Secret Manager :
#   gcloud secrets versions access latest --secret=taiga-db-password
#   gcloud secrets versions access latest --secret=taiga-secret-key
#   etc.

# 3. Déployer sur la VM
bash scripts/deploy-prod.sh

# 4. Créer l'admin olegrand
bash scripts/create-admin.sh

# 5. Domaine + LB
./infra/gcp/setup-custom-domain.sh
# DNS OVH : taiga A 34.54.99.89 (un seul enregistrement A)

# 5b. Certificat HTTPS (cert partagé business-management-domains-cert)
./infra/gcp/ensure-taiga-ssl.sh --yes
./infra/gcp/check-taiga-ssl.sh

# 5c. Webhook Taiga → Kore
# (côté Kore : taiga-setup-gcp.sh + setup-api-lb-route.sh + redeploy kore-api)
./scripts/setup-kore-webhook.sh

# 7. Arrêt nocturne + backups
./infra/gcp/setup-cost-scheduler.sh
./infra/gcp/setup-vm-backups.sh

# 8. MCP Cursor
gcloud builds submit --config=infra/gcp/cloudbuild-mcp.yaml
bash scripts/setup-mcp-client.sh

# Audit ops (VM, schedulers, backup, MCP, SSL)
bash scripts/audit-prod.sh
```

Admin par défaut : `olegrand` / `o.legrand1976@gmail.com` — mot de passe généré par `create-admin.sh`.

---

## Installation locale

### 1. Configuration

```bash
cp .env.example .env
nano .env   # renseigner les secrets (TAIGA_SECRET_KEY, DB_PASS, RABBITMQ_*)
```

Génération de secrets :

```bash
tr -dc 'A-Za-z0-9' </dev/urandom | head -c 50; echo
```

### 2. Démarrage

```bash
bash scripts/build.sh
```

Le script crée l'arborescence `appdata/`, télécharge les images, démarre la stack,
attend l'API puis lance `collectstatic`.

Taiga est ensuite disponible sur <http://localhost:9000>.

### 3. Créer un compte administrateur

```bash
bash scripts/manage.sh createsuperuser
```

---

## Commandes utiles

```bash
docker compose ps                    # état des services
docker compose logs -f taiga-back    # logs de l'API
docker compose restart               # redémarrage
docker compose down                  # arrêt (les données restent dans appdata/)

bash scripts/manage.sh <commande>    # n'importe quelle commande manage.py
bash scripts/backup.sh               # backup médias → GCS (prod)
bash scripts/restore.sh --list       # lister les backups disponibles
```

---

## Points d'attention

- **`PUBLIC_REGISTER_ENABLED`** existe en **deux** variables, volontairement :
  le backend Django compare la chaîne à `"True"` (majuscule), le frontend
  l'injecte tel quel dans un JSON et exige `true` (minuscule).
- **`collectstatic`** n'est pas lancé par l'entrypoint amont de `taiga-back`.
  Sans lui, l'admin Django (`/admin/`) s'affiche sans CSS. `scripts/build.sh`
  s'en charge ; à relancer après une mise à jour d'image.
- **E-mails** : configurer le bloc `EMAIL_*` dans `.env` (SMTP OVH en prod).
- **`TAIGA_SITES_DOMAIN`** doit inclure le port en local (`localhost:9000`).

---

Basé sur le [dépôt Taiga docker officiel](https://github.com/kaleidos-ventures/taiga-docker).
