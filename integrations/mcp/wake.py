"""Wake / sleep taiga-vm via Compute Engine API."""

from __future__ import annotations

import asyncio
import os
import time
from datetime import datetime
from zoneinfo import ZoneInfo

from google.cloud import compute_v1

PARIS = ZoneInfo("Europe/Paris")

_project = os.environ.get("GCP_PROJECT_ID", "premedica-prod-2025")
_zone = os.environ.get("GCP_ZONE", "europe-west9-b")
_vm_name = os.environ.get("TAIGA_VM_NAME", "taiga-vm")
_idle_minutes = int(os.environ.get("TAIGA_MCP_IDLE_MINUTES", "15"))

_mcp_wake_session = False
_last_activity: float = 0.0
_idle_task: asyncio.Task | None = None


def _in_scheduled_on_window() -> bool:
    now = datetime.now(PARIS)
    minutes = now.hour * 60 + now.minute
    start = 8 * 60 + 30
    stop = 22 * 60 + 30
    return start <= minutes < stop


def _instance_status_sync() -> str:
    client = compute_v1.InstancesClient()
    inst = client.get(project=_project, zone=_zone, instance=_vm_name)
    return inst.status


def _start_vm_sync() -> None:
    if _instance_status_sync() == "RUNNING":
        return
    client = compute_v1.InstancesClient()
    client.start(project=_project, zone=_zone, instance=_vm_name)


def _stop_vm_sync() -> None:
    if _instance_status_sync() != "RUNNING":
        return
    client = compute_v1.InstancesClient()
    client.stop(project=_project, zone=_zone, instance=_vm_name)


async def instance_status() -> str:
    return await asyncio.to_thread(_instance_status_sync)


async def start_vm() -> None:
    await asyncio.to_thread(_start_vm_sync)


async def stop_vm() -> None:
    await asyncio.to_thread(_stop_vm_sync)


async def wait_for_taiga_api(taiga_client, timeout_sec: int = 300) -> bool:
    deadline = time.monotonic() + timeout_sec
    while time.monotonic() < deadline:
        if await taiga_client.health_ok():
            return True
        await asyncio.sleep(5)
    return False


async def _idle_shutdown_loop() -> None:
    global _mcp_wake_session
    while True:
        await asyncio.sleep(30)
        if not _mcp_wake_session:
            continue
        if _in_scheduled_on_window():
            continue
        if time.monotonic() - _last_activity >= _idle_minutes * 60:
            await stop_vm()
            _mcp_wake_session = False


def touch_activity() -> None:
    global _last_activity, _idle_task
    _last_activity = time.monotonic()
    if _idle_task is None or _idle_task.done():
        _idle_task = asyncio.create_task(_idle_shutdown_loop())


async def ensure_taiga_ready(taiga_client) -> None:
    global _mcp_wake_session
    status = await instance_status()
    if status != "RUNNING":
        await start_vm()
        _mcp_wake_session = True
        ok = await wait_for_taiga_api(taiga_client)
        if not ok:
            raise RuntimeError("Taiga API indisponible après démarrage VM (timeout)")
    touch_activity()
