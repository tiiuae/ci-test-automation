# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Testing target device bootup time.

Library             Collections
Library             DateTime
Resource            ../../resources/boot_time_keywords.resource
Resource            ../../resources/device_control.resource
Resource            ../../resources/measurement_keywords.resource
Resource            ../../resources/performance_data_processing.resource
Resource            ../../resources/performance_keywords.resource
Resource            ../../resources/serial_keywords.resource
Resource            ../../resources/setup_keywords.resource
Resource            ../../resources/ssh_keywords.resource
Variables           ../../lib/performance_thresholds.py

Suite Teardown      Close All Connections
Test Teardown       Boot Time Test Teardown

Test Tags           boot-time


*** Variables ***
${PING_TIMEOUT}            180
${SEARCH_TIMEOUT}          60
${SHUTDOWN_POWER_LIMIT}    1500
${SHUTDOWN_VERIFIED}       ${False}
${WAIT_BEFORE_POWER_ON}    30


*** Test Cases ***
Measure Soft Boot Time
    [Documentation]  Measure how long it takes to device to boot up with soft reboot
    [Tags]           SP-T403  lenovo-x1  dell-7330
    Soft Reboot Device
    Get Boot times

Measure Shutdown Time
    [Documentation]  Measure how long it takes to device to shut down with software shutdown
    [Tags]           SP-T83  lenovo-x1  darter-pro  dell-7330  orin-agx  orin-agx-64  orin-nx  lab-only
    Get Shutdown Time
    [Teardown]       Shutdown Time Teardown

Measure Hard Boot Time
    [Documentation]  Measure how long it takes to device to boot up with hard reboot
    [Tags]           SP-T399  lenovo-x1  darter-pro  dell-7330  lab-only
    Reboot Laptop
    Get Boot times                plot_name=Hard Boot Times

Measure Orin Soft Boot Time
    [Documentation]  Measure how long it takes to device to boot up with soft reboot
    [Tags]           SP-T404  orin-agx  orin-agx-64  orin-nx
    Soft Reboot Device  check_iterations=60
    Get Time To Ping

Measure Orin Hard Boot Time
    [Documentation]  Measure how long it takes to device to boot up with hard reboot
    [Tags]           SP-T400  orin-agx  orin-agx-64  orin-nx  lab-only
    Reboot Orin
    Get Time To Ping              plot_name=Hard Boot Times


*** Keywords ***
Get Shutdown Time
    [Arguments]  ${plot_name}=Shutdown Times
    IF    "${SERIAL_PORT}" == "NONE"
        Skip    Serial port is not defined, skipping the test
    END

    ${use_power_measurement}    Start Shutdown Power Measurement

    Soft Shutdown Device
    ${shutdown_start_time}    Get Time    epoch
    ${shutdown_time}          Measure Device Shutdown Duration    start_time=${shutdown_start_time}

    ${shutdown_time_power}    Set Variable    ${nan}
    IF  ${use_power_measurement}
        ${shutdown_time_power}    Measure Power Shutdown Duration    ${shutdown_start_time}
    END

    Set Test Variable             ${SHUTDOWN_VERIFIED}    ${True}
    Save Shutdown Time Results    ${plot_name}  ${use_power_measurement}  ${shutdown_time}  ${shutdown_time_power}

Save Shutdown Time Results
    [Arguments]    ${plot_name}    ${use_power_measurement}    ${shutdown_time}    ${shutdown_time_power}
    &{final_results}              Create Dictionary
    Set To Dictionary             ${final_results}  shutdown_time  ${shutdown_time}
    Set To Dictionary             ${final_results}  shutdown_time_power  ${shutdown_time_power}
    Check Result Validity         ${final_results}
    &{statistics}                 Save Boot time Data   ${TEST NAME}  ${final_results}
    IF  ${use_power_measurement}
        Sleep                     5
        Generate power plot       ${BUILD_ID}_shutdown   ${TEST NAME}
        Stop recording power
    END
    Log  <img src="${DEVICE}_${TEST NAME}.png" alt="${plot_name}" width="1200">    HTML
    Determine Test Status         ${statistics}  inverted=1
    IF  ${use_power_measurement}
        ${measurement_diff}      Evaluate    abs(${shutdown_time_power} - ${shutdown_time})
        ${diff_msg}              Catenate
        ...                      Shutdown time by power differs ${measurement_diff} sec from serial, expected <= 10 sec
        Should Be True           ${measurement_diff} <= 10    msg=${diff_msg}
    END

