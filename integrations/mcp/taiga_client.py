"""Client HTTP Taiga REST API v1."""

from __future__ import annotations

import os
from typing import Any

import httpx

DEFAULT_TIMEOUT = 60.0


class TaigaClient:
    def __init__(
        self,
        base_url: str | None = None,
        username: str | None = None,
        password: str | None = None,
    ) -> None:
        self.base_url = (base_url or os.environ.get("TAIGA_API_URL", "https://taiga.ll-it-sc.be/api/v1")).rstrip("/")
        self.username = username or os.environ.get("TAIGA_API_USERNAME", "")
        self.password = password or os.environ.get("TAIGA_API_PASSWORD", "")
        self._token: str | None = None

    async def _auth_headers(self) -> dict[str, str]:
        if not self._token:
            async with httpx.AsyncClient(timeout=DEFAULT_TIMEOUT) as client:
                resp = await client.post(
                    f"{self.base_url}/auth",
                    json={"type": "normal", "username": self.username, "password": self.password},
                )
                resp.raise_for_status()
                self._token = resp.json()["auth_token"]
        return {"Authorization": f"Bearer {self._token}", "Content-Type": "application/json"}

    async def get(self, path: str, params: dict[str, Any] | None = None) -> Any:
        headers = await self._auth_headers()
        async with httpx.AsyncClient(timeout=DEFAULT_TIMEOUT) as client:
            resp = await client.get(f"{self.base_url}{path}", headers=headers, params=params)
            resp.raise_for_status()
            return resp.json()

    async def post(self, path: str, data: dict[str, Any]) -> Any:
        headers = await self._auth_headers()
        async with httpx.AsyncClient(timeout=DEFAULT_TIMEOUT) as client:
            resp = await client.post(f"{self.base_url}{path}", headers=headers, json=data)
            resp.raise_for_status()
            return resp.json()

    async def patch(self, path: str, data: dict[str, Any]) -> Any:
        headers = await self._auth_headers()
        async with httpx.AsyncClient(timeout=DEFAULT_TIMEOUT) as client:
            resp = await client.patch(f"{self.base_url}{path}", headers=headers, json=data)
            resp.raise_for_status()
            return resp.json()

    async def health_ok(self) -> bool:
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                resp = await client.get(f"{self.base_url}/")
                return resp.status_code == 200
        except httpx.HTTPError:
            return False
