# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0
"""Detailed facts/AI report and a short HTML summary."""

from collections import Counter, defaultdict
from datetime import datetime
from html import escape
from io import BytesIO
from pathlib import Path, PurePosixPath
import json
import re
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET

from jinja2 import Environment, FileSystemLoader, StrictUndefined, select_autoescape
from markupsafe import Markup

from report_output import redact, redact_data, write_html, write_json
from factual_report import collection_notices, evidence_linker, recorded_outcome, refresh_facts
from hw_diagnostics import stage_failure_details
from robot_evidence import short_error
from ai_investigation import attach_investigation, suite_blocked_tests


def error_excerpt(message):
    """Keep the actual assertion/command error ahead of the interpretation."""
    primary = re.split(r"\s+Also (?:(?:keyword|parent suite) )?teardown failed:", message, maxsplit=1)[
        0
    ].strip()
    primary = re.sub(
        r"^Keyword .+? failed after retrying .+? The last error was:\s*",
        "",
        primary,
        flags=re.DOTALL,
    )
    # Command wrappers repeat the command, return code and assertion. The stderr
    # line carries the useful error, while the full message remains expandable.
    stderr = re.search(r"^Error: (.+)", primary, flags=re.MULTILINE)
    if stderr and stderr[1].strip():
        primary = stderr[1].strip()
    return short_error(primary)


def test_error_excerpt(test):
    """Show failed setup/body keywords before any later cleanup errors."""
    messages = dict.fromkeys(
        error_excerpt(point["message"])
        for point in test.get("primary_points", [])
        if point.get("message", "").strip()
    )
    return "\n".join(messages) or error_excerpt(test["message"])


def suite_failure_name(phase, issue):
    for test in phase["tests"]:
        for event in test.get("suite_trace", []):
            if event.get("id") == issue["id"] and event.get("url") == issue["url"]:
                return event["name"]
    return issue["suite"].rsplit(".", 1)[-1] + " " + issue["stage"].title()


def link(url, text):
    safe = (
        url
        if isinstance(url, str) and (
            urlsplit(url).scheme in ("http", "https")
            or (urlsplit(url).scheme == "file" and not urlsplit(url).netloc)
            or re.fullmatch(r"investigation-evidence/[a-f0-9]{64}\.txt", url)
        )
        else ""
    )
    if not safe:
        return Markup(escape(str(text)) + " (URL unavailable)")
    return Markup(f'<a href="{escape(safe, quote=True)}">{escape(str(text))}</a>')


def display_name(metadata):
    raw = metadata.get("target", metadata.get("id", "Unknown configuration"))
    name = next(
        (
            label
            for pattern, label in (
                ("lenovo-x1", "Lenovo X1"),
                ("system76-darp", "Darter Pro"),
                ("orin-agx64", "Orin AGX64"),
                ("orin-agx", "Orin AGX"),
                ("orin-nx", "Orin NX"),
            )
            if pattern in raw
        ),
        raw.split("@")[0],
    )
    variants = []
    if "storeDisk" in raw:
        variants.append("storeDisk")
    if "installer" in raw:
        variants.append("installer")
    if "from-x86_64" in raw:
        variants.append("cross-compiled")
    if metadata.get("secureboot"):
        variants.append("Secure Boot")
    return name + (" · " + " · ".join(variants) if variants else "")


def error_groups(tests):
    """Group displayed setup/body error excerpts."""
    groups = {}
    for test in tests:
        groups.setdefault(test_error_excerpt(test), []).append(test)
    return groups


def failure_groups(tests):
    """Group identical assessments or recorded symptoms, retaining each test's evidence."""
    groups = {}
    for index, test in enumerate(tests):
        ai = test.get("ai_assessment")
        if ai:
            key = json.dumps({
                k: v for k, v in ai.items()
                if k not in ("case_id", "evidence", "related_test_urls", "failure_role")
            }, sort_keys=True)
        else:
            message, primary_errors = recorded_error_key(test)
            symptoms = tuple(dict.fromkeys(primary_errors)) or (message,)
            key = ("recorded", symptoms) if message.strip() else index
        group = groups.setdefault(key, {"tests": [], "primary_tests": [], "ai": dict(ai, evidence=[]) if ai else None})
        group["tests"].append(test)
        if not ai or ai.get("failure_role", "primary") == "primary":
            group["primary_tests"].append(test)
        if ai:
            for item in ai["evidence"]:
                if item not in group["ai"]["evidence"]:
                    group["ai"]["evidence"].append(item)
    return list(groups.values())


