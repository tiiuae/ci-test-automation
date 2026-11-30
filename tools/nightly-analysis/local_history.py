# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0
"""Prepare a factual, read-only comparison of saved nightlies for the agent."""

import argparse
from datetime import datetime, timedelta
import json
from pathlib import Path
import re
from urllib.parse import urlsplit

from report_output import print_text, redact, write_json


def identity(report):
    url = report["source_url"]
    if not isinstance(url, str):
        raise ValueError("Source URL must be text")
    parsed = urlsplit(url)
    stamp = re.search(r"/(\d{8})_\d+(?=[/-]|$)", parsed.path)
    if not stamp:
        raise ValueError("Source URL has no nightly artifact timestamp")
    day = datetime.strptime(stamp[1], "%Y%m%d").date()
    return url, day, (parsed.netloc, parsed.path[:stamp.start()])


def tests(report):
    for target in report["targets"]:
        for run in target["runs"]:
            for phase in run["phases"]:
                for test in phase["tests"]:
                    if (not isinstance(test, dict) or not isinstance(test.get("name"), str)
                            or test.get("status") not in ("PASS", "FAIL", "SKIP", "NOT RUN")):
                        raise ValueError("Invalid saved test name or status")
                    yield target, run, phase, test


def observations(report, names):
    matches = []
    for target, run, phase, test in tests(report):
        if test["name"] not in names:
            continue
        if not isinstance(target["name"], str) or not isinstance(run["metadata"], dict):
            raise ValueError("Invalid saved target or configuration")
        phase_name = phase.get("name") or Path(urlsplit(phase.get("xml_url", "")).path).parent.name
        matches.append({
            "target": target["name"], "configuration": run["metadata"],
            "phase": phase_name or "unknown", "xml_url": phase.get("xml_url"),
            "revision": target.get("manifest", {}).get("source", {}).get("revision"),
            "test": {key: test.get(key) for key in ("name", "status", "message", "url", "tags")},
        })
    return matches


def compare_history(selected, root, days=31):
    """Include every available run in the requested positive number of days."""
    if days < 1:
        raise ValueError("History period must be a positive number of days")
    source, day, pipeline = identity(selected)
    names = {test["name"] for _, _, _, test in tests(selected) if test["status"] == "FAIL"}
    archives, notes, seen = [], [], set()
    for path in sorted(root.rglob("analysis.json")):
        try:
            report = json.loads(path.read_text())
            url, previous_day, previous_pipeline = identity(report)
            if url == source or previous_day >= day or previous_pipeline != pipeline or url in seen:
                continue
            matches = observations(report, names)
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
            notes.append(f"{path}: {error}")
            continue
        seen.add(url)
        archives.append((previous_day, path, url, matches))
    latest = max((item[0] for item in archives), default=None)
    end = day - timedelta(days=1)
    if latest is not None and latest < day - timedelta(days=days):
        end = latest
        notes.append(f"No saved runs in the preceding {days} days; using the latest available {days}-day window.")
    start = end - timedelta(days=days - 1)
    runs = []
    covered = set()
    for previous_day, path, url, matches in sorted(archives):
        if not start <= previous_day <= end:
            continue
        covered.add(previous_day)
        runs.append({"date": str(previous_day), "source_url": url,
                     "analysis_path": str(path.resolve()), "observations": matches})
    missing = [str(start + timedelta(days=offset)) for offset in range(days)
               if start + timedelta(days=offset) not in covered]
    if missing:
        notes.append(
            "Saved history does not cover every day in the requested window; do not claim full period coverage."
        )
    return {
        "source_url": source, "requested_days": days, "window_start": str(start), "window_end": str(end),
        "available_start": str(min(covered)) if covered else None,
        "available_end": str(max(covered)) if covered else None,
        "missing_dates": missing, "test_names": sorted(names), "runs": runs, "limitations": notes,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True, help="Selected run output directory")
    parser.add_argument("--history-root", type=Path, required=True, help="Saved regression archive root")
    parser.add_argument("--days", type=int, default=31, help="History period in days (default: 31, minimum: 1)")
    args = parser.parse_args()
    if args.days < 1:
        parser.error("--days must be positive")
    if not args.history_root.is_dir():
        parser.error("--history-root must be an existing directory")
    try:
        selected = json.loads((args.output / "analysis.json").read_text())
        comparison = compare_history(selected, args.history_root, days=args.days)
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        parser.error(redact(str(error)))
    destination = args.output / "history-comparison.json"
    write_json(destination, comparison)
    print_text(f"{destination}: {len(comparison['runs'])} runs, "
               f"{comparison['window_start']} through {comparison['window_end']}")


if __name__ == "__main__":
    main()
