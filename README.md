<!--
    Copyright 2022-2026 TII (SSRC) and the Ghaf contributors
    SPDX-License-Identifier: CC-BY-SA-4.0
-->

# ci-test-automation

Robot framework suites, libraries and requirements for running tests to ghaf-project nixOS with real HW.

## Nix Flake usage

### Basic test running

To enter a shell which has the `ghaf-robot` wrapper for running the Robot
Framework, run `nix shell`.

Alternatively, you can build the package with `nix build` and the wrapper will
appear at `result/bin/ghaf-robot`.

### Devshell

To enter a devshell, where you can run `robot` (instead of the wrapper) and all
the Python dependencies are available, run `nix develop`.

The shell includes Robotidy for formatting Robot Framework files. Preview changes with:

```sh
robotidy --diff Robot-Framework
```

To apply the formatting, enable overwrite explicitly:

```sh
robotidy --overwrite Robot-Framework
```

## Network power measurements

`Robot-Framework/test-suites/performance-tests/network_power.robot` invokes
`.claude/skills/ghaf-mirror-bench/scripts/run-mirror-bench.sh` directly from a Ghaf checkout
on the Robot agent. Suite setup shallow-clones `https://github.com/enesoztrk/ghaf.git`, branch `feat/ids-vm`,
into a temporary directory shared by the suite's cases. Suite teardown removes that directory, including after failures.
The agent needs Git and network access to GitHub. `GHAF_REPO_URL` and `GHAF_REPO_BRANCH` override the clone source.
To use an existing checkout, add `--variable GHAF_REPO_PATH:/path/to/ghaf` to your normal Robot invocation;
Robot will neither change its branch nor remove it.
The target image must contain `ids-mirror-bench` with `--phase-mode`, `--classifier`, and the selected loads.
The wrapper's normal host-CPU measurement also requires `ids-bench-server` on the target's host.
Use a debug image with IDS and passive external monitoring enabled.

The physical-power cases use the configured measurement agent. Their BAT0 equivalents require a discharging battery.
Each case keeps its comparison phases together: 50 Mbps uses OFF/ON/OFF as a noise check;
100 Mbps, 500 Mbps, 1 Gbps, and simultaneous HTTP/HTTPS use OFF/ON. HTTP and HTTPS each request
200 new connections/s by default (`NETWORK_POWER_FLOW_RATE`). All phases run for 120 seconds.
The regular cases pass `--classifier matchall`. An additional 500 Mbps case uses `--classifier deployed`
for comparison with the image's selective-mirroring configuration.

Robot prepares the dedicated server using `TEST_SERVER_IP`, `LOGIN_SERVER`, and `PASSWORD_SERVER`,
then passes `--iperf-server` to Ghaf's wrapper. It records interface RX/TX byte counters once per second
on the server, including idle periods, and plots their rates beneath power. RX shows the main iperf upload;
TX shows HTTP/HTTPS responses. These are whole-interface counters, including unrelated traffic and protocol overhead,
not successful-request or handshake rates. `LOCAL_IPERF_SERVER` retains support for serving from the Robot agent.

`TEST_NATIVE_ETH_INTERFACE` defaults to `True`. Before starting the server monitor, Robot installs a temporary IPv4
host route in net-vm to the test server through physical, non-USB Ethernet. That interface must already have an address
and a usable route/gateway to the server. Teardown restores any previous host routes, including after a failed test.
Only the server destination is rerouted; SSH management stays on its existing route. The test server must have a different
IP from the SSH client. The server monitor follows the route back to the selected native source address.
Use `--variable TEST_NATIVE_ETH_INTERFACE:False` to keep the target's existing routing instead.

Each phase mean, including idle phases, logs the signed change in mW and percent from the preceding phase in that case.
The first mean has no comparison; percentages are reported as unavailable if the preceding mean is zero.
Each phase also logs time-weighted mean server RX, TX, and combined RX+TX throughput over the same power window.
Power/traffic is `(phase mean power - first idle mean power) / mean RX+TX throughput`, in mW/Mbps.
The first idle mean remains the baseline throughout the case. Idle ratios and their changes are logged as `N/A`;
idle power and traffic means remain available. Load phases log the ratio's signed change and percentage change from the
preceding phase. Zero traffic gives an unavailable ratio; comparisons do not skip phases
with unavailable ratios. Percentage changes are unavailable when the preceding ratio is zero.

Phase labels are approximate: Robot timestamps streamed `Mirror ON/OFF` messages and accounts for the benchmark's
one-second wait. Phase ends use its netem-statistics/result messages. Setup and reporting can add timing uncertainty;
server traffic provides an independent view of when load starts and stops. All machines must use synchronized lab clocks.
Per-case artifacts under `mirror-bench` contain raw server counters, timestamped output, and Ghaf's benchmark summaries.
Power and traffic plots and derived rates are saved with the normal measurement results.

## Nightly HW regression analysis

See the [local analyzer instructions](tools/nightly-analysis/README.md).
The analyzer currently generates local reports; CI publication is being prepared.

## drcontrol.py

For more information, see [drcontrol-README.md](./drcontrol/drcontrol-README.md).

## kmtronic_4ch_control.py and kmtronic_4ch_status.py

For more information, see [README.md](./KMTronic/README.md).

## Git commit hook

When contributing to this repo you should take the git commit hook into use.

The hooks check the commit message for common mistakes against [current Ghaf commit message guidelines](https://github.com/tiiuae/ghaf/blob/main/CONTRIBUTING.md#commit-message-guidelines) and refuse commits when staged Robot Framework files need Robotidy formatting.

### Installing git hooks

Entering ``nix develop`` installs commit message and the Robotidy pre-commit hooks automatically. You can also install the commit message hook separately with ``./githooks/install-git-hooks.sh``.

If you have branches before the git hooks were committed to the repo, you'll have to either rebase them on top of main branch or cherry pick the git hooks commit into your branch.

Also note that any existing commit messages in any branch won't be checked, only new commit messages will be checked.

If you encounter any issues with the hooks, please report them. You can remove either hook by deleting its symlink from ``.git/hooks``.

## Licensing

This repository uses following licenses:

| License Full Name | SPDX Short Identifier | Description
| --- | --- | ---
| Apache License 2.0 | [Apache-2.0](https://spdx.org/licenses/Apache-2.0.html) | Source code
| GNU General Public License | [GPLv3](https://www.gnu.org/licenses/gpl-3.0.en.html) | Source code: drcontrol
| Creative Commons Attribution Share Alike 4.0 International | [CC-BY-SA-4.0](https://spdx.org/licenses/CC-BY-SA-4.0.html) | Documentation

See [LICENSE.Apache-2.0](./LICENSES/LICENSE.Apache-2.0), [LICENSE.GPLv3](./LICENSES/LICENSE.GPLv3), and [LICENSE.CC-BY-SA-4.0](./LICENSES/LICENSE.CC-BY-SA-4.0) for the full license text.
