<!--
SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Ghaf artifact report

Analyze a completed Ghaf nightly from its published artifacts directory URL.
Python collects Robot results and generates local reports. Codex investigates
failures and supplies findings for import. Nothing is published to external services.

## Run with Codex

From Codex in this repository:

```text
$analyze-ghaf-run <nightly artifacts URL>
```

The [repository skill](../../.agents/skills/analyze-ghaf-run/SKILL.md) collects the
selected run, investigates failures and returns links to both reports. It uses
only that run and relevant sources by default. To also compare available saved
runs, add `--use-local-history`; this is a skill option, not a CLI argument.
The skill defaults to 31 days and accepts any positive period, including one day.
Request a period in plain language or add `--history-days 7` alongside
`--use-local-history` for seven days. The helper accepts `--days 7`.
If fewer saved runs are available, it uses those runs and reports actual coverage
and gaps. It does not download additional runs.

## Run the CLI

Run from the repository root with Nix `nix-command` and `flakes` enabled. Nix
provides the dependencies; the first invocation may download them.

```bash
nix run .#nightly-analyze -- --help

NIGHTLY_URL='https://ci-prod.vedenemo.dev/artifacts/ghaf-nightly/<run-directory>/'
NIGHTLY_OUTPUT=/tmp/my-selected-run
nix run .#nightly-analyze -- --url "$NIGHTLY_URL" --output "$NIGHTLY_OUTPUT" --without-ai
```

Replace the URL placeholder. Choose persistent storage outside the checkout when
keeping results. Without `--output`, results go under
`~/Reports/ghaf-nightly/<date>/`, using the published nightly number when available
or the artifact timestamp. Keep the absolute output path printed by the command.
Repeating collection for the same URL reuses its saved directory and cache.

### Local artifacts

To read a local copy of the nightly artifact directory without HTTP requests:

```bash
nix run .#nightly-analyze -- \
  --input /path/to/nightly-artifacts \
  --artifact-url 'https://ci.example/artifacts/ghaf-nightly/EXACT-RUN/' \
  --output /tmp/nightly-report \
  --without-ai
```

The input directory must contain the same layout as the published artifact root,
including the `packages.*` directories. `--artifact-url` supplies the public base
URL used for evidence links; it is not downloaded. Local input requires an explicit
`--output` and cannot be combined with `--url`.

Input and output must be separate directories without nesting. The input is read
only; copied artifacts and parsing caches are stored under output. Symbolic links
are followed when their destinations stay inside the input directory. Links outside
input, broken links and directory cycles are skipped. Skipped test results or
metadata are reported as collection gaps.
Saved operations such as `--render-only` continue to use only `--output`.

### Prepare a nightly report package

Prepare local files for review and a future Zephyr publisher:

```bash
nix run path:.#nightly-analyze -- \
  --input /path/to/nightly-artifacts \
  --artifact-url 'https://ci.example/artifacts/ghaf-nightly/EXACT-RUN/' \
  --output /tmp/nightly-report \
  --nightly-url 'https://ci.example/job/ghaf-nightly/123/' \
  --without-ai --package
```

`--package` requires an exact `--nightly-url`, including its build number and
trailing slash. This identifies the parent Jenkins build, separately
from the artifacts URL. It is checked against manifest and Robot upstream identities
when they are recorded. The caller supplies the identity when those records are absent.
Collection with `--url` and saved `--render-only` also support package generation.
Package generation cannot be combined with `--prepare-investigation`.

Use `--without-ai` for factual reports. Omit it to include applicable saved AI
findings in the reports. Packaging does not call an AI model.

Alongside the usual reports, packaging writes:

| File | Contents |
| --- | --- |
| `zephyr-comment.html` | Marker-delimited summary of failures, suite/HW errors and collected result counts |
| `evidence/` | Separate masked logs, per-test diagnostic excerpts and selected screenshots |
| `publish.json` | Nightly identity, summary exports, checksums, test execution identities and evidence omissions |

The future publisher will use `publish.json` to add the comment and `report.html`
to the summary execution, and attach selected logs and screenshots to their
corresponding test executions.

`publish.json` uses schema version 2:

- `summary` contains the summary case/cycle, comment filename and attachments
  (`report.html` only); `files` holds SHA-256 digests of the report and comment.
- `evidence` lists each prepared file, its size, SHA-256, source URL and original
  checksum when available. Each entry has an `executions` list with target/run,
  HW build URL, phase XML URL, Robot test ID, sequence, name, timestamps and exact
  Zephyr case tags. A shared file can refer to several executions.
