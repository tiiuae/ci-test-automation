# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

from html import escape
from JenkinsContext import JenkinsContext
from Zephyr import Zephyr, ZephyrTestStatuses
from pathlib import Path
from robot.running import TestCase
from robot.result import TestCase as TestResult
from robot.result import Keyword as KeywordResult
from robot.reporting import ResultWriter
from tempfile import TemporaryDirectory
from robot.libraries.BuiltIn import BuiltIn
from robot.api import logger


robot_status_to_zephyr = {
        'PASS': ZephyrTestStatuses.PASS,
        'FAIL': ZephyrTestStatuses.FAIL,
        'NOT RUN': ZephyrTestStatuses.NOT_EXECUTED,
        'SKIP': ZephyrTestStatuses.BLOCKED
}

# each tuple represents (%Installer%, %Secure Boot%, %Architecture%)
target_to_cycle_map = {
    'orin-agx64': {
        (False, True, 'x86_64'):{
            "test_cycle": "SSRCSP-C223",
            "env_name": "[A] Orin-Agx64 Secure Boot X86_64"
        },
        (False, True, 'aarch64'):{
            "test_cycle": "SSRCSP-C222",
            "env_name": "[A] Orin-Agx64 Secure Boot Aarch64"
        },
    },
    'orin-agx': {
        (False, False, 'x86_64'):{
            "test_cycle": "SSRCSP-C225",
            "env_name": "[A] Orin-Agx X86_64"
        },
        (False, False, 'aarch64'): {
            "test_cycle": "SSRCSP-C224",
            "env_name": "[A] Orin-Agx Aarch64"
        },
        (False, True, 'x86_64'):{
            "test_cycle": "SSRCSP-C236",
            "env_name": "[A] Orin-Agx Secure Boot X86_64"
        },
        (False, True, 'aarch64'): {
            "test_cycle": "SSRCSP-C235",
            "env_name": "[A] Orin-Agx Secure Boot Aarch64"
        },
    },
    'orin-nx': {
        (False, False, 'x86_64'): {
            "test_cycle": "SSRCSP-C221",
            "env_name": "[A] Orin-Nx X86_64"
        },
        (False, False, 'aarch64'): {
            "test_cycle": "SSRCSP-C220",
            "env_name": "[A] Orin-Nx Aarch64"
        },
        (False, True, 'x86_64'): {
            "test_cycle": "SSRCSP-C238",
            "env_name": "[A] Orin-Nx Secure Boot X86_64"
        },
        (False, True, 'aarch64'): {
            "test_cycle": "SSRCSP-C237",
            "env_name": "[A] Orin-Nx Secure Boot Aarch64"
        },
    },
    'darp11': {
        (True, True,   'x86_64'): {
            "test_cycle": "SSRCSP-C216",
            "env_name": "[A] Darter Pro Installer Secure Boot"
        },
        (True, False,  'x86_64'): {
            "test_cycle": "SSRCSP-C218",
            "env_name": "[A] Darter Pro Installer"
        },
        (False, True,  'x86_64'): {
            "test_cycle": "SSRCSP-C217",
            "env_name": "[A] Darter Pro Secure Boot"
        },
        (False, False, 'x86_64'): {
            "test_cycle": "SSRCSP-C219",
            "env_name": "[A] Darter Pro"
        },
    },
    'lenovo-x1':{
        (True, True,   'x86_64'): {
            "test_cycle": "SSRCSP-C213",
            "env_name": "[A] Lenovo-X1 Installer Secure Boot"
        },
        (True, False,  'x86_64'):{
            "test_cycle": "SSRCSP-C214",
            "env_name": "[A] Lenovo-X1 Installer"
        },
        (False, True,  'x86_64'): {
            "test_cycle": "SSRCSP-C212",
            "env_name": "[A] Lenovo-X1 Secure Boot"
        },
        (False, False, 'x86_64'): {
            "test_cycle": "SSRCSP-C226",
            "env_name": "[A] Lenovo-X1"
        },
    }
}
NIGHTLY_SUMMARY_CASE = "SSRCSP-T526"
NIGHTLY_SUMMARY_CYCLE = "SSRCSP-C230"
JENKINS_JOB_URL_PREFIX = "https://ci-prod.vedenemo.dev/job"
ZEPHYR_EXECUTION_LINK = "https://jira.tii.ae/secure/Tests.jspa#/testPlayer/testExecution/"
NIGHTLY_BUILD_HEADER = f"Jenkins {JenkinsContext.NIGHTLY_JOB_NAME} build: "

