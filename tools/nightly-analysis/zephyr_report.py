# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0
"""Prepare a nightly summary and separate evidence for test executions. No remote writes."""

import re
from copy import deepcopy
from hashlib import sha256
from pathlib import Path
from urllib.parse import unquote, urlsplit

from html_report import display_name, prepare_report, template_environment, zephyr_case_keys
from report_output import redact, redact_data, write_json

CASE, CYCLE = "SSRCSP-T526", "SSRCSP-C230"
START, END = "<!-- nightly-analyzer:start -->", "<!-- nightly-analyzer:end -->"
PACKAGE_NOTE = (
    "Selected logs and screenshots are prepared separately for their test executions. "
    "Source links remain subject to Jenkins retention."
)
MAX_REPORT_BYTES = 20 * 1024**2
MAX_COMMENT_BYTES = 20 * 1024**2
MAX_EVIDENCE_BYTES = 10 * 1024**2


def validate_nightly(report, url):
    parsed = urlsplit(url)
    match = re.fullmatch(r"(?:/job/[^/]+)*/job/ghaf-nightly/([0-9]+)/", parsed.path)
    if (
        parsed.scheme not in ("http", "https")
        or not parsed.hostname
        or parsed.username
        or parsed.password
        or parsed.query
        or parsed.fragment
        or not match
    ):
        raise ValueError("An exact Jenkins ghaf-nightly build URL is required")
    expected_project = "/".join(unquote(name) for name in re.findall(r"/job/([^/]+)", parsed.path))
    recorded = {t.get("manifest", {}).get("job", {}).get("build_url") for t in report["targets"]}
    recorded.discard(None)
    recorded.discard("")
    if recorded and recorded != {url}:
        raise ValueError("Nightly URL disagrees with collected manifests")
    for target in report["targets"]:
        for run in target["runs"]:
            for phase in run["phases"]:
                metadata = {key.upper(): str(value) for key, value in phase.get("metadata", {}).items()}
                project, build = metadata.get("UPSTREAM_PROJECT"), metadata.get("UPSTREAM_BUILD_ID")
                if (project and project != expected_project) or (build and build != match[1]):
                    raise ValueError("Nightly URL disagrees with a recorded Robot upstream identity")
    upstream = report.get("upstream")
    if upstream and (
        str(upstream.get("build")) != match[1] or upstream.get("project", "") != expected_project
    ):
        raise ValueError("Nightly URL disagrees with Robot upstream identity")
    return match[1]


def section(report, output, context=None):
    validate_nightly(report, report["nightly_url"])
    if context is None:
        context = prepare_report(report, output)
    context = dict(context, package_note=PACKAGE_NOTE)
    text = template_environment().get_template("zephyr.html").render(redact_data(context))
    text = START + "\n" + text + "\n" + END
    if len(text.encode("utf-8")) > MAX_COMMENT_BYTES:
        raise ValueError("Zephyr comment exceeds the 20 MiB export limit")
    return text


def investigation_evidence(output, item):
    name = item["url"]
    if not re.fullmatch(r"investigation-evidence/[a-f0-9]{64}\.txt", name):
        raise ValueError("Invalid local AI evidence path")
    path = (output / name).resolve(strict=True)
    if not path.is_relative_to(output.resolve()) or path.stat().st_size > 2 * 1024**2:
        raise ValueError("Local AI evidence is outside output or exceeds 2 MiB")
    data = path.read_bytes()
    digest = sha256(data).hexdigest()
    if digest != item.get("sha256") or digest != Path(name).stem:
        raise ValueError("Local AI evidence digest mismatch")
    if redact(data.decode("utf-8")).encode("utf-8") != data:
        raise ValueError("Reimport AI evidence to apply current masking")
    return data


