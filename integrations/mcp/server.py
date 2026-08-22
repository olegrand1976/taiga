"""Point d'entrée FastMCP — Taiga LL-IT."""

from __future__ import annotations

import logging
import os

from fastmcp import FastMCP
from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Mount, Route

from integrations.mcp.auth import wrap_with_auth
from integrations.mcp.tools import kore_integration, projects

logger = logging.getLogger(__name__)


def _register_tools(mcp: FastMCP) -> None:
    read_tools = [
        projects.list_projects,
        projects.get_project,
        projects.list_user_stories,
        projects.get_user_story,
        projects.list_tasks,
        projects.list_milestones,
        kore_integration.get_taiga_status,
        kore_integration.get_kore_link,
        kore_integration.find_by_kore_demand,
        kore_integration.sync_kore_users,
    ]
    write_tools = [
        projects.create_user_story,
        projects.update_user_story,
        projects.create_task,
        kore_integration.link_user_story_to_kore,
        kore_integration.link_issue_to_kore,
    ]

    for fn in read_tools:
        mcp.tool(tags={"read"})(fn)
    for fn in write_tools:
        mcp.tool(tags={"write"})(fn)


def create_mcp() -> FastMCP:
    mcp = FastMCP(
        "taiga",
        instructions=(
            "Taiga LL-IT — gestion de projets Scrum/Kanban. "
            "Wake-on-demand : la VM démarre automatiquement si arrêtée. "
            "Tools integration : lier user stories/issues Taiga aux demands Kore."
        ),
    )
    _register_tools(mcp)
    return mcp


async def health_handler(_request):
    return JSONResponse({"ok": True, "service": "taiga-mcp"})


def build_asgi_app() -> Starlette:
    mcp = create_mcp()
    try:
        mcp_app = mcp.http_app(path="/mcp")
    except TypeError:
        mcp_app = mcp.http_app()

    return wrap_with_auth(
        Starlette(
            routes=[
                Route("/health", endpoint=health_handler, methods=["GET"]),
                Route("/healthz", endpoint=health_handler, methods=["GET"]),
                Mount("/", app=mcp_app),
            ]
        )
    )


def main() -> None:
    port = int(os.environ.get("PORT", "8080"))
    logging.basicConfig(level=logging.INFO)
    logger.info("Démarrage MCP taiga sur port %s", port)

    import uvicorn

    uvicorn.run(build_asgi_app(), host="0.0.0.0", port=port, log_level="info")


if __name__ == "__main__":
    main()
