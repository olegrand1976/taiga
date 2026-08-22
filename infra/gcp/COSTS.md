# Taiga — FinOps & coûts estimés

## Architecture retenue

| Ressource | Spec | Coût estimé/mois |
|-----------|------|------------------|
| VM `taiga-vm` | e2-small, pd-standard 20 Go, sans IP publique | ~6–8 € |
| Cloud SQL | Partagé `premedica-db-staging` (base `taiga`) | ~0 € marginal |
| Load Balancer | Partagé Premedica (`34.54.99.89`) | ~0 € marginal |
| Cloud Run `taiga-mcp` | min-instances=0, ~512 Mi | ~0–2 € |
| Cloud NAT `premedica-nat` | Egress VM privée (VPC partagé) | ~3–5 € |
| GCS backups | `taiga/backups/` + `taiga/media/` | ~1–2 € |
| Cloud Scheduler | stop/start VM (2 jobs) | ~0,10 € |

**Total estimé : 11–20 €/mois** (hors trafic sortant et mails SMTP).

## Optimisations actives

### Arrêt nocturne VM

- **Stop** : 22h30 Europe/Paris (`taiga-vm-stop`)
- **Start** : 8h30 Europe/Paris (`taiga-vm-start`)
- Économie : ~10 h/j × 30 j ≈ 300 h VM/mois

```bash
./infra/gcp/setup-cost-scheduler.sh
```

### MCP wake-on-demand

Le service Cloud Run `taiga-mcp` (min=0) :
1. Démarre la VM si arrêtée lors d'un appel MCP
2. Arrête la VM après **15 min d'inactivité** — uniquement **hors fenêtre 8h30–22h30**

### Pas de Cloud Run pour la stack Taiga

RabbitMQ + workers async/events rendent un découpage Cloud Run complet plus coûteux qu'une VM unique.

## Labels FinOps

Ressources taguées `app=taiga, env=prod` :
- `taiga-vm` → `(taiga, prod)` dans `resolve_finops_labels.py`
- `taiga-mcp` → `(taiga, prod)`

## Monitoring coûts

Dashboard GCP Billing → filtre label `app=taiga` ou ressource `taiga-vm`.