def artifact_data(report, output, source, url, limit):
    """Saved rendering reads only already cached artifacts and never downloads."""
    from nightly_analyze import contained_url

    if not contained_url(report["source_url"], url):
        raise ValueError("Evidence URL is outside the selected nightly")
    if source is not None:
        path = source.get(url, limit=limit)
    else:
        root = unquote(urlsplit(report["source_url"]).path)
        cache = (output / "cache").resolve()
        path = (cache / unquote(urlsplit(url).path)[len(root):]).resolve()
        if not path.is_relative_to(cache):
            raise ValueError("Cached evidence is outside the selected cache")
        if not path.is_file():
            raise ValueError("Not cached; saved rendering does not download evidence")
    if path.stat().st_size > limit:
        raise ValueError("Evidence exceeds its file budget")
    return path.read_bytes()


def diagnostic_text(configuration, run, test, observations):
    """Readable selected log lines, with their original source and collection context."""
    lines = [configuration, "HW build: " + run["metadata"].get("job", {}).get("url", "unknown"),
             "Selected diagnostic excerpts; not complete logs or a root-cause assessment.",
             "Shared suite dumps may contain other tests or recovery boots. Source clocks may differ.", ""]

    def observation(item):
        origin = item.get("origin", {})
        lines.extend(["Source: " + origin.get("url", item.get("url", "unknown")),
                      "Collected: " + origin.get("time", "unknown"),
                      "Context: " + " / ".join(origin.get("context", [])),
                      "Scope: " + origin.get("scope", "unknown"),
                      "Command: " + item.get("command", "not recorded")])
        if stage := origin.get("stage", item.get("stage")):
            lines.append("Stage: " + stage)
        if item.get("line") is not None:
            lines.append(f"Source line: {item['line']}")
        if item.get("text"):
            lines.append(str(item["text"]))
        for line in item.get("lines", []):
            lines.append(f"{line.get('line', '?')}: {line.get('text', '')}" if isinstance(line, dict) else str(line))
        lines.append("")

    lines.extend(["Test: " + test["name"], "Robot log: " + test["url"],
                  "Recorded error: " + test["message"], ""])
    for item in observations:
        observation(item)
    # Mask individual fields before joining; complete exports may exceed the field masking limit.
    return ("\n".join(redact(line) for line in lines) + "\n").encode()


