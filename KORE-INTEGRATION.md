# Taiga ↔ Kore — Intégration traçabilité

## Objectif

Lier les entités Taiga (user stories, issues) aux **demands** Kore pour une traçabilité bidirectionnelle :
- Évolutions produit → user stories Taiga
- Incidents → issues Taiga
- Utilisateurs synchronisés

## Modèle de données Kore

Kore n'a pas d'entités Task/Issue séparées. Tout passe par **`Demand`** (`tma.demands`).

Mapping :
- Taiga user story → Kore demand avec `external_reference=["kore", "<uuid-demande>"]`
- Taiga issue → Kore demand avec `external_reference=["kore", "<uuid-demande>"]`

## Phase 1 — MCP (implémentée)

Tools MCP dans `integrations/mcp/tools/kore_integration.py` :

- `link_user_story_to_kore` — crée ou met à jour le lien
- `link_issue_to_kore` — idem pour les issues
- `get_kore_link` — récupère le lien existant
- `find_by_kore_demand` — retrouve une entité Taiga par demand Kore
- `sync_kore_users` — synchronise les utilisateurs

Client Kore : `integrations/kore/client.py`

## Phase 2 — Webhook inbound (implémentée)

Kore expose `POST /api/v1/integrations/taiga/webhook` et persiste les liens dans `integrations.external_links`.

Taiga envoie les webhooks natifs signés (`X-TAIGA-WEBHOOK-SIGNATURE`, HMAC-SHA1). Kore accepte aussi `X-Taiga-Webhook-Secret` pour les smoke tests.

### Mise en place

```bash
# 1. Secrets Kore (dépôt kore)
cd ../kore
./scripts/taiga-setup-gcp.sh
TAIGA_BASE_URL=https://taiga.ll-it-sc.be ./scripts/taiga-setup-gcp.sh
./infra/gcp/setup-api-lb-route.sh   # route kore.ll-it-sc.be/api/v1/* → kore-api
# Redéployer kore-api après merge HMAC

# 2. Webhook Taiga (ce dépôt)
./scripts/setup-kore-webhook.sh

# 3. Validation
./scripts/check-kore-integration.sh
cd ../kore && ./scripts/taiga-webhook-smoke.sh
```

### Tests de contrôle (prod)

```bash
# Suite complète : garde 401, HMAC Taiga→Kore, lien Kore→Taiga, webhook /test, smoke Kore
./scripts/check-kore-integration.sh

# Unit tests helpers MCP
PYTHONPATH=. python3 -m unittest tests/test_kore_integration.py -v
```

Sur chaque user story / issue Taiga, renseigner :

```json
["kore", "<uuid-demande-tma-kore>"]
```

Puis toute création ou mise à jour déclenche le webhook → lien visible dans le panneau **Lien Taiga** sur la fiche TMA Kore.

## Secrets

| Secret | Contenu |
|--------|---------|
| `kore-taiga-webhook-secret` | Clé partagée Taiga webhook ↔ Kore (HMAC + smoke) |
| `kore-taiga-default-tenant-id` | UUID tenant Kore si pas de header `X-Kore-Tenant-ID` |
| `kore-taiga-api-key` | Clé API Kore pour Taiga (MCP) |
| `taiga-kore-mapping` | JSON mapping projets Taiga → tenant Kore (côté MCP) |
| `kore-taiga-project-slug` | Slug projet Taiga pour permaliens Kore |

Exemple `taiga-kore-mapping` (MCP Taiga) :

```json
{
  "projects": {
    "1": {"kore_client_id": "uuid-client", "default_assignee": "uuid-user"}
  }
}
```

Exemple `taiga-kore-mapping` / secret Kore (`TAIGA_KORE_MAPPING`) pour résolution tenant webhook :

```json
{
  "projects": {
    "1": {"kore_tenant_id": "00000000-0000-4000-8000-000000000001"}
  }
}
```

## Variables d'environnement

Sur la VM et le MCP :

```
KORE_API_URL=https://kore.ll-it-sc.be/api/v1
KORE_API_KEY=<secret>
TAIGA_KORE_MAPPING=<secret json>
```

Webhook URL (enregistrée dans Taiga) :

```
https://kore.ll-it-sc.be/api/v1/integrations/taiga/webhook
```

## Phase 3 — Roadmap (non implémentée)

Objectifs envisagés pour aller au-delà des webhooks et du linking manuel MCP :

| Priorité | Fonctionnalité | Description |
|----------|----------------|-------------|
| P1 | Sync `external_reference` automatique | Webhook Kore → Taiga met à jour `external_reference` sur création de lien |
| P2 | Création US/issue depuis demand Kore | Endpoint ou tool MCP `create_from_kore_demand` |
| P3 | `sync_kore_users` prod-ready | `dry_run=false` par défaut + mapping email robuste |
| P4 | Tests E2E MCP | Suite pytest contre API Taiga/Kore mockées ou staging |
| P5 | `link_issue_to_kore` symétrique | Création/mise à jour lien côté Kore comme pour les user stories |

Dépendance externe : dépôt `kore` (`taiga-webhook-smoke.sh`, setup GCP) — non versionné ici.

Audit ops prod : `bash scripts/audit-prod.sh`
