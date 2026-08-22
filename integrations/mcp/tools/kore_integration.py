"""Tools MCP — intégration traçabilité Kore."""

from __future__ import annotations

import json
import logging
import os

import httpx

from integrations.kore.client import KoreClient
from integrations.mcp.taiga_client import TaigaClient
from integrations.mcp.wake import ensure_taiga_ready, instance_status, touch_activity

TAIGA_PUBLIC = os.environ.get("TAIGA_PUBLIC_URL", "https://taiga.ll-it-sc.be")
KORE_PUBLIC = os.environ.get("KORE_PUBLIC_URL", "https://kore.ll-it-sc.be")

logger = logging.getLogger(__name__)


def _kore_mapping() -> dict:
    raw = os.environ.get("TAIGA_KORE_MAPPING", "{}")
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        return {}


def _trace_footer(system: str, entity_id: str, url: str) -> str:
    return f"\n\n🔗 {system} {entity_id} — {url}"


async def get_taiga_status() -> dict:
    """État VM taiga-vm et santé API."""
    client = TaigaClient()
    try:
        status = await instance_status()
    except Exception as exc:  # noqa: BLE001
        status = f"unknown ({exc})"
    api_ok = await client.health_ok() if status == "RUNNING" else False
    return {"vm_status": status, "api_ok": api_ok, "url": TAIGA_PUBLIC}


async def get_kore_link(taiga_project_id: int, taiga_ref: int) -> dict:
    """Résout les liens Taiga ↔ Kore via external_reference."""
    client = TaigaClient()
    await ensure_taiga_ready(client)
    touch_activity()
    us = await client.get(
        "/userstories/by_ref",
        params={"ref": taiga_ref, "project": taiga_project_id},
    )
    ext = us.get("external_reference") or []
    kore_id = ext[1] if len(ext) >= 2 and ext[0] == "kore" else None
    return {
        "taiga": {
            "id": us.get("id"),
            "ref": us.get("ref"),
            "subject": us.get("subject"),
            "url": f"{TAIGA_PUBLIC}/project/{taiga_project_id}/us/{taiga_ref}",
        },
        "kore": {
            "demand_id": kore_id,
            "url": f"{KORE_PUBLIC}/tma/demands/{kore_id}" if kore_id else None,
        },
    }


async def link_user_story_to_kore(
    taiga_project_id: int,
    taiga_ref: int,
    kore_demand_id: str,
    subject: str | None = None,
) -> dict:
    """Lie une user story Taiga à une demand Kore (external_reference + footer description)."""
    mapping = _kore_mapping()
    app_id = mapping.get("kore_application_id")

    taiga = TaigaClient()
    await ensure_taiga_ready(taiga)
    touch_activity()

    us = await taiga.get(
        "/userstories/by_ref",
        params={"ref": taiga_ref, "project": taiga_project_id},
    )
    kore_url = f"{KORE_PUBLIC}/tma/demands/{kore_demand_id}"
    taiga_url = f"{TAIGA_PUBLIC}/project/{taiga_project_id}/us/{taiga_ref}"
    footer = _trace_footer("Kore demand", kore_demand_id, kore_url)
    desc = us.get("description") or ""
    if kore_demand_id not in desc:
        desc += footer

    updated = await taiga.patch(
        f"/userstories/{us['id']}",
        {
            "description": desc,
            "external_reference": ["kore", kore_demand_id],
        },
    )

    kore_note = ""
    if app_id:
        kore = KoreClient()
        try:
            demand = await kore.get(f"/demands/{kore_demand_id}")
            kore_note = _trace_footer("Taiga US", f"#{taiga_ref}", taiga_url)
            await kore.post(
                f"/demands/{kore_demand_id}/analysis",
                {
                    "functional": (demand.get("analysis") or {}).get("functional", "")
                    + kore_note,
                },
            )
        except Exception as exc:  # noqa: BLE001
            kore_note = f"(Kore update skipped: {exc})"

    return {"taiga": updated, "kore_demand_id": kore_demand_id, "kore_update": kore_note or "ok"}


async def link_issue_to_kore(
    taiga_project_id: int,
    taiga_ref: int,
    kore_demand_id: str,
) -> dict:
    """Lie une issue Taiga à une demand Kore."""
    taiga = TaigaClient()
    await ensure_taiga_ready(taiga)
    touch_activity()
    issue = await taiga.get(
        "/issues/by_ref",
        params={"ref": taiga_ref, "project": taiga_project_id},
    )
    kore_url = f"{KORE_PUBLIC}/tma/demands/{kore_demand_id}"
    footer = _trace_footer("Kore demand", kore_demand_id, kore_url)
    desc = issue.get("description") or ""
    if kore_demand_id not in desc:
        desc += footer
    updated = await taiga.patch(
        f"/issues/{issue['id']}",
        {
            "description": desc,
            "external_reference": ["kore", kore_demand_id],
        },
    )
    return {"taiga_issue": updated, "kore_demand_id": kore_demand_id}


def _project_id_matches(api_project_id: object, filter_project_id: int | None) -> bool:
    if filter_project_id is None or api_project_id is None:
        return True
    try:
        return int(api_project_id) == int(filter_project_id)
    except (TypeError, ValueError):
        return api_project_id == filter_project_id


