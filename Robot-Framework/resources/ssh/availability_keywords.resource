# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       SSH connectivity and device availability keywords.

Library             SSHLibrary
Resource            ../network/ping_keywords.resource
Resource            ../serial_keywords.resource
Resource            command_keywords.resource


*** Keywords ***
Check If Device Is Up
    [Tags]    robot:recursive-stop-on-failure
    [Arguments]    ${retry}=100s
    ${ssh_status}        Try To Check Ssh On Device  retry=${retry}  interval=${PING_SPACING}s
    ${serial_status}     Run Keyword If   not ${ssh_status}    Try To Check Serial On Device    range=3x

    Set Global Device Availability Variables     ${ssh_status}   ${serial_status}

Check If Device Is Available
    [Arguments]     ${retry}=5x   ${action}=${EMPTY}
    Check If Device Is Up    retry=${retry}
    ${extra_log}    Set Variable If   '${action}'!='${EMPTY}'   after ${action}    for tests
    IF    ${IS_AVAILABLE} == False
        FAIL    The device is not available via SSH or serial ${extra_log}.
    ELSE IF  "${CONNECTION_TYPE}" == "serial"
        Try To Recover SSH Connection Via Serial   ${extra_log}
    ELSE
        Log     Device is available ${extra_log}.   console=True
    END
    Switch to vm     ${NET_VM}

Try To Recover SSH Connection Via Serial
    [Documentation]    Restart net-vm via serial to try to recover SSH connection.
    ...                This keyword will fail even when connection is restored.
    [Arguments]        ${extra_log}
    Log    SSH is unavailable after reboot. Restarting net-vm via serial to try to recover.    console=True
    TRY
        Run Command On Serial    systemctl restart ${NETVM_SERVICE}    sudo=${True}    timeout=20
        Close All Connections
        Check If Device Is Up    retry=60s
        Switch to vm    ${NET_VM}
    EXCEPT    AS    ${error}
        Log     Could not recover SSH by restarting net-vm: ${error}    console=True
        FAIL    The device is available only via serial ${extra_log}, but SSH is required.
    ELSE
        Log Error   SSH recovery   SSH unavailable after device reboot, restored after restarting net-vm via serial
        FAIL        Device was only available via serial ${extra_log}, but SSH recovered when net-vm was restarted via serial.
    END

Try To Check Ssh On Device
    [Tags]    robot:recursive-stop-on-failure
    [Arguments]    ${retry}   ${interval}    ${ssh_timeout}=50s
    ${ssh_status}       Set Variable    ${False}
    Set Global Variable    ${BOOT_PING_TIME}    ${EMPTY}
    TRY
        Wait Until Keyword Succeeds     ${retry}    ${interval}
        ...      Run Keywords
        ...         Run Keyword If      ${UART_CAPTURE_ACTIVE}           Drain Serial Output    save_output=${True}
        ...             completion_marker=ghaf-host login:  AND
        ...         Verify Ping Host And Save Time    ${DEVICE_IP_ADDRESS}             console_log=${True}
        Wait Until Ssh Is Ready On Device   ${DEVICE_IP_ADDRESS}    timeout=${ssh_timeout}

        ${ssh_status}       Set Variable    ${True}
        Log    Device is available via SSH    console=True
    EXCEPT   AS    ${exc}
        Log    Device is not available via SSH, failed with an exception:\n ${exc}!     console=True
    END
    RETURN    ${ssh_status}

Verify Ping Host And Save Time
    [Arguments]    ${hostname}    ${timeout}=${PING_SPACING}    ${console_log}=${False}
    Verify Ping Host    ${hostname}    timeout=${timeout}    console_log=${console_log}
    ${ping_time}    Get Variable Value    ${BOOT_PING_TIME}    ${EMPTY}
    IF    not $ping_time
        ${ping_time}    Get Time    epoch
        Set Global Variable    ${BOOT_PING_TIME}    ${ping_time}
    END

Set Global Device Availability Variables
    [Arguments]    ${ssh_status}    ${serial_status}
    IF    ${ssh_status}
        Set Global Variable        ${IS_AVAILABLE}       True
        Set Global Variable        ${CONNECTION_TYPE}    ssh
    ELSE IF    ${serial_status}
        Set Global Variable        ${IS_AVAILABLE}       True
        Set Global Variable        ${CONNECTION_TYPE}    serial
        Set Global Variable    ${UART_CAPTURE_ACTIVE}    ${False}
    ELSE
        Set Global Variable        ${IS_AVAILABLE}       False
        Set Global Variable        ${CONNECTION_TYPE}    ${None}

        Log    Device is not available neither via ssh nor serial    console=True
    END
