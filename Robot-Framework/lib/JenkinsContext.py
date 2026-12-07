# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

from robot.api import logger
from robot.libraries.BuiltIn import BuiltIn


class JenkinsContext:
    HW_TEST_JOB_NAME = "ghaf-hw-test"
    NIGHTLY_JOB_NAME = "ghaf-nightly"

    @staticmethod
    def is_regression_run():
        includes = BuiltIn().get_variable_value("${OPTIONS.include}", ())
        return any('regression' in pattern.lower() for pattern in includes)

    @staticmethod
    def is_triggered_by(upstream_project):
        actual_upstream_project = BuiltIn().get_variable_value("${UPSTREAM_PROJECT}", ())
        logger.info(f"Run was triggered: {actual_upstream_project or 'manually'}")
        return actual_upstream_project == upstream_project

    def is_triggered_by_nightly(self):
        return self.is_triggered_by(self.NIGHTLY_JOB_NAME)