def create_package(report, output, source=None, *, context=None):
    """Prepare the summary attachment and individually routed evidence; write the manifest last."""
    (output / "publish.json").unlink(missing_ok=True)
    facts = redact_data(deepcopy(report))
    fragment = section(facts, output, context)
    directory = output / "evidence"
    if directory.is_symlink():
        raise ValueError("Evidence directory must not be a symlink")
    directory.mkdir(exist_ok=True)
    saved, omitted = {}, []
    evidence_size = 0

    def retain(data, name, url, execution, **metadata):
        nonlocal evidence_size
        digest = sha256(data).hexdigest()
        key = sha256((url + "\n" + digest).encode()).hexdigest()
        relative = "evidence/" + key + Path(name).suffix.lower()
        if relative in saved:
            if execution not in saved[relative]["executions"]:
                saved[relative]["executions"].append(execution)
            return
        if metadata["kind"] == "screenshot" and sum(item["kind"] == "screenshot" for item in saved.values()) >= 12:
            raise ValueError("Screenshot count limit (12)")
        size = evidence_size + len(data)
        if size > MAX_EVIDENCE_BYTES:
            raise ValueError("Combined evidence budget exceeded (10 MiB)")
        path = output / relative
        if path.is_symlink() or (path.exists() and path.read_bytes() != data):
            raise ValueError("Prepared evidence conflicts with its checksum or is a symlink")
        if not path.exists():
            path.write_bytes(data)
        evidence_size = size
        saved[relative] = {
            "path": relative, "name": name, "url": url, "sha256": digest, "bytes": len(data),
            "executions": [execution], **metadata,
        }

    for target in facts["targets"]:
        for run in target["runs"]:
            configuration = display_name(run["metadata"])
            job = run["metadata"].get("job", {})
            for phase in run["phases"]:
                for sequence, test in enumerate(phase["tests"], 1):
                    if test["status"] != "FAIL":
                        continue
                    execution = {
                        "target": target["name"], "run_id": run["metadata"].get("id"),
                        "configuration": configuration, "hw_build_url": job.get("url", ""),
                        "xml_url": phase["xml_url"], "test_id": test["id"], "sequence": sequence,
                        "test_name": test.get("full_name", test["name"]), "test_url": test["url"],
                        "case_keys": zephyr_case_keys(test.get("tags", [])),
                        "start_time": test.get("start_time", ""), "end_time": test.get("end_time", ""),
                    }
                    label = configuration + " · " + test["name"]
                    observations = list(test.get("debug_observations", [])) + test.get("shared_debug_observations", [])
                    artifacts = test.get("artifacts", []) + test.get("shared_artifacts", [])
                    for artifact in artifacts:
                        observations.extend(artifact.get("log_observations", []))
                    if observations:
                        try:
                            retain(diagnostic_text(configuration, run, test, observations), "diagnostics.txt",
                                   test["url"], execution, kind="selected diagnostic excerpts")
                        except (OSError, ValueError) as error:
                            omitted.append({"label": label + " diagnostics", "reason": str(error),
                                            "executions": [execution]})
                    for artifact in artifacts:
                        url = artifact["url"]
                        original = Path(unquote(urlsplit(url).path))
                        if original.suffix.lower() not in (".png", ".jpg", ".jpeg", ".txt", ".log"):
                            continue
                        screenshot = original.suffix.lower() in (".png", ".jpg", ".jpeg")
                        try:
                            data = artifact_data(facts, output, source, url,
                                                 2 * 1024**2 if screenshot else MAX_EVIDENCE_BYTES)
                            if artifact.get("sha256") and sha256(data).hexdigest() != artifact["sha256"]:
                                raise ValueError("Original artifact checksum mismatch")
                            if screenshot and not data.startswith((b"\x89PNG\r\n\x1a\n", b"\xff\xd8\xff")):
                                raise ValueError("Not a PNG/JPEG image")
                            if not screenshot:
                                data = "".join(redact(line) for line in data.decode("utf-8").splitlines(True)).encode()
                            retain(data, original.name, url, execution,
                                   kind="screenshot" if screenshot else "log",
                                   relation=artifact.get("relation", ""), source_sha256=artifact.get("sha256"))
                        except (OSError, ValueError, RuntimeError) as error:
                            omitted.append({"url": url, "label": label + " · " + original.name,
                                            "reason": str(error), "executions": [execution]})
                    for item in test.get("ai_assessment", {}).get("evidence", []):
                        name = item.get("url", "")
                        if not name.startswith("investigation-evidence/"):
                            continue
                        try:
                            retain(investigation_evidence(output, item), "investigation.txt", name, execution,
                                   kind="AI investigation evidence")
                        except (OSError, ValueError, RuntimeError) as error:
                            omitted.append({"url": name, "label": label + " investigator excerpt",
                                            "reason": str(error), "executions": [execution]})
    if (output / "report.html").stat().st_size > MAX_REPORT_BYTES:
        raise ValueError("Detailed report exceeds the 20 MiB export limit")
    (output / "zephyr-comment.html").write_text(fragment, encoding="utf-8")
    write_json(
        output / "publish.json",
        {
            "schema_version": 2,
            "nightly_url": report["nightly_url"],
            "summary": {"cycle": CYCLE, "case": CASE, "comment": "zephyr-comment.html",
                        "attachments": ["report.html"]},
            "evidence": list(saved.values()),
            "omitted": omitted,
            "files": {
                name: sha256((output / name).read_bytes()).hexdigest()
                for name in ("report.html", "zephyr-comment.html")
            },
        },
    )
