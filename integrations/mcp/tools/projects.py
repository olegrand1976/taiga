"""Tools MCP — projets et user stories Taiga."""

from __future__ import annotations

from integrations.mcp.taiga_client import TaigaClient
from integrations.mcp.wake import ensure_taiga_ready, touch_activity


def _client() -> TaigaClient:
    return TaigaClient()


async def list_projects() -> list[dict]:
    """Liste les projets Taiga accessibles."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    return await client.get("/projects")


async def get_project(project_id: int) -> dict:
    """Détail d'un projet Taiga par ID."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    return await client.get(f"/projects/{project_id}")


async def list_user_stories(project_id: int, status: str | None = None) -> list[dict]:
    """Liste les user stories d'un projet (filtre status optionnel)."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    params: dict = {"project": project_id}
    if status:
        params["status__name"] = status
    return await client.get("/userstories", params=params)


async def get_user_story(project_id: int, ref: int) -> dict:
    """Récupère une user story par ref (#N) dans un projet."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    return await client.get("/userstories/by_ref", params={"ref": ref, "project": project_id})


async def create_user_story(project_id: int, subject: str, description: str = "") -> dict:
    """Crée une user story dans un projet Taiga."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    return await client.post(
        "/userstories",
        {"project": project_id, "subject": subject, "description": description},
    )


async def update_user_story(user_story_id: int, patch: dict) -> dict:
    """Met à jour partiellement une user story (status, assigné, points…)."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    return await client.patch(f"/userstories/{user_story_id}", patch)


async def list_tasks(project_id: int) -> list[dict]:
    """Liste les tâches d'un projet Taiga."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    return await client.get("/tasks", params={"project": project_id})


async def create_task(project_id: int, subject: str, user_story: int | None = None) -> dict:
    """Crée une tâche Taiga, optionnellement liée à une user story."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    payload: dict = {"project": project_id, "subject": subject}
    if user_story is not None:
        payload["user_story"] = user_story
    return await client.post("/tasks", payload)


async def list_milestones(project_id: int) -> list[dict]:
    """Liste les sprints/milestones d'un projet."""
    client = _client()
    await ensure_taiga_ready(client)
    touch_activity()
    return await client.get("/milestones", params={"project": project_id})
