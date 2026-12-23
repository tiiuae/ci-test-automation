import csv
import math
import os

import matplotlib.pyplot as plt

from performance_data.plotting_helpers import (
    plot_standard_history_series,
    plot_standard_latency_panel,
    save_plot,
    start_plot,
)
from performance_thresholds import thresholds


class BenchmarkProcessor:
    def __init__(self, processing):
        self.processing = processing

    def read_cpu_csv_and_plot(self, test_name):
        data = {
            'commit': [],
            'cpu_events_per_second': [],
            'min_latency': [],
            'avg_latency': [],
            'max_latency': [],
            'cpu_events_per_thread': [],
            'cpu_events_per_thread_stddev': [],
        }

        if "One thread" in test_name or "1thread" in test_name:
            threshold = thresholds['cpu']['single']
        else:
            threshold = thresholds['cpu']['multi']

        return_statistics, statistics = self.processing.stats.prepare_plot_statistics(
            test_name,
            data,
            ['cpu_events_per_second'],
            [threshold],
        )

        if "VMs" in test_name:
            return return_statistics

        start_plot()

        plot_standard_history_series(
            data['commit'],
            data['cpu_events_per_second'],
            f'CPU Events per Second / Threshold: {threshold}',
            'CPU Events per Second',
            subplot=1,
            total_subplots=3,
            statistics=statistics,
            deviation_plotter=self.processing.stats.plot_marginals_and_deviations,
        )

        plot_standard_history_series(
            data['commit'],
            data['cpu_events_per_thread'],
            'CPU Events per Thread',
            'CPU Events per Thread',
            subplot=2,
            total_subplots=3,
        )
        plt.errorbar(
            data['commit'],
            data['cpu_events_per_thread'],
            yerr=data['cpu_events_per_thread_stddev'],
            capsize=4,
        )
        plot_standard_latency_panel(
            data['commit'],
            data['avg_latency'],
            data['max_latency'],
            data['min_latency'],
            subplot=3,
            total_subplots=3,
        )

        plt.suptitle(
            f'{test_name}\nBuild type: {self.processing.build_type}, Device: {self.processing.device}',
            fontsize=18,
            fontweight='bold',
        )

        save_plot(self.processing.plot_dir, self.processing.device, test_name)
        return return_statistics

    def read_mem_csv_and_plot(self, test_name):
        data = {
            'commit': [],
            'operations_per_second': [],
            'data_transfer_speed': [],
            'min_latency': [],
            'avg_latency': [],
            'max_latency': [],
            'avg_events_per_thread': [],
            'events_per_thread_stddev': [],
        }

        dictionary_key_name = None
        if "One thread" in test_name or "1thread" in test_name:
            if "rite" in test_name:
                dictionary_key_name = 'write_1thread'
                threshold = thresholds['mem']['single']['wr']
            else:
                dictionary_key_name = 'read_1thread'
                threshold = thresholds['mem']['single']['rd']
        else:
            if "rite" in test_name:
                dictionary_key_name = 'write_multi-thread'
                threshold = thresholds['mem']['multi']['wr']
            else:
                dictionary_key_name = 'read_multi-thread'
                threshold = thresholds['mem']['multi']['rd']

        return_statistics, statistics = self.processing.stats.prepare_plot_statistics(
            test_name,
            data,
            ['data_transfer_speed'],
            [threshold],
            result_key_changes={'data_transfer_speed': dictionary_key_name},
        )

        if "VMs" in test_name:
            return return_statistics

        start_plot()

        plot_standard_history_series(
            data['commit'],
            data['operations_per_second'],
            'Operations per Second',
            'Operations per Second',
            subplot=1,
            total_subplots=3,
            ticklabel_style='sci',
            use_math_text=True,
        )
        plot_standard_history_series(
            data['commit'],
            data['data_transfer_speed'],
            f'Data Transfer Speed / Threshold: {threshold}',
            'Data Transfer Speed (MiB/sec)',
            subplot=2,
            total_subplots=3,
            statistics=statistics,
            deviation_plotter=self.processing.stats.plot_marginals_and_deviations,
        )
        plot_standard_latency_panel(
            data['commit'],
            data['avg_latency'],
            data['max_latency'],
            data['min_latency'],
            subplot=3,
            total_subplots=3,
        )

        plt.suptitle(
            f'{test_name}\nBuild type: {self.processing.build_type}, Device: {self.processing.device}',
            fontsize=18,
            fontweight='bold',
        )

        save_plot(self.processing.plot_dir, self.processing.device, test_name)
        return return_statistics

    def read_fileio_data_csv_and_plot(self, test_name):
        data = {
            'commit': [],
            'file_operations': [],
            'throughput': [],
            'min_latency': [],
            'avg_latency': [],
            'max_latency': [],
            'avg_events_per_thread': [],
            'events_per_thread_stddev': [],
        }

        if "write" in test_name:
            threshold = thresholds['fileio']['wr']
        else:
            if "X1" in self.processing.device:
                threshold = thresholds['fileio']['rd_lenovo-x1']
            else:
                threshold = thresholds['fileio']['rd']

        return_statistics, statistics = self.processing.stats.prepare_plot_statistics(
            test_name,
            data,
            ['throughput'],
            [threshold],
        )

        start_plot()

        plot_standard_history_series(
            data['commit'],
            data['file_operations'],
            'File operation',
            'File operation per second',
            subplot=1,
            total_subplots=3,
        )
        plot_standard_history_series(
            data['commit'],
            data['throughput'],
            f'Throughput / Threshold: {threshold}',
            'Throughput, MiB/s',
            subplot=2,
            total_subplots=3,
            statistics=statistics,
            deviation_plotter=self.processing.stats.plot_marginals_and_deviations,
        )
        plot_standard_latency_panel(
            data['commit'],
            data['avg_latency'],
            data['max_latency'],
            data['min_latency'],
            subplot=3,
            total_subplots=3,
        )

        plt.suptitle(
            f'{test_name}\nBuild type: {self.processing.build_type}, device: {self.processing.device}',
            fontsize=18,
            fontweight='bold',
        )

        save_plot(self.processing.plot_dir, self.processing.device, test_name)
        return return_statistics

    def read_isolation_test_csv_and_plot(self, test_name):
        if "CPU" in test_name:
            threshold = thresholds['cpu_isolation']
        if "FileIO" in test_name:
            threshold = thresholds['fileio_isolation']

        data = {
            'commit': [],
            'single_vm_test': [],
            'parallel_test': [],
            'difference': [],
        }

        return_statistics, statistics = self.processing.stats.prepare_plot_statistics(
            test_name,
            data,
            ['difference'],
            [threshold],
        )

        start_plot()

        plot_standard_history_series(
            data['commit'],
            data['difference'],
            'Effect of resource exhaustion attack from another vm',
            'Decrease of performance in ref vm (%)',
            subplot=1,
            total_subplots=2,
            statistics=statistics,
            deviation_plotter=self.processing.stats.plot_marginals_and_deviations,
        )

        plt.suptitle(
            f'{test_name}\nBuild type: {self.processing.build_type}, Device: {self.processing.device}\n'
            f'Threshold {threshold}',
            fontsize=18,
            fontweight='bold',
        )

        save_plot(self.processing.plot_dir, self.processing.device, test_name)
        return return_statistics