- `omitted` records unavailable or excluded files and their affected executions.

Execution entries identify Robot results. The publisher must resolve their exact
Zephyr execution IDs, including configuration and attempt, and reject missing or
ambiguous matches.

To check expected HW jobs, add `--expected-runs /path/to/expected-runs.json`, containing
an array such as `[{"target": "packages.device", "id": "device-run-id"}]` from the
selected nightly's plan. Missing IDs are reported as collection gaps. An empty plan
leaves expected scope unverified. The option is available only during collection.
`--nightly-result ABORTED` (or `FAILURE` / `NOT_BUILT`) marks collection potentially
partial and requires `--nightly-url`. These options retain the normal exit codes:
recorded test failures or missing results do not make generation itself fail.

Open `summary.html` or `report.html` for review.
Each diagnostic excerpt covers one test and retains available source context and
line numbers. Shared suite logs remain labelled as shared. Pre-Robot/HW errors
stay in the general report without invented test executions.

Available test-linked UTF-8 `.txt`/`.log` files and PNG/JPEG screenshots are exported
under content-derived names in `evidence/`. Full Robot XML, video and raw caches
are excluded. Up to twelve screenshots are retained, at most 2 MiB each, with a
10 MiB combined budget for logs, diagnostic excerpts, screenshots and referenced
local AI evidence. Local AI excerpts are checked against their checksum and masking
before export. Missing, changed or oversized optional evidence is listed in `omitted`.
The report and comment each have a 20 MiB export limit; exceeding either fails
preparation and leaves no `publish.json` ready for publication.

Saved rendering (`--render-only`) uses already cached artifacts without network
requests. The manifest lists only the current exports; older unreferenced files
in a reused output directory are not publication inputs and are not deleted
automatically. Keep the output directory and selected files until publication and
retries complete. Source links remain subject to Jenkins retention.

Text exports use the existing redaction rules below. Screenshots are copied without
pixel masking; arbitrary secrets in prose or images are not automatically recognized.
Review the prepared package before sharing it.

### Generated reports

The normal reports and optional Zephyr comment are:

- `report.html`: original errors, setup/body/teardown, suite fixtures, recorded
  execution, evidence, skips, collection limits and applicable AI findings.
- `summary.html`: a short failure summary.
  SKIP/WARN details remain only in `report.html`.
- `zephyr-comment.html` with `--package`: an expanded summary containing
  the collected HW table and nightly metadata. SKIP counts are retained, but
  individual skipped checks and warning messages are listed only in `report.html`.

Device headings include the recorded HW setup, such as `Lenovo X1 (release)`.
The renderer uses each job's effective test-agent host, falling back to the
initial cached Robot configuration; absent, conflicting or unrecognized hosts
produce `(setup unknown)`. Host provenance is shown in the full report.
The nightly name, build variant and artifact server do not determine the setup.

Within a configuration, reports group identical recorded setup/body errors or
identical AI assessments. Across HW jobs, matching test names, original messages
and setup/body errors appear under “Failures across targets”. Generated timestamps
in file paths are normalized for matching; other error details remain significant.
Matching errors identify shared symptoms, not a confirmed common cause.
Both summaries link to affected tests; the Zephyr comment also links to their Zephyr cases.

AI findings can use `primary_error` to group an investigated incident and
`related_test_urls` to include tests blocked by related suite fixtures.
`failure_role` distinguishes primary cases from reviewed secondary failures;
its default is `primary`. The summary retains primary test names and Robot log
links and shows secondary failure counts. The full report retains every test's
original messages and evidence.

With `--without-ai`, reports ignore saved assessments and failure roles. Recorded
errors and Robot execution diagnostics are still grouped. Suite-dependent failures
use recorded Robot fixture relationships. Saved findings remain unchanged.

Repeated Robot execution errors are grouped by level and message, with occurrence
counts and affected configurations. Zephyr listener messages ignore agent paths
and result API identifiers when matching. The full report retains each original
message and its XML link.

The short report contains static text and links. Error excerpts show recorded
setup/body failures when available and fall back to the original message otherwise.
Additional teardown failures get a short linked notice; teardown-only failures keep
their message. Full errors remain in the detailed report and saved analysis.
Tests affected by suite fixtures are named separately: not run because suite setup
failed, or marked FAIL because suite teardown failed.

