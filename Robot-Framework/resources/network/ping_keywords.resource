# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Network connectivity keywords.

Library             Process
Resource            interface_keywords.resource


*** Keywords ***
Ping Host
    [Documentation]    Ping the given hostname once and return boolean result
    [Arguments]        ${hostname}  ${timeout}=${PING_SPACING}
    ${ping_output}     Run Process   ping ${hostname} -c 1 -W ${timeout}   shell=True
    ${received}        Evaluate    '1 received' in $ping_output.stdout
    RETURN    ${received}

Verify Ping Host
    [Arguments]    ${hostname}    ${expected_status}=${True}   ${timeout}=${PING_SPACING}    ${console_log}=${False}
    ${received_status}     Ping Host            hostname=${hostname}    timeout=${timeout}
    Run Keyword If         ${console_log}       Log      Ping ${hostname}... Status: ${received_status}     console=True
    Should Be Equal        ${received_status}   ${expected_status}    Ping status was ${received_status}, expected ${expected_status}

Wait For Device Going Offline
    [Arguments]    ${hostname}   ${timeout}=15s     ${ping_timeout}=${PING_SPACING}
    ${log_message}      Set Variable      Device failed to go offline: still pingable after ${timeout}.
    Wait Until Keyword Succeeds    ${timeout}  2s  Verify Ping Host     hostname=${hostname}    expected_status=${False}    timeout=${ping_timeout}
    ${log_message}      Set Variable      Device is not pingable: offline.
    [Teardown]    Log     ${log_message}    console=True

Verify shutdown via network
    [Documentation]    Check ping and port 22 until device stops responding both.
    ...                "Connection refused" is NOT considered as powered off.
    [Arguments]        ${iterations}=60    ${required_down_count}=3
    ${start_time}      Get Time        epoch
    ${down_count}    Set Variable    0
    FOR    ${i}    IN RANGE    ${iterations}
        ${ping}    Run Process    ping    ${DEVICE_IP_ADDRESS}    -c1    -W    1    timeout=3s
        Log        rc ${ping.rc} \n${ping.stdout}
        IF    ${ping.rc} == 1
            Sleep    ${PING_SPACING}
            ${nc}    Run Process    nc    -zvw1    ${DEVICE_IP_ADDRESS}    22    stderr=STDOUT    shell=False
            Log      rc ${nc.rc} \n${nc.stdout}
            IF    ${nc.rc} == 1
                ${down_count}    Evaluate    int(${down_count}) + 1
                Log    Down count: ${down_count}    console=True
            ELSE
                ${down_count}    Set Variable    0
            END
        ELSE
            ${down_count}    Set Variable    0
        END
        IF    ${down_count} >= ${required_down_count}
            Log       Device at ${DEVICE_IP_ADDRESS} didn't respond to ${required_down_count} consecutive ping/nc cycles.    console=True
            ${time}   BuiltIn.Get Time    epoch
            RETURN    ${time}
        END
        Sleep    ${PING_SPACING}
    END
    ${diff}    Evaluate    int(time.time()) - int(${start_time})
    Fail       Device at ${DEVICE_IP_ADDRESS} still responds after ${diff} seconds.

Check Network Availability
    [Documentation]    Checks ${host} availability using ping
    ...                Passes when actual result matches ${expected_result}, otherwise fails
    ...                ${interface} can be: 'wifi', 'eth', 'None' (no -I), or a specific
    ...                system interface name (e.g. wlp0s5f0, eth0, enp0s8)
    [Arguments]    ${host}  ${expected_result}=True  ${range}=5  ${limit_freq}=${True}  ${interface}=None
    Log            Checking network ${host} availability, expected: ${expected_result}  console=True
    IF  $interface == 'wifi' or $interface == 'eth'
        ${if}     Get Interface name      ${interface}
        Should Not Be Empty       ${if}   Could not get interface name
        ${cmd}    Set Variable    ping -I ${if} ${host} -c 1 -W 1
    ELSE IF  $interface == 'None'
        ${cmd}    Set Variable    ping ${host} -c 1 -W 1
    ELSE
        ${cmd}    Set Variable    ping -I ${interface} ${host} -c 1 -W 1
    END
    ${availability}    Set Variable    False
    FOR   ${i}   IN RANGE  ${range}
        ${availability}     Run Keyword And Return Status   Run Command    ${cmd}
        IF  ${limit_freq}   Sleep   ${PING_SPACING}
        IF  ${availability} == ${expected_result}
            IF   ${availability}
                Log   ${host} is available  console=True
            ELSE
                Log   ${host} is unavailable  console=True
            END
            RETURN
        END
    END
    FAIL    Expected availability of ${host}: ${expected_result}, in fact: ${availability}
