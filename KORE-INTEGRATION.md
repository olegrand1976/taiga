# Taiga ↔ Kore — Intégration traçabilité

## Objectif

Lier les entités Taiga (user stories, issues) aux **demands** Kore pour une traçabilité bidirectionnelle :
- Évolutions produit → user stories Taiga
- Incidents → issues Taiga
- Utilisateurs synchronisés

## Modèle de données Kore

Kore n'a pas d'entités Task/Issue séparées. Tout passe par **`Demand`** (`tma.demands`).

Mapping :
- Taiga user story → Kore demand avec `external_reference=["taiga", "us:<id>"]`
- Taiga issue → Kore demand avec `external_reference=["taiga", "issue:<id>"]`

## Phase 1 (implémentée — MCP)

Tools MCP dans `integrations/mcp/tools/kore_integration.py` :

- `link_user_story_to_kore` — crée ou met à jour le lien
- `link_issue_to_kore` — idem pour les issues
- `get_kore_link` — récupère le lien existant
- `sync_kore_users` — synchronise les utilisateurs

Client Kore : `integrations/kore/client.py`

## Phase 2 (planifiée — dépôt Kore)

À implémenter côté Kore :

1. Migration `integrations.external_links` — table de liens externes
2. Migration `integrations.user_mappings` — mapping utilisateurs Taiga ↔ Kore
3. Module adapter Taiga — webhooks entrée/sortie
4. Endpoint API `/integrations/taiga/webhook`

## Secrets

| Secret | Contenu |
|--------|---------|
| `kore-taiga-api-key` | Clé API Kore pour Taiga |
| `taiga-kore-mapping` | JSON mapping projets Taiga ↔ clients Kore |

Exemple `taiga-kore-mapping` :

```json
{
  "projects": {
    "1": {"kore_client_id": "uuid-client", "default_assignee": "uuid-user"}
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
