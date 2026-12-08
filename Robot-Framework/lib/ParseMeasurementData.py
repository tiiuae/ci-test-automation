# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

import pandas as pd
import logging
import matplotlib.pyplot as plt
import csv
import os

from performance_data.plotting_helpers import draw_vertical_event_lines


class ParseMeasurementData:

    def __init__(self, csv_dir, plot_dir):
        self.csv_dir = csv_dir
        self.plot_dir = plot_dir
        self._create_csv_dir()
        self._create_plot_dir()

    def _create_plot_dir(self):
        if self.plot_dir != "./":
            logging.info(f"Creating {self.plot_dir}")
            os.makedirs(self.plot_dir, exist_ok=True)
        return

    def _create_csv_dir(self):
        if self.csv_dir != "./":
            logging.info(f"Creating {self.csv_dir}")
            os.makedirs(self.csv_dir, exist_ok=True)
        return

    def extract_time_interval(self, csv_file, start_time, end_time, output_filename, check_freq, divider=1):
        data = pd.read_csv(self.csv_dir + csv_file, header=0)
        timestamps = data['time'].map(pd.Timestamp)
        start = pd.Timestamp(str(start_time).strip("'\""))
        end = pd.Timestamp(str(end_time).strip("'\""))
        interval = data.loc[(start < timestamps) & (timestamps < end)]
        if divider != 1:
            for i in range(0, len(interval.index)):
                interval.iloc[i, -1] = interval.iloc[i, -1] / divider
        interval.to_csv(self.csv_dir + output_filename, index=False)
        if check_freq:
            self.check_measurement_frequency(data)
        return 0

    def check_measurement_frequency(self, data):
        # Check if measurement frequency was within normal limits
        # Reset the flag file
        with open(self.csv_dir + "low_frequency_flag", 'w'):
            pass

        normal_meas_frequency = 312
        tolerance = 50
        low_frequency = data[data.iloc[:, -2] < normal_meas_frequency - tolerance]
        if not low_frequency.empty:
            logging.info("Low measurement frequency detected:")
            logging.info(low_frequency)
            with open(self.csv_dir + "low_frequency_timestamps.csv", 'a', newline='') as csvfile:
                csvwriter = csv.writer(csvfile)
                for index, row in low_frequency.iterrows():
                    csvwriter.writerow(row)
            with open(self.csv_dir + "low_frequency_flag", 'w', newline='') as flag:
                flag.write("Warning: unusually low measurement frequency detected")
            return False
        return True

    @staticmethod
    def _format_time_for_x_axis(timestamp):
        return timestamp[11:19]

    def generate_power_graph(
        self,
        csv_file,
        test_name,
        event_lines=None,
    ):
        data = pd.read_csv(self.csv_dir + csv_file)
        start_time = data['time'].values[0]
        end_time = data['time'].values[data.index.max()]
        event_x_values = data['time'].copy()
        plt.figure(figsize=(20, 10))
        plt.set_loglevel('WARNING')

        # Show only hh-mm-ss part of the time at x-axis ticks
        data['time'] = data['time'].str[11:19]

        plt.ticklabel_format(axis='y', style='plain')
        plt.plot(data['time'], data['power'], marker='o', linestyle='-', color='b')
        plt.yticks(fontsize=14)

        # Show full timestamps of the beginning and the end of the plotted time interval
        plt.suptitle(f'Device power consumption {start_time} - {end_time}', fontsize=18, fontweight='bold')

        # Add note to plot in case of issues in measurement frequency
        try:
            with open(self.csv_dir + "low_frequency_flag", 'r') as flag:
                low_frequency_note = flag.readline().strip()
        except FileNotFoundError:
            low_frequency_note = ""

        title_text = f'During "{test_name}"'
        if low_frequency_note:
            title_text += f'\n{low_frequency_note}'

        plt.title(title_text, loc='center', fontweight="bold", fontsize=16)
        plt.ylabel('Power (mW)', fontsize=16)
        plt.grid(True)
        plt.xticks(data['time'], rotation=45, fontsize=14)
        draw_vertical_event_lines(
            event_lines,
            x_values=event_x_values,
            snap_to_previous=True,
            x_formatter=self._format_time_for_x_axis,
        )

        # Set maximum for tick number
        plt.locator_params(axis='x', nbins=40)

        plt.savefig(self.plot_dir + f'power_{test_name}.png')
        return

    def measured_max_power(self, csv_file):
        data = pd.read_csv(self.csv_dir + csv_file)
        max_value = 0
        for value in data['power']:
            if value > max_value:
                max_value = value
        return max_value

    def mean_power(self, csv_file):
        data = pd.read_csv(self.csv_dir + csv_file)
        mean_value = data['power'].mean()
        return mean_value

    def generate_param_graph(
        self,
        csv_file,
        param_label,
        param_unit,
        build_id,
        event_lines=None,
    ):
        data = pd.read_csv(self.csv_dir + csv_file)
        start_time = data['time'].values[0]
        end_time = data['time'].values[data.index.max()]
        event_x_values = data['time'].copy()
        plt.figure(figsize=(20, 10))
        plt.set_loglevel('WARNING')

        # Show only hh-mm-ss part of the time at x-axis ticks
        data['time'] = data['time'].str[11:19]

        plt.ticklabel_format(axis='y', style='plain')
        plt.plot(data['time'], data[param_label], marker='o', linestyle='-', color='b')
        plt.yticks(fontsize=14)

        # Show full timestamps of the beginning and the end of the plotted time interval
        title_text = f'Logged parameter {param_label} {start_time} - {end_time}'

        plt.title(title_text, loc='center', fontweight="bold", fontsize=16)
        plt.ylabel(param_unit, fontsize=16)
        plt.grid(True)
        plt.xticks(data['time'], rotation=45, fontsize=14)
        draw_vertical_event_lines(
            event_lines,
            x_values=event_x_values,
            snap_to_previous=True,
            x_formatter=self._format_time_for_x_axis,
        )

        # Set maximum for tick number
        plt.locator_params(axis='x', nbins=40)

        plt.savefig(self.plot_dir + f'{param_label}_{build_id}.png')
        return

    def append_measurement_history_result(self, test_name, metric_name, unit, build_id, device, measurements):
        file_path = os.path.join(self.csv_dir, f"{device}_{test_name}__{metric_name}.csv")
        row = self._build_measurement_history_row(unit, build_id, measurements)

        if os.path.exists(file_path):
            data = pd.read_csv(file_path)
            data = self._append_measurement_history_row(data, row)
        else:
            columns = ["build_id", "unit"] + [str(column) for column in measurements.keys()]
            for column in columns:
                if column not in row:
                    row[column] = pd.NA
            data = pd.DataFrame([row], columns=columns)
        data.to_csv(file_path, index=False)
        return file_path

    def generate_measurement_history_graph(self, test_name, metric_name, device, graph_value_limit=None):
        file_path = os.path.join(self.csv_dir, f"{device}_{test_name}__{metric_name}.csv")
        data = pd.read_csv(file_path)
        self._plot_measurement_history_graph(data, test_name, metric_name, device, graph_value_limit)
        return

    def preview_measurement_history_result(self, test_name, metric_name, unit, build_id, device, measurements, graph_value_limit=None):
        file_path = os.path.join(self.csv_dir, f"{device}_{test_name}__{metric_name}.csv")
        if os.path.exists(file_path):
            data = pd.read_csv(file_path)
        else:
            data = pd.DataFrame(columns=["build_id", "unit"])
        row = self._build_measurement_history_row(unit, build_id, measurements)
        data = self._append_measurement_history_row(data, row)
        self._plot_measurement_history_graph(data, test_name, metric_name, device, graph_value_limit)
        return

    @staticmethod
    def _build_measurement_history_row(unit, build_id, measurements):
        row = {"build_id": build_id, "unit": unit}
        for column, value in measurements.items():
            row[str(column)] = value
        return row

    @staticmethod
    def _append_measurement_history_row(data, row):
        columns = list(data.columns)
        for column in row:
            if column not in columns:
                columns.append(column)
        for column in columns:
            if column not in row:
                row[column] = pd.NA
        return pd.concat(
            [data.reindex(columns=columns), pd.DataFrame([row], columns=columns)],
            ignore_index=True,
        )

    def _plot_measurement_history_graph(self, data, test_name, metric_name, device, graph_value_limit=None):
        if data.empty:
            logging.warning("No measurement history data to plot for %s/%s", test_name, metric_name)
            return

        # Keep the history file intact, but only plot the most recent samples.
        data = data.tail(100)

        value_columns = [column for column in data.columns if column not in {"build_id", "unit"}]
        if not value_columns:
            logging.warning("No measurement columns found to plot for %s/%s", test_name, metric_name)
            return

        build_labels = data["build_id"].astype(str).tolist()
        build_indices = list(range(len(build_labels)))

        fig, ax = plt.subplots(figsize=(20, 10))
        plt.set_loglevel('WARNING')
        ax.ticklabel_format(axis='y', style='plain')
        ax.tick_params(axis='y', labelsize=14)

        has_numeric_values = False
        for column in value_columns:
            values = pd.to_numeric(data[column], errors="coerce")
            if graph_value_limit is not None:
                values = values.where(values <= float(graph_value_limit))
            if values.notna().any():
                has_numeric_values = True
                ax.plot(
                    build_indices,
                    values,
                    marker="o",
                    linestyle="-",
                    label=str(column),
                    linewidth=2.5,
                )

        unit = data["unit"].dropna().iloc[0] if "unit" in data.columns and not data["unit"].dropna().empty else metric_name
        ax.set_title(f'{device} - {test_name} - {metric_name}', loc='center', fontweight="bold", fontsize=16)
        ax.set_xlabel('Build', fontsize=16)
        ax.set_ylabel(unit, fontsize=16)
        ax.grid(True)
        ax.set_xticks(build_indices)
        ax.set_xticklabels(build_labels, rotation=90, fontsize=10)
        if has_numeric_values:
            ax.legend(loc='upper left', fontsize=12)
        fig.tight_layout()
        fig.savefig(self.plot_dir + f'{device}_{test_name}__{metric_name}.png')
        plt.close(fig)
        return