def config_locations(path):
    """Read only the initial Robot config keyword, never infer a host from a journal."""
    with path.open("rb") as stream:
        prefix = stream.read(512 * 1024)
    try:
        for _, element in ET.iterparse(BytesIO(prefix), events=("end",)):
            if element.tag == "test":
                break
            if element.tag != "kw" or element.get("name") != "Read Config":
                continue
            if not any((arg.text or "").endswith("/test_config.json") for arg in element.findall("arg")):
                continue
            locations = set()
            for message in element.iter("msg"):
                text = message.text or ""
                if re.match(r"^\$\{(?:file_data|source_data)\} = \{[\"']addresses[\"']\s*:", text):
                    locations.update(re.findall(r"[\"']location[\"']\s*:\s*[\"']([\w.-]{1,253})[\"']", text))
            return locations
    except ET.ParseError:
        pass
    return set()


def testagent_host(report, run, output):
    name = run["metadata"].get("effective_testagent_host")
    if isinstance(name, str) and re.fullmatch(r"[\w.-]{1,253}", name):
        return {"name": name, "source": "Published HW metadata", "url": "", "note": ""}
    base = urlsplit(report["source_url"])
    cache = (output / "cache").resolve()
    found = {}
    for phase in run["phases"]:
        url = phase["xml_url"]
        parsed = urlsplit(url)
        path, root = unquote(parsed.path), unquote(base.path)
        if (parsed.scheme, parsed.netloc) != (base.scheme, base.netloc) or not path.startswith(root):
            continue
        local = (cache / path[len(root):]).resolve()
        if not local.is_relative_to(cache) or not local.is_file():
            continue
        try:
            for location in config_locations(local):
                found[location] = url
        except OSError:
            continue
    if len(found) == 1:
        name, url = next(iter(found.items()))
        return {"name": name, "source": "Robot config excerpt", "url": url,
                "note": "The logged test_config.json location identifies the configured host; "
                        "the actual Jenkins node was not recorded in published metadata."}
    return {"name": "unknown", "source": "Conflicting Robot config locations" if found else "Host not recorded",
            "url": "", "note": "CI environment and build variant do not identify the test host."}


def setup_label(host):
    """Recognize recorded agent selectors/hostnames, never the CI controller."""
    name = host["name"].lower().split(".")[0]
    match = re.fullmatch(r"(?:(?:uae-)?testagent\d*-)?(release|prod|dev|dbg)", name)
    return match[1] if match else "setup unknown"


def symptom_error(message):
    """Ignore generated timestamps in paths while retaining assertion values."""
    return re.sub(
        r"(/(?:[^\s'\"<>]*[/_-])?)\d{4}-\d{2}-\d{2}[_T]\d{2}[-:]\d{2}[-:]\d{2}(?=[._/\s'\"]|$)",
        r"\1<timestamp>", message,
    )


def recorded_error_key(test):
    """Compare complete recorded errors, including the underlying setup/body failures."""
    return symptom_error(test["message"]), tuple(sorted(
        symptom_error(point["message"]) for point in test.get("primary_points", [])
        if point.get("message", "").strip()
    ))


def shared_failure_groups(configurations):
    """Group exact or investigator-normalized symptoms across HW jobs."""
    candidates = defaultdict(list)
    for configuration in configurations:
        configuration["shared_failures"] = []
        for group in configuration["failure_groups"]:
            primary = (group["ai"] or {}).get("primary_error")
            # Match unreviewed tests individually, regardless of their local error group.
            batches = [group["tests"]] if group["ai"] else [[test] for test in group["tests"]]
            for tests in batches:
                errors = tuple(sorted((test["name"], recorded_error_key(test)) for test in tests))
                if primary or any(message.strip() for _, (message, _) in errors):
                    key = ("primary", primary) if primary else ("exact", errors)
                    candidates[key].append((configuration, group, tests))
    shared = []
    for key, members in candidates.items():
        if len({id(configuration) for configuration, _, _ in members}) < 2:
            continue
        message = key[1] if key[0] == "primary" else "\n".join(dict.fromkeys(error for _, (error, _) in key[1]))
        incident = {"id": f"shared-failure-{len(shared) + 1}",
                    "message": message, "members": [], "assessments": []}
        for configuration, group, tests in members:
            primary_ids = {id(test) for test in group.get("primary_tests", group["tests"])}
            incident["members"].extend(
                {"title": configuration["title"], "test": test, "reviewed": bool(group["ai"]),
                 "secondary": id(test) not in primary_ids}
                for test in tests
            )
            matched_ids = {id(test) for test in tests}
            group["tests"] = [test for test in group["tests"] if id(test) not in matched_ids]
            group["primary_tests"] = [test for test in group["tests"] if id(test) in primary_ids]
            if not group["tests"]:
                configuration["failure_groups"].remove(group)
            if incident not in configuration["shared_failures"]:
                configuration["shared_failures"].append(incident)
        incident["primary_members"] = [member for member in incident["members"] if not member["secondary"]]
        incident["secondary_members"] = [member for member in incident["members"] if member["secondary"]]
        names = dict.fromkeys(member["test"]["name"] for member in incident["primary_members"])
        incident["name"] = "; ".join(names) or "Secondary failures"
        incident["assessments"] = [group["ai"] for group in failure_groups(
            [member["test"] for member in incident["members"]]
        ) if group["ai"]]
        incident["partial_review"] = bool(incident["assessments"]) and any(
            not member["reviewed"] for member in incident["members"]
        )
        shared.append(incident)
    return shared


