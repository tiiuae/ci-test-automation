# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0

from copy import deepcopy
from html.parser import HTMLParser
from io import StringIO
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from robot import run

sys.path.insert(0, str(Path(__file__).parents[1]))
from html_report import error_excerpt, render
from factual_report import evidence_linker
from robot_evidence import parse_robot, short_error


class FactualReportTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.output = Path(self.temp.name)
        self.base = "https://archive.example/nightly/packages.device/"
        self.run_base = self.base + "test-results/device/"
        self.xml_url = self.run_base + "Robot-Framework/test-suites/regression/output.xml"
        self.job = "https://jenkins.example/job/ghaf-hw-test/123/"

    def collect(self, body, log=True):
        case = self.output / "fixture.robot"
        case.write_text(body)
        xml = self.output / "output.xml"
        run(str(case), output=str(xml), log=None, report=None, stdout=StringIO())
        phase = parse_robot(xml, self.xml_url, [self.xml_url.replace("output.xml", "log.html")] if log else [])
        self.report = {
            "source_url": self.base, "gaps": [],
            "targets": [{"name": "Target", "url": self.base, "manifest": {}, "gaps": [],
                         "runs": [{"metadata": {"id": "Device", "status": "FAILURE",
                                                "artifacts": "test-results/device", "job": {"url": self.job}},
                                   "phases": [phase], "gaps": []}]}],
        }
        return phase

    def test_same_symptom_across_targets_is_listed_once_with_setups(self):
        self.collect("""*** Test Cases ***
Recorder
    Fail    Shared recording symptom
Other failure
    Fail    Different symptom
""")
        target = self.report["targets"][0]
        first = target["runs"][0]
        first["metadata"].update(target="lenovo-x1", effective_testagent_host="prod")
        second = deepcopy(first)
        second["metadata"].update(target="system76-darp", effective_testagent_host="release")
        second["metadata"]["job"]["url"] = "https://jenkins.example/job/ghaf-hw-test/124/"
        second["phases"][0]["tests"] = second["phases"][0]["tests"][:1]
        second["phases"][0]["counts"] = {"FAIL": 1}
        target["runs"].append(second)
        render(self.report, self.output, without_ai=True)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        for content in (summary, detail):
            self.assertIn("Failures across targets", content)
            self.assertIn("Lenovo X1 (prod)", content)
            self.assertIn("Darter Pro (release)", content)
            self.assertIn("Different symptom", content)
        self.assertEqual(summary.count("Shared recording symptom"), 1)
        self.assertNotIn('<strong>Darter Pro (release)</strong>', summary)
        self.assertIn('<strong>Lenovo X1 (prod)</strong>', summary)
        self.assertNotIn('failure across targets</a>', summary)
        self.assertIn('<h2>Darter Pro (release)</h2>', detail)
        self.assertIn("Individual test errors and evidence", detail)
        stored = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(stored["counts"], {"FAIL": 3})

    def test_shared_tests_are_split_from_larger_local_recorded_error_groups(self):
        for shared_count in (1, 2, 3):
            with self.subTest(shared_count=shared_count):
                self.collect("*** Test Cases ***\nOpen Chrome\n    Fail    Connection unavailable\n"
                             "Open Terminal\n    Fail    Connection unavailable\n"
                             "Open Settings\n    Fail    Connection unavailable\n")
                target = self.report["targets"][0]
                first = target["runs"][0]
                first["metadata"].update(target="lenovo-x1", effective_testagent_host="prod")
                second = deepcopy(first)
                second["metadata"].update(target="system76-darp", effective_testagent_host="release")
                second["phases"][0]["tests"] = second["phases"][0]["tests"][:shared_count]
                second["phases"][0]["counts"] = {"FAIL": shared_count}
                target["runs"].append(second)

                render(self.report, self.output, without_ai=True)
                summary = (self.output / "summary.html").read_text()
                detail = (self.output / "report.html").read_text()
                for content in (summary, detail):
                    self.assertEqual(content.count('<div id="shared-failure-'), shared_count)
                    self.assertIn("Lenovo X1 (prod)", content)
                    self.assertIn("Darter Pro (release)", content)
                    for name in ("Open Chrome", "Open Terminal", "Open Settings"):
                        self.assertIn('>' + name + '</a>', content)
                for index, name in enumerate(("Open Chrome", "Open Terminal", "Open Settings")):
                    self.assertEqual(summary.count('>' + name + '</a>'), 2 if index < shared_count else 1)
                self.assertEqual("Repeated error · 2 tests" in summary, shared_count == 1)
                self.assertEqual('<strong>Lenovo X1 (prod)</strong>' in summary, shared_count < 3)
                self.assertNotIn('<strong>Darter Pro (release)</strong>', summary)
                self.assertEqual(summary.count("Connection unavailable"), shared_count + (shared_count < 3))
                self.assertEqual(self.report["counts"], {"FAIL": 3 + shared_count})

    def test_cross_target_wrapper_does_not_hide_distinct_body_failures_without_ai(self):
        self.collect("*** Test Cases ***\nCheck\n    Fail    First command failed\n")
        first = self.report["targets"][0]["runs"][0]
        first["metadata"]["target"] = "lenovo-x1"
        other = deepcopy(first)
        other["metadata"]["target"] = "system76-darp"
        self.report["targets"][0]["runs"].append(other)
        for run, message in ((first, "First command failed"), (other, "Second command failed")):
            test = run["phases"][0]["tests"][0]
            test["message"] = "Shared wrapper failure"
            for point in test["primary_points"]:
                point["message"] = message
        render(self.report, self.output, without_ai=True)
        summary = (self.output / "summary.html").read_text()
        self.assertNotIn("Failures across targets", summary)
        self.assertIn("First command failed", summary)
        self.assertIn("Second command failed", summary)
        self.assertEqual(self.report["counts"], {"FAIL": 2})

        # Matching excerpts still must not hide differences beyond the display limit.
        prefix = "Long command error " + "x" * 400
        for run, suffix in ((first, "first cause"), (other, "second cause")):
            for point in run["phases"][0]["tests"][0]["primary_points"]:
                point["message"] = prefix + suffix
        render(self.report, self.output, without_ai=True)
        self.assertNotIn("Failures across targets", (self.output / "summary.html").read_text())

    def test_shared_failures_keep_independent_configuration_problems_visible(self):
        for problem in ("gap", "suite", "execution", "aborted"):
            with self.subTest(problem=problem):
                phase = self.collect("*** Test Cases ***\nRecorder\n    Fail    Shared symptom\n")
                target = self.report["targets"][0]
                first = target["runs"][0]
                first["metadata"]["target"] = "lenovo-x1"
                other = deepcopy(first)
                other["metadata"]["target"] = "system76-darp"
                target["runs"].append(other)
                if problem == "gap":
                    first["gaps"].append("Missing diagnostics")
                elif problem == "suite":
                    phase["suite_failures"].append({
                        "url": self.xml_url, "suite": "Suite", "stage": "teardown", "message": "Cleanup failed",
                    })
                elif problem == "execution":
                    phase["execution_errors"].append({"level": "ERROR", "message": "Execution error"})
                else:
                    first["metadata"]["status"] = "ABORTED"
                render(self.report, self.output, without_ai=True)
                summary = (self.output / "summary.html").read_text()
                if problem == "execution":
                    self.assertNotIn('<strong>Lenovo X1 (setup unknown)</strong>', summary)
                    self.assertIn("Execution error", summary)
                else:
                    self.assertIn('<strong>Lenovo X1 (setup unknown)</strong>', summary)
                self.assertNotIn('<strong>Darter Pro (setup unknown)</strong>', summary)

    def test_shared_primary_error_has_one_summary_without_empty_configuration_sections(self):
        phase = self.collect("*** Test Cases ***\nRecorder\n    Fail    Original recorder error\n")
        test = phase["tests"][0]
        test["ai_assessment"] = {
            "case_id": "first", "finding": "Recorder compatibility issue", "summary": "Search MKV recordings.",
            "primary_error": "Normalized recorder error", "explanation": "The output format changed.",
            "category": "test", "confidence": "high", "recommendation": "Update discovery",
            "limitations": [], "evidence": [{"url": test["url"], "observation": "Recorder process"}],
        }
        target = self.report["targets"][0]
        first = target["runs"][0]
        first["metadata"]["target"] = "lenovo-x1"
        other = deepcopy(first)
        other["metadata"]["target"] = "system76-darp"
        target["runs"].append(other)
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        self.assertEqual(summary.count("Search MKV recordings."), 1)
        self.assertEqual(summary.count("Original recorder error"), 1)
        self.assertNotIn("Normalized recorder error", summary)
        self.assertNotIn("Recorded test results:", summary)
        self.assertNotIn("No failures or incomplete checks", summary)
        self.assertIn("Lenovo X1", summary)
        self.assertIn("Darter Pro", summary)
        self.assertIn("Normalized recorder error", detail)
        self.assertIn("Original recorder error", detail)

    def test_shared_assessment_keeps_all_original_errors_in_full_report(self):
        phase = self.collect(
            "*** Test Cases ***\nDevice ID\n    Fail    Device ID mismatch: actual != expected\n"
            "Hostname\n    Fail    NetVM hostname mismatch: actual != expected\n"
        )
        for index, test in enumerate(phase["tests"]):
            test["ai_assessment"] = {
                "case_id": str(index), "finding": "One identity discrepancy", "summary": "Check board identity.",
                "primary_error": "Identity mismatch", "explanation": "Both assertions concern the same identity.",
                "category": "undetermined", "confidence": "medium", "recommendation": "Inspect identity inputs",
                "limitations": [], "evidence": [{"url": test["url"], "observation": test["message"]}],
            }
        target = self.report["targets"][0]
        target["runs"].append(deepcopy(target["runs"][0]))
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        for test in phase["tests"]:
            self.assertIn(test["message"], detail)
        self.assertEqual(summary.count(phase["tests"][0]["message"]), 1)
        self.assertNotIn(phase["tests"][1]["message"], summary)
        self.assertEqual(summary.count("Check board identity."), 1)
        self.assertNotIn("Recorded test results:", summary)

    def test_shared_symptom_does_not_extend_ai_to_an_unreviewed_configuration(self):
        phase = self.collect("*** Test Cases ***\nRecorder\n    Fail    Shared recorder symptom\n")
        first = self.report["targets"][0]["runs"][0]
        first["metadata"]["target"] = "lenovo-x1"
        other = deepcopy(first)
        other["metadata"]["target"] = "system76-darp"
        other_phase = other["phases"][0]
        other_phase["xml_url"] = self.xml_url.replace("regression", "other")
        other_phase["log_url"] = other_phase["xml_url"].replace("output.xml", "log.html")
        other_phase["tests"][0]["url"] = other_phase["log_url"] + "#" + phase["tests"][0]["id"]
        self.report["targets"][0]["runs"].append(other)
        phase["tests"][0]["ai_assessment"] = {
            "finding": "Lenovo-specific conclusion", "summary": "Investigated Lenovo only",
            "explanation": "Only the Lenovo evidence was investigated.",
            "category": "test", "confidence": "medium", "recommendation": "Inspect Darter separately",
            "limitations": [], "evidence": [{"url": phase["tests"][0]["url"], "observation": "Lenovo error"}],
        }
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        for filename in ("report.html", "summary.html"):
            content = (self.output / filename).read_text()
            self.assertIn("Underlying cause is unknown (no AI assessment)", content)
            self.assertIn("Darter Pro", content)
            self.assertIn("Lenovo", content)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("AI assessment for reviewed tests only", summary)
        self.assertEqual(summary.count("Investigated Lenovo only"), 1)

    def test_investigator_primary_error_groups_variable_details(self):
        from html_report import shared_failure_groups
        configurations = []
        for index in range(2):
            test = {"name": "Recorder", "message": f"Missing /tmp/recording-{index}.mkv",
                    "ai_assessment": {"case_id": str(index), "primary_error": "Recording file missing",
                                      "finding": "Recorder failed", "evidence": []}}
            configurations.append({"title": f"Device {index} (prod)", "failure_groups": [
                {"tests": [test], "ai": test["ai_assessment"]}]})
        shared = shared_failure_groups(configurations)
        self.assertEqual(len(shared), 1)
        self.assertEqual(len(shared[0]["assessments"]), 1)
        self.assertEqual(shared[0]["message"], "Recording file missing")
        self.assertEqual(len(shared[0]["members"]), 2)
        self.assertTrue(all(not item["failure_groups"] for item in configurations))

    def test_cross_target_cascades_keep_all_tests_and_distinct_assessments(self):
        from html_report import shared_failure_groups
        configurations = []
        for index in range(2):
            ai = {"primary_error": "Reboot failed", "finding": f"Device-specific evidence {index}", "evidence": []}
            tests = [{"name": "Reboot", "message": "Failed", "ai_assessment": ai},
                     {"name": f"Dependent {index}", "message": "Suite setup failed"}]
            configurations.append({"title": f"Device {index}", "failure_groups": [{"tests": tests, "ai": ai}]})
        shared = shared_failure_groups(configurations)
        self.assertEqual(len(shared), 1)
        self.assertEqual(len(shared[0]["members"]), 4)
        self.assertEqual(len(shared[0]["assessments"]), 2)
        self.assertFalse(shared[0]["partial_review"])
        self.assertTrue(all(not item["failure_groups"] for item in configurations))

    def test_file_timestamps_are_normalized_but_assertion_values_are_preserved(self):
        from html_report import shared_failure_groups, symptom_error
        configurations = []
        for time in ("20-57-04", "22-38-34"):
            test = {"name": "Recorder", "message": f"Empty /home/user/Videos/recording_2026-11-29_{time}.mkv"}
            configurations.append({"title": time, "failure_groups": [{"tests": [test], "ai": None}]})
        shared = shared_failure_groups(configurations)
        self.assertEqual(len(shared), 1)
        self.assertIn("recording_<timestamp>.mkv", shared[0]["message"])
        self.assertIn("20-57-04", shared[0]["members"][0]["test"]["message"])
        assertion = "Expected '2026-11-29_20-57-04', got '2026-11-29_22-38-34'"
        self.assertEqual(symptom_error(assertion), assertion)
        assertion = "Expected 'build_2026-11-29_20-57-04', got 'build_2026-11-29_22-38-34'"
        self.assertEqual(symptom_error(assertion), assertion)

    def test_summary_uses_first_original_error_as_example_with_links_to_other_tests(self):
        self.collect(
            "*** Test Cases ***\nRecorder\n"
            "    Fail    Empty /home/user/Videos/recording_2026-11-29_20-57-04.mkv (return code 1)\n"
            "Assertion\n    Fail    Expected timestamp 2026-11-29_20-57-04\n"
        )
        first = self.report["targets"][0]["runs"][0]
        first["metadata"]["target"] = "lenovo-x1"
        recorder = first["phases"][0]["tests"][0]
        recorder["ai_assessment"] = {
            "finding": "Recording remains empty", "primary_error": "Empty recording",
            "explanation": "Both recordings remain empty despite different output filenames.",
            "category": "undetermined", "confidence": "high", "recommendation": "Inspect recorder logs",
            "limitations": [], "evidence": [{"url": recorder["url"], "observation": "Empty file"}],
        }
        other = deepcopy(first)
        other["metadata"]["target"] = "system76-darp"
        for test in other["phases"][0]["tests"]:
            test["message"] = test["message"].replace("20-57-04", "22-38-34")
            for field in ("failure_points", "primary_points"):
                for point in test[field]:
                    point["message"] = point["message"].replace("20-57-04", "22-38-34")
            test["url"] = test["url"].replace("regression/", "other/")
        other["phases"][0]["tests"][0]["message"] = "Empty /different/output.mkv (return code 1)"
        self.report["targets"][0]["runs"].append(other)
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        self.assertIn("Example: Lenovo X1 (setup unknown)", summary)
        self.assertIn("Similar failures on:", summary)
        self.assertIn("Darter Pro (setup unknown)", summary)
        self.assertNotIn("&lt;timestamp&gt;", summary)
        self.assertEqual(summary.count(recorder["message"]), 1)
        self.assertNotIn(other["phases"][0]["tests"][0]["message"], summary)
        for run in (first, other):
            recorder, assertion = run["phases"][0]["tests"]
            self.assertIn(recorder["message"], detail)
            self.assertIn(assertion["message"], summary)
            for test in (recorder, assertion):
                published = test["url"].replace(self.run_base, self.job + "artifact/")
                self.assertIn(published, summary)

    def test_different_full_errors_are_not_grouped_by_truncated_excerpt(self):
        from html_report import shared_failure_groups
        def configuration(message):
            return {"title": "Device (prod)", "failure_groups": [
                {"tests": [{"name": "Recorder", "message": message}], "ai": None}]}
        configurations = [configuration("x" * 1000 + "a"), configuration("x" * 1000 + "b")]
        self.assertEqual(shared_failure_groups(configurations), [])
        self.assertTrue(all(item["failure_groups"] for item in configurations))

    def test_interrupted_tests_are_grouped_without_hiding_the_fatal_failure(self):
        self.collect("""*** Test Cases ***
Fatal failure
    Fatal Error    Device stopped responding
Blocked one
    No Operation
Blocked two
    No Operation
""")
        render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("Device stopped responding", summary)
        self.assertIn("2 tests not executed after interruption", summary)
        self.assertNotIn(">Blocked one</a>", summary)
        self.assertNotIn(">Blocked two</a>", summary)

    def test_identical_assessments_share_text_but_keep_individual_errors_and_links(self):
        phase = self.collect("""*** Test Cases ***
First blocked test
    Fail    First original error
Second blocked test
    Fail    Second original error
Different explanation
    Fail    Third original error
Unreviewed
    Fail    First original error
""")
        for index, test in enumerate(phase["tests"][:3]):
            test["ai_assessment"] = {
                "case_id": str(index), "finding": "Shared finding", "summary": "Shared summary",
                "explanation": "Same blocker" if index < 2 else "Different blocker",
                "category": "test", "confidence": "high", "recommendation": "Check recorder",
                "limitations": [], "evidence": [{"url": test["url"], "observation": test["name"]}],
            }
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        detail = (self.output / "report.html").read_text()
        summary = (self.output / "summary.html").read_text()
        self.assertEqual(detail.count("Shared failure · 2 tests"), 1)
        self.assertEqual(detail.count('<p class="finding">Shared finding</p>'), 2)
        self.assertEqual(summary.count("Shared summary"), 2)
        self.assertIn("Underlying cause is unknown", summary)
        for test in phase["tests"]:
            url = self.job + "artifact/Robot-Framework/test-suites/regression/log.html#" + test["id"]
            self.assertIn(url, detail)
            self.assertIn(url, summary)
            self.assertEqual(summary.count(f'>{test["name"]}</a>'), 1)
            self.assertIn(test["message"], detail)
            self.assertIn(test["message"], summary)
        stored = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(stored["counts"], {"FAIL": 4})

    def test_identical_grouped_errors_list_each_test_once(self):
        phase = self.collect(
            "*** Test Cases ***\nFirst check\n    Fail    Shared original error\n"
            "Second check\n    Fail    Shared original error\n"
        )
        for test in phase["tests"]:
            test["ai_assessment"] = {
                "finding": "One issue", "summary": "Shared explanation", "explanation": "Same observed symptom",
                "category": "undetermined", "confidence": "medium", "recommendation": "Inspect logs",
                "limitations": [], "evidence": [{"url": test["url"], "observation": "Recorded failure"}],
            }
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        for test in phase["tests"]:
            self.assertEqual(summary.count(f'>{test["name"]}</a>'), 1)
        self.assertEqual(summary.count("Shared original error"), 1)
        self.assertEqual(summary.count("Shared explanation"), 1)

    def test_related_suite_tests_share_assessment_and_keep_original_errors(self):
        phase = self.collect("""*** Test Cases ***
Reboot check
    Fail    Soft reboot failed.
Later check
    Fail    Downstream login timeout
Suite-blocked check
    Fail    Parent suite setup failed
""")
        primary, downstream, blocked = phase["tests"]
        fixture = {"id": "s1-k1", "suite": "Blocked suite", "stage": "setup",
                   "url": self.xml_url.replace("output.xml", "log.html#s1-k1")}
        blocked.update(failure_points=[], failure_origin="Parent suite fixture", fixture_dependencies=[fixture])
        phase["suite_failures"].append({**fixture, "message": "Suite fixture failure details"})
        for index, test in enumerate((primary, downstream)):
            test["ai_assessment"] = {
                "case_id": str(index), "finding": "Reboot availability cascade", "summary": "Five checks blocked",
                "explanation": "Later checks cannot connect after the failed reboot.",
                "primary_error": "Soft reboot failed.", "category": "undetermined", "confidence": "high",
                "recommendation": "Inspect boot logs", "limitations": [],
                "evidence": [{"url": test["url"], "observation": test["name"]}],
            }
        primary["ai_assessment"]["related_test_urls"] = [blocked["url"]]
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        self.assertEqual(summary.count("Soft reboot failed."), 2)
        self.assertEqual(summary.count("Five checks blocked"), 1)
        self.assertIn("Soft reboot failed.", detail)
        self.assertEqual(summary.count("Downstream login timeout"), 1)
        self.assertIn("Secondary failures: 1 test.", summary)
        self.assertNotIn(">Suite-blocked check</a>", summary)
        self.assertIn(">Suite-blocked check</a>", detail)
        self.assertIn("Shared failure · 3 tests", detail)
        self.assertIn("Downstream login timeout", detail)
        self.assertIn("Suite fixture failure details", detail)
        self.assertNotIn("Suite fixture failure details", summary)
        stored = json.loads((self.output / "analysis.json").read_text())
        self.assertEqual(stored["counts"], {"FAIL": 3})

    def test_grouped_xml_only_test_does_not_hide_a_different_suite_failure(self):
        phase = self.collect("*** Test Cases ***\nPrimary\n    Fail    Primary error\nBlocked\n    Fail    Blocked\n")
        primary, blocked = phase["tests"]
        phase["tests"] = [primary]
        phase["counts"] = {"FAIL": 1}
        xml_url = self.xml_url.replace("regression/output.xml", "other/output.xml")
        fixture = {"id": "s1-k1", "suite": "Blocked suite", "stage": "setup", "url": xml_url}
        blocked.update(url=xml_url, failure_points=[], failure_origin="Parent suite fixture",
                       fixture_dependencies=[fixture])
        other_phase = dict(phase, xml_url=xml_url, log_url=None, tests=[blocked], suite_failures=[
            {**fixture, "message": "Related suite setup failure"},
            {**fixture, "id": "s2-k1", "suite": "Other suite", "message": "Independent suite failure"},
        ])
        self.report["targets"][0]["runs"][0]["phases"].append(other_phase)
        primary["ai_assessment"] = {
            "finding": "One blocker", "summary": "Primary and blocked test", "explanation": "Observed dependency",
            "primary_error": "Primary error", "related_test_urls": [xml_url],
            "category": "undetermined", "confidence": "medium", "recommendation": "Inspect logs",
            "limitations": [], "evidence": [{"url": primary["url"], "observation": "Primary failure"}],
        }
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("Independent suite failure", summary)
        self.assertIn("Secondary failures: 1 test.", summary)
        self.assertIn(">Blocked</a>", (self.output / "report.html").read_text())

    def test_xml_only_related_url_never_selects_an_unrelated_test(self):
        for first_status in ("PASS", "FAIL"):
            with self.subTest(first_status=first_status):
                first_body = "No Operation" if first_status == "PASS" else "Fail    Independent error"
                phase = self.collect(
                    "*** Test Cases ***\nFirst test\n    " + first_body
                    + "\nPrimary\n    Fail    Primary error\nBlocked\n    Fail    Parent suite setup failed\n",
                    log=False,
                )
                first, primary, blocked = phase["tests"]
                fixture = {"id": "s1-k1", "suite": "Blocked suite", "stage": "setup", "url": self.xml_url}
                blocked.update(failure_origin="Parent suite fixture", failure_points=[],
                               fixture_dependencies=[fixture])
                phase["suite_failures"].append({**fixture, "message": "Suite fixture error"})
                primary["ai_assessment"] = {
                    "finding": "Primary finding", "explanation": "Observed primary failure",
                    "primary_error": "Primary error", "related_test_urls": [blocked["url"]],
                    "category": "undetermined", "confidence": "high", "recommendation": "Inspect XML",
                    "limitations": [], "evidence": [{"url": primary["url"], "observation": "Primary failure"}],
                }
                # Defend rendering of older annotations as well as validating new imports.
                with patch("html_report.attach_investigation"):
                    render(self.report, self.output)
                summary = (self.output / "summary.html").read_text()
                detail = (self.output / "report.html").read_text()
                self.assertEqual(summary.count(">Primary</a>"), 1)
                self.assertEqual(summary.count(">First test</a>"), int(first_status == "FAIL"))
                self.assertIn("Suite fixture error", summary)
                self.assertIn("Suite fixture error", detail)
                self.assertIn("Primary finding", detail)
                self.assertNotIn("Shared failure ·", detail)
                stored = json.loads((self.output / "analysis.json").read_text())
                self.assertEqual(stored["counts"], {"PASS": 1, "FAIL": 2} if first_status == "PASS" else {"FAIL": 3})

    def test_render_masks_sensitive_text_from_older_saved_analysis(self):
        phase = self.collect("""*** Test Cases ***
Failure
    Fail    Original error
""")
        secret = "synthetic-old-secret"
        phase["tests"][0]["message"] = f"ERROR: https://h/?password={secret}"
        phase["execution_errors"].append({"level": "ERROR", "message": f"https://h/?token={secret}"})
        render(self.report, self.output)
        for name in ("report.html", "summary.html", "analysis.json"):
            self.assertNotIn(secret, (self.output / name).read_text())

    def test_summary_shows_setup_and_detail_keeps_host_source(self):
        self.collect("""*** Test Cases ***
Failure
    Fail    Original error
""")
        self.report["targets"][0]["runs"][0]["metadata"]["effective_testagent_host"] = "testagent-release"
        render(self.report, self.output)
        detail = (self.output / "report.html").read_text()
        self.assertIn("Host: testagent-release", detail)
        self.assertIn("Published HW metadata", detail)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("(release)", summary)
        self.assertNotIn("Host:", summary)
        self.assertNotIn("Published HW metadata", summary)

    def test_facts_and_job_links_preserve_identity_without_diagnosis_rules(self):
        phase = self.collect("""*** Test Cases ***
Brightness persists
    Should Be Equal    7758    67200
""")
        render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        self.assertNotIn("post-reboot", summary)
        self.assertNotIn("Persistence regression", summary)
        self.assertIn("Underlying cause is unknown", summary)
        self.assertNotIn("Python rule hypotheses", detail)
        self.assertIn(self.job + "artifact/Robot-Framework/test-suites/regression/log.html#s1-t1", summary)
        self.assertIn(self.job + "artifact/Robot-Framework/test-suites/regression/log.html#s1-t1",
                      (self.output / "summary.html").read_text())
        test = phase["tests"][0]
        self.assertEqual(test["url"], self.xml_url.replace("output.xml", "log.html") + "#s1-t1")
        self.assertEqual(test["facts"]["dependency_state"], "unknown")
        self.assertNotIn("analysis", test)
        self.assertEqual(test["facts"]["failure_points"][0]["stage"], "body")

    def test_templates_escape_data_once_and_preserve_link_attributes(self):
        phase = self.collect("""*** Test Cases ***
Failure
    Fail    Original error
""")
        payload = '<script>alert("x")</script> & "quotes"'
        url = 'https://example.test/log?q="quoted"&other=<value>'
        phase["tests"][0].update(name=payload, url=url)
        self.report["targets"][0]["runs"][0]["metadata"]["id"] = payload

        class Content(HTMLParser):
            def __init__(self):
                super().__init__()
                self.tags, self.links, self.text = [], [], []

            def handle_starttag(self, tag, attrs):
                self.tags.append(tag)
                if tag == "a":
                    self.links.append(dict(attrs).get("href"))

            def handle_data(self, data):
                self.text.append(data)

        render(self.report, self.output)
        for filename in ("report.html", "summary.html"):
            with self.subTest(filename=filename):
                content = Content()
                content.feed((self.output / filename).read_text())
                self.assertNotIn("script", content.tags)
                self.assertIn(payload, "".join(content.text))
                self.assertIn(url, content.links)

    def test_recovered_retry_attempts_and_all_test_statuses_survive_json(self):
        phase = self.collect("""*** Test Cases ***
Recovered
    Wait Until Keyword Succeeds    3x    0s    Eventually
Skipped
    Skip    Explicit reason
Failed
    Fail    Final error
*** Keywords ***
Eventually
    ${count}=    Get Variable Value    ${COUNT}    ${0}
    ${count}=    Evaluate    ${count} + 1
    Set Test Variable    ${COUNT}    ${count}
    Should Be True    ${count} >= 3
""")
        render(self.report, self.output)
        stored = json.loads((self.output / "analysis.json").read_text())
        tests = stored["targets"][0]["runs"][0]["phases"][0]["tests"]
        self.assertEqual([t["status"] for t in tests], ["PASS", "SKIP", "FAIL"])
        self.assertEqual([a["status"] for a in tests[0]["retry_attempts"]], ["FAIL", "FAIL", "PASS"])
        self.assertEqual([t["execution"]["sequence"] for t in tests], [1, 2, 3])
        self.assertIn("should be true", tests[0]["retry_attempts"][0]["message"])

    def test_shared_fixture_has_primary_error_and_structural_dependencies(self):
        phase = self.collect("""*** Settings ***
Suite Setup    Fail    Device unavailable
*** Test Cases ***
Blocked
    No Operation
""")
        render(self.report, self.output)
        self.assertEqual(phase["tests"][0]["fixture_dependencies"][0]["stage"], "setup")
        self.assertIn("Device unavailable", (self.output / "summary.html").read_text())
        self.assertIn("Device unavailable", (self.output / "summary.html").read_text())

    def test_independent_test_failure_is_retained_alongside_suite_teardown(self):
        phase = self.collect("""*** Settings ***
Suite Teardown    Fail    Shared cleanup failed
*** Test Cases ***
Independent
    Fail    Original assertion
""")
        render(self.report, self.output)
        self.assertEqual(phase["tests"][0]["failure_origin"], "Test or its fixture")
        for name in ("summary.html", "summary.html"):
            text = (self.output / name).read_text()
            self.assertIn("Original assertion", text)
            self.assertIn("Shared cleanup failed", text)

    def test_teardown_failure_order_does_not_imply_causal_dependency(self):
        phase = self.collect("""*** Test Cases ***
Independent cleanup
    Fail    First failure
    [Teardown]    Fail    No open connection.
""", log=False)
        render(self.report, self.output)
        facts = phase["tests"][0]["facts"]
        self.assertEqual(facts["dependency_state"], "unknown")
        self.assertEqual([p["stage"] for p in facts["failure_points"]], ["body", "teardown"])
        summary = (self.output / "summary.html").read_text()
        self.assertNotIn("Secondary:", summary)
        self.assertIn("Companion Robot log.html is unavailable", (self.output / "report.html").read_text())

    def test_teardown_text_cannot_replace_the_primary_error(self):
        for separator in ("Also teardown failed:", "Also keyword teardown failed:"):
            for primary, expected in (("Failed to connect via serial.", "Failed to connect via serial."),
                                      ("No open connection.", "No open connection")):
                with self.subTest(separator=separator, primary=primary):
                    message = primary + "\n\n" + separator + "\nNo open connection.\nError: Recorder log missing"
                    self.assertEqual(short_error(message), expected)
                    self.assertEqual(error_excerpt(message), expected)

    def test_parent_suite_teardown_does_not_replace_error_excerpt(self):
        message = "Failed to connect via serial.\n\nAlso parent suite teardown failed:\nNo open connection."
        self.assertEqual(error_excerpt(message), "Failed to connect via serial.")

    def test_single_ai_failure_has_no_cascade_labels_or_expandable_summary(self):
        phase = self.collect("*** Test Cases ***\nOne check\n    Fail    Original assertion error\n")
        test = phase["tests"][0]
        test["ai_assessment"] = {
            "finding": "Reviewed failure", "summary": "Short assessment.",
            "primary_error": "Normalized incident description", "explanation": "One check failed.",
            "category": "undetermined", "confidence": "high", "recommendation": "Inspect evidence",
            "limitations": [], "evidence": [{"url": test["url"], "observation": "Failed assertion"}],
        }
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        self.assertIn('>One check</a>', summary)
        self.assertIn("Original assertion error", summary)
        self.assertIn("Short assessment.", summary)
        for redundant in ("Failed tests:", "Primary failure:", "Normalized incident description",
                          "<details", "<summary"):
            self.assertNotIn(redundant, summary)

    def test_repeated_recorded_errors_group_without_ai_and_keep_every_test(self):
        phase = self.collect("*** Test Cases ***\nFirst\n    Fail    Connection unavailable\n"
                             "Second\n    Fail    Connection unavailable\n"
                             "Other\n    Fail    Different assertion\n")
        render(self.report, self.output, without_ai=True)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("Repeated error · 2 tests", summary)
        self.assertEqual(summary.count("Connection unavailable"), 1)
        self.assertIn("Different assertion", summary)
        for test in phase["tests"]:
            for name in ("summary.html", "report.html"):
                self.assertIn('>' + test["name"] + '</a>', (self.output / name).read_text())
        self.assertNotIn("Secondary failures", summary)
        self.assertNotIn("<details", summary)
        self.assertEqual(self.report["counts"], {"FAIL": 3})
        phase["tests"][1]["message"] += "\n\nAlso teardown failed:\nDifferent cleanup error"
        render(self.report, self.output, without_ai=True)
        self.assertIn("Repeated error · 2 tests", (self.output / "summary.html").read_text())
        self.assertIn("Different cleanup error", (self.output / "report.html").read_text())
        # A matching wrapper must not combine different underlying errors.
        phase["tests"][2]["message"] = "Connection unavailable"
        render(self.report, self.output, without_ai=True)
        self.assertIn("Repeated error · 2 tests", (self.output / "summary.html").read_text())
        self.assertIn("Different assertion", (self.output / "summary.html").read_text())

    def test_grouped_failures_separate_primary_assessment_from_secondary_errors(self):
        phase = self.collect("""*** Test Cases ***
Suspend
    Fail    SSH unavailable after suspend
    [Teardown]    Fail    Cleanup error after suspend
Second suspend
    Fail    SSH unavailable after another suspend
Later feature
    [Setup]    Fail    No open connection.
    Fail    Feature assertion must not run
    [Teardown]    Fail    Cleanup error after failed setup
""")
        for index, test in enumerate(phase["tests"]):
            test["ai_assessment"] = {
                "case_id": str(index), "finding": "Suspend connection cascade",
                "failure_role": "primary" if index < 2 else "secondary",
                "primary_error": "Suspend leaves the host unreachable",
                "summary": "The later feature check cannot connect after suspend.",
                "explanation": "The host did not recover before the next test.",
                "category": "undetermined", "confidence": "high", "recommendation": "Inspect host logs",
                "limitations": [], "evidence": [{"url": test["url"], "observation": test["name"]}],
            }
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        self.assertIn("Primary failure:", summary)
        self.assertIn("Suspend leaves the host unreachable", summary)
        self.assertIn("The later feature check cannot connect after suspend.", summary)
        self.assertIn('>Suspend</a>', summary)
        self.assertIn('>Second suspend</a>', summary)
        self.assertNotIn('>Later feature</a>', summary)
        self.assertIn("Secondary failures: 1 test.", summary)
        self.assertNotIn("<details", summary)
        self.assertNotIn("<summary", summary)
        self.assertIn("SSH unavailable after suspend", summary)
        self.assertNotIn("No open connection", summary)
        self.assertNotIn("Cleanup error", summary)
        self.assertIn("Also teardown failed", summary)
        self.assertNotIn("Feature assertion must not run", summary)
        prominent_detail = detail.split('<details><summary>Individual test errors and evidence</summary>')[0]
        self.assertIn("Primary failure:", prominent_detail)
        self.assertNotIn("Cleanup error", prominent_detail)
        for test in phase["tests"]:
            self.assertIn(test["message"], detail)
        self.assertEqual(json.loads((self.output / "analysis.json").read_text())["counts"], {"FAIL": 3})
        target = self.report["targets"][0]
        first = target["runs"][0]
        first["metadata"]["target"] = "lenovo-x1"
        # A consequence may precede the primary case in the input list.
        first["phases"][0]["tests"] = [phase["tests"][2], *phase["tests"][:2]]
        other = deepcopy(first)
        other["metadata"]["target"] = "system76-darp"
        target["runs"].append(other)
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("Failures across targets", summary)
        self.assertIn("SSH unavailable after suspend", summary)
        self.assertNotIn("Cleanup error", summary)
        self.assertIn("Secondary failures: 2 tests.", summary)
        self.assertIn('>Suspend</a>', summary)
        self.assertIn('>Second suspend</a>', summary)
        self.assertNotIn('>Later feature</a>', summary)
        self.assertNotIn("No open connection", summary)

    def test_grouped_errors_keep_distinct_keyword_failures_with_same_wrapper_message(self):
        phase = self.collect("*** Test Cases ***\nFirst\n    Fail    First command failed\n"
                             "Second\n    Fail    Second command failed\n")
        for index, test in enumerate(phase["tests"]):
            test["message"] = "Shared wrapper failure"
            test["ai_assessment"] = {
                "case_id": str(index), "finding": "One investigated incident",
                "primary_error": "Shared wrapper failure", "explanation": "Two different commands failed.",
                "category": "undetermined", "confidence": "high", "recommendation": "Inspect command logs",
                "limitations": [], "evidence": [{"url": test["url"], "observation": test["name"]}],
            }
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        for test in phase["tests"]:
            self.assertIn('>' + test["name"] + '</a>', summary)
        self.assertIn("First command failed", summary)
        self.assertIn("Second command failed", summary)

    def test_cross_target_secondary_only_group_keeps_configurations_and_evidence(self):
        phase = self.collect("*** Test Cases ***\nLater check\n    Fail    No open connection.\n")
        test = phase["tests"][0]
        test["ai_assessment"] = {
            "finding": "A prior host failure blocks this check", "failure_role": "secondary",
            "primary_error": "Host unavailable", "explanation": "The original fault is outside this test.",
            "category": "undetermined", "confidence": "high", "recommendation": "Inspect host evidence",
            "limitations": [], "evidence": [{"url": test["url"], "observation": "Connection failed"}],
        }
        target = self.report["targets"][0]
        first = target["runs"][0]
        first["metadata"]["target"] = "lenovo-x1"
        other = deepcopy(first)
        other["metadata"]["target"] = "system76-darp"
        target["runs"].append(other)
        with patch("html_report.attach_investigation"):
            render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("Secondary failures: 2 tests.", summary)
        self.assertIn("Lenovo X1", summary)
        self.assertIn("Darter Pro", summary)
        self.assertIn("Host unavailable", summary)
        self.assertNotIn('>Later check</a>', summary)
        self.assertIn("No open connection", (self.output / "report.html").read_text())

    def test_summary_keeps_nested_body_failures_ahead_of_teardown(self):
        phase = self.collect("""*** Test Cases ***
Suspend and wake up from power menu
    Run Keyword And Ignore Error    Fail    Handled probe failure
    Run Keyword And Continue On Failure    Fail    Failed to connect via serial. Cannot execute host command.
    Fail    The device is available only via serial after suspend, but SSH is required.
    [Teardown]    Cleanup
*** Keywords ***
Cleanup
    [Setup]    Fail    No open connection.
    No Operation
""")
        original = phase["tests"][0]["message"]
        render(self.report, self.output)
        for name in ("summary.html", "report.html"):
            content = (self.output / name).read_text()
            prominent = content.split('<code class="error-message">', 1)[1].split("</code>", 1)[0]
            self.assertIn("Failed to connect via serial. Cannot execute host command.", prominent)
            self.assertIn("The device is available only via serial after suspend, but SSH is required.", prominent)
            self.assertNotIn("No open connection", prominent)
            self.assertNotIn("Handled probe failure", prominent)
        self.assertIn(original, (self.output / "report.html").read_text())
        self.assertEqual(phase["tests"][0]["status"], "FAIL")

    def test_setup_and_teardown_only_failures_keep_the_correct_stage(self):
        for setup in (True, False):
            with self.subTest(setup=setup):
                self.collect("*** Test Cases ***\nUnavailable\n"
                             + ("    [Setup]    Fail    Setup connection failed\n" if setup else "")
                             + "    No Operation\n    [Teardown]    Fail    Cleanup connection failed\n")
                render(self.report, self.output)
                summary = (self.output / "summary.html").read_text()
                prominent = summary.split('<code class="error-message">', 1)[1].split("</code>", 1)[0]
                self.assertIn("Setup connection failed" if setup else "Cleanup connection failed", prominent)
                if setup:
                    self.assertNotIn("Cleanup connection failed", prominent)

    def test_legacy_grouping_is_not_trusted_without_extracted_dependencies(self):
        phase = self.collect("""*** Test Cases ***
Legacy case
    Fail    Parent suite says something
""")
        test = phase["tests"][0]
        test.pop("fixture_dependencies")
        test.pop("retry_attempts")
        test["failure_origin"] = "Parent suite fixture"
        render(self.report, self.output)
        self.assertIn("Legacy case", (self.output / "summary.html").read_text())
        self.assertIn("reprocess the XML", (self.output / "report.html").read_text())

    def test_repeated_names_and_execution_diagnostics_remain_visible(self):
        phase = self.collect("""*** Test Cases ***
Repeated
    Fail    First execution error
Repeated
    No Operation
""")
        render(self.report, self.output)
        self.assertEqual([t["status"] for t in phase["tests"]], ["FAIL", "PASS"])
        self.assertNotEqual(phase["tests"][0]["execution"], phase["tests"][1]["execution"])
        phase["tests"] = []
        phase["counts"] = {}
        phase["execution_errors"] = [{"level": "ERROR", "message": "Robot initialization diagnostic"}]
        self.report["targets"][0]["runs"][0]["metadata"]["status"] = "SUCCESS"
        render(self.report, self.output)
        for name in ("summary.html", "report.html", "summary.html"):
            self.assertIn("Robot initialization diagnostic", (self.output / name).read_text())
        self.assertEqual(self.report["counts"], {})

    def test_listener_errors_group_across_configurations_and_keep_originals(self):
        phase = self.collect("*** Test Cases ***\nSuccessful check\n    No Operation\n")
        first = self.report["targets"][0]["runs"][0]
        first["metadata"].update(target="lenovo-x1", status="SUCCESS", effective_testagent_host="prod")
        second = deepcopy(first)
        second["metadata"].update(target="system76-darp", effective_testagent_host="release")
        other_url = self.xml_url.replace("/device/", "/other-device/")
        second["phases"][0]["xml_url"] = other_url
        self.report["targets"][0]["runs"].append(second)

        def diagnostic(agent, case, reason="Temporary failure in name resolution", hostname="jira.example"):
            return {
                "level": "ERROR",
                "message": (
                    f"Calling method 'end_test' of listener '/agents/{agent}/lib/ZephyrListener.py' failed: "
                    f"ConnectionError: HTTPSConnectionPool(host='{hostname}', port=443): "
                    f"Max retries exceeded with url: /rest/atm/1.0/testrun/C1/testcase/{case}/testresult "
                    f'(Caused by NameResolutionError("Failed to resolve \'{hostname}\' ({reason})"))'
                ),
            }

        phase["execution_errors"] = [diagnostic("lenovo", "T1"), diagnostic("lenovo", "T2")]
        second["phases"][0]["execution_errors"] = [
            diagnostic("darter", "T3"), diagnostic("darter", "T4", reason="Different DNS error"),
            diagnostic("darter", "T5", hostname="other.example"),
        ]
        original = deepcopy([phase["execution_errors"], second["phases"][0]["execution_errors"]])
        render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        detail = (self.output / "report.html").read_text()
        for content in (summary, detail):
            self.assertIn("Robot ERROR · 3 occurrences", content)
            self.assertEqual(content.count('<div id="robot-diagnostic-'), 3)
            self.assertIn("Lenovo X1 (prod)", content)
            self.assertIn("Darter Pro (release)", content)
            self.assertIn("Different DNS error", content)
            self.assertIn("other.example", content)
            self.assertIn(other_url, content)
        self.assertEqual(summary.count("Failed to resolve"), 3)
        self.assertNotIn('<strong>Lenovo X1 (prod)</strong>', summary)
        self.assertNotIn('<strong>Darter Pro (release)</strong>', summary)
        self.assertNotIn("No failures or incomplete checks", summary)
        self.assertIn('<h2>Lenovo X1 (prod)</h2>', detail)
        self.assertNotIn("/testcase/T1/testresult", summary)
        self.assertIn("Original Robot messages and evidence", detail)
        for case in range(1, 6):
            self.assertIn(f"/testcase/T{case}/testresult", detail)
        self.assertEqual([phase["execution_errors"], second["phases"][0]["execution_errors"]], original)
        self.assertEqual(self.report["counts"], {"PASS": 2})

    def test_generic_execution_errors_only_group_when_identical(self):
        phase = self.collect("*** Test Cases ***\nSuccessful check\n    No Operation\n")
        phase["execution_errors"] = [
            {"level": "ERROR", "message": "Initialization failed: port 1"},
            {"level": "ERROR", "message": "Initialization failed: port 1"},
            {"level": "ERROR", "message": "Initialization failed: port 2"},
            {"level": "WARN", "message": "Optional serial logs unavailable"},
        ]
        render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        self.assertEqual(summary.count("Initialization failed: port 1"), 1)
        self.assertEqual(summary.count("Initialization failed: port 2"), 1)
        self.assertIn("Robot ERROR · 2 occurrences", summary)
        self.assertNotIn("Skipped checks and warnings", summary)
        self.assertNotIn("Optional serial logs unavailable", summary)
        self.assertIn("Optional serial logs unavailable", (self.output / "report.html").read_text())

        phase["tests"] = []
        phase["counts"] = {}
        self.report["targets"][0]["runs"][0]["diagnostic_notes"] = ["Console excerpt was truncated"]
        render(self.report, self.output)
        summary = (self.output / "summary.html").read_text()
        self.assertIn("No Robot test results were collected", summary)
        self.assertIn("Console excerpt was truncated", summary)
        self.assertNotIn("<details", summary)

    def test_links_keep_encoded_paths_and_fall_back_without_run_metadata(self):
        self.collect("""*** Test Cases ***
Failure
    Fail    Error
""")
        resolve = evidence_linker(self.report, lambda url, text: url)
        original = self.run_base + "phase%20name/screen%20shot.png#s1-t1-k2"
        self.assertEqual(resolve(original, ""), self.job + "artifact/phase%20name/screen%20shot.png#s1-t1-k2")
        metadata = self.report["targets"][0]["runs"][0]["metadata"]
        metadata["artifacts"] = None
        self.assertEqual(evidence_linker(self.report, lambda url, text: url)(original, ""), original)
        metadata.pop("job")
        render(self.report, self.output)
        self.assertIn("HW build (URL unavailable)", (self.output / "report.html").read_text())

    def test_passing_run_with_warning_keeps_its_recorded_outcome(self):
        phase = self.collect("""*** Test Cases ***
Successful check
    No Operation
""")
        phase["execution_errors"] = [{"level": "WARN", "message": "Serial logs unavailable; using journal"}]
        self.report["targets"][0]["runs"][0]["metadata"]["status"] = "SUCCESS"
        render(self.report, self.output)
        detail = (self.output / "report.html").read_text()
        self.assertIn("Serial logs unavailable", detail)
        self.assertIn("1 PASS", detail)
        self.assertNotIn("No usable test outcome", detail)
        summary = (self.output / "summary.html").read_text()
        self.assertNotIn("Serial logs unavailable", summary)
        self.assertNotIn("Skipped checks and warnings", summary)
        self.assertEqual(self.report["counts"], {"PASS": 1})



    def test_scope_uncertainty_stays_out_of_summary_but_actual_gaps_are_visible(self):
        self.collect("""*** Test Cases ***
Successful check
    No Operation
""")
        self.report["scope_notes"] = ["Only published results were examined."]
        render(self.report, self.output)
        self.assertIn("Nightly scope unverified", (self.output / "report.html").read_text())
        self.assertNotIn("Nightly scope unverified", (self.output / "summary.html").read_text())
        self.assertEqual(self.report["collection_gaps"], [])
        self.report["targets"][0]["runs"][0]["gaps"] = ["Missing companion log.html"]
        render(self.report, self.output)
        for name in ("report.html", "summary.html"):
            content = (self.output / name).read_text()
            self.assertIn("Artifact collection incomplete", content)
            self.assertIn("Missing companion log.html", content)


if __name__ == "__main__":
    unittest.main()