class VmBenchmarkProcessor:
    def __init__(self, processing):
        self.processing = processing

    def read_vms_data_csv_and_plot(self, test_name, vms_dict):
        """Save one PNG per benchmark, each file presenting absolute result bar chart and relative deviation monitoring graph."""
        tests = [
            'cpu_1thread',
            'memory_read_1thread',
            'memory_write_1thread',
            'cpu',
            'memory_read',
            'memory_write',
        ]
        data = {test: {} for test in tests}

        # Load each applicable VM/benchmark history; single-vCPU VMs have no multithread results.
        for vm_name, threads in vms_dict.items():
            for test in tests:
                if "1thread" not in test and int(threads) == 1:
                    continue

                file_name = (
                    f"{self.processing.data_dir}/{self.processing.device}_{vm_name}_{test_name}_{test}.csv"
                )
                if not os.path.exists(file_name):
                    continue

                with open(file_name, 'r') as file:
                    csvreader = csv.reader(file)
                    build_counter = {}
                    build_data = []
                    for row in csvreader:
                        if not row:
                            continue
                        build = row[0]
                        # Distinguish repeated recordings of the same build, matching the statistics CSV labels.
                        build_counter[build] = build_counter.get(build, -1) + 1
                        modified_build = (
                            f"{build}-{build_counter[build]}"
                            if build_counter[build] > 0 else build
                        )
                        # CPU events/s and memory throughput occupy different columns in the raw CSVs.
                        build_data.append((modified_build, float(row[1 if 'cpu' in test else 2])))

                    if build_data:
                        # Count reruns across the full history before keeping the last ten recordings.
                        build_data = build_data[-10:]
                        data[test][vm_name] = {
                            'commit': [build[0] for build in build_data],
                            'values': [build[1] for build in build_data],
                            'threads': threads,
                        }

        # Use net-vm's single-thread CPU recording order as the shared timeline for all six plots.
        builds = data['cpu_1thread'].get('net-vm', {}).get('commit', [])
        filenames = []
        for test in tests:
            histories = self.read_vm_benchmark_margins(test_name, vms_dict, test)
            # Share build positions between the upper bar chart and lower deviation chart.
            fig, (bar_axis, margin_axis) = plt.subplots(2, 1, figsize=(16, 12), sharex=True)
            try:
                margin_axis.axhline(1, color='royalblue', linestyle='--', label='Upper boundary (+1)')
                margin_axis.axhline(-1, color='crimson', linestyle='--', label='Lower boundary (−1)')
                margin_axis.axhspan(-1, 1, color='honeydew')
                margin_axis.axhline(0, color='gray', linestyle=':')
                eligible_vms = [vm for vm, threads in vms_dict.items() if '1thread' in test or int(threads) > 1]
                # Centre each group of VM bars on its build position, using 80% of the space between builds.
                width = 0.8 / max(len(eligible_vms), 1)
                for index, vm in enumerate(vms_dict):
                    if vm not in eligible_vms:
                        continue
                    # Keep each VM's colour consistent across both panels and all six benchmarks.
                    color = f'C{index % 10}'
                    label = f'{vm} ({vms_dict[vm]} threads)' if '1thread' not in test else vm
                    vm_data = data[test].get(vm, {})
                    actuals = dict(zip(vm_data.get('commit', []), vm_data.get('values', [])))
                    offset = (eligible_vms.index(vm) - (len(eligible_vms) - 1) / 2) * width
                    # Match results by build label; missing values leave gaps instead of shifting later samples.
                    bar_axis.bar(
                        [position + offset for position in range(len(builds))],
                        [actuals.get(build, float('nan')) for build in builds],
                        width=width, label=label, color=color,
                    )
                    values = [histories.get(vm, {}).get(build, float('nan')) for build in builds]
                    if not any(math.isfinite(value) for value in values):
                        label += ' (no comparable measurements)'
                    margin_axis.plot(range(len(builds)), values, marker='o', label=label, color=color)
                if not builds:
                    bar_axis.text(
                        0.5, 0.5, 'No measurement history available', transform=bar_axis.transAxes, ha='center',
                    )
                bar_axis.set_title(
                    f'Comparison of {test} results for VMs\n'
                    f'Build type: {self.processing.build_type}, Device: {self.processing.device}'
                )
                bar_axis.set_ylabel('Data transfer speed, MiB/s' if 'memory' in test else 'Events per second')
                bar_axis.grid(axis='y', alpha=0.25)
                margin_axis.set_title('Deviation from baseline')
                margin_axis.set_xlabel('Builds')
                margin_axis.set_ylabel('(actual − baseline mean) / margin')
                margin_axis.set_xticks(range(len(builds)), builds, rotation=90)
                margin_axis.grid(alpha=0.25)
                bar_axis.legend(loc='upper left', bbox_to_anchor=(1, 1))
                margin_axis.legend(loc='upper left', bbox_to_anchor=(1, 1))
                fig.tight_layout()
                filename = f'{self.processing.device}_{test_name}_{test}.png'
                fig.savefig(os.path.join(self.processing.plot_dir, filename))
                filenames.append(filename)
            finally:
                plt.close(fig)
        return filenames

    def read_vm_benchmark_margins(self, test_name, vms_dict, test):
        """Return {vm: {build: normalized_deviation}} for the latest ten recorded samples per VM."""
        histories = {}
        for vm, threads in vms_dict.items():
            if '1thread' not in test and int(threads) == 1:
                continue
            path = os.path.join(
                self.processing.data_dir, 'statistics',
                f'{self.processing.device}_{vm}_{test_name}_{test}_statistics.csv',
            )
            if not os.path.exists(path):
                histories[vm] = {}
                continue
            # Reuse the evaluated baseline and resolved margin from the statistics CSV.
            with open(path, newline='') as csvfile:
                rows = list(csv.DictReader(csvfile))[-10:]
            values = {}
            for row in rows:
                actual = float(row['measurement'])
                mean = float(row['baseline_mean'])
                try:
                    margin = float(row['threshold'])
                except ValueError:
                    margin = float('nan')  # The first sample can still have an unresolved percentage margin.
                # This difference uses the baseline before any automatic reset triggered by the sample.
                difference = float(row['d_mean'])
                # Reject invalid samples and margins; equal bounds indicate no established baseline.
                comparable = (
                    all(math.isfinite(value) for value in (actual, mean, margin, difference))
                    and actual >= self.processing.low_limit
                    and margin > 0
                    and float(row['upper_marginal']) > float(row['lower_marginal'])
                )
                # -1 and +1 are the margin boundaries. NaN leaves a gap for unavailable comparisons.
                values[row['commit']] = difference / margin if comparable else float('nan')
            histories[vm] = values
        return histories
