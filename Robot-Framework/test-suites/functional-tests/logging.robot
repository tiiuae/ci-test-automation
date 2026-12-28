# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Testing logging

Library             ../../lib/helper_functions.py
Library             ../../lib/JenkinsContext.py
Library             Collections
Library             DateTime
Library             OperatingSystem
Resource            ../../resources/device_control.resource
Resource            ../../resources/logging_keywords.resource
Resource            ../../resources/measurement_keywords.resource
Resource            ../../resources/network/ping_keywords.resource
Resource            ../../resources/service_keywords.resource
Resource            ../../resources/ssh.resource

Suite Setup         Logging Suite Setup

Test Tags           logging  pre-merge  bat  lenovo-x1  darter-pro  dell-7330  orin-agx  orin-agx-64  orin-nx


*** Variables ***
${TEST_LOG}           log_check_${BUILD_ID}
${LOG_RECEIVER}       ghaf-journal-receiver.service
${LOG_SENDER}         systemd-journal-upload.service


*** Test Cases ***
Logging service is running in all VMs
    [Documentation]    Check that logging service is running in every VM
    [Tags]             SP-T458
    FOR  ${vm}  IN  @{VM_LIST}
        TRY
            Switch to vm   ${vm}
            IF   '${vm}' == '${ADMIN_VM}'
                ${service}    Set Variable    ${LOG_RECEIVER}
            ELSE
                ${service}    Set Variable    ${LOG_SENDER}
            END
            Verify service status  range=5  service=${service}  expected_state=active  expected_substate=running
        EXCEPT    AS    ${error_message}
            Log   ${error_message}
            Run Keyword And Continue On Failure   FAIL    Logging service is not running in ${vm}: ${error_message}
        END
    END

Alloy is running in admin-vm
    [Documentation]    Verify that alloy is running in admin-vm
    [Tags]             SP-T459
    [Setup]            Switch to vm   ${ADMIN_VM}
    Run Keyword And Continue On Failure   Verify service status  range=5  service=alloy.service    expected_state=active  expected_substate=running
    [Teardown]         Reboot Orin if ssh connection dropped

Log sealing service is running in all VMs
    [Documentation]    Check that log sealing service is running in all VMs
    [Tags]             SP-T374
    FOR  ${vm}  IN  @{VM_LIST}
        TRY
            Switch to vm   ${vm}
            Verify service status  range=5  service=logseald-producer.service  expected_state=active  expected_substate=running
        EXCEPT    AS    ${error_message}
            Log   ${error_message}
            Run Keyword And Continue On Failure   FAIL    Log sealing service not running in ${vm}: ${error_message}
        END
    END

Log sealer services are running in admin-vm
    [Documentation]    Verify that admin-vm runs log sealer services required for log verification
    [Tags]             SP-T375
    Switch to vm   ${ADMIN_VM}
    Run Keyword And Continue On Failure   Verify service status  range=5  service=logseald-sealer.service   expected_state=active  expected_substate=running
    Run Keyword And Continue On Failure   Verify service status  range=5  service=logseald-sealer.socket    expected_state=active  expected_substate=running

Verify log sealing in all VMs
    [Documentation]   Verify that log sealing works in all VMs
    ...               All VMs are tested at the same time to save time
    [Tags]            SP-T353
    &{seals_before}        Create Dictionary
    @{vms_with_baseline}   Create List
    @{failures}            Create List

    Log    Saving the amount of sealed logs in every VM    console=True
    FOR  ${vm}  IN  @{VM_LIST}
        TRY
            ${seal_count}        Get number of sealed logs   ${vm}
            Set To Dictionary    ${seals_before}             ${vm}=${seal_count}
            Append To List       ${vms_with_baseline}        ${vm}
        EXCEPT    AS    ${error}
            Append To List    ${failures}   Failed to get initial seal count from ${vm}: ${error}
        END
    END

    Log   Creating new logs in every VM   console=True
    Create logs in all VMs    log=log_sealing_check_${BUILD_ID}

    Log    Checking that every VM has new sealed logs   console=True
    FOR  ${vm}  IN  @{vms_with_baseline}
        ${seal_count}    Get From Dictionary    ${seals_before}    ${vm}
        TRY
            ${seals_after}    Wait Until Keyword Succeeds    10x    1s    Get increased number of sealed logs    ${vm}    ${seal_count}
            Log    Sealed logs in ${vm}: ${seal_count} -> ${seals_after}   console=True
        EXCEPT    AS    ${error}
            Append To List    ${failures}    Log sealing verification failed in ${vm}: ${error}
        END
    END
    Should Be Empty    ${failures}    Log sealing failures: ${failures}

