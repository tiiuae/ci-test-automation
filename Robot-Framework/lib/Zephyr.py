# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

import os
import requests
import urllib3
from robot.api import logger
from http import HTTPStatus
from pathlib import Path

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)

class ZephyrError(Exception):
    pass

class ZephyrTestStatuses:
    """Container for supported Zephyr Scale Plugin test statuses"""
    NOT_EXECUTED = 'Not Executed'
    IN_PROGRESS = 'In Progress'
    PASS = 'Pass'
    FAIL = 'Fail'
    BLOCKED = 'Blocked'

class Zephyr:
    """Class for integration with Zephyr Scale Plugin"""
    connected: bool
    zephyr_api: str
    project_key: str
    test_statuses = ZephyrTestStatuses

    def __init__(self, project_key="SSRCSP", jira_link="https://jira.tii.ae"):
        """ Initialize Zephyr Scale API client."""
        self.token = os.getenv("JIRA_TOKEN")
        self.jira_link = jira_link

        self.zephyr_api = f"{self.jira_link}/rest/atm/1.0"
        self.project_key = project_key
        self.headers = {
            "Authorization": f"Bearer {self.token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        }

        self.check_connection()

    def check_connection(self):
        """Check connection to Zephyr Scale."""
        try:
            if not self.jira_link:
                raise ZephyrError("No jira link found")

            if not self.token:
                raise ZephyrError("No token found")

            self.get_testcases(query=f'projectKey = "{self.project_key}"', maxResults=1 )
            logger.console("Successfully connected to Zephyr")
            self.connected = True

        except Exception as exc:
            logger.warn(f"Failed to connect to Zephyr!\n Trying to do test request, but failed with an error:\n {exc}")
            self.connected = False

    def check_http_status(self, resp, error_message, *expected_statuses):
        """Validate HTTP response status code."""
        if resp.status_code not in expected_statuses:
            raise ZephyrError(f"{error_message}\nHTTP Status Code: {resp.status_code} {resp.text}")

    def _request(self, method, endpoint, error_message, expected_statuses, **kwargs):
        """Send a Zephyr API request using a fresh session and return JSON."""
        with requests.Session() as session:
            session.headers.update(self.headers)
            session.verify = False
            resp = session.request(method, url=f"{self.zephyr_api}/{endpoint}", **kwargs)
            self.check_http_status(resp, error_message, *expected_statuses)
            if resp.status_code == HTTPStatus.NOT_FOUND:
                return None
            return resp.json()

    def get_testcases(self, query, maxResults=200, startAt=0):
        """
        Search Zephyr Scale test cases.

        Further description of query parameter copied from
            https://support.smartbear.com/zephyr-scale-server/api-docs/v1/, /testcase/search GET section

        query: A query to filter Test Cases. The query syntax is similar to the JIRA JQL.

        Available fields: projectKey, key, name, status, priority, component, folder, estimatedTime, labels, owner and
            custom fields. When filtering by custom fields, the field name must be quoted.
        Available operators: =, >, >=, <, <=, IN
        For Single and Multi Choice custom fields, operator "=" is not supported, use "IN" instead
        Available logical operators: AND
        """
        payload = {
            "query": query,
            "maxResults": maxResults,
            "startAt": startAt
        }
        return self._request(
            "GET",
            "testcase/search",
            error_message=f"Failed to find test cases.\n Query: {query}",
            expected_statuses=(HTTPStatus.OK,),
            params=payload,
        )

    def get_latest_test_result(self, test_case_key: str):
        """Return the last result for a test case, or None if it has no results or does not exist."""
        return self._request(
            "GET",
            f"testcase/{test_case_key}/testresult/latest",
            error_message=f"Failed to get latest test result.\n Test Case: {test_case_key}\n",
            expected_statuses=(HTTPStatus.OK, HTTPStatus.NOT_FOUND),
        )

    def attach_test_result_file(self, execution_id: int, file_path: Path) -> None:
        url = f"{self.zephyr_api}/testresult/{execution_id}/attachments"
        with file_path.open("rb") as attachment:
            response = requests.post(
                url,
                headers={"Authorization": self.headers["Authorization"]},
                files={"file": (file_path.name, attachment)},
                timeout=30,
                verify=False,
                allow_redirects=False,
            )
        self.check_http_status(
            response,
            f"Failed to attach file to test result {execution_id}.",
            HTTPStatus.OK, HTTPStatus.CREATED, HTTPStatus.NO_CONTENT,
        )

    def update_test_result(self, test_run_key: str, test_case_key: str, comment=None, actual_end_date=None):
        """Update the last result's comment and optional end date, preserving its status."""
        payload = {"comment": comment}
        if actual_end_date is not None:
            payload['actualEndDate'] = actual_end_date
        return self._request(
            "PUT",
            f"testrun/{test_run_key}/testcase/{test_case_key}/testresult",
            error_message=(
                f"Failed to update test result.\n"
                f" Test Cycle: {test_run_key}\n"
                f" Test Case: {test_case_key}\n"
            ),
            expected_statuses=(HTTPStatus.OK,),
            json=payload,
        )

    def create_test_result(
            self,
            test_run_key: str,
            test_case_key: str,
            status: str,
            comment = "",
            env_name=None,
            actual_end_date=None
    ):
        """
        Create a test result for a test case inside a test cycle.

        POST /testrun/{run}/testcase/{case}/testresult

        test_run_key == test_cycle_key: Zephyr API uses 'test run' naming in the URL, but in the GUI it's 'test cycle'.
        """

        payload = {
            "status": status,
            "comment": comment
        }
        if actual_end_date is not None:
            payload['actualEndDate'] = actual_end_date
        if env_name is not None:
            payload["environment"] = env_name
        return self._request(
            "POST",
            f"testrun/{test_run_key}/testcase/{test_case_key}/testresult",
            error_message=(
                f"Failed to create test result.\n"
                f" Test Cycle: {test_run_key}\n"
                f" Test Case: {test_case_key}\n"
                f" Status: {status}\n"
            ),
            expected_statuses=(HTTPStatus.CREATED, HTTPStatus.OK),
            json=payload,
        )
