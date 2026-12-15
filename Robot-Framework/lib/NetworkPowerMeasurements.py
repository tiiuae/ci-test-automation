# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

import codecs
import csv
from datetime import datetime, timezone
import ipaddress
import json
import math
import os
from pathlib import Path
import re
import selectors
import shlex
import signal
import subprocess
import time

import matplotlib.dates as mdates
import matplotlib.pyplot as plt
from robot.api import logger
from robot.libraries.BuiltIn import BuiltIn


class NetworkPowerMeasurements:
    ROBOT_LIBRARY_SCOPE = "TEST"

    def __init__(self):
        self.phases = []
        self.loads = ["iperf"]
        self.description = ""
        self.process = None
        self.remote_groups = []
        self.ssh = None
        self.connection = None
        self.native_route = None
        self.previous_mean = None
        self.previous_ratio = None
        self.idle_mean = None

    @staticmethod
    def _timestamp(value):
        return datetime.fromtimestamp(float(value), timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f")[:-3]

    @staticmethod
    def _epoch(value):
        return datetime.fromisoformat(str(value)).replace(tzinfo=timezone.utc).timestamp()

    def configure_network_power_profile(self, profile, flow_rate=200):
        loads = str(profile).split(",")
        ports = {"iperf": 5201, "short-flows": 8000, "short-tls-flows": 8443}
        if not loads or len(set(loads)) != len(loads) or any(load not in ports for load in loads):
            raise ValueError(f"Unsupported network power profile: {profile}")
        rate = int(flow_rate)
        if rate <= 0 or str(rate) != str(flow_rate):
            raise ValueError("NETWORK_POWER_FLOW_RATE must be a positive integer")
        self.loads = loads
        return [ports[load] for load in loads]

    def _route_command(self, command, sudo=False):
        ssh = BuiltIn().get_library_instance("SSHLibrary")
        password = BuiltIn().get_variable_value("${PASSWORD}") if sudo else None
        execution = f"bash -o pipefail -c {shlex.quote(command)}" if sudo else command
        out, err, rc = ssh.execute_command(execution, sudo=sudo, sudo_password=password,
                                           return_stderr=True, return_rc=True, timeout=15)
        if rc:
            raise RuntimeError(f"Network power route command failed: {command}: {err}")
        return out.strip()

    def configure_network_power_native_route(self, server, interface):
        if self.native_route is not None:
            raise RuntimeError("Network power route is already configured")
        address = ipaddress.ip_address(server)
        if address.version != 4:
            raise ValueError("Native Ethernet selection requires an IPv4 test-server address")
        server = str(address)
        peer = self._route_command("printf '%s' \"$SSH_CONNECTION\"").split()
        if not peer or ipaddress.ip_address(peer[0]) == address:
            raise ValueError("Cannot reroute the SSH client; use a separate test server or set "
                             "TEST_NATIVE_ETH_INTERFACE to False")
        device = shlex.quote(interface)
        route = json.loads(self._route_command(f"ip -j -4 route get {server} oif {device}"))[0]
        source = route.get("prefsrc") or route.get("src")
        if (route.get("dev") != interface or not source or "linkdown" in route.get("flags", [])
                or route.get("type", "unicast") != "unicast"):
            raise ValueError("Native Ethernet has no usable IPv4 route to the test server")
        source = str(ipaddress.IPv4Address(source))
        destination = f"{server}/32"
        backup = self._route_command(f"ip -4 route save table main exact {destination} | base64 -w0", sudo=True)
        if not backup:
            raise RuntimeError("Cannot save the original test-server route")
        ssh = BuiltIn().get_library_instance("SSHLibrary")
        self.native_route = {"destination": destination, "backup": backup,
                             "connection": ssh.get_connection().index}
        gateway = f"via {ipaddress.IPv4Address(route['gateway'])} " if route.get("gateway") else ""
        onlink = " onlink" if "onlink" in route.get("flags", []) else ""
        self._route_command(f"ip -4 route replace {destination} {gateway}dev {device} "
                            f"src {source} metric 0 table main{onlink}", sudo=True)
        actual = json.loads(self._route_command(f"ip -j -4 route get {server}"))[0]
        if actual.get("dev") != interface or (actual.get("prefsrc") or actual.get("src")) != source:
            raise ValueError("The test-server route does not use native Ethernet; check policy routing")
        logger.info(f"Temporarily routing {destination} through {interface}, source {source}", also_console=True)

    def restore_network_power_route(self):
        if self.native_route is None:
            return
        state = self.native_route
        BuiltIn().get_library_instance("SSHLibrary").switch_connection(state["connection"])
        self._route_command(f"ip -4 route flush table main exact {state['destination']}", sudo=True)
        # Native dumps retain all route attributes; iproute2 restore needs seekable input on newer versions.
        backup = shlex.quote(state["backup"])
        command = ("snapshot=$(mktemp /tmp/robot-network-power-route.XXXXXX) || exit 1; "
                   "trap 'rm -f \"$snapshot\"' EXIT; "
                   f"printf '%s' {backup} | base64 -d > \"$snapshot\" && ip -4 route restore < \"$snapshot\"")
        self._route_command(command, sudo=True)
        self.native_route = None
        logger.info(f"Restored the original route to {state['destination']}", also_console=True)

    def log_network_power_phase_mean(self, source, label, mean, traffic_file=None, start=None, end=None):
        mean = float(mean)
        if not math.isfinite(mean):
            raise ValueError(f"Invalid mean power for {label}")
        if self.idle_mean is None and label == "Idle before":
            self.idle_mean = mean
        message = f"{source} {label} average power: {mean:.2f} mW"
        if self.previous_mean is not None:
            change = mean - self.previous_mean
            relative = (f"{100 * change / self.previous_mean:+.2f}%" if self.previous_mean
                        else "N/A; previous mean is zero")
            message += f"; change from previous phase: {change:+.2f} mW ({relative})"
        messages = [message]
        ratio = None
        if traffic_file is not None:
            if self.idle_mean is None:
                raise ValueError("Log the first Idle before phase before calculating power/traffic ratios")
            rx, tx = self._mean_server_traffic(traffic_file, start, end)
            traffic = rx + tx
            messages.append(f"{source} {label} mean server traffic: RX {rx:.4f} Mbps; TX {tx:.4f} Mbps; "
                            f"RX+TX {traffic:.4f} Mbps")
            idle = label in ("Idle before", "Idle after")
            ratio = (mean - self.idle_mean) / traffic if traffic and not idle else None
            if idle:
                value = "N/A (idle phase)"
            else:
                value = f"{ratio:.4f} mW/Mbps" if ratio is not None else "N/A (zero server traffic)"
            message = (f"{source} {label} power/traffic ((mean power - first idle {self.idle_mean:.2f} mW) "
                       f"/ mean RX+TX): {value}")
            if idle:
                message += "; change from previous phase: N/A; percent: N/A"
            elif self.previous_mean is not None:
                if ratio is None or self.previous_ratio is None:
                    message += "; change from previous phase: N/A (current or previous ratio unavailable); percent: N/A"
                else:
                    change = ratio - self.previous_ratio
                    relative = (f"{100 * change / self.previous_ratio:+.2f}%" if self.previous_ratio
                                else "N/A; previous ratio is zero")
                    message += f"; change from previous phase: {change:+.4f} mW/Mbps ({relative})"
            messages.append(message)
        for message in messages:
            logger.info(message, also_console=True)
        self.previous_mean = mean
        self.previous_ratio = ratio

    @staticmethod
    def log_network_power_clock_offset(remote, before, after, tolerance=2):
        try:
            remote, before, after, tolerance = map(float, (remote, before, after, tolerance))
        except (TypeError, ValueError):
            logger.warn("Invalid power recorder clock sample; relying on lab NTP synchronization")
            return
        if not all(map(math.isfinite, (remote, before, after, tolerance))) or after < before:
            logger.warn("Invalid power recorder clock sample; relying on lab NTP synchronization")
            return
        logger.info(f"Power recorder clock offset from Robot runner: {remote - (before + after) / 2:+.3f} s "
                    f"(SSH round trip {after - before:.3f} s)")
        if not before - tolerance <= remote <= after + tolerance:
            logger.warn("Power recorder clock differs from Robot runner by more than "
                        f"{tolerance:g} s beyond the SSH command interval; check lab NTP synchronization")

    def run_network_power_benchmark(self, script, host, interface, server, profile, window, flow_rate,
                                    bandwidth, classifier, phase, directory, timeout):
        if phase not in ("on", "off") or classifier not in ("deployed", "matchall"):
            raise ValueError("Invalid benchmark phase or classifier")
        self.description = profile + (f", {bandwidth}" if bandwidth else "") + f", classifier={classifier}"
        directory = Path(directory).resolve()
        directory.mkdir(parents=True, exist_ok=True)
        password = BuiltIn().get_variable_value("${PASSWORD}")
        if not password:
            raise ValueError("PASSWORD must be configured for the Ghaf benchmark")
        password = str(password)
        args = ["bash", str(Path(script).resolve()), "--ip", host, "--iface", interface,
                "--iperf-server", server, "--load", profile, "--window", str(window), "--iterations", "1",
                "--flow-rate", str(flow_rate), "--classifier", classifier, "--phase-mode", f"{phase}-only",
                "--out", str(directory), "--password", password]
        if bandwidth:
            args += ["--bandwidth", bandwidth]
        # Do not log argv: the upstream wrapper accepts the sudo password as an argument.
        self.process = subprocess.Popen(args, cwd=Path(script).resolve().parents[4], stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT, start_new_session=True)
        observed = {}
        pending = ""
        decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
        deadline = time.monotonic() + float(timeout)
        try:
            with selectors.DefaultSelector() as selector, (directory / "received-output.csv").open("w") as handle:
                writer = csv.writer(handle)
                writer.writerow(["received_utc", "message"])
                selector.register(self.process.stdout, selectors.EVENT_READ)
                while selector.get_map():
                    if time.monotonic() >= deadline:
                        raise TimeoutError("Ghaf mirror benchmark timed out; inspect its output artifacts")
                    for key, _ in selector.select(timeout=0.25):
                        chunk = os.read(key.fd, 65536)
                        pending += decoder.decode(chunk, final=not chunk)
                        lines = pending.split("\n")
                        pending = lines.pop()
                        if not chunk:
                            selector.unregister(key.fileobj)
                            if pending:
                                lines.append(pending)
                                pending = ""
                        for line in lines:
                            received = time.time()
                            line = line.replace(password, "***") if password else line
                            writer.writerow([self._timestamp(received), line])
                            handle.flush()
                            self._benchmark_message(line, received, phase, observed)
                try:
                    rc = self.process.wait(timeout=max(0.1, deadline - time.monotonic()))
                except subprocess.TimeoutExpired:
                    raise TimeoutError("Ghaf mirror benchmark timed out during shutdown") from None
            if rc:
                raise AssertionError(f"Ghaf mirror benchmark exited {rc}; inspect {directory}/output.txt")
            if "announcement" not in observed or "end" not in observed:
                raise ValueError("Missing benchmark phase/result announcements; cannot label the power plot")
            for load in profile.split(","):
                rate = observed.get("rates", {}).get(load, 0)
                if not math.isfinite(rate) or rate <= 0:
                    raise ValueError(f"No successful {load} rate in benchmark summary; "
                                     f"inspect {directory}/output.txt")
                logger.info(f"Mirroring {phase.upper()}: benchmark reports {load} rate {rate:g}", also_console=True)
                if load != "iperf" and rate < float(flow_rate) * 0.9:
                    logger.warn(f"{load} achieved {rate:g} flows/s instead of requested {flow_rate}/s")
            # The benchmark changes mirroring and sleeps one second after its phase announcement.
            start, end = observed["announcement"] + 1, observed["end"]
            if end - start < float(window) - 2:
                raise ValueError("Benchmark announcements describe a shorter load than requested")
            if abs(end - start - float(window)) > 5:
                logger.warn("Benchmark phase includes transition/report overhead; plot labels are approximate")
            number = 1 + sum(item["state"] == phase for item in self.phases)
            label = f"Mirroring {phase.upper()} ({number})"
            self.phases.append({"state": phase, "label": label, "start": start, "end": end})
            logger.info(f"{label}: approximate load window {self._timestamp(start)} to "
                        f"{self._timestamp(end)} UTC", also_console=True)
        finally:
            self.stop_network_power_benchmark()

    def _benchmark_message(self, line, received, expected, observed):
        for load, label in (("iperf", "iperf3 BW (Mbps):"), ("short-flows", "Short HTTP flows (/s):"),
                            ("short-tls-flows", "Short TLS flows (/s):")):
            if label in line:
                match = re.match(r"\s*([0-9.]+)", line.split(label, 1)[1])
                if match:
                    observed.setdefault("rates", {})[load] = float(match[1])
        match = re.search(r"Pair\s+\d+/\d+\s+.*Mirror (ON|OFF)\.\.\.", line)
        if match:
            if match[1].lower() != expected or "announcement" in observed:
                raise ValueError("Unexpected benchmark phase; expected one single-phase run")
            observed["announcement"] = received
            logger.info(line.strip(), also_console=True)
            self._remember_remote_benchmark()
        if ("announcement" in observed and "end" not in observed
                and ("[netem stats]" in line or "Results (mean" in line)):
            observed["end"] = received

    def _remember_remote_benchmark(self):
        self.ssh = BuiltIn().get_library_instance("SSHLibrary")
        self.connection = self.ssh.get_connection().index
        password = BuiltIn().get_variable_value("${PASSWORD}")
        processes = self.ssh.execute_command("ps -eo pid=,pgid=,args= | grep '[/]ids-mirror-bench ' || true",
                                             sudo=True, sudo_password=password)
        self.remote_groups = [(int(parts[0]), int(parts[1])) for line in processes.splitlines()
                              if len(parts := line.split(None, 2)) == 3 and int(parts[1]) > 1]
        if not self.remote_groups:
            raise RuntimeError("Cannot identify the remote benchmark process for cancellation cleanup")

    def stop_network_power_benchmark(self):
        try:
            if self.process is not None and self.process.poll() is None:
                try:
                    os.killpg(self.process.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
                try:
                    self.process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    try:
                        os.killpg(self.process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    try:
                        self.process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        raise TimeoutError("Could not stop the Ghaf benchmark wrapper") from None
        finally:
            if self.process is not None:
                self.process.stdout.close()
                self.process = None
            if self.remote_groups:
                self.ssh.switch_connection(self.connection)
                password = BuiltIn().get_variable_value("${PASSWORD}")
                for pid, group in self.remote_groups:
                    command = (f"if test -r /proc/{pid}/cmdline && "
                               f"tr '\\0' ' ' < /proc/{pid}/cmdline | grep -q '[/]ids-mirror-bench '; "
                               f"then kill -TERM -- -{group}; fi")
                    self.ssh.execute_command(command, sudo=True, sudo_password=password)
                self.remote_groups = []

    def get_network_power_phases(self):
        return [{**phase, "start": self._timestamp(phase["start"]), "end": self._timestamp(phase["end"])}
                for phase in self.phases]

    def validate_network_power_timeline(self, idle_start, idle_end, idle_after_start, idle_after_end):
        if {phase["state"] for phase in self.phases} != {"on", "off"}:
            raise ValueError("Missing mirroring ON/OFF measurements")
        idle_start, idle_end, idle_after_start, idle_after_end = map(
            self._epoch, (idle_start, idle_end, idle_after_start, idle_after_end))
        windows = [(idle_start, idle_end), *((p["start"], p["end"]) for p in self.phases),
                   (idle_after_start, idle_after_end)]
        if any(end <= start for start, end in windows):
            raise ValueError("Empty measurement window")
        if any(right[0] < left[1] for left, right in zip(windows, windows[1:])):
            raise ValueError("Network power phases overlap or are out of order")
        events = {self._timestamp(idle_start): "Idle"}
        for phase in self.phases:
            events[self._timestamp(phase["start"])] = phase["label"]
            events[self._timestamp(phase["end"])] = "Iperf stopped" if self.loads == ["iperf"] else "Load stopped"
        events[self._timestamp(idle_after_start)] = "Idle after"
        events[self._timestamp(idle_after_end)] = "End"
        return events

    @staticmethod
    def _read_server_traffic(filename):
        with open(filename, newline="") as handle:
            rows = [{key: float(value) for key, value in row.items()} for row in csv.DictReader(handle)]
        if len(rows) < 2 or any(not math.isfinite(value) for row in rows for value in row.values()):
            raise ValueError("Missing or invalid server traffic samples")
        rates = []
        for left, right in zip(rows, rows[1:]):
            elapsed = right["monotonic"] - left["monotonic"]
            if right["time"] <= left["time"] or elapsed <= 0:
                raise ValueError("Server traffic timestamps are not increasing")
            delta = [right[name] - left[name] for name in ("rx_bytes", "tx_bytes")]
            if min(delta) < 0:
                raise ValueError("Server network counters reset during measurement")
            rates.append((left["time"], right["time"], *(value * 8 / elapsed / 1e6 for value in delta)))
        return rates

    def _mean_server_traffic(self, filename, start, end):
        start, end = self._epoch(start), self._epoch(end)
        rates = self._read_server_traffic(filename)
        if not rates[0][0] <= start < end <= rates[-1][1]:
            raise ValueError("Server traffic samples do not cover the complete power measurement phase")
        totals = [0.0, 0.0]
        for left, right, rx, tx in rates:
            overlap = max(0, min(end, right) - max(start, left))
            totals[0] += overlap * rx
            totals[1] += overlap * tx
        return tuple(total / (end - start) for total in totals)

    def plot_network_power_measurements(self, csv_file, plot_file, events, power_file, divider, traffic_file):
        bounds = [self._epoch(timestamp) for timestamp in events]
        with open(power_file, newline="") as handle:
            power = [(self._epoch(row["time"]), float(row["power"]) / float(divider))
                     for row in csv.DictReader(handle)]
        power = [(t, p) for t, p in power if bounds[0] <= t <= bounds[-1]]
        if not power or any(not math.isfinite(value) for _, value in power):
            raise ValueError("Missing or invalid power samples for the benchmark timeline")
        if any(right[0] <= left[0] for left, right in zip(power, power[1:])):
            raise ValueError("Power sample timestamps are not strictly increasing")
        rates = self._read_server_traffic(traffic_file)
        for phase in self.phases:
            if sum(phase["start"] < t < phase["end"] for t, _ in power) < 2:
                raise ValueError(f"Insufficient power samples for {phase['label']}")
            samples = [row for row in rates if phase["start"] <= row[0] and row[1] <= phase["end"]]
            if len(samples) < 2 or not any(rx > 0 or tx > 0 for _, _, rx, tx in samples):
                raise ValueError(f"Missing server traffic during {phase['label']}; check server clocks and interface")
        rates = [row for row in rates if bounds[0] <= row[1] <= bounds[-1]]
        Path(csv_file).parent.mkdir(parents=True, exist_ok=True)
        with open(csv_file, "w", newline="") as handle:
            writer = csv.writer(handle)
            writer.writerow(["start_utc", "end_utc", "mirroring", "server_rx_mbps", "server_tx_mbps"])
            for start, end, rx, tx in rates:
                state = next((p["label"] for p in self.phases if p["start"] <= (start + end) / 2 <= p["end"]), "")
                writer.writerow([self._timestamp(start), self._timestamp(end), state, rx, tx])
        Path(plot_file).parent.mkdir(parents=True, exist_ok=True)
        fig, (power_ax, traffic_ax) = plt.subplots(2, 1, figsize=(16, 10), sharex=True)
        def utc(value):
            return datetime.fromtimestamp(value, timezone.utc)

        try:
            power_ax.plot([utc(t) for t, _ in power], [p for _, p in power], color="tab:blue")
            power_ax.set(ylabel="Power (mW)")
            power_ax.set_title(f"Network power: {self.description or ','.join(self.loads)}\n"
                               "Approximate phase boundaries from benchmark output; clocks rely on NTP", pad=65)
            for index, direction in ((2, "RX"), (3, "TX")):
                traffic_ax.stairs([row[index] for row in rates],
                                 [utc(rates[0][0]), *(utc(row[1]) for row in rates)], label=f"Server {direction}")
            traffic_ax.set(ylabel="Server traffic (Mbps)", xlabel="Time (UTC)", ylim=(0, None),
                           title="Entire server interface, including unrelated traffic; 1-second sampling")
            traffic_ax.legend()
            final_load_end = self._timestamp(self.phases[-1]["end"])
            for timestamp, label in events.items():
                if label in ("Idle after", "End"):
                    continue
                if label.endswith("stopped") and timestamp != final_load_end:
                    continue
                moment = utc(self._epoch(timestamp))
                for ax in (power_ax, traffic_ax):
                    ax.axvline(moment, color="gray", linestyle="--", alpha=0.5)
                power_ax.text(moment, 1.01, label, rotation=45, transform=power_ax.get_xaxis_transform(), fontsize=8)
            for phase in self.phases:
                for ax in (power_ax, traffic_ax):
                    ax.axvspan(utc(phase["start"]), utc(phase["end"]), alpha=0.06,
                               color="tab:blue" if phase["state"] == "on" else "tab:green")
            for ax in (power_ax, traffic_ax):
                ax.grid(True)
            traffic_ax.xaxis.set_major_locator(mdates.MinuteLocator(interval=1, tz=timezone.utc))
            traffic_ax.xaxis.set_major_formatter(mdates.DateFormatter("%H:%M:%S", tz=timezone.utc))
            fig.autofmt_xdate()
            fig.tight_layout()
            fig.savefig(plot_file)
        finally:
            plt.close(fig)
