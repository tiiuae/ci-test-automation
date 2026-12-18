# SPDX-FileCopyrightText: 2026 TII (SSRC) and the Ghaf contributors
# SPDX-License-Identifier: Apache-2.0

import csv
import os
import re

import matplotlib.pyplot as plt

from performance_thresholds import thresholds


class SystemdBootTimeProcessor:
    VM_PHASES = ('total', 'userspace', 'initrd', 'kernel')
    PHASES = VM_PHASES + ('loader', 'firmware')

    def __init__(self, processing):
        self.processing = processing

    @staticmethod
    def _duration_seconds(duration):
        """Convert duration of each phase to seconds, combining its time components.
        For example, '1min 2.5s' becomes 62.5 seconds.
        """
        if duration == '0':
            return 0.0
        units = {'h': 3600, 'min': 60, 's': 1, 'ms': 0.001, 'us': 0.000001, 'µs': 0.000001}
        parts = re.findall(r'([0-9]+(?:\.[0-9]+)?)(h|min|ms|us|µs|s)', duration)
        remainder = re.sub(r'[0-9]+(?:\.[0-9]+)?(?:h|min|ms|us|µs|s)', '', duration)
        if not parts or remainder.strip():
            raise ValueError('Invalid systemd boot duration')
        return sum(float(value) * units[unit] for value, unit in parts)

    def parse_boot_times(self, output):
        match = re.search(r'^Startup finished in ([^\r\n]+)', output, re.MULTILINE)
        if not match:
            raise ValueError('Completed systemd startup summary is unavailable')
        phases, separator, total = match.group(1).partition('=')
        metrics = {}
        for component in phases.strip().split(' + '):
            phase_match = re.fullmatch(r'(.+?)\s+\(([^)]+)\)', component.strip())
            if not phase_match:
                raise ValueError('Invalid systemd boot phase')
            duration, phase = phase_match.groups()
            if phase not in self.PHASES or phase in metrics:
                raise ValueError(f'Unsupported or duplicate systemd boot phase: {phase}')
            metrics[phase] = self._duration_seconds(duration)
        if 'userspace' not in metrics:
            raise ValueError('Systemd userspace duration is unavailable')
        # Systemd omits the total when only userspace timing is available.
        metrics['total'] = self._duration_seconds(total.strip()) if separator else sum(metrics.values())
        return metrics

    def plot_boot_times(self, target, metrics, save_history=False):
        processing = self.processing
        test_name = f'Systemd Boot Times {target}'
        csv_path = os.path.join(processing.data_dir, f'{processing.device}_{test_name}.csv')
        rows = []
        if os.path.exists(csv_path):
            with open(csv_path, newline='', encoding='utf-8') as csv_file:
                rows = list(csv.DictReader(csv_file))
        current = {'commit': f'{processing.build_number}-{processing.commit}', **metrics}
        rows.append(current)

        phases = self.PHASES if target == 'ghaf-host' else self.VM_PHASES
        figure, axes = plt.subplots(len(phases), 1, figsize=(7, 6 * len(phases)), squeeze=False)
        margin_config = thresholds['systemd_boot_time']
        line_width = 3.5
        results = {}
        try:
            for index, phase in enumerate(phases):
                axis = axes[index, 0]
                axis.set_title(phase, fontsize=16)
                axis.tick_params(axis='both', labelsize=14)
                axis.xaxis.get_offset_text().set_fontsize(14)
                axis.yaxis.get_offset_text().set_fontsize(14)
                samples = [float(row[phase]) for row in rows if row.get(phase) not in (None, '')]
                if not samples:
                    axis.text(0.5, 0.5, 'Unavailable', ha='center', va='center',
                              transform=axis.transAxes, fontsize=14)
                    axis.set_xticks([])
                    axis.set_yticks([])
                    continue
                statistics = processing.stats.analyze_data_series(
                    samples, margin_config, low_limit=0
                )
                has_baseline = len(samples) > 1
                if phase in metrics:
                    if not has_baseline:
                        statistics['flag'] = 0
                    results[phase] = statistics
                visible = rows[-40:]
                values = [
                    float(row[phase]) if row.get(phase) not in (None, '') else float('nan')
                    for row in visible
                ]
                positions = list(range(len(visible)))
                axis.plot(positions, values, marker='o', label=phase, linewidth=line_width)
                if has_baseline and phase in metrics:
                    axis.axhline(statistics['upper_marginal'], linestyle='dotted', color='darkorange',
                                 label='upper margin', linewidth=line_width)
                    axis.axhline(statistics['lower_marginal'], linestyle='dotted', color='darkorange',
                                 label='lower margin', linewidth=line_width)
                labels = [row['commit'] for row in visible]
                if not save_history:
                    labels[-1] = 'current'
                axis.set_xticks(positions, labels, rotation=90)
                axis.set_ylabel('seconds', fontsize=14)
                axis.grid(True)
                axis.legend(fontsize=14)
            figure.suptitle(
                f'{test_name}\nBuild type: {processing.build_type}, Device: {processing.device}\n'
                f'Margin: max({margin_config["threshold"]}, {margin_config["minimum_margin_seconds"]}s)',
                fontsize=16,
                y=0.995,
            )
            figure.tight_layout()
            os.makedirs(processing.plot_dir, exist_ok=True)
            figure.savefig(os.path.join(processing.plot_dir, f'{processing.device}_{test_name}.png'))
        finally:
            plt.close(figure)

        if save_history:
            with open(csv_path, 'w', newline='', encoding='utf-8') as csv_file:
                writer = csv.DictWriter(csv_file, fieldnames=['commit', *self.PHASES])
                writer.writeheader()
                writer.writerows(rows)
        return results
