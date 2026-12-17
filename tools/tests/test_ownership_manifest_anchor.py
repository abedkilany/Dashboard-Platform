"""Source fixtures for the external ownership-manifest trust anchor. NOT RUN in S03."""
from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
GUARD = ROOT / "tools/check_ownership.py"
MANIFEST = ROOT / "docs/ownership/D01-S03.json"
TRUSTED_FIXTURE = ROOT / "tools/tests/fixtures/trusted-reservation.json"
PINNED_PARENT = "793b880ebb5b4aae9f651ed92af3d85ca4b7a239"
# Copied from the manager's independently recorded Issue #1 comment #7813239799.
TRUSTED_SHA256 = "c6e3cc5f8ef9429c25cbcb8da403c36f7bee3e42a712bc0772b87c7f03d5ba6c"
TRUSTED_FIXTURE_SHA256 = "bb2c17726fb21de597ffd5878ee5fce1a6917b5f551d6a02605d27f8026d967e"


def call_guard(
    manifest: Path,
    digest: str | None,
    *,
    historical: bool = False,
) -> subprocess.CompletedProcess[str]:
    command = [
        sys.executable,
        str(GUARD),
        "--manifest",
        str(manifest),
        "--worker",
        "W2",
        "--expected-workers",
        "W1",
        "W2",
        "--stage",
        "D01",
        "--session",
        "S03",
        "--baseline",
        PINNED_PARENT,
    ]
    if digest is not None:
        command.extend(["--expected-manifest-sha256", digest])
    if historical:
        command.append("--historical-audit")
    return subprocess.run(command, cwd=ROOT, text=True, capture_output=True, check=False)


class ManifestAnchorFixtures(unittest.TestCase):
    def test_valid_trusted_reservation(self) -> None:
        result = call_guard(TRUSTED_FIXTURE, TRUSTED_FIXTURE_SHA256)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_manager_anchored_reservation_historical_audit(self) -> None:
        result = call_guard(MANIFEST, TRUSTED_SHA256, historical=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("AUDIT ONLY", result.stdout)

    def test_missing_anchor_fails_closed(self) -> None:
        result = call_guard(TRUSTED_FIXTURE, None)
        self.assertNotEqual(result.returncode, 0)

    def test_wrong_anchor_fails_closed(self) -> None:
        result = call_guard(TRUSTED_FIXTURE, "0" * 64)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA-256", result.stderr)

    def test_tampering_and_self_grant_fail_with_pinned_fixture_anchor(self) -> None:
        data = json.loads(TRUSTED_FIXTURE.read_text())
        data["assignments"][1]["paths"] = ["**"]
        with tempfile.TemporaryDirectory() as directory:
            candidate = Path(directory) / "self-grant.json"
            candidate.write_text(json.dumps(data))
            result = call_guard(candidate, TRUSTED_FIXTURE_SHA256)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA-256", result.stderr)

    def test_expired_manifest_is_historical_audit_only(self) -> None:
        data = json.loads(TRUSTED_FIXTURE.read_text())
        data["expiresAtUtc"] = "2000-01-01T00:00:00Z"
        raw = json.dumps(data).encode()
        digest = hashlib.sha256(raw).hexdigest()
        with tempfile.TemporaryDirectory() as directory:
            candidate = Path(directory) / "expired.json"
            candidate.write_bytes(raw)
            active = call_guard(candidate, digest)
            audit = call_guard(candidate, digest, historical=True)
        self.assertNotEqual(active.returncode, 0)
        self.assertEqual(audit.returncode, 0, audit.stderr)
        self.assertIn("AUDIT ONLY", audit.stdout)


if __name__ == "__main__":
    unittest.main()