Verify log sealer in admin-vm
    [Documentation]  Verify that log sealer is working in admin-vm
    [Tags]           SP-T376
    ${seal_count}    Get number of sealed logs   ${ADMIN_VM}   sealer=True
    Create logs in all VMs    log=log_sealer_check_${BUILD_ID}
    ${seals_after}   Wait Until Keyword Succeeds    10x    1s    Get increased number of sealed logs    ${ADMIN_VM}    ${seal_count}   sealer=True
    Log              Sealer logs in ${ADMIN_VM}: ${seal_count} -> ${seals_after}   console=True

Check Grafana logs
    [Documentation]  Check that all virtual machines are sending logs to Grafana
    [Tags]           SP-T172  lab-only
    Switch to vm       ${ADMIN_VM}
    Check Network Availability    8.8.8.8   limit_freq=${False}
    ${id}              Get Actual Device ID
    Set Suite Variable  ${device_id}    ${id}
    Skip If Grafana Unreachable
    Run Keyword And Continue On Failure   Create logs in all VMs   log=${TEST_LOG}
    Sleep              5
    ${failed_vms_check_1}   Check Logs Are Available   ${id}  since=3m  word=${TEST_LOG}
    ${check_status}         Run Keyword And Return Status    Should Be Empty   ${failed_vms_check_1}
    IF  not ${check_status}
        Run Keyword And Ignore Error   Save logging logs from VMs    ${failed_vms_check_1}
        ${since_boot}  Get Time Since Last Boot
        ${failed_vms_check_2}   Check Logs Are available   ${id}   since=${since_boot}s
        ${check_status}         Run Keyword And Return Status    Should Be Empty   ${failed_vms_check_2}
        IF  ${check_status}
            Log Error   Rate limit    Log forwarding stopped for these VMs: ${failed_vms_check_1}
            ${error_message}    Catenate    SEPARATOR=\n
            ...    Log forwarding stopped for these VMs: ${failed_vms_check_1}
            ...    Verified that log forwarding was working some time after boot for all VMs
            Skip If Nightly Fail Instead    ${error_message}    reason_to_skip=Known issue: SSRCSP-8202
        ELSE
            Remove Values From List    ${failed_vms_check_1}    @{failed_vms_check_2}
            ${error_message}    Catenate    SEPARATOR=\n
            ...    Log forwarding was working after boot but failed at this test for these VMs: ${failed_vms_check_1}
            ...    Failed to find any logs since last boot for these VMs: ${failed_vms_check_2}
            Skip If Nightly Fail Instead    ${error_message}    reason_to_skip=Known issue: SSRCSP-8202
        END
    END

Check logging rate
    [Documentation]    Check that host or vms are not creating too much logs and save the result to history.
    [Tags]             SP-T359  SP-T359-1  -pre-merge
    Check logging rate against history    ${TEST NAME}    save_history=${True}

Check logging rate preview
    [Documentation]    Check that host or vms are not creating too much logs without saving the result to history.
    [Tags]             SP-T359  SP-T359-2  -bat  -regression
    Check logging rate against history    Check logging rate    save_history=${False}


*** Keywords ***
Logging Suite Setup
    @{VM_LIST}               Get VM list  with_host=True
    Set Suite Variable       @{VM_LIST}

Check Logs Are Available
    [Documentation]  Check if logs are available from each VM in Grafana
    ...              Without ${word} argument the keyword tries to find any logs
    [Arguments]      ${id}  ${since}=600s  ${word}=${EMPTY}
    ${failed_vms}    Create List
    FOR  ${vm}  IN  @{VM_LIST}
        IF  $word=='${EMPTY}'
            ${status}  Check VM Log on Grafana   ${id}   ${vm}   ${since}
        ELSE
            ${status}  Check VM Log on Grafana   ${id}   ${vm}   ${since}   log_entry=${word}
        END

        IF  $status == ${False}
            Append To List    ${failed_vms}    ${vm}
        END
    END
    RETURN  ${failed_vms}

Create logs in all VMs
    [Documentation]    Create a logger log in all VMs
    [Arguments]        ${log}
    FOR  ${vm}  IN  @{VM_LIST}
        TRY
            Switch to vm   ${vm}
            Run Command  logger --priority=user.info "${log}"
            Wait Until Keyword Succeeds    3x    0.5s   Run Command    journalctl --since "1 minute ago" | grep "${log}"
        EXCEPT    AS    ${error_message}
            Log   ${error_message}
            Run Keyword And Continue On Failure    FAIL   Log was not created in ${vm}
        END
    END

Save logging logs from VMs
    [Arguments]    ${failed_vms}
    FOR    ${vm}    IN    @{failed_vms}
        Switch to vm    ${vm}
        IF    '${vm}' == '${ADMIN_VM}'
            ${service}    Set Variable    ${LOG_RECEIVER}
        ELSE
            ${service}    Set Variable    ${LOG_SENDER}
        END
        Log    Collecting journalctl output from ${vm}    console=True
        Run Command    journalctl -b -u ${service}
        Run Command    journalctl -b
    END

