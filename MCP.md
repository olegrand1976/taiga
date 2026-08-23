# Taiga MCP — Cursor

Gateway MCP pour gérer Taiga depuis Cursor, avec wake-on-demand de la VM.

## Déploiement

```bash
gcloud builds submit --config=infra/gcp/cloudbuild-mcp.yaml
```

Service Cloud Run : `taiga-mcp` (europe-west9, min-instances=0).

## Configuration Cursor

```bash
bash scripts/setup-mcp-client.sh
```

Génère la config MCP locale avec :
- URL : `https://taiga-mcp-<hash>-ew.a.run.app/mcp`
- Header `Authorization: Bearer <taiga-mcp-api-key>`

Récupérer la clé :

```bash
gcloud secrets versions access latest --secret=taiga-mcp-api-key
```

## Tools disponibles

### Lecture (`read`)

| Tool | Description |
|------|-------------|
| `list_projects` | Liste les projets Taiga |
| `get_project` | Détail d'un projet |
| `list_user_stories` | User stories d'un projet |
| `get_user_story` | Détail d'une user story |
| `list_tasks` | Tâches d'une user story |
| `list_milestones` | Milestones |
| `get_taiga_status` | État VM + service |
| `get_kore_link` | Lien Kore d'une entité Taiga |
| `find_by_kore_demand` | Retrouve une entité Taiga par UUID demand Kore |
| `sync_kore_users` | Synchronise les utilisateurs Kore → Taiga (`dry_run=true` par défaut) |

### Écriture (`write`)

| Tool | Description |
|------|-------------|
| `create_user_story` | Crée une user story |
| `update_user_story` | Met à jour une user story |
| `create_task` | Crée une tâche |
| `link_user_story_to_kore` | Lie une US à une demand Kore |
| `link_issue_to_kore` | Lie une issue à une demand Kore (met à jour `external_reference` Taiga) |

## Limites connues

- `sync_kore_users` : `dry_run=true` par défaut — passer `dry_run=false` pour persister
- `link_issue_to_kore` : ne crée pas de lien côté Kore (contrairement à `link_user_story_to_kore`)
- `find_by_kore_demand` : fallback scan projet Taiga si l'API Kore est indisponible

## Audit prod

```bash
bash scripts/audit-prod.sh
```

Vérifie VM, schedulers, backup timer, MCP Cloud Run, startup-script et SSL.

## Wake-on-demand

Si la VM `taiga-vm` est arrêtée (nuit ou manuellement), le MCP :
1. Détecte l'état via Compute API
2. Démarre la VM et attend que l'API réponde
3. Exécute l'appel Taiga
4. Programme l'arrêt après 15 min d'inactivité (nuit uniquement)

## Secrets requis

| Secret | Usage |
|--------|-------|
| `taiga-mcp-api-key` | Auth Cursor → MCP |
| `taiga-mcp-taiga-username` | Compte API Taiga (olegrand) |
| `taiga-mcp-taiga-password` | Mot de passe API Taiga |

## Health check

```bash
curl https://<taiga-mcp-url>/health
```