Start Shutdown Power Measurement
    Start power measurement    ${BUILD_ID}_shutdown    timeout=300
    ${use_power_measurement}   Set Variable If    $SSH_MEASUREMENT != '${EMPTY}'    ${True}    ${False}
    RETURN    ${use_power_measurement}

Measure Power Shutdown Duration
    [Arguments]    ${start_time}
    Connect to measurement agent
    ${shutdown_time_epoch}    Detect when power went low    ${BUILD_ID}_shutdown
    ${shutdown_time}    Evaluate    int(${shutdown_time_epoch}) - int(${start_time})
    Log    Shutdown time by power measured: ${shutdown_time}    console=True
    RETURN    ${shutdown_time}

Wait Until Power Is Low
    [Arguments]           ${measurement_id}
    ${retro_interval}     Set Variable  3
    WHILE  True   limit=180 seconds
        ${end_time}        Get current timestamp
        ${end_time_epoch}  Get Time    epoch
        Get power record   ${measurement_id}.csv    use_switch=${True}
        ${start_time}      DateTime.Add Time To Date   ${end_time}   -${retro_interval} seconds
        ...                exclude_millis=yes
        TRY
            ${mean_power}     Calculate average power over interval
            ...               ${measurement_id}  ${start_time}  ${end_time}
            Log               Measured power: ${mean_power}mW   console=True
            IF  ${mean_power} < ${SHUTDOWN_POWER_LIMIT}
                RETURN        ${end_time}    ${end_time_epoch}
            END
        EXCEPT
            Log    Ignoring invalid measured power sample    console=True
        END
        Sleep  0.5
    END

Detect when power went low
    [Documentation]       Detect the moment of power off more accurately by iterating backwards
    [Arguments]           ${measurement_id}
    ${coarse_end_time}    ${coarse_end_epoch}    Wait Until Power Is Low    ${measurement_id}
    ${scan_interval}      Set Variable    2
    ${step_back}          Set Variable    1
    ${last_low_power_time}   Set Variable    ${coarse_end_time}
    ${last_low_power_epoch}  Set Variable    ${coarse_end_epoch}
    ${scan_end_time}      Set Variable    ${coarse_end_time}
    ${scan_end_epoch}     Set Variable    ${coarse_end_epoch}
    WHILE  True   limit=60 seconds
        ${scan_start_time}    DateTime.Add Time To Date   ${scan_end_time}   -${scan_interval} seconds
        ...                   exclude_millis=yes
        TRY
            ${mean_power}     Calculate average power over interval
            ...               ${measurement_id}  ${scan_start_time}  ${scan_end_time}
            Log               Backward scan power: ${mean_power}mW   console=True
            IF  ${mean_power} < ${SHUTDOWN_POWER_LIMIT}
                ${last_low_power_time}   Set Variable    ${scan_end_time}
                ${last_low_power_epoch}  Set Variable    ${scan_end_epoch}
                ${scan_end_time}      DateTime.Add Time To Date   ${scan_end_time}   -${step_back} seconds
                ...                   exclude_millis=yes
                ${scan_end_epoch}     Evaluate    int(${scan_end_epoch}) - int(${step_back})
            ELSE
                RETURN                 ${last_low_power_epoch}
            END
        EXCEPT
            RETURN                     ${last_low_power_epoch}
        END
    END

Boot Time Test Teardown
    IF  $test_status=='FAIL'
        Hard Reboot Device And Connect
        Switch to vm          ${HOST}
        Run Command   journalctl -b-1
    ELSE IF  ${IS_LAPTOP}
        Login to laptop
    ELSE
        Ensure Robot sudoers is installed in all VMs
    END

Shutdown Time Teardown
    Close All Connections
    Delete All Ports
    Set Global Variable    ${UART_CAPTURE_ACTIVE}    ${False}
    Sleep  10
    IF  "${SERIAL_PORT}" == "NONE"
        Log To Console    Skipping device reboot because test was skipped before shutdown
    ELSE IF  ${IS_LAPTOP} and ${SHUTDOWN_VERIFIED}
        Turn Laptop On and Connect
    ELSE
        Hard Reboot Device And Connect
    END
