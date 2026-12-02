# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

import csv
from datetime import datetime, timezone
import json
import math
from pathlib import Path

import matplotlib.dates as mdates
import matplotlib.pyplot as plt
from robot.api import logger


class NetworkPowerMeasurements:
    ROBOT_LIBRARY_SCOPE = "TEST"

    def __init__(self):
        self.phases = {}
        self.loads = ["iperf"]
        self.flow_rate = 100

    @staticmethod
    def _timestamp(value):
        return datetime.fromtimestamp(float(value), timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f")[:-3]

    @staticmethod
    def _epoch(value):
        return datetime.fromisoformat(str(value)).replace(tzinfo=timezone.utc).timestamp()

    def configure_network_power_profile(self, profile, flow_rate=100):
        loads = str(profile).split(",")
        ports = {"iperf": 5201, "short-flows": 8000, "short-tls-flows": 8443}
        if not loads or len(set(loads)) != len(loads) or any(load not in ports for load in loads):
            raise ValueError(f"Unsupported network power profile: {profile}")
        rate = int(flow_rate)
        if rate <= 0 or str(rate) != str(flow_rate):
            raise ValueError("NETWORK_POWER_FLOW_RATE must be a positive integer")
        self.loads, self.flow_rate = loads, rate
        return [ports[load] for load in loads]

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

    def record_network_power_iperf(self, filename, phase, before, after, window):
        intervals, duration, epoch, sent, received = self._read_iperf(filename, window)
        start, end = self._record_phase(phase, before, after, duration, epoch, intervals)
        logger.info(f"Iperf mirroring {phase}: sender {sent:.2f} Mbps; receiver {received:.2f} Mbps")
        return start, end, sent, received

    @staticmethod
    def _read_iperf(filename, window):
        data = json.loads(Path(filename).read_text())
        if "error" in data:
            raise ValueError(f"iperf3 failed: {data['error']}")
        epoch = float(data["start"]["timestamp"]["timesecs"])
        intervals = [item["sum"] for item in data["intervals"]]
        if not intervals or any(item.get("omitted", False) for item in intervals):
            raise ValueError("Missing iperf3 intervals or unexpected omitted intervals")
        previous = 0.0
        for item in intervals:
            start, end, rate = (float(item[key]) for key in ("start", "end", "bits_per_second"))
            if not all(map(math.isfinite, (start, end, rate))):
                raise ValueError("Non-finite iperf3 interval")
            if abs(start - previous) > 1 or end <= start or rate < 0:
                raise ValueError("Invalid or discontinuous iperf3 intervals")
            previous = end
        if abs(previous - float(window)) > 1:
            logger.warn(f"Iperf: requested {float(window):.0f} s, "
                        f"recorded {previous:.0f} s; using the recorded duration for power labels")
        sent = float(data["end"]["sum_sent"]["bits_per_second"]) / 1e6
        received = float(data["end"]["sum_received"]["bits_per_second"]) / 1e6
        if not all(math.isfinite(rate) and rate > 0 for rate in (sent, received)):
            raise ValueError("iperf3 did not transfer data successfully")
        return intervals, previous, epoch, sent, received

    def _record_phase(self, phase, before, after, duration, epoch, intervals):
        if phase not in ("on", "off") or phase in self.phases:
            raise ValueError("Expected exactly one mirroring ON and one OFF measurement")
        before, after = float(before), float(after)
        if not all(map(math.isfinite, (epoch, before, after, duration))) or duration <= 0:
            raise ValueError("Invalid network load timing")
        if after <= before or duration > after - before + 1:
            raise ValueError("Invalid network command timing or transfer duration")
        overhead = max(0, after - before - duration)
        if overhead > 2:
            logger.warn(f"Network load mirroring {phase}: command overhead is {overhead:.0f} s; "
                        "excluding uncertain startup/shutdown from the power window")
        # The transfer must fit inside the observed command. Exclude uncertain edges
        # rather than treating iperf3's whole-second connection timestamp as transfer start.
        start = max(before, after - duration)
        end = min(after, before + duration)
        if start >= end:
            raise ValueError("Network load window is too short for timestamp validation")
        self.phases[phase] = {"start": start, "end": end, "intervals": intervals, "epoch": after - duration,
                              "command_start": before, "command_end": after, "uncertainty": overhead}
        self.phases[phase]["rates"] = {"iperf": [
            (after - duration + float(item["start"]), after - duration + float(item["end"]),
             float(item["bits_per_second"]) / 1e6) for item in intervals]} if intervals else {}
        return self._timestamp(start), self._timestamp(end)

    def record_network_power_load(self, directory, phase, before, after, window):
        directory = Path(directory)
        remote_start = float((directory / "start.time").read_text())
        remote_end = float((directory / "end.time").read_text())
        duration = remote_end - remote_start
        if not all(map(math.isfinite, (remote_start, remote_end))) or duration <= 0:
            raise ValueError("Invalid network load timestamps")
        if abs(duration - float(window)) > 2:
            logger.warn(f"Network load lasted {duration:.1f} s instead of {window} s; adjusting power labels")
        intervals = []
        if "iperf" in self.loads:
            intervals, iperf_duration, _, sent, received = self._read_iperf(directory / "iperf.json", window)
            duration = min(duration, iperf_duration)
            logger.info(f"Iperf mirroring {phase}: sender {sent:.2f} Mbps; receiver {received:.2f} Mbps",
                        also_console=True)
        start, end = self._record_phase(phase, before, after, duration, remote_start, intervals)
        offset = float(after) - remote_end
        for load, kind in (("short-flows", "http"), ("short-tls-flows", "tls")):
            if load not in self.loads:
                continue
            buckets = {}
            for worker in range((self.flow_rate + 24) // 25):
                with (directory / f"{kind}-{worker}.csv").open(newline="") as handle:
                    for row in csv.DictReader(handle):
                        time = int(row["time"])
                        counts = [int(row[name]) for name in ("completed", "failed", "bytes")]
                        if any(count < 0 for count in counts) or not remote_start - 1 <= time <= remote_end:
                            raise ValueError(f"Invalid {kind} flow samples")
                        bucket = buckets.setdefault(time, [0, 0, 0])
                        for index, count in enumerate(counts):
                            bucket[index] += count
            completed = sum(counts[0] for counts in buckets.values())
            failed = sum(counts[1] for counts in buckets.values())
            if completed == 0:
                raise ValueError(f"No successful {kind.upper()} flows during mirroring {phase}")
            achieved = completed / (remote_end - remote_start)
            logger.info(f"{kind.upper()} mirroring {phase}: {achieved:.2f} completed flows/s "
                        f"(requested {self.flow_rate}/s); {failed} failed transfers", also_console=True)
            if achieved < self.flow_rate * 0.9 or failed:
                logger.warn(f"{kind.upper()} load below requested rate or transfers failed; inspect load artifacts")
            rates = []
            for second in range(math.floor(remote_start), math.ceil(remote_end)):
                left, right = max(remote_start, second), min(remote_end, second + 1)
                count = buckets.get(second, [0, 0, 0])[0]
                rates.append((left + offset, right + offset, count / (right - left)))
            self.phases[phase]["rates"][kind] = rates
        return start, end

    def validate_network_power_timeline(self, idle_start, idle_end, idle_after_start, idle_after_end):
        if set(self.phases) != {"on", "off"}:
            raise ValueError("Missing validated mirroring ON/OFF measurements")
        on, off = self.phases["on"], self.phases["off"]
        originals = [idle_start, idle_end, idle_after_start, idle_after_end]
        idle_start, idle_end, idle_after_start, idle_after_end = map(self._epoch, originals)
        corrected = [idle_start, min(idle_end, on["command_start"]),
                     max(idle_after_start, off["command_end"]), idle_after_end]
        windows = [(corrected[0], corrected[1]), (on["start"], on["end"]),
                   (off["start"], off["end"]), (corrected[2], corrected[3])]
        if any(end <= start for start, end in windows):
            raise ValueError("No usable idle or iperf3 measurement interval remains after adjusting labels")
        if any(right[0] < left[1] for left, right in zip(windows, windows[1:])):
            raise ValueError("Recorded iperf3 measurement windows overlap or are out of order")
        for name, original, actual in zip(("idle start", "idle end", "idle after start", "idle after end"),
                                          originals, corrected):
            if self._epoch(original) != actual:
                logger.warn(f"Adjusted {name} label from {original} to {self._timestamp(actual)} UTC")
        corrected = [self._timestamp(time) for time in corrected]
        events = {}
        load_name = "Iperf" if self.loads == ["iperf"] else "Load"
        for index, ((start, end), label) in enumerate(zip(windows, ("Idle", f"{load_name} mirroring on",
                                                                  f"{load_name} mirroring off", "Idle"))):
            events[self._timestamp(start)] = label
            if index == len(windows) - 1:
                events[self._timestamp(end)] = "End"
            elif end < windows[index + 1][0]:
                events[self._timestamp(end)] = "Transition"
        return events, *corrected

    def plot_network_power_measurements(self, csv_file, plot_file, events, power_file, divider=1):
        bounds = [self._epoch(timestamp) for timestamp in events]
        with open(power_file, newline="") as handle:
            power = [(self._epoch(row["time"]), float(row["power"]) / float(divider))
                     for row in csv.DictReader(handle)]
        power = [(time, value) for time, value in power if bounds[0] <= time <= bounds[-1]]
        if not power or any(not math.isfinite(value) for _, value in power):
            raise ValueError("Missing or invalid power samples for the validated timeline")
        if any(right[0] <= left[0] for left, right in zip(power, power[1:])):
            raise ValueError("Power sample timestamps are not strictly increasing")
        for start, end, label in zip(bounds, bounds[1:], events.values()):
            if label == "Idle" or label.startswith(("Iperf", "Load")):
                if sum(start < time < end for time, _ in power) < 2:
                    raise ValueError(f"Insufficient power samples for {label}")
        Path(csv_file).parent.mkdir(parents=True, exist_ok=True)
        Path(plot_file).parent.mkdir(parents=True, exist_ok=True)
        metrics = {metric for data in self.phases.values() for metric in data["rates"]}
        flow_metrics = [metric for metric in ("http", "tls") if metric in metrics]
        panel_count = 1 + ("iperf" in metrics) + bool(flow_metrics)
        fig, axes = plt.subplots(panel_count, 1, figsize=(16, 4 * panel_count + 2), sharex=True)
        power_ax = axes[0]
        rate_axes = {}
        if "iperf" in metrics:
            rate_axes["iperf"] = axes[1]
        for metric in flow_metrics:
            rate_axes[metric] = axes[-1]
        try:
            power_ax.plot([datetime.fromtimestamp(time, timezone.utc) for time, _ in power],
                          [value for _, value in power], marker=".", color="tab:blue")
            power_ax.set(ylabel="Power (mW)")
            power_ax.set_title(f"Network load effect on power consumption: {','.join(self.loads)}", pad=65)
            power_ax.grid(True)
            with open(csv_file, "w", newline="") as handle:
                writer = csv.writer(handle)
                writer.writerow(["start_utc", "end_utc", "mirroring", "metric", "value", "unit"])
                for phase, data in self.phases.items():
                    for metric, rates in data["rates"].items():
                        unit = "Mbps" if metric == "iperf" else "flows/s"
                        ax = rate_axes[metric]
                        for index, (start, end, rate) in enumerate(rates):
                            writer.writerow([self._timestamp(start), self._timestamp(end), phase, metric, rate, unit])
                            ax.plot([datetime.fromtimestamp(t, timezone.utc) for t in (start, end)],
                                    [rate, rate], color="tab:blue" if phase == "on" else "tab:green",
                                    linestyle="--" if metric == "tls" else "-",
                                    label=f"{metric.upper()} mirroring {phase.upper()}" if index == 0 else None)
            plot_events = [(next(iter(events)), "Idle")]
            plot_events.extend((timestamp, label) for timestamp, label in events.items()
                               if label.startswith(("Iperf mirroring", "Load mirroring")))
            stopped = "Iperf stopped" if self.loads == ["iperf"] else "Load stopped"
            plot_events.append((self._timestamp(self.phases["off"]["command_end"]), stopped))
            for timestamp, label in plot_events:
                moment = datetime.fromtimestamp(self._epoch(timestamp), timezone.utc)
                for panel in axes:
                    panel.axvline(moment, color="gray", linestyle="--", alpha=0.5)
                power_ax.text(moment, 1.01, label, rotation=45,
                              transform=power_ax.get_xaxis_transform(), fontsize=8)
            axes[-1].xaxis.set_major_locator(mdates.MinuteLocator(interval=1, tz=timezone.utc))
            axes[-1].xaxis.set_major_formatter(mdates.DateFormatter("%H:%M:%S", tz=timezone.utc))
            axes[-1].set_xlabel("Time (UTC)")
            uncertainty = math.ceil(max(data["uncertainty"] for data in self.phases.values()))
            if "iperf" in metrics:
                rate_axes["iperf"].set(title=f"Iperf3 throughput (UTC alignment uncertainty at most {uncertainty} s)",
                                       ylabel="Measured sender rate (Mbps)", ylim=(0, None))
            if flow_metrics:
                axes[-1].set(title="Completed HTTP/TLS flows (successful downloads over new connections)",
                             ylabel="Completed flows/s", ylim=(0, None))
            for ax in axes[1:]:
                ax.grid(True)
                ax.legend()
            fig.autofmt_xdate()
            fig.tight_layout()
            fig.savefig(plot_file)
        finally:
            plt.close(fig)