def execution_error_groups(configurations):
    """Group repeated diagnostics while retaining every original message and source."""
    groups = {}
    for index, configuration in enumerate(configurations):
        configuration["execution_error_groups"] = []
        for phase in configuration["run"]["phases"]:
            for error in phase["execution_errors"]:
                if error["level"] == "WARN":
                    continue
                message = error["message"]
                normalized = message
                if (message.startswith("Calling method 'end_test' of listener '")
                        and "/ZephyrListener.py' failed:" in message):
                    normalized = re.sub(r"'[^'\n]*/ZephyrListener\.py'", "'ZephyrListener.py'", message, count=1)
                elif message.startswith("Failed to save test results to Zephyr.\n"):
                    normalized = re.sub(
                        r"\n[ \t]*Test name: [^\n]*\n[ \t]*with Exception: ",
                        "\nException: ", message, count=1,
                    )
                if normalized != message:
                    normalized = re.sub(
                        r"/rest/atm/1\.0/testrun/[^/\s]+/testcase/[^/\s]+/testresult(?=[\s?'\"]|$)",
                        "/rest/atm/1.0/testrun/{test_run}/testcase/{test_case}/testresult",
                        normalized,
                    )
                key = (error["level"], normalized)
                if key not in groups:
                    dns = re.search(r'NameResolutionError\("([^"\n]+)"\)', normalized)
                    groups[key] = {
                        "id": f"robot-diagnostic-{len(groups) + 1}", "level": error["level"],
                        "message": "ZephyrListener.end_test: " + dns[1]
                        if dns and normalized != message else normalized,
                        "occurrences": [], "members": {},
                    }
                group = groups[key]
                if group not in configuration["execution_error_groups"]:
                    configuration["execution_error_groups"].append(group)
                member = group["members"].setdefault((index, phase["xml_url"]), {
                    "title": configuration["title"], "url": phase["xml_url"], "count": 0,
                })
                member["count"] += 1
                group["occurrences"].append({
                    "title": configuration["title"], "url": phase["xml_url"], "message": message,
                })
    return list(groups.values())