Check logging rate against history
    [Arguments]    ${history_test_name}    ${save_history}=${True}
    ${check_interval}          Set Variable   60
    ${entry_limit}             Set Variable   150
    ${bytes_per_entry}         Set Variable   200
    ${byte_limit}              Evaluate       ${entry_limit} * ${bytes_per_entry}

    &{spam_metrics}       Create Dictionary
    &{ok_metrics}         Create Dictionary
    &{spam_logs}          Create Dictionary
    &{entry_history}      Create Dictionary
    &{byte_history}       Create Dictionary

    FOR  ${vm}  IN  @{VM_LIST}
        Set To Dictionary    ${entry_history}    ${vm}=${EMPTY}
        Set To Dictionary    ${byte_history}     ${vm}=${EMPTY}
        TRY
            Switch to vm    ${vm}    timeout=10

            # Logs from sshd-session are excluded, they are created by the ssh connections in tests
            # Logs with original_timestamp are ignored, they are delayed boot logs
            ${ignored_log_pattern}    Set Variable   sshd-session|original_timestamp

            ${byte_status}    ${byte_rate}    Run Keyword And Ignore Error
            ...    Run Command    journalctl --since "$(date -d '${check_interval} seconds ago' '+%Y-%m-%d %H:%M:%S')" | grep -vE "${ignored_log_pattern}" | wc -c | awk '{print $1}'
            ${entries_status}    ${entries}    Run Keyword And Ignore Error
            ...    Run Command    journalctl --since "${check_interval} seconds ago" | grep -vE "${ignored_log_pattern}" | wc -l
            IF  '${byte_status}' == 'PASS'
                Set To Dictionary    ${byte_history}    ${vm}=${byte_rate}
            END
            IF  '${entries_status}' == 'PASS'
                Set To Dictionary    ${entry_history}    ${vm}=${entries}
            END
            IF  '${entries_status}' == 'PASS' and '${byte_status}' == 'PASS' and (${entries} > ${entry_limit} or ${byte_rate} > ${byte_limit})
                ${recent_logs}       Run Command        journalctl --since "${check_interval} seconds ago" | grep -vE "${ignored_log_pattern}"
                Set To Dictionary    ${spam_logs}       ${vm}=${recent_logs}
                Set To Dictionary    ${spam_metrics}    ${vm}=Entries: ${entries}, Byterate: ${byte_rate}, Limit: ${entry_limit}/${byte_limit}
            ELSE IF  '${entries_status}' == 'PASS' and '${byte_status}' == 'PASS'
                Set To Dictionary    ${ok_metrics}      ${vm}=Entries: ${entries}, Byterate: ${byte_rate}, Limit: ${entry_limit}/${byte_limit}
            END
        EXCEPT    AS    ${error_message}
            Run Keyword And Continue On Failure    FAIL   Log check failed in ${vm}: ${error_message}
        END
    END

    ${ok_metrics_report}      Evaluate    '\\n'.join([f'{k}: {v}' for k, v in $ok_metrics.items()]) if $ok_metrics else 'None'
    ${spam_metrics_report}    Evaluate    '\\n'.join([f'{k}: {v}' for k, v in $spam_metrics.items()]) if $spam_metrics else 'None'
    Log                       VMs with acceptable logging rates:\n${ok_metrics_report}       console=True
    Log                       Log spamming detected in these VMs:\n${spam_metrics_report}    console=True

    IF  ${save_history}
        ${graph_entry_limit}    Evaluate    4 * ${entry_limit}
        ${graph_byte_limit}     Evaluate    ${graph_entry_limit} * ${bytes_per_entry}
        Save measurement history data    ${history_test_name}    log_entries    entries/100s    &{entry_history}    graph_value_limit=${graph_entry_limit}
        Save measurement history data    ${history_test_name}    log_byte_rate    bytes/100s    &{byte_history}    graph_value_limit=${graph_byte_limit}
    ELSE
        Preview measurement history data    ${history_test_name}    log_entries    entries/100s    &{entry_history}
        Preview measurement history data    ${history_test_name}    log_byte_rate    bytes/100s    &{byte_history}
    END
    IF  $spam_metrics
        Log            Logs from the VMs demonstrating too high logging rates
        FOR  ${vm}  ${logs}  IN  &{spam_logs}
            Log        ${vm}
            Log        ${logs}
        END
        FAIL           Too high logging rate detected\nmeas interval: ${check_interval}s\n${spam_metrics_report}
    END

Skip If Nightly Fail Instead
    [Arguments]    ${error_message}     ${reason_to_skip}
    ${is_nightly}    JenkinsContext.Is Triggered By Nightly
    IF    ${is_nightly}
        SKIP    ${reason_to_skip}\n${error_message}
    ELSE
        FAIL    ${error_message}
    END
