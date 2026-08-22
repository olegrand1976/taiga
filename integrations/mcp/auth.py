import os

from starlette.middleware.base import BaseHTTPMiddleware
from starlette.requests import Request
from starlette.responses import JSONResponse
from starlette.types import ASGIApp


def get_expected_api_key() -> str:
    return (os.environ.get("TAIGA_MCP_API_KEY") or "").strip()


def extract_token(request: Request) -> str:
    auth = request.headers.get("authorization", "")
    if auth.lower().startswith("bearer "):
        return auth[7:].strip()
    return (request.headers.get("x-taiga-mcp-key") or "").strip()


def is_public_path(path: str) -> bool:
    return path in ("/health", "/healthz")


class APIKeyAuthMiddleware(BaseHTTPMiddleware):
    def __init__(self, app: ASGIApp, expected_key: str) -> None:
        super().__init__(app)
        self.expected_key = expected_key

    async def dispatch(self, request: Request, call_next):
        if is_public_path(request.url.path):
            return await call_next(request)
        if not self.expected_key:
            return JSONResponse({"error": "TAIGA_MCP_API_KEY non configurée"}, status_code=503)
        if extract_token(request) != self.expected_key:
            return JSONResponse({"error": "Unauthorized"}, status_code=401)
        return await call_next(request)


def wrap_with_auth(app: ASGIApp) -> ASGIApp:
    return APIKeyAuthMiddleware(app, expected_key=get_expected_api_key())
