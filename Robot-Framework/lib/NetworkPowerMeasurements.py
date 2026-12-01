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

    @staticmethod
    def _timestamp(value):
        return datetime.fromtimestamp(float(value), timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f")[:-3]

    @staticmethod
    def _epoch(value):
        return datetime.fromisoformat(str(value)).replace(tzinfo=timezone.utc).timestamp()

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
        if phase not in ("on", "off") or phase in self.phases:
            raise ValueError("Expected exactly one mirroring ON and one OFF measurement")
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
            logger.warn(f"Iperf mirroring {phase}: requested {float(window):.0f} s, "
                        f"recorded {previous:.0f} s; using the recorded duration for power labels")
        start = epoch + float(intervals[0]["start"])
        end = epoch + previous
        # iperf3's Unix start timestamp has only whole-second precision.
        if not float(before) - 2 <= start < end <= float(after) + 2:
            logger.warn(f"Iperf mirroring {phase}: JSON timestamps differ from the observed command window; "
                        "using command timing for power labels")
        sent = float(data["end"]["sum_sent"]["bits_per_second"]) / 1e6
        received = float(data["end"]["sum_received"]["bits_per_second"]) / 1e6
        if not all(math.isfinite(rate) and rate > 0 for rate in (sent, received)):
            raise ValueError("iperf3 did not transfer data successfully")
        before, after = float(before), float(after)
        duration = previous
        if not math.isfinite(epoch) or after <= before or duration > after - before + 1:
            raise ValueError("Invalid iperf3 command timing or transfer duration")
        overhead = max(0, after - before - duration)
        if overhead > 2:
            logger.warn(f"Iperf mirroring {phase}: command overhead is {overhead:.0f} s; "
                        "excluding uncertain startup/shutdown from the power window")
        # The transfer must fit inside the observed command. Exclude uncertain edges
        # rather than treating iperf3's whole-second connection timestamp as transfer start.
        start = max(before, after - duration)
        end = min(after, before + duration)
        if start >= end:
            raise ValueError("iperf3 load window is too short for timestamp validation")
        self.phases[phase] = {"start": start, "end": end, "intervals": intervals, "epoch": after - previous,
                              "command_start": before, "command_end": after, "uncertainty": overhead}
        return self._timestamp(start), self._timestamp(end), sent, received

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
        for index, ((start, end), label) in enumerate(zip(windows, ("Idle", "Iperf mirroring on",
                                                                  "Iperf mirroring off", "Idle"))):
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
            if label == "Idle" or label.startswith("Iperf"):
                if sum(start < time < end for time, _ in power) < 2:
                    raise ValueError(f"Insufficient power samples for {label}")
        Path(csv_file).parent.mkdir(parents=True, exist_ok=True)
        Path(plot_file).parent.mkdir(parents=True, exist_ok=True)
        fig, (power_ax, ax) = plt.subplots(2, 1, figsize=(16, 10), sharex=True)
        try:
            power_ax.plot([datetime.fromtimestamp(time, timezone.utc) for time, _ in power],
                          [value for _, value in power], marker=".", color="tab:blue")
            power_ax.set(ylabel="Power (mW)")
            power_ax.set_title("Network load effect on power consumption", pad=65)
            power_ax.grid(True)
            with open(csv_file, "w", newline="") as handle:
                writer = csv.writer(handle)
                writer.writerow(["start_utc", "end_utc", "mirroring", "sender_mbps"])
                for phase, data in self.phases.items():
                    for index, item in enumerate(data["intervals"]):
                        start = data["epoch"] + float(item["start"])
                        end = data["epoch"] + float(item["end"])
                        rate = float(item["bits_per_second"]) / 1e6
                        writer.writerow([self._timestamp(start), self._timestamp(end), phase, rate])
                        ax.plot([datetime.fromtimestamp(t, timezone.utc) for t in (start, end)],
                                [rate, rate], color="tab:blue" if phase == "on" else "tab:green",
                                label=f"Mirroring {phase.upper()}" if index == 0 else None)
            plot_events = [(next(iter(events)), "Idle")]
            plot_events.extend((timestamp, label) for timestamp, label in events.items()
                               if label.startswith("Iperf mirroring"))
            plot_events.append((self._timestamp(self.phases["off"]["command_end"]), "Iperf stopped"))
            for timestamp, label in plot_events:
                moment = datetime.fromtimestamp(self._epoch(timestamp), timezone.utc)
                for panel in (power_ax, ax):
                    panel.axvline(moment, color="gray", linestyle="--", alpha=0.5)
                power_ax.text(moment, 1.01, label, rotation=45,
                              transform=power_ax.get_xaxis_transform(), fontsize=8)
            ax.xaxis.set_major_locator(mdates.MinuteLocator(interval=1, tz=timezone.utc))
            ax.xaxis.set_major_formatter(mdates.DateFormatter("%H:%M:%S", tz=timezone.utc))
            uncertainty = math.ceil(max(data["uncertainty"] for data in self.phases.values()))
            ax.set(title=f"Iperf3 throughput (UTC alignment uncertainty at most {uncertainty} s)",
                   xlabel="Time (UTC)", ylabel="Measured iperf3 sender rate (Mbps)", ylim=(0, None))
            ax.grid(True)
            ax.legend()
            fig.autofmt_xdate()
            fig.tight_layout()
            fig.savefig(plot_file)
        finally:
            plt.close(fig)