For shared symptoms across targets, the summary shows a primary test's error
excerpt and links the affected configurations. If only some tests have AI findings,
those findings apply only to the reviewed tests; other tests are marked unreviewed.
Configurations fully covered by grouped failures or diagnostics have no separate
summary section unless they also have other failures, collection gaps or an
incomplete HW outcome.

Results preserve Robot's recorded statuses and retry attempts. The execution
trace is bounded; inspect the linked original logs for complete context. Missing
or unreadable data is listed in the reports and `analysis.json` under
`collection_gaps`. Collection also reads published job results and console files
for failures before Robot starts. Images, video and HTML logs link to published
artifacts; save additional copies when retention is needed.

For HW runs without Robot test results, both reports show published stage errors
in full, with the stage name and HW build link, falling back to the recorded
`reason` for older artifacts. A confirmed preparation failure (for example Flash
or Initialize) is labelled `Tests were not started`; missing XML alone does not
establish that. Incomplete stage diagnostics are shown explicitly.

Exit codes:

- `0`: the operation completed, including reports with failed tests or collection gaps.
- `1`: an input, import or execution error; inspect stderr. Existing reports may be stale.
- `2`: an argument parsing error.

Only one CLI operation may use an output directory at a time. A concurrent
invocation fails immediately; the lock is released when the running process exits.

## Use saved results

Use the same output directory throughout the investigation:

```bash
# Update both reports from saved analysis.json.
nix run .#nightly-analyze -- --output "$NIGHTLY_OUTPUT" --render-only

# Show facts while preserving the accepted findings file.
nix run .#nightly-analyze -- --output "$NIGHTLY_OUTPUT" --render-only --without-ai

# Import a reviewed draft and update both reports.
nix run .#nightly-analyze -- --output "$NIGHTLY_OUTPUT" --render-only \
  --investigation "$NIGHTLY_OUTPUT/ai-investigation.draft.json"
```

For agent instructions and packet preparation, see [AI_ANALYSIS.md](docs/AI_ANALYSIS.md).
The [findings format](docs/investigation-format.md) defines accepted case IDs,
citations and supplementary evidence. Import validates the draft against the
collected run; changed input evidence prevents stale findings from applying.
Standalone suite/job failures remain visible in reports but have no importable test case IDs.

## Keep the output directory

| Path | Contents |
| --- | --- |
| `source.json` | Exact source URL used to identify and reuse the collection. |
| `analysis.json` | Saved facts and applicable AI findings used for rendering. |
| `cache/` | Original downloads and reusable extracted Robot data. |
| `investigation-input.json`, `investigation-cases/` | Packet prepared for the agent. |
| `ai-investigation.json` | Current accepted findings; each import replaces it. |
| `investigation-evidence/` | Hash-checked excerpt copies linked from findings and reports. |

Keep evidence beside the reports when moving them. Save findings separately if
you need earlier assessments. After a successful import and render, obsolete
evidence owned by the previous findings is removed. Untracked or modified files
and symlinks are preserved. Failed rendering keeps previous evidence; cleanup
errors produce a warning. Old copies left after a failed render remain for manual review.

Downloads are size-limited: 1 GiB per XML, 64 MiB per diagnostic log and 8 MiB for
other files, with smaller limits for some metadata. Exceeding a limit produces
a collection gap. Manage local cache retention as needed.

## Sensitive data

Tests and programs producing artifacts are responsible for keeping credentials
out of them. Generated exports provide limited additional masking:

- Exact `JENKINS_API_TOKEN` and `JIRA_TOKEN` values when set, and recognizable GitHub tokens.
- Structured secret fields such as `password`, `client_secret`, `access_token`, `api_key` and `Authorization`.
- Standard URL userinfo and secret query/fragment parameters, including percent-encoded parameter names.

The filter does not interpret shell commands, infer secrets in ordinary text or
recover malformed URL credentials. Raw downloads and `source.json` stay unchanged.
Masking runs on individual fields before serialization and excerpt truncation.
Package export sizes are checked separately. Strings over 2,097,152 characters are
replaced with a marker and a warning identifying the length and field location.
Review output directories before sharing; masking does not guarantee that arbitrary input is safe to publish.

## Development

`html_report.py` renders the Jinja2 templates in `templates/`. CSS is embedded so
each report is standalone. Re-render saved results to preview template changes.

```bash
nix develop --command python -m unittest discover -s tools/nightly-analysis/tests -v
git diff --check
```

Tests use generated Robot fixtures and mocked artifact responses. They do not
validate live Loki access or the availability of published artifacts.
