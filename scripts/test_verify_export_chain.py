"""Synthetic-only regressions for the offline BADAN chain verifier."""
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("verify_export_chain", Path(__file__).with_name("verify_export_chain.py"))
checker = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = checker
SPEC.loader.exec_module(checker)
T0 = "2026-11-12T10:00:00+00:00"
T1 = "2026-11-12T11:00:00+00:00"
T2 = "2026-11-12T12:00:00+00:00"


class ChainTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.folder = Path(self.tmp.name)

    def bundle(self, name, **fields):
        manifest = {"export_id": name, "is_delta": True, "cursor_before": T0,
                    "cursor_after": T1, "generated_at": T2, "previous_manifest_sha": None}
        manifest.update(fields)
        payload = json.dumps({"manifest": manifest}).encode()
        path = self.folder / (name + ".json")
        path.write_bytes(payload)
        return hashlib.sha256(payload).hexdigest()

    def result(self):
        return checker.verify_folder(self.folder)

    def test_valid_offset_equivalent_chain(self):
        sha = self.bundle("first")
        self.bundle("second", previous_manifest_sha=sha, cursor_before="2026-11-12T15:00:00+04:00", cursor_after=T2)
        result = self.result()
        self.assertTrue(result.ok, result.errors)
        self.assertEqual(result.order, ["first", "second"])

    def test_malformed_json_is_not_hidden(self):
        self.bundle("valid")
        (self.folder / "truncated.json").write_text('{"manifest":')
        self.assertFalse(self.result().ok)
        self.assertIn("invalid JSON", " ".join(self.result().errors))

    def test_invalid_utf8_is_not_hidden(self):
        self.bundle("valid")
        (self.folder / "broken.json").write_bytes(b'\xff')
        self.assertFalse(self.result().ok)

    def test_unreadable_file_is_reported_without_raw_os_error(self):
        path = self.folder / "blocked.json"
        path.write_text('{}')
        with patch.object(Path, "read_bytes", side_effect=PermissionError("private contents")):
            result = self.result()
        self.assertFalse(result.ok)
        self.assertIn("cannot read", " ".join(result.errors))
        self.assertNotIn("private contents", " ".join(result.errors))

    def test_unrelated_valid_json_is_ignored(self):
        self.bundle("valid")
        (self.folder / "index.json").write_text('{"exports": []}')
        self.assertTrue(self.result().ok)

    def test_single_bundle_invalid_timestamp_rejected(self):
        self.bundle("one", cursor_after="not-a-date")
        self.assertFalse(self.result().ok)

    def test_naive_and_date_only_timestamps_rejected(self):
        for value in ["2026-11-12T11:00:00", "2026-11-12", 42, [], {}]:
            with self.subTest(value=value):
                self.bundle("one", cursor_after=value)
                self.assertFalse(self.result().ok)

    def test_naive_child_does_not_crash(self):
        sha = self.bundle("first")
        self.bundle("second", previous_manifest_sha=sha, cursor_before=T1, cursor_after="2026-11-12T12:00:00")
        self.assertFalse(self.result().ok)

    def test_single_bundle_reversed_window_rejected(self):
        self.bundle("one", cursor_before=T2, cursor_after=T0)
        self.assertFalse(self.result().ok)

    def test_boundary_gap_rejected(self):
        sha = self.bundle("first")
        self.bundle("second", previous_manifest_sha=sha, cursor_before=T2, cursor_after=T2)
        self.assertFalse(self.result().ok)

    def test_null_cursors_remain_supported(self):
        sha = self.bundle("first", cursor_before=None, cursor_after=None)
        self.bundle("second", previous_manifest_sha=sha, cursor_before=None, cursor_after=None)
        self.assertTrue(self.result().ok)

    def test_mid_history_window_remains_supported(self):
        self.bundle("one", previous_manifest_sha="a" * 64)
        self.assertTrue(self.result().ok)

    def test_bad_manifest_types_are_not_coerced(self):
        for fields in [{"export_id": None}, {"export_id": {}}, {"export_id": ""},
                       {"is_delta": "false"}, {"previous_manifest_sha": []},
                       {"previous_manifest_sha": ""}, {"previous_manifest_sha": "not-a-hash"}]:
            with self.subTest(fields=fields):
                self.bundle("one", **fields)
                self.assertFalse(self.result().ok)

    def test_duplicate_export_id_rejected(self):
        sha = self.bundle("first", export_id="reused")
        self.bundle("second", export_id="reused", previous_manifest_sha=sha, cursor_before=T1, cursor_after=T2)
        self.assertFalse(self.result().ok)

    def test_fork_rejected(self):
        sha = self.bundle("first")
        self.bundle("second", previous_manifest_sha=sha, cursor_before=T1, cursor_after=T2)
        self.bundle("third", previous_manifest_sha=sha, cursor_before=T1, cursor_after=T2)
        self.assertFalse(self.result().ok)

    def test_tampered_chain_rejected(self):
        sha = self.bundle("first")
        self.bundle("second", previous_manifest_sha=sha, cursor_before=T1, cursor_after=T2)
        with (self.folder / "first.json").open("a") as file:
            file.write("\n")
        self.assertFalse(self.result().ok)

    def test_payload_read_once(self):
        self.bundle("one")
        original = Path.read_bytes
        reads = []
        def read(path):
            reads.append(path)
            return original(path)
        with patch.object(Path, "read_bytes", read):
            self.assertTrue(self.result().ok)
        self.assertEqual(len(reads), 1)

    def test_cli_json_failure_has_no_traceback(self):
        self.bundle("one", previous_manifest_sha={"bad": True})
        run = subprocess.run([sys.executable, str(SPEC.origin), str(self.folder), "--json"], capture_output=True, text=True)
        self.assertEqual(run.returncode, 1)
        self.assertFalse(json.loads(run.stdout)["ok"])
        self.assertEqual(run.stderr, "")

    def test_original_golden_fixture(self):
        result = checker.verify_folder(Path(__file__).resolve().parents[1] / "packages/fixtures/export/delta-chain")
        self.assertTrue(result.ok, result.errors)
        self.assertEqual(result.count, 2)


if __name__ == "__main__":
    unittest.main()
