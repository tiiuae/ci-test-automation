# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).parents[1]))
from local_history import compare_history


def report(day, status="FAIL", pipeline="ghaf-nightly", message="Recorder unavailable"):
    return {"source_url": f"https://ci.example/artifacts/{pipeline}/{day}_200000001/",
            "targets": [{"name": "Lenovo", "manifest": {"source": {"revision": "abc"}},
                         "runs": [{"metadata": {"target": "lenovo-x1", "effective_testagent_host": "release"},
                                   "phases": [{"name": "regression", "tests": [
                                       {"name": "Recorder", "status": status, "message": message,
                                        "url": "https://ci.example/log.html#s1-t1"}]}]}]}]}


class LocalHistoryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def save(self, name, value):
        path = self.root / name / "analysis.json"
        path.parent.mkdir()
        path.write_text(json.dumps(value))
        return path

    def test_month_includes_pass_controls_and_excludes_future_and_other_pipeline(self):
        before = self.save("old", report("20261029"))
        control = self.save("control", report("20261030", "PASS", message=""))
        recent = report("20261129")
        recent["source_url"] = recent["source_url"].rstrip("/") + "-commit_abc/"
        phase = recent["targets"][0]["runs"][0]["phases"][0]
        phase.pop("name")
        phase["xml_url"] = recent["source_url"] + "Robot-Framework/test-suites/regression/output.xml"
        self.save("recent", recent)
        self.save("future", report("20261201"))
        self.save("performance", report("20261128", pipeline="ghaf-nightly-perftest"))
        original = control.read_bytes()
        result = compare_history(report("20261130"), self.root)
        self.assertEqual(result["window_start"], "2026-10-30")
        self.assertEqual(result["window_end"], "2026-11-29")
        self.assertEqual(len(result["runs"]), 2)
        self.assertEqual(result["runs"][1]["observations"][0]["phase"], "regression")
        self.assertEqual(result["runs"][0]["observations"][0]["test"]["status"], "PASS")
        self.assertEqual(control.read_bytes(), original)
        self.assertNotIn(str(before), str(result["runs"]))
        self.assertTrue(result["missing_dates"])

    def test_stale_archive_uses_latest_available_month_and_reports_gap(self):
        self.save("start", report("20260801"))
        self.save("end", report("20260831"))
        result = compare_history(report("20261130"), self.root)
        self.assertEqual(result["window_start"], "2026-08-01")
        self.assertEqual(result["window_end"], "2026-08-31")
        self.assertEqual(len(result["runs"]), 2)
        self.assertIn("No saved runs in the preceding 31 days", " ".join(result["limitations"]))

    def test_empty_or_unreadable_history_does_not_claim_coverage(self):
        bad = self.save("bad", {})
        bad.write_text("invalid JSON")
        result = compare_history(report("20261130"), self.root)
        self.assertEqual(result["runs"], [])
        self.assertIsNone(result["available_start"])
        self.assertEqual(len(result["missing_dates"]), 31)
        self.assertIn(str(bad), " ".join(result["limitations"]))

    def test_malformed_test_records_are_skipped_without_counting_coverage(self):
        for index, test in enumerate((None, {}, {"name": "Recorder", "status": "INVALID"})):
            value = report("20261128")
            value["targets"][0]["runs"][0]["phases"][0]["tests"] = [test]
            self.save(f"bad-{index}", value)
        self.save("valid", report("20261129", "PASS"))
        result = compare_history(report("20261130"), self.root)
        self.assertEqual(len(result["runs"]), 1)
        self.assertEqual(result["available_start"], "2026-11-29")
        self.assertIn("2026-11-28", result["missing_dates"])
        self.assertEqual(sum("Invalid saved test" in note for note in result["limitations"]), 3)

    def test_invalid_matching_metadata_does_not_abort_comparison(self):
        value = report("20261128")
        value["targets"][0]["runs"][0]["metadata"] = None
        self.save("bad", value)
        self.save("valid", report("20261129"))
        result = compare_history(report("20261130"), self.root)
        self.assertEqual(len(result["runs"]), 1)
        self.assertIn("Invalid saved target or configuration", " ".join(result["limitations"]))

    def test_duplicate_archive_is_compared_once_without_saved_ai(self):
        value = report("20261129")
        value["targets"][0]["runs"][0]["phases"][0]["tests"][0]["ai_assessment"] = {"finding": "Old guess"}
        self.save("one", value)
        self.save("copy", value)
        result = compare_history(report("20261130"), self.root)
        self.assertEqual(len(result["runs"]), 1)
        self.assertNotIn("Old guess", str(result))

    def test_longer_period_includes_older_runs_and_respects_boundary(self):
        self.save("outside", report("20260930"))
        self.save("boundary", report("20261001", "PASS"))
        self.save("recent", report("20261129"))
        result = compare_history(report("20261130"), self.root, days=60)
        self.assertEqual(result["requested_days"], 60)
        self.assertEqual(result["window_start"], "2026-10-01")
        self.assertEqual(result["window_end"], "2026-11-29")
        self.assertEqual(len(result["runs"]), 2)
        self.assertEqual(len(result["missing_dates"]), 58)

    def test_stale_archive_keeps_requested_longer_period(self):
        self.save("boundary", report("20260703"))
        self.save("latest", report("20260831"))
        result = compare_history(report("20261130"), self.root, days=60)
        self.assertEqual(result["window_start"], "2026-07-03")
        self.assertEqual(result["window_end"], "2026-08-31")
        self.assertEqual(len(result["runs"]), 2)
        self.assertIn("60-day window", " ".join(result["limitations"]))

    def test_short_requested_periods_are_supported(self):
        self.save("recent", report("20261129"))
        self.save("earlier", report("20261128", "PASS"))
        for days in (1, 7, 14, 30):
            with self.subTest(days=days):
                result = compare_history(report("20261130"), self.root, days=days)
                self.assertEqual(result["requested_days"], days)
                self.assertEqual(len(result["runs"]), 1 if days == 1 else 2)
                if days == 1:
                    self.assertEqual(result["window_start"], "2026-11-29")
                    self.assertEqual(result["window_end"], "2026-11-29")
                    self.assertEqual(result["missing_dates"], [])

    def test_requested_period_larger_than_archive_uses_available_runs(self):
        self.save("earlier", report("20261128", "PASS"))
        self.save("latest", report("20261129"))
        result = compare_history(report("20261130"), self.root, days=365)
        self.assertEqual(len(result["runs"]), 2)
        self.assertEqual(result["available_start"], "2026-11-28")
        self.assertEqual(result["available_end"], "2026-11-29")
        self.assertEqual(len(result["missing_dates"]), 363)

    def test_nonpositive_period_is_rejected(self):
        for days in (0, -1):
            with self.subTest(days=days), self.assertRaisesRegex(ValueError, "positive"):
                compare_history(report("20261130"), self.root, days=days)

    def test_cli_writes_comparison_and_reports_invalid_selected_json(self):
        selected = self.save("selected", report("20261130"))
        previous = report("20261129", "PASS")
        secret = "history-test-secret"
        previous["targets"][0]["runs"][0]["metadata"].update(
            password=secret, url=f"https://user:{secret}@ci.example/?token={secret}",
        )
        original = self.save("previous", previous).read_bytes()
        command = [sys.executable, str(Path(__file__).parents[1] / "local_history.py"),
                   "--output", str(selected.parent), "--history-root", str(self.root), "--days", "1"]
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        exported = (selected.parent / "history-comparison.json").read_text()
        self.assertNotIn(secret, exported)
        self.assertEqual((self.root / "previous" / "analysis.json").read_bytes(), original)
        comparison = json.loads(exported)
        self.assertEqual(len(comparison["runs"]), 1)
        self.assertEqual(comparison["requested_days"], 1)
        selected.write_text("invalid JSON")
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertNotIn("Traceback", result.stderr)
