# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0

from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).parents[1]))
from html_report import setup_label, testagent_host


class ReportHostTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.output = Path(self.temp.name)
        self.url = "https://ci-prod.example/artifacts/nightly/selected/"
        self.report = {"source_url": self.url}
        self.run = {"metadata": {"effective_testagent_host": None, "target": "device-release"}, "phases": []}

    def config(self, location="testagent-release", phase="regression", filename="test_config.json"):
        path = self.output / "cache" / phase / "output.xml"
        path.parent.mkdir(parents=True, exist_ok=True)
        root = ET.Element("robot")
        suite = ET.SubElement(root, "suite")
        keyword = ET.SubElement(suite, "kw", name="Read Config")
        ET.SubElement(keyword, "msg").text = (
            '${file_data} = {"addresses":{"Device":{"location":"' + location + '",...'
        )
        ET.SubElement(keyword, "arg").text = "${CONFIG_PATH}/" + filename
        ET.SubElement(suite, "test", name="First test")
        ET.ElementTree(root).write(path, encoding="utf-8")
        self.run["phases"].append({"xml_url": self.url + phase + "/output.xml"})
        return path

    def host(self):
        return testagent_host(self.report, self.run, self.output)

    def test_effective_host_takes_precedence_over_robot_config(self):
        self.config("testagent-release")
        self.run["metadata"]["effective_testagent_host"] = "testagent-prod"
        with patch("html_report.config_locations") as read:
            host = self.host()
        read.assert_not_called()
        self.assertEqual(host["name"], "testagent-prod")
        self.assertEqual(host["source"], "Published HW metadata")

    def test_logged_location_is_labelled_as_a_config_excerpt(self):
        self.config()
        host = self.host()
        self.assertEqual(host["name"], "testagent-release")
        self.assertEqual(host["source"], "Robot config excerpt")
        self.assertEqual(host["url"], self.run["phases"][0]["xml_url"])
        self.assertIn("actual Jenkins node was not recorded", host["note"])

    def test_conflicting_phase_locations_are_not_resolved_by_guessing(self):
        self.config("testagent-prod", "relayboot")
        self.config("testagent-release", "regression")
        host = self.host()
        self.assertEqual(host["name"], "unknown")
        self.assertIn("Conflicting", host["source"])

    def test_ci_environment_and_build_variant_do_not_identify_host(self):
        self.report["ci_env"] = "prod"
        self.assertEqual(self.host()["name"], "unknown")

    def test_other_config_and_journal_locations_are_not_used(self):
        path = self.config(filename="build.json")
        self.assertEqual(self.host()["name"], "unknown")
        tree = ET.parse(path)
        tree.getroot().find("suite/kw").set("name", "Read journal")
        tree.write(path, encoding="utf-8")
        self.assertEqual(self.host()["name"], "unknown")

    def test_unclosed_location_in_truncated_message_is_not_a_hostname(self):
        path = self.config()
        tree = ET.parse(path)
        tree.getroot().find("suite/kw/msg").text = '${file_data} = {"addresses":{"Device":{"location":"testag...'
        tree.write(path, encoding="utf-8")
        self.assertEqual(self.host()["name"], "unknown")

    def test_xml_outside_selected_cache_is_not_read(self):
        path = self.config()
        outside = self.output / "outside.xml"
        path.rename(outside)
        path.symlink_to(outside)
        with patch("html_report.config_locations") as read:
            self.assertEqual(self.host()["name"], "unknown")
        read.assert_not_called()


class SetupLabelTests(unittest.TestCase):
    def test_known_agent_hosts_and_selectors(self):
        for name, expected in (("release", "release"), ("prod", "prod"),
                               ("testagent2-prod", "prod"), ("testagent-release.local", "release"),
                               ("uae-testagent-prod", "prod"), ("testagent-dev", "dev")):
            with self.subTest(name=name):
                self.assertEqual(setup_label({"name": name}), expected)

    def test_unrecognized_hosts_do_not_imply_setup(self):
        for name in ("unknown", "ci-prod", "lenovo-release", "my-testagent-prod"):
            self.assertEqual(setup_label({"name": name}), "setup unknown")