def render(report, output, link=link, without_ai=False):
    redact_data(report)
    refresh_facts(report)
    link = evidence_linker(report, link)
    attach_investigation(report, output, without_ai=without_ai)
    totals = Counter()
    gaps = list(report["gaps"])
    issue_runs = []
    for target in report["targets"]:
        gaps.extend(f"{target['name']}: {gap}" for gap in target["gaps"])
        for run in target["runs"]:
            gaps.extend(
                f"{display_name(run['metadata'])}: {gap}" for gap in run["gaps"]
            )
            failures, skipped, dependent = [], [], Counter()
            for phase in run["phases"]:
                totals.update(phase["counts"])
                for test in phase["tests"]:
                    if test["status"] == "FAIL":
                        if (
                            not test.get("failure_points")
                            and short_error(test["message"]) == "Not executed after the run was interrupted"
                        ):
                            dependent["Execution stopped"] += 1
                        elif not test.get("fixture_dependencies") or test.get("failure_points"):
                            # Unknown relationships remain individual failures.
                            failures.append((test, phase))
                        else:
                            dependent["Parent suite fixture"] += 1
                    elif test["status"] in ("SKIP", "NOT RUN"):
                        skipped.append(test)
            if (
                any(p["suite_failures"] or p["execution_errors"] for p in run["phases"])
                or failures
                or skipped
                or dependent
                or run["gaps"]
                or run["metadata"].get("status") not in ("SUCCESS",)
            ):
                issue_runs.append((target, run, failures, skipped, dependent))
    report["counts"] = dict(totals)
    report["collection_notes"] = gaps
    scope_notes, global_gaps = collection_notices(report)
    report["scope_notes"] = scope_notes
    report["collection_gaps"] = global_gaps + gaps[len(report["gaps"]):]
    stamp = re.search(r"/(\d{8})_", report["source_url"])
    date = (
        datetime.strptime(stamp[1], "%Y%m%d").strftime("%d %b %Y")
        if stamp
        else "Nightly"
    )
    configurations = []
    for target, run, failures, skipped, dependent in issue_runs:
        groups = defaultdict(list)
        for test in skipped:
            known = re.search(r"Known issue:\s*([A-Z]+-\d+)", test["message"])
            reason = (
                f"Marked SKIP for known issue {known[1]}"
                if known else short_error(test["message"]) or "No skip reason recorded"
            )
            groups[reason].append(test)
        grouped_failures = failure_groups([test for test, _ in failures])
        grouped_suite_urls = set()
        grouped_tests = set()
        blocked = suite_blocked_tests(run)
        suite_urls = Counter(issue["url"] for phase in run["phases"] for issue in phase["suite_failures"])
        for group in grouped_failures:
            related = {
                url for test in group["tests"] for url in test.get("ai_assessment", {}).get("related_test_urls", [])
            }
            for url in sorted(related - grouped_tests):
                if url in blocked:
                    test = blocked[url]
                    group["tests"].append(test)
                    grouped_tests.add(url)
                    grouped_suite_urls.update(
                        item["url"] for item in test["fixture_dependencies"] if suite_urls[item["url"]] == 1
                    )
                    dependent["Parent suite fixture"] -= 1
        host = testagent_host(report, run, output)
        configurations.append({
            "target": {"url": target["url"], "manifest": target["manifest"]},
            "run": run, "title": f"{display_name(run['metadata'])} ({setup_label(host)})",
            "host": host,
            "skip_groups": groups,
            "failure_groups": grouped_failures, "grouped_suite_urls": grouped_suite_urls,
            "dependent": dependent, "has_tests": any(p["tests"] for p in run["phases"]),
        })
    shared_failures = shared_failure_groups(configurations)
    execution_diagnostics = execution_error_groups(configurations)
    for configuration in configurations:
        run = configuration["run"]
        status = run["metadata"].get("status")
        configuration["show_summary"] = bool(
            configuration["failure_groups"] or any(configuration["dependent"].values()) or run["gaps"]
            or any(
                any(issue["url"] not in configuration["grouped_suite_urls"] for issue in phase["suite_failures"])
                for phase in run["phases"]
            )
            or status not in ("SUCCESS", "FAILURE")
            or (
                status == "FAILURE" and not configuration["shared_failures"]
                and not (configuration["has_tests"] and configuration["execution_error_groups"])
            )
        )
    context = {
        "shared_failures": shared_failures,
        "execution_diagnostics": execution_diagnostics,
        "report": {key: value for key, value in report.items() if key != "targets"},
        "date": date, "configurations": configurations,
        "missing": [t for t in report["targets"] if t.get("not_run_reason")],
        "link": link,
    }
    environment = Environment(
        loader=FileSystemLoader(Path(__file__).with_name("templates")),
        autoescape=select_autoescape(["html"]),
        undefined=StrictUndefined,
        trim_blocks=True,
        lstrip_blocks=True,
    )
    environment.filters.update(
        error_groups=error_groups,
        error_excerpt=error_excerpt, test_error_excerpt=test_error_excerpt, short_error=short_error, redact=redact,
        summary_excerpt=lambda value: " ".join(value.split())[:320],
        basename=lambda value: PurePosixPath(value).name,
        provenance=lambda item: json.dumps({"sha256": item["sha256"], **item["provenance"]}, indent=2),
    )
    environment.globals["recorded_outcome"] = recorded_outcome
    environment.globals["stage_failure_details"] = stage_failure_details
    environment.globals["suite_failure_name"] = suite_failure_name
    for filename in ("report.html", "summary.html"):
        write_html(output / filename, environment.get_template(filename), context)
    write_json(output / "analysis.json", report)
