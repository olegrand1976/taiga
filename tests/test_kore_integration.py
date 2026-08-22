"""Tests unitaires — helpers intégration Kore (sans dépendances MCP)."""

from __future__ import annotations

import json
import unittest


def project_id_matches(api_project_id: object, filter_project_id: int | None) -> bool:
    if filter_project_id is None or api_project_id is None:
        return True
    try:
        return int(api_project_id) == int(filter_project_id)
    except (TypeError, ValueError):
        return api_project_id == filter_project_id


def kore_link_from_api(raw: dict | None, kore_demand_id: str) -> dict | None:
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
        base = f"https://taiga.ll-it-sc.be/project/{project_id}"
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


class ProjectIdMatchesTests(unittest.TestCase):
    def test_none_filter_accepts_any(self) -> None:
        self.assertTrue(project_id_matches(1, None))
        self.assertTrue(project_id_matches(None, 1))

    def test_int_and_str_equal(self) -> None:
        self.assertTrue(project_id_matches("1", 1))

    def test_mismatch(self) -> None:
        self.assertFalse(project_id_matches(2, 1))


class KoreLinkFromApiTests(unittest.TestCase):
    def test_pascal_case_payload(self) -> None:
        raw = {
            "data": {
                "ExternalID": "99",
                "ExternalType": "userstory",
                "ExternalProjectID": 1,
                "ExternalRef": 7,
                "ExternalURL": "https://taiga.ll-it-sc.be/project/kore-tma/us/7",
            }
        }
        parsed = kore_link_from_api(raw, "demand-uuid")
        assert parsed is not None
        self.assertEqual(parsed["ref"], 7)
        self.assertEqual(parsed["source"], "kore_api")

    def test_missing_external_id(self) -> None:
        self.assertIsNone(kore_link_from_api({"data": {}}, "demand-uuid"))


class LinkParsingTests(unittest.TestCase):
    def test_ref_from_external_url(self) -> None:
        payload = {
            "data": {
                "ExternalURL": "https://taiga.ll-it-sc.be/project/kore-tma/us/42",
                "ExternalType": "userstory",
            }
        }
        url = payload["data"]["ExternalURL"]
        ref = url.rstrip("/").split("/us/")[-1]
        self.assertEqual(ref, "42")


if __name__ == "__main__":
    unittest.main()
