"""Client HTTP Kore API v1."""

from __future__ import annotations

import os
from typing import Any

import httpx

DEFAULT_TIMEOUT = 60.0


class KoreClient:
    def __init__(
        self,
        base_url: str | None = None,
        api_key: str | None = None,
    ) -> None:
        self.base_url = (base_url or os.environ.get("KORE_API_URL", "https://kore.ll-it-sc.be/api/v1")).rstrip("/")
        self.api_key = api_key or os.environ.get("KORE_API_KEY", "")

    def _headers(self) -> dict[str, str]:
        headers = {"Content-Type": "application/json"}
        if self.api_key:
            headers["Authorization"] = f"Bearer {self.api_key}"
            headers["X-API-Key"] = self.api_key
        return headers

    async def get(self, path: str, params: dict[str, Any] | None = None) -> Any:
        async with httpx.AsyncClient(timeout=DEFAULT_TIMEOUT) as client:
            resp = await client.get(f"{self.base_url}{path}", headers=self._headers(), params=params)
            resp.raise_for_status()
            return resp.json()

    async def get_optional(self, path: str, params: dict[str, Any] | None = None) -> Any | None:
        async with httpx.AsyncClient(timeout=DEFAULT_TIMEOUT) as client:
            resp = await client.get(f"{self.base_url}{path}", headers=self._headers(), params=params)
            if resp.status_code == 404:
                return None
            resp.raise_for_status()
            return resp.json()

    async def post(self, path: str, data: dict[str, Any]) -> Any:
        async with httpx.AsyncClient(timeout=DEFAULT_TIMEOUT) as client:
            resp = await client.post(f"{self.base_url}{path}", headers=self._headers(), json=data)
            resp.raise_for_status()
            return resp.json()