def _kore_link_from_api(raw: dict | None, kore_demand_id: str) -> dict | None:
    if not raw:
        return None
    data = raw.get("data") if isinstance(raw.get("data"), dict) else raw
    ext_id = data.get("ExternalID") or data.get("externalId") or data.get("external_id")
    if not ext_id:
        return None
    entity_type = (data.get("ExternalType") or data.get("externalType") or "userstory").lower()
    project_id = data.get("ExternalProjectID") or data.get("externalProjectId")
    ref = data.get("ExternalRef") or data.get("externalRef")
    url = data.get("ExternalURL") or data.get("externalUrl") or data.get("external_url")
    if not url and project_id and ref:
        base = f"{TAIGA_PUBLIC}/project/{project_id}"
        url = f"{base}/us/{ref}" if entity_type == "userstory" else f"{base}/issue/{ref}"
    return {
        "found": True,
        "entity_type": entity_type,
        "project_id": project_id,
        "ref": ref,
        "id": ext_id,
        "subject": None,
        "url": url,
        "kore_demand_id": kore_demand_id,
        "source": "kore_api",
    }


async def find_by_kore_demand(kore_demand_id: str, taiga_project_id: int | None = None) -> dict:
    """Retrouve user story ou issue Taiga liée à une demand Kore."""
    kore = KoreClient()
    kore_api_warning: str | None = None
    try:
        link = await kore.get_optional(f"/integrations/taiga/links/by-demand/{kore_demand_id}")
        parsed = _kore_link_from_api(link, kore_demand_id)
        if parsed and _project_id_matches(parsed.get("project_id"), taiga_project_id):
            return parsed
    except httpx.HTTPStatusError as exc:
        status = exc.response.status_code
        if status in (401, 403):
            logger.warning("Kore API auth failed for find_by_kore_demand (%s)", status)
            return {
                "found": False,
                "kore_demand_id": kore_demand_id,
                "kore_api_error": f"Kore API authentication failed (HTTP {status})",
                "source": "kore_api",
            }
        if status < 500:
            logger.warning("Kore API client error for find_by_kore_demand (%s)", status)
            return {
                "found": False,
                "kore_demand_id": kore_demand_id,
                "kore_api_error": f"Kore API error (HTTP {status})",
                "source": "kore_api",
            }
        logger.warning("Kore API server error, falling back to Taiga scan (%s)", status)
        kore_api_warning = f"Kore API unavailable (HTTP {status}), Taiga scan used"
    except httpx.HTTPError as exc:
        logger.warning("Kore API unreachable, falling back to Taiga scan: %s", exc)
        kore_api_warning = f"Kore API unreachable ({exc}), Taiga scan used"

    taiga = TaigaClient()
    await ensure_taiga_ready(taiga)
    touch_activity()

    projects = (
        [await taiga.get(f"/projects/{taiga_project_id}")]
        if taiga_project_id
        else await taiga.get("/projects")
    )

    for project in projects:
        pid = project["id"]
        for entity_type, path in (("userstory", "/userstories"), ("issue", "/issues")):
            items = await taiga.get(path, params={"project": pid})
            for item in items:
                ext = item.get("external_reference") or []
                if len(ext) >= 2 and ext[0] == "kore" and ext[1] == kore_demand_id:
                    ref = item.get("ref")
                    url_base = f"{TAIGA_PUBLIC}/project/{pid}"
                    if entity_type == "userstory":
                        url = f"{url_base}/us/{ref}"
                    else:
                        url = f"{url_base}/issue/{ref}"
                    result = {
                        "found": True,
                        "entity_type": entity_type,
                        "project_id": pid,
                        "ref": ref,
                        "id": item.get("id"),
                        "subject": item.get("subject"),
                        "url": url,
                        "kore_demand_id": kore_demand_id,
                        "source": "taiga_scan",
                    }
                    if kore_api_warning:
                        result["kore_api_warning"] = kore_api_warning
                    return result

    result: dict = {"found": False, "kore_demand_id": kore_demand_id}
    if kore_api_warning:
        result["kore_api_warning"] = kore_api_warning
    return result


async def sync_kore_users(dry_run: bool = True) -> list[dict]:
    """Propose ou persiste un mapping users Taiga ↔ Kore par email."""
    taiga = TaigaClient()
    kore = KoreClient()
    await ensure_taiga_ready(taiga)
    touch_activity()

    taiga_users = await taiga.get("/users")
    kore_users = await kore.get("/users")

    kore_by_email = {
        (u.get("email") or "").lower(): u
        for u in kore_users
        if u.get("email")
    }

    proposals = []
    for tu in taiga_users:
        email = (tu.get("email") or "").lower()
        ku = kore_by_email.get(email)
        if not ku:
            continue
        entry = {
            "taiga_username": tu.get("username"),
            "taiga_user_id": tu.get("id"),
            "taiga_email": email,
            "kore_login": ku.get("login"),
            "kore_user_id": ku.get("id"),
            "match_method": "email",
            "persisted": False,
        }
        if not dry_run:
            try:
                await kore.post(
                    "/integrations/taiga/user-mappings",
                    {
                        "taigaUserId": tu.get("id"),
                        "taigaUsername": tu.get("username"),
                        "koreUserId": ku.get("id"),
                        "matchMethod": "email",
                    },
                )
                entry["persisted"] = True
            except Exception as exc:  # noqa: BLE001
                entry["persist_error"] = str(exc)
        proposals.append(entry)
    return proposals