class ZephyrListener:
    """Robot Framework listener for saving results to Jira Zephyr"""
    ROBOT_LIBRARY_SCOPE = "GLOBAL"
    ROBOT_LISTENER_API_VERSION = 3

    def __init__(self):
        self.zephyr = Zephyr()
        self.nightly_failures = []
        self.failed_tests_execution_ids = {}

    def start_suite(self, suite, result):
        if result.parent is None:
            self.nightly_failures.clear()

    def end_suite(self, suite, result):
        if result.has_setup and result.setup.status == 'FAIL':
            self.record_nightly_failure(result.setup)
        if result.has_teardown and result.teardown.status == 'FAIL':
            self.record_nightly_failure(result.teardown)
        if (
            result.parent is None
            and self.zephyr.connected
            and JenkinsContext().is_regression_run()
            and JenkinsContext().is_triggered_by_nightly()
        ):
            self.send_nightly_summary()

    def output_file(self, path):
        with TemporaryDirectory() as tmpdir:
            for failed_test in self.failed_tests_execution_ids:
                log_path = Path(tmpdir) / f"{failed_test}.html"
                execution_id = self.failed_tests_execution_ids[failed_test]
                ResultWriter(path).write_results(
                    test=failed_test,
                    log=log_path,
                    report=None,
                    statusrc=False,
                )
                self.zephyr.attach_test_result_file(execution_id=execution_id, file_path=log_path)

    def get_target(self):
        job_env_var = BuiltIn().get_variable_value("${JOB}")
        if not job_env_var:
            raise ValueError("JOB env variable is missing or empty")

        device_type_env_var = BuiltIn().get_variable_value("${DEVICE_TYPE}")
        if not device_type_env_var:
            raise ValueError("DEVICE_TYPE env variable is missing or empty")

        return self.parse_target(job_env_var, device_type_env_var)

    def _get_data_from_test_cycle_map(self):
        target = self.get_target()
        device = target['device']
        secure_boot = target['secure boot']
        installer = target['installer']
        aarch = target['aarch']
        return target_to_cycle_map[device][(installer, secure_boot, aarch)]

    def get_test_cycle(self):
        """Getting test cycle for saving results"""
        return self._get_data_from_test_cycle_map()['test_cycle']

    def get_zephyr_env_name(self):
        """Getting test cycle for saving results"""
        return self._get_data_from_test_cycle_map()['env_name']

    def find_zephyr_tag(self, tags):
        """Getting test tag from tags section"""
        for tag in tags:
            if tag.startswith('SP-T'):
                return "SSRC"+tag

    def end_test(self, test: TestCase, result: TestResult):
        """Code executed after each test to save its result to Zephyr"""
        execution_id = None
        try:
            if self.zephyr.connected:
                zephyr_tag = self.find_zephyr_tag(result.tags)
                status = robot_status_to_zephyr[result.status]
                test_cycle = self.get_test_cycle()
                env_name = self.get_zephyr_env_name()
                if test_cycle and zephyr_tag:
                    logger.debug(
                        f"Saving test results to Zephyr.\n Test name: {test.name}\n Test tag: {zephyr_tag}\n Test Cycle: {test_cycle}\n")
                    execution = self.zephyr.create_test_result(
                        test_run_key=test_cycle, test_case_key=zephyr_tag, status=status,
                        comment=self.get_message_for_result(result), env_name=env_name)
                    execution_id = execution['id']

                    if result.status != "PASS":
                        self.failed_tests_execution_ids[test.longname] = execution_id
                else:
                    logger.error(f"Failed to save test results to Zephyr.\n Test name: {test.name}\n Test tag: {zephyr_tag}\n Test Cycle: {test_cycle}\n")
        except Exception as exc:
            logger.error(f"Failed to save test results to Zephyr.\n Test name: {test.name}\n with Exception: {exc}")
        finally:
            self.record_nightly_test_failure(result, execution_id)

    def parse_device(self, device_type):
        if 'darter' in device_type:
            return 'darp11'

        if ('lenovo-x1' in device_type) or ('x1-sec-boot' in device_type):
            return 'lenovo-x1'

        if 'orin-nx' in device_type or device_type == 'nx-sec-boot':
            return 'orin-nx'

        if 'orin-agx' in device_type or device_type == 'agx-sec-boot':
            return 'orin-agx'

        if 'agx-64' in device_type:
            return 'orin-agx64'

    def parse_target(self, job_target, device_type):
        structured_target = {
            'device': self.parse_device(device_type),
            'secure boot': 'sec-boot' in device_type,
            'installer': True if 'installer' in job_target else False,
            'aarch': 'aarch64' if 'aarch64' in job_target else 'x86_64'
        }

        return structured_target

    def get_name_for_failure(self, result: TestResult | KeywordResult):
        if isinstance(result, TestResult):
            return result.longname
        else:
            scope = 'Test' if isinstance(result.parent, TestResult) else 'Suite'
            return f"{scope} {result.type.lower()}: {result.name} ({result.parent.longname})"

    def get_zephyr_link(self, execution_id):
        return f'<a href="{ZEPHYR_EXECUTION_LINK}{execution_id}" target="_blank" rel="noopener noreferrer">Zephyr Execution,</a> '

    def get_message_for_result(self, result: TestResult | KeywordResult):
        """Format the result's name, log link and message as HTML for Zephyr."""
        name = self.get_name_for_failure(result)
        log_link = self.get_link_in_log(result)
        failure_message = '<br>'.join(escape(result.message).splitlines())
        title = (
            f'<a href="{escape(log_link, quote=True)}" target="_blank" '
            f'rel="noopener noreferrer">{escape(name)}</a>'
        )
        return f"<b>{title}</b>: {failure_message}"

    def get_link_in_log(self, result: TestResult = None):
        """Return the Jenkins log URL, optionally pointing to a test or its failure."""
        build_id = BuiltIn().get_variable_value("${BUILD_ID}")
        if not build_id:
            logger.warn("Cannot create HTML log link: BUILD_ID Robot variable is missing or empty")
            return None
        # if result is None it returns just link to the log, useful for passed runs
        anchor = self.get_log_anchor(result) if result is not None else ''
        return (
            f"{JENKINS_JOB_URL_PREFIX}/{JenkinsContext.HW_TEST_JOB_NAME}/{build_id}/artifact/"
            f"Robot-Framework/test-suites/regression/log.html{anchor}"
        )

    def get_log_anchor(self, result: TestResult):
        """Return the failed keyword's log anchor, falling back to the test."""
        target_id = result.id
        if result.status == 'FAIL':
            target_id = self.get_failed_keyword_id(result) or target_id
        return f"#{target_id}"

    def get_failed_keyword_id(self, result):
        """Return the first innermost failed keyword's HTML log anchor.

        Walk the final result in execution order, skipping successful subtrees
        so that handled failures do not become the reported failure location.
        """
        if getattr(result, 'status', None) != 'FAIL':
            return None
        children = []
        if getattr(result, 'has_setup', False):
            children.append(result.setup)
        children.extend(getattr(result, 'body', ()))
        children.extend(getattr(result, 'branches', ()))
        if getattr(result, 'has_teardown', False):
            children.append(result.teardown)
        for child in children:
            keyword_id = self.get_failed_keyword_id(child)
            if keyword_id:
                return keyword_id
        if isinstance(result, KeywordResult):
            return result.id
        return None

    def send_nightly_summary(self):
        upstream_build_id = int(BuiltIn().get_variable_value("${UPSTREAM_BUILD_ID}"))
        latest_result = self.zephyr.get_latest_test_result(NIGHTLY_SUMMARY_CASE)
        previous_message = (latest_result or {}).get('comment') or ''
        previous_build_id = self.get_upstream_build_id_from_comment(previous_message)
        message = self.get_nightly_summary_message()

        if previous_build_id == upstream_build_id:
            self.zephyr.update_test_result(
                test_run_key=NIGHTLY_SUMMARY_CYCLE, test_case_key=NIGHTLY_SUMMARY_CASE,
                comment=f"{previous_message}<br><br>{message}",
            )
        else:
            nightly_url = f"{JENKINS_JOB_URL_PREFIX}/{JenkinsContext.NIGHTLY_JOB_NAME}/{upstream_build_id}/"
            header = (
                f"{NIGHTLY_BUILD_HEADER}{upstream_build_id}"
                f'<br><a href="{nightly_url}" target="_blank" rel="noopener noreferrer">'
                'Open nightly build</a>'
            )
            self.zephyr.create_test_result(
                test_run_key=NIGHTLY_SUMMARY_CYCLE, test_case_key=NIGHTLY_SUMMARY_CASE,
                status=ZephyrTestStatuses.PASS, comment=f"{header}<br><br>{message}",
            )

    def get_upstream_build_id_from_comment(self, comment: str) -> int | None:
        first_line = comment.partition('<br>')[0]
        build_id = first_line.removeprefix(NIGHTLY_BUILD_HEADER)
        if build_id != first_line and build_id.isascii() and build_id.isdecimal():
            return int(build_id)
        return None

    def record_nightly_test_failure(self, result: TestResult, execution_id):
        if result.status != 'FAIL':
            return
        suite = result.parent
        while suite is not None:
            if suite.has_setup and suite.setup.status == 'FAIL':
                return
            suite = suite.parent
        if result.has_setup and result.setup.status == 'FAIL':
            self.record_nightly_failure(result.setup, execution_id)
            if result.has_teardown and result.teardown.status == 'FAIL':
                self.record_nightly_failure(result.teardown, execution_id)
        else:
            self.record_nightly_failure(result, execution_id)

    def record_nightly_failure(self, result: TestResult | KeywordResult, execution_id=None):
        # Robot Framework clears keyword results after listener callbacks.
        zephyr_link = self.get_zephyr_link(execution_id) if execution_id else ''
        message = self.get_message_for_result(result)
        self.nightly_failures.append(zephyr_link+message)

    def get_nightly_summary_message(self):
        """Format target details and failures collected during this run as HTML."""
        target = self.get_target()
        device_info = ' '.join([
            f"{escape(str(target['device']).upper())}<br>",
            f"Secure Boot: {target['secure boot']},",
            f"Installer: {target['installer']},",
            f"Architecture: {escape(target['aarch'])}",
        ])
        failures = "No failed tests."
        if self.nightly_failures:
            failures = '<ul>' + ''.join(f'<li>{failure}</li>' for failure in self.nightly_failures) + '</ul>'
        log_link = self.get_link_in_log()
        run_link = ''
        if log_link:
            run_link = (
                f'<a href="{escape(log_link, quote=True)}" target="_blank" '
                'rel="noopener noreferrer">Full Run log</a><br><br>'
            )
        return (
            f"<b><u>{device_info}</u></b><br><br>"
            f"{run_link}"
            f"<b>Run failures:</b><br>{failures}"
        )
