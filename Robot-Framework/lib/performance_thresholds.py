# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

'''
Threshold values for performance test cases

If a measurement differs more than its threshold value from the mean of the last baseline period
it is labeled as deviation/improvement.

Deviation from first measurement of last baseline period is not anymore used as pass/fail criteria.
However, it is still logged.

Threshold can be given as
- absolute value (int/float)
- relative value (string including int/float and '%' at the end)
- multiple of population standard deviation (string including int/float and 'std' at the end), use this only for metrics which have all results well above 0

In case of relative threshold the absolute threshold will be calculated as a percentage from the mean of the last baseline period.

Threshold can be defined as multiple of standard deviation when the test case has accumulated some measurement result history.
Threshold is limited to 1/3 of mean at maximum when using this std method.
'''

thresholds = {

    'cpu': {
        'multi': 700,
        'single': 200
    },
    'mem': {
        'multi': {
            'wr': "5std",
            'rd': 9000
        },
        'single': {
            'wr': 500,
            'rd': 700
        }
    },
    'fileio': {
        'wr': "5std",
        'rd': "5std",
        'rd_lenovo-x1': "5std"
    },
    'shutdown_time': 10,
    'boot_time': {
        'response_to_ping': 10,
        'time_to_desktop': 12
    },
    'systemd_boot_time': {
        'threshold': "20%",
        'minimum_margin_seconds': 2,
    },
    'iperf': "40%",
    'cpu_isolation': 7,
    'fileio_isolation': 15,
    'vm_memory_snapshot': {
        'mem_avail_pct': 20
    },

}

'''
Parameter 'wait_until_reset':
Baselines of a test will be automatically re-tuned if this number of
deviations are detected in a row (to the same direction)
'''

static_thresholds = {
    'boot_health': {
        'response_to_ping': {
            'lenovo-x1': 110,
            'x1-sec-boot': 110,
            'darter-pro': 110,
            'darter-sec-boot': 110,
            'dell-7330': 110,
            'orin-agx': 140,
            'agx-sec-boot': 140,
            'orin-agx-64': 140,
            'agx-64-sec-boot': 140,
            'orin-nx': 140,
            'nx-sec-boot': 140,
        },
        'serial_timestamp_gap': 15,
    },
    'app_launch_time': 2.5,
    'app_launch_time_storedisk': 2.5,
    'wait_until_reset': 5,
    'cyclictest': {
        # Same value is used both as the absolute pass/fail limit for avg latency measurement of the variant
        # and as the cyclictest histogram limit that defines overflow counting.
        'ghaf-host': {
            'latency_threshold_us_t1_p80': 300,
            'latency_threshold_us_t1_p95': 300,
            'latency_threshold_us_tnproc_p80': 1000,
            'latency_threshold_us_tnproc_p95': 1000,
        },
        'orin-ghaf-host': {
            'latency_threshold_us_t1_p80': 3000,
            'latency_threshold_us_t1_p95': 3000,
            'latency_threshold_us_tnproc_p80': 7000,
            'latency_threshold_us_tnproc_p95': 7000,
        },
        'gui-vm': {
            'latency_threshold_us_t1_p80': 4000,
            'latency_threshold_us_t1_p95': 4000,
            'latency_threshold_us_tnproc_p80': 7000,
            'latency_threshold_us_tnproc_p95': 7000,
        },
        # The number of allowed overflows above latency_threshold_us_<variant>
        'latency_overflow_count': 10,
    },
}
