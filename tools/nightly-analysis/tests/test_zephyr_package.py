# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0

import json
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from copy import deepcopy
from hashlib import sha256
from io import StringIO
from pathlib import Path
from unittest.mock import patch

from robot.api import TestSuite

sys.path.insert(0, str(Path(__file__).parents[1]))
import nightly_analyze as analyzer
import test_workflow
from ai_investigation import cases, import_investigation, input_digest
from nightly_analyze import LocalSource
from zephyr_report import (
    END,
    PACKAGE_NOTE,
    START,
    create_package,
    section,
    validate_nightly,
)

NIGHTLY = "https://ci.example/job/ghaf-nightly/123/"


class LocalPackageTests(unittest.TestCase):
    def setUp(self):
        self.fixture = test_workflow.ArtifactWorkflowTests("runTest")
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.root, self.output = self.fixture.root, self.fixture.output
        self.source = self.root / "input"
        self.source.mkdir()
        for url, content in self.fixture.files.items():
            path = self.source / url[len(self.fixture.url) :]
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)

    def cli(self, *args):
        argv = [
            "nightly-analyze",
            "--input",
            str(self.source),
            "--artifact-url",
            self.fixture.url,
            "--output",
            str(self.output),
            "--without-ai",
            "--package",
            "--nightly-url",
            NIGHTLY,
            *args,
        ]
        with patch.object(sys, "argv", argv), redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            return analyzer.main()

    def assert_package_views(self):
        summary = (self.output / "summary.html").read_text()
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertNotIn("Skipped checks and warnings", summary)
        self.assertNotIn("Collected HW results", summary)
        self.assertNotIn("Skipped checks and warnings", comment)
        self.assertIn("Collected HW results", comment)

    def artifact(self, url, **extra):
        return {"url": url, "name": url.rsplit("/", 1)[-1], "relation": "test diagnostic",
                "origin": {"stage": "teardown", "url": self.fixture.phase_url + "log.html", "context": []},
                **extra}

    def test_local_matches_http_without_writing_input_or_using_network(self):
        before = {p.relative_to(self.source): p.read_bytes() for p in self.source.rglob("*") if p.is_file()}
        with patch("urllib.request.OpenerDirector.open", side_effect=AssertionError("No network calls")):
            self.assertEqual(self.cli(), 0)
        self.assertEqual(self.fixture.requests, [])
        local = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(self.fixture.cli("--url", self.fixture.url, "--without-ai"), 0)
        remote = self.fixture.report()
        self.assertEqual(local["targets"], remote["targets"])
        self.assertEqual(local["counts"], remote["counts"])
        self.assertEqual(
            before, {p.relative_to(self.source): p.read_bytes() for p in self.source.rglob("*") if p.is_file()}
        )

    def test_publication_manifest_is_repeatable_and_does_not_bundle_evidence_with_summary(self):
        self.assertEqual(self.cli(), 0)
        original = (self.output / "publish.json").read_bytes()
        self.assertEqual(self.cli(), 0)
        self.assertEqual(original, (self.output / "publish.json").read_bytes())
        publication = json.loads(original)
        self.assertEqual(publication["schema_version"], 2)
        self.assertEqual(publication["nightly_url"], NIGHTLY)
        self.assertEqual(publication["summary"], {
            "case": "SSRCSP-T526", "cycle": "SSRCSP-C230", "comment": "zephyr-comment.html",
            "attachments": ["report.html"],
        })
        self.assertEqual(set(publication["files"]), {"report.html", "zephyr-comment.html"})
        for name, digest in publication["files"].items():
            self.assertEqual(sha256((self.output / name).read_bytes()).hexdigest(), digest)
        for name in ("evidence.zip", "evidence-manifest.json", "evidence-index.html"):
            self.assertFalse((self.output / name).exists())
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("Original failure &lt;unsafe&gt;", comment)
        self.assertTrue(comment.startswith(START))
        self.assertIn("Collected HW results", comment)

    def test_interruption_groups_unexecuted_tests_and_preserves_recorded_fail_counts(self):
        suite = TestSuite("Interrupted run")
        suite.tests.create("Fatal failure").body.create_keyword("Fatal Error", args=["Device stopped responding"])
        for name in ("Blocked one", "Blocked two"):
            suite.tests.create(name).body.create_keyword("No Operation")
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        for name in ("summary.html", "zephyr-comment.html"):
            text = (self.output / name).read_text()
            self.assertIn("Device stopped responding", text)
            self.assertIn("2 tests not executed after interruption", text)
            self.assertNotIn(">Blocked one</a>", text)
            self.assertNotIn(">Blocked two</a>", text)
        report = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(report["counts"], {"FAIL": 3})

    def test_package_navigation_is_not_saved_as_a_scope_limitation(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        self.assertNotIn(PACKAGE_NOTE, report["scope_notes"])
        self.assertIn(PACKAGE_NOTE, (self.output / "zephyr-comment.html").read_text())
        # Older saved reports stored package navigation among scope limitations.
        report["scope_notes"].append("Extract evidence.zip and open summary.html or report.html.")
        (self.output / "analysis.json").write_text(json.dumps(report))
        self.assertEqual(self.fixture.cli("--render-only", "--without-ai"), 0)
        detail = (self.output / "report.html").read_text()
        self.assertNotIn("evidence.zip", detail)
        saved = json.loads((self.output / "analysis.json").read_text())
        self.assertNotIn(PACKAGE_NOTE, saved["scope_notes"])

    def test_saved_preparation_exports_individual_files_and_original_source_checksums(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        contents = {"journal.txt": b"Failure-time host journal\n", "failure.png": b"\x89PNG\r\n\x1a\nfixture"}
        test["artifacts"] = []
        for name, data in contents.items():
            url = self.fixture.phase_url + name
            cached = self.output / "cache" / url[len(self.fixture.url):]
            cached.write_bytes(data)
            test["artifacts"].append(self.artifact(url, sha256=sha256(data).hexdigest()))
        with patch("urllib.request.OpenerDirector.open", side_effect=AssertionError("No network calls")):
            create_package(report, self.output)
        manifest = json.loads((self.output / "publish.json").read_text())
        self.assertEqual(manifest["summary"]["attachments"], ["report.html"])
        for item in manifest["evidence"]:
            data = (self.output / item["path"]).read_bytes()
            self.assertEqual(data, contents[item["name"]])
            self.assertEqual(item["sha256"], sha256(data).hexdigest())
            self.assertEqual(item["source_sha256"], item["sha256"])
            self.assertEqual(item["bytes"], len(data))
            self.assertEqual(item["executions"][0]["test_id"], test["id"])
            self.assertNotIn(item["path"], manifest["summary"]["attachments"])
        self.assertEqual(len(manifest["evidence"]), 2)

    def test_cached_evidence_escape_and_changed_log_are_reported_without_retaining_them(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        directory = self.output / "cache/packages.device/test-results/device/regression"
        (directory / "changed.txt").write_bytes(b"changed")
        outside = self.root / "private.txt"
        outside.write_bytes(b"not an artifact")
        (directory / "escape.txt").symlink_to(outside)
        test["artifacts"] = [
            self.artifact(self.fixture.phase_url + "changed.txt", sha256=sha256(b"original").hexdigest()),
            self.artifact(self.fixture.phase_url + "escape.txt"),
        ]
        create_package(report, self.output)
        manifest = json.loads((self.output / "publish.json").read_text())
        self.assertEqual(manifest["evidence"], [])
        reasons = " ".join(item["reason"] for item in manifest["omitted"])
        self.assertIn("checksum mismatch", reasons)
        self.assertIn("outside", reasons)

    def test_distinct_logs_with_identical_basenames_are_both_retained(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        test["artifacts"] = []
        for vm in ("gui-vm", "net-vm"):
            url = self.fixture.phase_url + vm + "/journal.txt"
            cached = self.output / "cache" / url[len(self.fixture.url):]
            cached.parent.mkdir(parents=True)
            cached.write_text(vm + " journal\n")
            test["artifacts"].append(self.artifact(url))
        create_package(report, self.output)
        entries = json.loads((self.output / "publish.json").read_text())["evidence"]
        self.assertEqual(len(entries), 2)
        self.assertEqual({(self.output / item["path"]).read_bytes() for item in entries},
                         {b"gui-vm journal\n", b"net-vm journal\n"})

    def test_large_text_log_is_retained_and_masked_line_by_line(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        url = self.fixture.phase_url + "journal.txt"
        cached = self.output / "cache" / url[len(self.fixture.url):]
        cached.write_text("First line\n" + "Log line\n" * 240000 + "Last line secret-value\n")
        test["artifacts"] = [self.artifact(url)]
        with patch.dict("os.environ", {"JIRA_TOKEN": "secret-value"}):
            create_package(report, self.output)
        item, = json.loads((self.output / "publish.json").read_text())["evidence"]
        text = (self.output / item["path"]).read_bytes()
        self.assertTrue(text.startswith(b"First line\n"))
        self.assertTrue(text.endswith(b"Last line [redacted]\n"))
        self.assertGreater(len(text), 2 * 1024**2)
        self.assertNotIn(b"secret-value", text)

    def test_repeated_errors_group_like_summary_and_keep_all_test_links(self):
        suite = TestSuite("Repeated failures")
        for index, name in enumerate(("First", "Second"), 1):
            test = suite.tests.create(name, tags=[f"SP-T{index}"])
            test.body.create_keyword("Fail", args=["Shared connection failure"])
            if name == "Second":
                test.teardown.config(name="Fail", args=["Secondary cleanup detail"])
        setup = suite.tests.create("Third", tags=["SP-T3"])
        setup.setup.config(name="Fail", args=["Shared connection failure"])
        setup.body.create_keyword("No Operation")
        suite.tests.create("Other", tags=["SP-T4"]).body.create_keyword("Fail", args=["Different assertion"])
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        for filename in ("summary.html", "zephyr-comment.html"):
            text = (self.output / filename).read_text()
            self.assertIn("Repeated error · 3 tests:", text)
            self.assertEqual(text.count("Shared connection failure"), 1)
            self.assertIn("Different assertion", text)
            for name in ("First", "Second", "Third", "Other"):
                self.assertIn(">" + name + "</a>", text)
        for number in range(1, 5):
            self.assertIn(f"SSRCSP-T{number}", comment)
        self.assertEqual(comment.count("Also teardown failed"), 1)
        self.assertNotIn("Secondary cleanup detail", comment)
        report = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(report["counts"], {"FAIL": 4})
        for test in report["targets"][0]["runs"][0]["phases"][0]["tests"]:
            test["ai_assessment"] = {"finding": "Synthetic shared AI finding", "evidence": []}
        # Both views honor attached AI assessments and retain the recorded errors.
        comment = section(report, self.output)
        self.assertNotIn("Repeated error", comment)
        self.assertIn("Synthetic shared AI finding", comment)
        self.assertIn("Shared connection failure", comment)
        self.assertIn("Different assertion", comment)
        for number in range(1, 5):
            self.assertIn(f"SSRCSP-T{number}", comment)

    def test_grouping_keeps_full_errors_with_identical_initial_excerpts_separate(self):
        suite = TestSuite("Different long errors")
        for suffix in ("first", "second"):
            suite.tests.create(suffix).body.create_keyword("Fail", args=["Same prefix " + "x" * 400 + suffix])
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertNotIn("Repeated error", comment)
        self.assertIn("xfirst", comment)
        self.assertIn("xsecond", comment)

    def test_summary_uses_published_host_instead_of_ci_environment(self):
        manifest = self.source / "packages.device/manifest.json"
        manifest.write_text(json.dumps({"ci_env": "prod"}))
        metadata = self.source / "packages.device/test-results.json"
        data = json.loads(metadata.read_text())
        data["tests"][0]["effective_testagent_host"] = "testagent-release"
        metadata.write_text(json.dumps(data))
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("(release)", comment)
        self.assertIn("<td>testagent-release</td>", comment)
        self.assertNotIn("Host:", comment)
        self.assertIn("<th>Host</th>", comment)
        self.assertNotIn("<th>Setup</th>", comment)
        self.assertNotIn("CI environment", comment)

    def test_summary_reads_configured_host_from_cached_robot_xml(self):
        suite = TestSuite("Recorded host")
        keyword = suite.resource.keywords.create("Read Config", args=["${path}"])
        keyword.body.create_keyword(
            "Evaluate",
            args=["{'addresses': {'Device': {'location': 'testagent2-prod'}}}"],
            assign=["${file_data}"],
        )
        suite.setup.config(name="Read Config", args=["/fixture/test_config.json"])
        suite.tests.create("Failure").body.create_keyword("Fail", args=["Original failure"])
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        detail = (self.output / "report.html").read_text()
        self.assertIn("Host: testagent2-prod · Robot config excerpt", detail)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("(prod)", comment)
        self.assertIn("<td>testagent2-prod</td>", comment)
        self.assertNotIn("Robot config excerpt", comment)

    def test_summary_keeps_host_unknown_without_host_evidence(self):
        manifest = self.source / "packages.device/manifest.json"
        manifest.write_text(json.dumps({"ci_env": "prod"}))
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("(setup unknown)", comment)
        self.assertIn("<td>unknown</td>", comment)
        self.assertNotIn("<td>prod</td>", comment)

    def test_summary_omits_repeated_job_errors_but_keeps_distinct_errors(self):
        failure = "Original failure " + "x" * 400 + " <unsafe>"
        suite = TestSuite("Failure and cleanup")
        test = suite.tests.create("Failure")
        test.body.create_keyword("Fail", args=[failure])
        test.teardown.config(name="Fail", args=["Separate cleanup failure"])
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        metadata = self.source / "packages.device/test-results.json"
        data = json.loads(metadata.read_text())
        data["tests"][0]["stages"] = [{"name": "Regression test", "status": "failure", "errors": []}]
        for reason, show_status in (
            ("Regression test: " + failure, False),
            ("Regression test: " + failure + " differs beyond the excerpt", True),
            ("Archive artifacts: upload failed", True),
        ):
            with self.subTest(reason=reason):
                data["tests"][0]["reason"] = reason
                metadata.write_text(json.dumps(data))
                self.assertEqual(self.cli(), 0)
                comment = (self.output / "zephyr-comment.html").read_text()
                self.assertIn("Also teardown failed", comment)
                self.assertNotIn("Separate cleanup failure", comment)
                self.assertIn("Separate cleanup failure", (self.output / "report.html").read_text())
                self.assertNotIn("Recorded failing operation:", comment)
                self.assertEqual("Recorded HW run status:" in comment, show_status)
                if show_status:
                    self.assertIn(reason.replace("<", "&lt;").replace(">", "&gt;"), comment)
                else:
                    self.assertEqual(comment.count("Original failure"), 1)

    def test_summary_shortens_additional_teardown_but_keeps_teardown_only_failures(self):
        suite = TestSuite("Teardown presentation")
        body = suite.tests.create("Body and teardown")
        body.body.create_keyword("Fail", args=["Primary body failure"])
        body.teardown.config(name="Fail", args=["Body cleanup detail"])
        setup = suite.tests.create("Setup and teardown")
        setup.setup.config(name="Fail", args=["Primary setup failure"])
        setup.body.create_keyword("No Operation")
        setup.teardown.config(name="Fail", args=["Setup cleanup detail"])
        keyword = suite.resource.keywords.create("Failing operation")
        keyword.body.create_keyword("Fail", args=["Primary keyword failure"])
        keyword.teardown.config(name="Fail", args=["Keyword cleanup detail"])
        suite.tests.create("Keyword and teardown").body.create_keyword("Failing operation")
        cleanup = suite.tests.create("Teardown only")
        cleanup.body.create_keyword("No Operation")
        cleanup.teardown.config(name="Fail", args=["Only teardown failure"])
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        for message in (
            "Primary body failure",
            "Primary setup failure",
            "Primary keyword failure",
            "Only teardown failure",
        ):
            self.assertIn(message, comment)
        self.assertEqual(comment.count("Also teardown failed —"), 3)
        report = json.loads((self.output / "analysis.json").read_text())
        original_messages = "\n".join(test["message"] for test in report["targets"][0]["runs"][0]["phases"][0]["tests"])
        detail = (self.output / "report.html").read_text()
        for message in ("Body cleanup detail", "Setup cleanup detail", "Keyword cleanup detail"):
            self.assertNotIn(message, comment)
            self.assertIn(message, original_messages)
            self.assertIn(message, detail)

    def test_empty_expected_plan_does_not_claim_verified_scope(self):
        plan = self.root / "expected.json"
        plan.write_text("[]")
        self.assertEqual(self.cli("--expected-runs", str(plan)), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(report["expected_runs"], [])
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("expected nightly scope remains unverified", comment)
        self.assertNotIn("IDs were checked", comment)

    def test_matching_expected_plan_checks_ids_without_reporting_a_missing_run(self):
        plan = self.root / "expected.json"
        plan.write_text(json.dumps([{"target": "packages.device", "id": "device"}]))
        self.assertEqual(self.cli("--expected-runs", str(plan)), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(report["collection_gaps"], [])
        self.assertIn("IDs were checked", " ".join(report["scope_notes"]))
        self.assertNotIn("expected nightly scope is not verified", " ".join(report["scope_notes"]))

    def test_malformed_expected_plan_fails_without_generating_a_package(self):
        plan = self.root / "expected.json"
        for value in ({}, [None], [{"target": "packages.device"}], [{"target": " ", "id": "device"}]):
            with self.subTest(value=value):
                plan.write_text(json.dumps(value))
                self.assertEqual(self.cli("--expected-runs", str(plan)), 1)
                self.assertFalse((self.output / "publish.json").exists())

    def test_packaging_requires_an_exact_nightly_url(self):
        arguments = ("--input", str(self.source), "--artifact-url", self.fixture.url, "--package")
        for extra in ((), ("--without-ai",)):
            with self.subTest(extra=extra), self.assertRaises(SystemExit) as error:
                self.fixture.cli(*arguments, *extra)
            self.assertEqual(error.exception.code, 2)
        for url in (NIGHTLY.replace("123/", "lastBuild/"), NIGHTLY + "?token=private"):
            with self.subTest(url=url):
                self.assertEqual(self.cli("--nightly-url", url), 1)
                self.assertFalse((self.output / "publish.json").exists())

    def test_packaging_rejects_prepare_investigation_mode(self):
        with self.assertRaises(SystemExit) as error:
            self.fixture.cli("--prepare-investigation", "--package", "--nightly-url", NIGHTLY)
        self.assertEqual(error.exception.code, 2)

    def test_packaging_preserves_saved_ai_findings_unless_without_ai_is_requested(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        case_id, _, _, _, test = next(cases(report))
        document = {
            "schema_version": 2,
            "source_url": report["source_url"],
            "input_digest": input_digest(report),
            "analyst": "Codex",
            "created_at": "2026-12-21T08:00:00+00:00",
            "cases": [
                {
                    "case_id": case_id,
                    "finding": "Synthetic saved finding",
                    "explanation": "The assertion failed; the underlying cause remains unresolved.",
                    "category": "undetermined",
                    "confidence": "low",
                    "recommendation": "Inspect the linked assertion.",
                    "evidence": [{"url": test["url"], "observation": "Recorded failing assertion"}],
                    "limitations": ["Cause has not been confirmed."],
                }
            ],
        }
        evidence = b"Synthetic local AI evidence\n"
        (self.root / "excerpt.txt").write_bytes(evidence)
        document["supplementary_evidence"] = [{
            "id": "local-1", "path": "excerpt.txt", "sha256": sha256(evidence).hexdigest(), "case_ids": [case_id],
            "provenance": {
                "kind": "loki", "source": "https://logs.example/query", "query": "synthetic query",
                "device": "fixture", "vm": "gui-vm", "start": "2026-12-20T08:00:00+00:00",
                "end": "2026-12-20T08:01:00+00:00", "retrieved_at": "2026-12-20T08:02:00+00:00",
                "limits": "Synthetic excerpt",
            },
        }]
        document["cases"][0]["evidence"].append({"evidence_id": "local-1", "observation": "Local excerpt"})
        draft = self.root / "findings.json"
        draft.write_text(json.dumps(document))
        import_investigation(draft, report, self.output)
        saved_findings = (self.output / "ai-investigation.json").read_bytes()

        self.assertEqual(self.fixture.cli("--render-only"), 0)
        detail = (self.output / "report.html").read_text()
        self.assertIn("Synthetic saved finding", detail)
        self.assertNotIn("evidence.zip", detail)
        local_url = "investigation-evidence/" + sha256(evidence).hexdigest() + ".txt"
        self.assertIn(f'href="{local_url}"', detail)
        for without_ai in (False, True):
            arguments = ["--render-only", "--package", "--nightly-url", NIGHTLY]
            if without_ai:
                arguments.append("--without-ai")
            with (
                self.subTest(without_ai=without_ai),
                patch("urllib.request.OpenerDirector.open", side_effect=AssertionError("No network calls")),
            ):
                self.assertEqual(self.fixture.cli(*arguments), 0)
            exported = json.loads((self.output / "analysis.json").read_text())
            self.assertEqual("ai_investigation" in exported, not without_ai)
            failure = exported["targets"][0]["runs"][0]["phases"][0]["tests"][1]
            self.assertEqual("ai_assessment" in failure, not without_ai)
            detail = (self.output / "report.html").read_text()
            self.assertEqual("Synthetic saved finding" in detail, not without_ai)
            self.assertNotIn(f'href="{local_url}"', detail)
            publication = json.loads((self.output / "publish.json").read_text())
            entries = [item for item in publication["evidence"] if item["kind"] == "AI investigation evidence"]
            self.assertEqual(len(entries), 0 if without_ai else 1)
            self.assertEqual(
                "Synthetic saved finding" in (self.output / "zephyr-comment.html").read_text(), not without_ai
            )
            self.assert_package_views()
            self.assertEqual((self.output / "ai-investigation.json").read_bytes(), saved_findings)
            if not without_ai:
                entry, = entries
                self.assertEqual((self.output / entry["path"]).read_bytes(), evidence)
                relative = failure["ai_assessment"]["evidence"][1]["url"]
                self.assertEqual(entry["url"], relative)
                self.assertEqual(entry["sha256"], Path(relative).stem)
                local = self.output / relative
                for content in (None, b"Changed after rendering"):
                    with self.subTest(local_evidence=content):
                        if content is None:
                            local.unlink()
                        else:
                            local.write_bytes(content)
                        create_package(exported, self.output)
                        publication = json.loads((self.output / "publish.json").read_text())
                        self.assertEqual(publication["evidence"], [])
                        self.assertIn(relative, [item.get("url") for item in publication["omitted"]])
                local.write_bytes(evidence)
                with patch("zephyr_report.MAX_EVIDENCE_BYTES", len(evidence) - 1):
                    create_package(exported, self.output)
                publication = json.loads((self.output / "publish.json").read_text())
                self.assertEqual(publication["evidence"], [])
                self.assertTrue(any("budget" in item["reason"].lower() for item in publication["omitted"]))
                local.unlink()
                local.symlink_to(self.root / "excerpt.txt")
                create_package(exported, self.output)
                publication = json.loads((self.output / "publish.json").read_text())
                self.assertEqual(publication["evidence"], [])
                self.assertTrue(any("outside" in item["reason"] for item in publication["omitted"]))
                local.unlink()
                local.write_bytes(evidence)

    def test_large_exports_mask_fields_without_replacing_whole_documents(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        phase = report["targets"][0]["runs"][0]["phases"][0]
        original = phase["tests"][1]
        phase["tests"] = [dict(original, name=f"Failure {i}", message=f"Failure {i}: 'secret-value' " + "x" * 4096,
                               primary_points=[], debug_observations=[{"text": "quoted 'secret-value'"}])
                          for i in range(520)]
        phase["counts"] = {"FAIL": 520}
        with patch.dict("os.environ", {"JIRA_TOKEN": "secret-value"}):
            create_package(report, self.output)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertGreater(len(comment), 2 * 1024**2)
        self.assertIn("Failure 0:", comment)
        self.assertIn("Failure 519:", comment)
        self.assertNotIn("secret-value", comment)
        entries = json.loads((self.output / "publish.json").read_text())["evidence"]
        excerpts = [(self.output / item["path"]).read_bytes() for item in entries]
        self.assertEqual(len(excerpts), 520)
        self.assertGreater(sum(map(len, excerpts)), 2 * 1024**2)
        self.assertTrue(all(b"quoted '[redacted]'" in text and b"secret-value" not in text for text in excerpts))

    def test_excerpts_and_screenshots_share_the_evidence_budget(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        phase = report["targets"][0]["runs"][0]["phases"][0]
        original = phase["tests"][1]
        url = self.fixture.phase_url + "failure.png"
        image = b"\x89PNG\r\n\x1a\n" + b"p" * 1_800_000
        (self.source / url[len(self.fixture.url):]).write_bytes(image)
        phase["tests"] = [dict(original, name=f"Failure {i}",
                               debug_observations=[{"text": "x" * 1_500_000}], artifacts=[self.artifact(url)])
                          for i in range(8)]
        create_package(report, self.output, LocalSource(self.fixture.url, self.root / "package-cache", self.source))
        publication = json.loads((self.output / "publish.json").read_text())
        retained = publication["evidence"]
        self.assertLessEqual(sum((self.output / item["path"]).stat().st_size for item in retained), 10 * 1024**2)
        image, = [item for item in retained if item["kind"] == "screenshot"]
        self.assertEqual(len(image["executions"]), 8)
        self.assertTrue(any("budget" in item["reason"].lower() for item in publication["omitted"]))

    def test_saved_rendering_packages_facts_without_network_or_duplicate_partial_notes(self):
        self.assertEqual(self.cli("--nightly-result", "ABORTED"), 0)
        arguments = (
            "--render-only",
            "--without-ai",
            "--package",
            "--nightly-url",
            NIGHTLY,
            "--nightly-result",
            "ABORTED",
        )
        with patch("urllib.request.OpenerDirector.open", side_effect=AssertionError("No network calls")):
            for _ in range(2):
                self.assertEqual(self.fixture.cli(*arguments), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(report["gaps"].count("Nightly ended with ABORTED; collection may be partial."), 1)
        self.assertTrue((self.output / "publish.json").is_file())

    def test_missing_expected_result_and_aborted_nightly_are_partial(self):
        plan = self.root / "expected.json"
        plan.write_text(json.dumps([{"target": "packages.missing", "id": "missing-device"}]))
        self.assertEqual(self.cli("--expected-runs", str(plan), "--nightly-result", "ABORTED"), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("Expected HW result missing", comment)
        self.assertIn("ABORTED", comment)

    def test_symlink_traversal_and_nested_output_are_rejected(self):
        source = LocalSource(self.fixture.url, self.root / "cache", self.source)
        (self.source / "escape").symlink_to(self.root)
        for url in (
            self.fixture.url + "../outside",
            self.fixture.url + "%2e%2e/outside",
            self.fixture.url + "escape/output.xml",
        ):
            with self.assertRaises(ValueError):
                source.get(url)
        self.assertEqual(self.cli("--output", str(self.source / "out")), 1)

    def test_skip_warn_details_only_appear_in_full_report_and_suite_failures_remain_visible(self):
        suite = TestSuite("Mixed statuses")
        skipped = suite.tests.create("Known skipped check", tags=["SP-T123", "SP-T123-variant"])
        skipped.body.create_keyword("Skip", args=["Known issue: SSRCSP-1234"])
        suite.tests.create("Warning passes").body.create_keyword("Log", args=["Original warning", "WARN"])
        blocked = suite.suites.create("Blocked suite")
        blocked.setup.config(name="Fail", args=["Original suite setup error"])
        blocked.tests.create("Inherited failure").body.create_keyword("No Operation")
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        for text in ("Original warning", "Skipped checks and warnings", "Known skipped check",
                     "SSRCSP-T123", "SSRCSP-1234"):
            self.assertNotIn(text, comment)
        self.assertIn("Original suite setup error", comment)
        self.assertIn("1 SKIP", comment)
        self.assertNotIn("SSRCSP-T123-variant", comment)
        self.assertIn("Not run because suite setup failed:", comment)
        self.assertIn(">Inherited failure</a>", comment)
        self.assertNotIn("test failures inherited", comment)
        self.assert_package_views()
        self.assertIn("Collected HW results", comment)
        for package in (False, True):
            arguments = ["--render-only", "--without-ai"]
            if package:
                arguments += ["--package", "--nightly-url", NIGHTLY]
            with self.subTest(package=package):
                self.assertEqual(self.fixture.cli(*arguments), 0)
                summary = (self.output / "summary.html").read_text()
                for text in ("Skipped checks and warnings", "Collected HW results", "Original warning",
                             "Known skipped check", "SSRCSP-T123"):
                    self.assertNotIn(text, summary)
                self.assertIn("Original suite setup error", summary)
                detail = (self.output / "report.html").read_text()
                self.assertIn("Original warning", detail)
                self.assertIn("Known skipped check", detail)
                if package:
                    self.assert_package_views()
                    self.assertNotIn("Original warning", (self.output / "zephyr-comment.html").read_text())

    def test_summary_distinguishes_suite_setup_and_teardown_affected_tests(self):
        suite = TestSuite("Shared fixtures")
        suite.teardown.config(name="Fail", args=["Outer suite cleanup failure"])
        suite.tests.create("Completed child").body.create_keyword("No Operation")
        suite.tests.create("Independent failure").body.create_keyword("Fail", args=["Independent assertion"])
        blocked = suite.suites.create("Blocked suite")
        blocked.setup.config(name="Fail", args=["Shared setup failure"])
        blocked.tests.create("Blocked child", tags=["SP-T123"]).body.create_keyword("No Operation")
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        setup = comment.split("Not run because suite setup failed:", 1)[1].split("</p>", 1)[0]
        teardown = comment.split("Marked FAIL because suite teardown failed:", 1)[1].split("</p>", 1)[0]
        self.assertIn(">Blocked child</a>", setup)
        self.assertIn("SSRCSP-T123", setup)
        self.assertNotIn("Completed child", setup)
        self.assertIn(">Completed child</a>", teardown)
        self.assertNotIn("Blocked child", teardown)
        self.assertNotIn("Independent failure", setup + teardown)
        self.assertIn("Independent assertion", comment)
        self.assertIn("Outer suite cleanup failure", comment)
        self.assertIn("Shared setup failure", comment)
        report = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(report["counts"], {"FAIL": 3})

    def test_suite_fixture_failures_route_their_shared_logs_to_affected_tests(self):
        for stage in ("setup", "teardown"):
            with self.subTest(stage=stage):
                suite = TestSuite("Shared fixture")
                getattr(suite, stage).config(name="Fail", args=["Shared fixture failure"])
                suite.tests.create("Affected child").body.create_keyword("No Operation")
                path = self.source / "packages.device/test-results/device/regression/output.xml"
                suite.run(output=str(path), log=None, report=None, stdout=StringIO())
                self.assertEqual(self.cli(), 0)
                report = json.loads((self.output / "analysis.json").read_text())
                test = report["targets"][0]["runs"][0]["phases"][0]["tests"][0]
                url = self.fixture.phase_url + "shared-journal.txt"
                cached = self.output / "cache" / url[len(self.fixture.url):]
                cached.write_text("Shared fixture diagnostic\n")
                test["shared_artifacts"] = [self.artifact(url, relation="shared suite diagnostic")]
                create_package(report, self.output)

                entry, = json.loads((self.output / "publish.json").read_text())["evidence"]
                execution, = entry["executions"]
                self.assertEqual(execution["test_id"], test["id"])
                self.assertEqual(execution["test_name"], test["full_name"])
                self.assertEqual(entry["relation"], "shared suite diagnostic")
                self.assertEqual((self.output / entry["path"]).read_bytes(), b"Shared fixture diagnostic\n")

    def test_selected_evidence_is_masked_hashed_and_lists_unavailable_files(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        prefix = self.fixture.phase_url
        image = b"\x89PNG\r\n\x1a\n" + b"synthetic-image-data"
        image_path = self.source / "packages.device/test-results/device/regression/failure.png"
        image_path.write_bytes(image)
        test["artifacts"] = [
            self.artifact(prefix + "failure.png", log_observations=[{"lines": ["original log secret-value"]}]),
            self.artifact(prefix + "missing.png"),
            self.artifact(self.fixture.url + "../outside.png"),
        ]
        source = LocalSource(self.fixture.url, self.root / "package-cache", self.source)
        with patch.dict("os.environ", {"JIRA_TOKEN": "secret-value"}):
            create_package(report, self.output, source)

        manifest = json.loads((self.output / "publish.json").read_text())
        images = [item for item in manifest["evidence"] if item["kind"] == "screenshot"]
        self.assertEqual(len(images), 1)
        self.assertEqual((self.output / images[0]["path"]).read_bytes(), image)
        self.assertEqual(len(manifest["omitted"]), 2)
        excerpt = next(item for item in manifest["evidence"] if item["kind"] == "selected diagnostic excerpts")
        self.assertIn(b"[redacted]", (self.output / excerpt["path"]).read_bytes())
        for item in manifest["evidence"]:
            data = (self.output / item["path"]).read_bytes()
            self.assertEqual(sha256(data).hexdigest(), item["sha256"])
            self.assertNotIn(b"secret-value", data)
            self.assertNotIn("..", item["path"])

    def test_package_masks_structured_fields_and_quoted_secrets_before_html_escaping(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        test["message"] = "Failure: it's a secret <unsafe>"
        report["new_metadata"] = {"password": "synthetic-private-password"}
        with patch.dict("os.environ", {"JIRA_TOKEN": "it's a secret"}):
            create_package(report, self.output)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("[redacted] &lt;unsafe&gt;", comment)
        self.assertNotIn("it&#39;s a secret", comment)
        publication = (self.output / "publish.json").read_text()
        self.assertNotIn("synthetic-private-password", publication)

    def test_optional_evidence_and_required_export_limits(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        test["artifacts"] = [self.artifact(self.fixture.phase_url + "failure.png")]
        create_package(report, self.output)
        publication = json.loads((self.output / "publish.json").read_text())
        self.assertIn("Not cached", publication["omitted"][0]["reason"])
        for limit in ("MAX_REPORT_BYTES", "MAX_COMMENT_BYTES"):
            with (
                self.subTest(limit=limit), patch("zephyr_report." + limit, 1),
                self.assertRaisesRegex(ValueError, "export"),
            ):
                create_package(report, self.output)
            self.assertFalse((self.output / "publish.json").exists())

    def test_zephyr_section_keeps_markers_and_actual_hw_artifact_links(self):
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertTrue(comment.startswith(START))
        self.assertTrue(comment.endswith(END))
        self.assertIn("https://ci.example/job/ghaf-hw-test/42/artifact/regression/log.html", comment)
        self.assertNotIn(self.fixture.phase_url + "log.html", comment)

    def test_conflicting_upstream_identities_are_rejected(self):
        report = {
            "targets": [
                {
                    "runs": [
                        {
                            "phases": [
                                {"metadata": {"UPSTREAM_PROJECT": "ghaf-nightly", "UPSTREAM_BUILD_ID": "123"}},
                                {"metadata": {"UPSTREAM_PROJECT": "ghaf-nightly", "UPSTREAM_BUILD_ID": "999"}},
                            ]
                        }
                    ]
                }
            ]
        }
        with self.assertRaises(ValueError):
            validate_nightly(report, NIGHTLY)

    def test_nightly_identity_matches_the_full_project_path(self):
        folder_url = "https://ci.example/job/folder-a/job/ghaf-nightly/123/"
        for url, project, valid in (
            (NIGHTLY, "ghaf-nightly", True),
            (NIGHTLY, "folder-a/ghaf-nightly", False),
            (folder_url, "folder-a/ghaf-nightly", True),
            (folder_url, "folder-b/ghaf-nightly", False),
            (folder_url, "ghaf-nightly", False),
            ("https://ci.example/job/folder-a/job/nightly%20runs/job/ghaf-nightly/123/",
             "folder-a/nightly runs/ghaf-nightly", True),
        ):
            reports = {
                "phase": {"targets": [{"runs": [{"phases": [{"metadata": {
                    "UPSTREAM_PROJECT": project, "UPSTREAM_BUILD_ID": "123",
                }}]}]}]},
                "upstream": {"targets": [], "upstream": {"project": project, "build": "123"}},
            }
            for source, report in reports.items():
                with self.subTest(url=url, project=project, source=source):
                    if valid:
                        self.assertEqual(validate_nightly(report, url), "123")
                    else:
                        with self.assertRaisesRegex(ValueError, "upstream identity"):
                            validate_nightly(report, url)

    def test_conflicting_project_path_blocks_packaging_without_manifest_identity(self):
        self.fixture.robot({"UPSTREAM_PROJECT": "folder-a/ghaf-nightly", "UPSTREAM_BUILD_ID": "123"})
        xml_url = self.fixture.phase_url + "output.xml"
        (self.source / xml_url[len(self.fixture.url):]).write_bytes(self.fixture.files[xml_url])
        self.assertEqual(self.cli("--nightly-url", "https://ci.example/job/folder-b/job/ghaf-nightly/123/"), 1)
        self.assertFalse((self.output / "publish.json").exists())
        matching_url = "https://ci.example/job/folder-a/job/ghaf-nightly/123/"
        self.assertEqual(self.cli("--nightly-url", matching_url), 0)
        publication = json.loads((self.output / "publish.json").read_text())
        self.assertEqual(publication["nightly_url"], matching_url)

    def test_manifest_build_url_conflict_blocks_packaging(self):
        manifest = self.source / "packages.device/manifest.json"
        manifest.write_text(json.dumps({"job": {"build_url": NIGHTLY.replace("123/", "999/")}}))
        self.assertEqual(self.cli(), 1)
        self.assertFalse((self.output / "publish.json").exists())

    def test_flash_errors_and_unknown_missing_xml(self):
        for xml in self.source.rglob("output.xml"):
            xml.unlink()
        console = self.source / "packages.device/test-results/device/console.log"
        console.write_text("[Pipeline] { (Flash)\nERROR: programming device failed\n[Pipeline] }\n")
        metadata = self.source / "packages.device/test-results.json"
        data = json.loads(metadata.read_text())
        data["tests"][0]["stages"] = [
            {
                "id": "1",
                "name": "Flash",
                "status": "failure",
                "errors": [{"node_id": "2", "message": "Flash original failure <stderr>"}],
            }
        ]
        metadata.write_text(json.dumps(data))
        self.assertEqual(self.cli(), 0)
        comment = (self.output / "zephyr-comment.html").read_text()
        self.assertIn("Tests were not started.", comment)
        self.assertIn("Flash original failure &lt;stderr&gt;", comment)
        detail = (self.output / "report.html").read_text()
        self.assertIn("stage: Flash", detail)
        self.assertIn("line 2", detail)
        self.assertIn("ERROR: programming device failed", detail)
        publication = json.loads((self.output / "publish.json").read_text())
        self.assertEqual(publication["evidence"], [])
        data["tests"][0].pop("stages")
        metadata.write_text(json.dumps(data))
        self.assertEqual(self.cli(), 0)
        self.assertNotIn("Tests were not started.", (self.output / "zephyr-comment.html").read_text())

    def test_execution_routes_distinguish_repeated_tests_and_shared_artifacts(self):
        suite = TestSuite("Repeated")
        for _ in range(2):
            test = suite.tests.create("Same name", tags=["SP-T123", "SP-T123-variant"])
            test.body.create_keyword("Fail", args=["Error"])
        path = self.source / "packages.device/test-results/device/regression/output.xml"
        suite.run(output=str(path), log=None, report=None, stdout=StringIO())
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        phase = report["targets"][0]["runs"][0]["phases"][0]
        url = self.fixture.phase_url + "shared.log"
        (self.output / "cache" / url[len(self.fixture.url):]).write_text("Shared diagnostic")
        for index, test in enumerate(phase["tests"]):
            test["shared_artifacts"] = [self.artifact(url, relation="shared suite diagnostic")]
            test["debug_observations"] = [{"text": f"private diagnostic {index}"}]
        create_package(report, self.output)
        publication = json.loads((self.output / "publish.json").read_text())
        shared, = [item for item in publication["evidence"] if item["kind"] == "log"]
        self.assertEqual(len(shared["executions"]), 2)
        self.assertEqual({e["test_id"] for e in shared["executions"]}, {t["id"] for t in phase["tests"]})
        self.assertEqual({e["sequence"] for e in shared["executions"]}, {1, 2})
        for execution in shared["executions"]:
            self.assertEqual(execution["case_keys"], ["SSRCSP-T123"])
            self.assertEqual(execution["hw_build_url"], "https://ci.example/job/ghaf-hw-test/42/")
            self.assertEqual(execution["xml_url"], phase["xml_url"])
            self.assertEqual(execution["target"], "packages.device")
        excerpts = [item for item in publication["evidence"] if item["kind"] == "selected diagnostic excerpts"]
        self.assertEqual(len(excerpts), 2)
        for item in excerpts:
            execution, = item["executions"]
            text = (self.output / item["path"]).read_text()
            index = execution["sequence"] - 1
            self.assertIn(f"private diagnostic {index}", text)
            self.assertNotIn(f"private diagnostic {1 - index}", text)
        second_run = deepcopy(report["targets"][0]["runs"][0])
        second_run["metadata"]["id"] = "second-device-run"
        second_run["metadata"]["job"]["url"] = "https://ci.example/job/ghaf-hw-test/43/"
        second_run["phases"][0]["xml_url"] = self.fixture.run_url + "pre-merge/output.xml"
        report["targets"][0]["runs"].append(second_run)
        create_package(report, self.output)
        publication = json.loads((self.output / "publish.json").read_text())
        shared, = [item for item in publication["evidence"] if item["kind"] == "log"]
        self.assertEqual(len(shared["executions"]), 4)
        self.assertEqual({e["hw_build_url"] for e in shared["executions"]}, {
            "https://ci.example/job/ghaf-hw-test/42/", "https://ci.example/job/ghaf-hw-test/43/",
        })
        self.assertEqual({e["xml_url"] for e in shared["executions"]}, {
            phase["xml_url"], self.fixture.run_url + "pre-merge/output.xml",
        })

    def test_prepared_evidence_directory_and_files_cannot_escape_through_symlinks(self):
        self.assertEqual(self.cli(), 0)
        report = json.loads((self.output / "analysis.json").read_text())
        test = report["targets"][0]["runs"][0]["phases"][0]["tests"][1]
        test["debug_observations"] = [{"text": "Diagnostic"}]
        create_package(report, self.output)
        entry, = json.loads((self.output / "publish.json").read_text())["evidence"]
        prepared = self.output / entry["path"]
        outside = self.root / "private.txt"
        outside.write_text("Unrelated file")
        prepared.unlink()
        prepared.symlink_to(outside)
        create_package(report, self.output)
        publication = json.loads((self.output / "publish.json").read_text())
        self.assertEqual(publication["evidence"], [])
        self.assertIn("symlink", publication["omitted"][0]["reason"])
        self.assertEqual(outside.read_text(), "Unrelated file")
        prepared.unlink()
        (self.output / "evidence").rmdir()
        (self.output / "evidence").symlink_to(self.root, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "symlink"):
            create_package(report, self.output)
        self.assertFalse((self.output / "publish.json").exists())
