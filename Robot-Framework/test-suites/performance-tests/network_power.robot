# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Network load power consumption tests

Library             ../../lib/NetworkPowerMeasurements.py
Library             Collections
Library             OperatingSystem
Library             Process
Library             String
Resource            ../../config/variables.robot
Resource            ../../resources/measurement_keywords.resource
Resource            ../../resources/ssh_keywords.resource

Suite Setup         Run Keywords    Check Network Power Iperf Server Variables
...                 AND             Ensure balanced power profile


*** Variables ***
${MIRROR_BENCH_ITERATIONS}       1
${NETWORK_POWER_MIRROR_STATE}    ${EMPTY}
${NETWORK_POWER_INTERFACE}       ${EMPTY}
${LOCAL_IPERF_SERVER}            ${EMPTY}
${MIRROR_BENCH_IPERF_SERVER}     ${EMPTY}
${IPERF_SERVER_CONNECTION}       ${EMPTY}
${IPERF_SERVER_STARTED}          ${False}
${IPERF_SERVER_LOCK_FILE}        /tmp/robot-network-power-iperf.lock
${IPERF_SERVER_LOCK_ACQUIRED}    ${False}


*** Test Cases ***
Measure Physical Power During Mirror Network Load
    [Documentation]    Measure external power during idle, verified mirroring ON/OFF iperf loads, and idle after.
    [Tags]             network-load-power  lab-only
    [Setup]            Require Power Measurement Agent

    Set Test Variable    ${MIRROR_BENCH_WINDOW}    180
    Set Network Power Timeouts
    Prepare Network Power Iperf Server
    Prepare Network Power Load

    Start Required Power Measurement    ${BUILD_ID}-mirror-network-load    timeout=${POWER_LOG_TIMEOUT}
    Log Clock Offset

    Set timestamp    physical_idle_start    exclude_millis=no
    Wait                ${MIRROR_BENCH_WINDOW}
    Set timestamp    physical_idle_end    exclude_millis=no

    Run Mirror Bench And Measure Load Window
    ...    physical_mirroring_on_start
    ...    physical_mirroring_on_end
    ...    physical_mirroring_off_start
    ...    physical_mirroring_off_end
    ...    physical_mirror_bench_end

    Set timestamp    physical_idle_after_start    exclude_millis=no
    Wait                ${MIRROR_BENCH_WINDOW}
    Set timestamp    physical_idle_after_end    exclude_millis=no

    ${plot_events}    ${physical_idle_start}    ${physical_idle_end}
    ...    ${physical_idle_after_start}    ${physical_idle_after_end}
    ...    Validate Network Power Timeline
    ...    ${physical_idle_start}    ${physical_idle_end}
    ...    ${physical_idle_after_start}    ${physical_idle_after_end}

    Get power record    ${BUILD_ID}-mirror-network-load.csv
    Plot Network Power Results    ${plot_events}    ${LOGGED_PARAMS_DIR}${BUILD_ID}-mirror-network-load.csv
    ${idle_before_power}    Calculate average power over interval
    ...                 ${BUILD_ID}-mirror-network-load
    ...                 ${physical_idle_start}
    ...                 ${physical_idle_end}
    ${mirroring_on_power}    Calculate average power over interval
    ...                 ${BUILD_ID}-mirror-network-load
    ...                 ${physical_mirroring_on_start}
    ...                 ${physical_mirroring_on_end}
    ${mirroring_off_power}    Calculate average power over interval
    ...                 ${BUILD_ID}-mirror-network-load
    ...                 ${physical_mirroring_off_start}
    ...                 ${physical_mirroring_off_end}
    ${idle_after_power}    Calculate average power over interval
    ...                 ${BUILD_ID}-mirror-network-load
    ...                 ${physical_idle_after_start}
    ...                 ${physical_idle_after_end}
    Log                 Physical idle before average power: ${idle_before_power} mW    console=True
    Log                 Physical iperf mirroring on average power: ${mirroring_on_power} mW    console=True
    Log                 Physical iperf mirroring off average power: ${mirroring_off_power} mW    console=True
    Log                 Physical idle after average power: ${idle_after_power} mW    console=True
    [Teardown]         Physical Power Test Teardown

Measure BAT0 Power During Mirror Network Load
    [Documentation]    Measure BAT0 power during idle and verified mirroring ON/OFF iperf loads.
    ...                This test case if meant for local reference measurement only when external power measurement
    ...                equipment is not available.
    ...                To be run on battery, charger unplugged (otherwise bat0 does not represent power consumption)
    [Tags]             network-load-bat0
    [Setup]            Require BAT0 Discharging

    Set Test Variable    ${MIRROR_BENCH_WINDOW}    180
    Set Network Power Timeouts
    Prepare Network Power Iperf Server
    Prepare Network Power Load

    Start BAT0 power logging    timeout=${POWER_LOG_TIMEOUT}    overwrite=true
    Log Clock Offset

    Set timestamp    bat0_idle_start    exclude_millis=no
    Wait                ${MIRROR_BENCH_WINDOW}
    Set timestamp    bat0_idle_end    exclude_millis=no

    Run Mirror Bench And Measure Load Window
    ...    bat0_mirroring_on_start
    ...    bat0_mirroring_on_end
    ...    bat0_mirroring_off_start
    ...    bat0_mirroring_off_end
    ...    bat0_mirror_bench_end

    Set timestamp    bat0_idle_after_start    exclude_millis=no
    Wait                ${MIRROR_BENCH_WINDOW}
    Set timestamp    bat0_idle_after_end    exclude_millis=no

    Switch to vm    ${HOST}
    ${plot_events}    ${bat0_idle_start}    ${bat0_idle_end}
    ...    ${bat0_idle_after_start}    ${bat0_idle_after_end}
    ...    Validate Network Power Timeline
    ...    ${bat0_idle_start}    ${bat0_idle_end}
    ...    ${bat0_idle_after_start}    ${bat0_idle_after_end}

    Kill process by name    bat0_power_logger    True    ${False}
    SSHLibrary.Get File    /tmp/bat0_power_logger.csv    ${LOGGED_PARAMS_DIR}bat0_power_logger.csv
    Plot Network Power Results    ${plot_events}    ${LOGGED_PARAMS_DIR}bat0_power_logger.csv    1000
    ${idle_before_power}      Calculate BAT0 average power over interval    ${bat0_idle_start}    ${bat0_idle_end}
    ${mirroring_on_power}     Calculate BAT0 average power over interval
    ...                       ${bat0_mirroring_on_start}
    ...                       ${bat0_mirroring_on_end}
    ${mirroring_off_power}    Calculate BAT0 average power over interval
    ...                       ${bat0_mirroring_off_start}
    ...                       ${bat0_mirroring_off_end}
    ${idle_after_power}       Calculate BAT0 average power over interval
    ...                       ${bat0_idle_after_start}
    ...                       ${bat0_idle_after_end}
    Log                       BAT0 idle before average power: ${idle_before_power} mW    console=True
    Log                       BAT0 iperf mirroring on average power: ${mirroring_on_power} mW    console=True
    Log                       BAT0 iperf mirroring off average power: ${mirroring_off_power} mW    console=True
    Log                       BAT0 idle after average power: ${idle_after_power} mW    console=True
    [Teardown]         BAT0 Power Test Teardown


*** Keywords ***
Set Network Power Timeouts
    [Documentation]    Allow 60s per iperf phase and another 60s for setup and measurement overhead.
    ${mirror_bench_timeout}     Evaluate    int($MIRROR_BENCH_WINDOW) + 60
    ${iperf_server_timeout}     Evaluate    int($MIRROR_BENCH_WINDOW) + 2 * $mirror_bench_timeout + 60
    ${power_log_timeout}        Evaluate    2 * int($MIRROR_BENCH_WINDOW) + 2 * $mirror_bench_timeout + 60
    Set Test Variable    ${MIRROR_BENCH_TIMEOUT}     ${mirror_bench_timeout}
    Set Test Variable    ${IPERF_SERVER_TIMEOUT}     ${iperf_server_timeout}
    Set Test Variable    ${POWER_LOG_TIMEOUT}        ${power_log_timeout}

Start Required Power Measurement
    [Arguments]    ${id}    ${timeout}=240
    Start power measurement    ${id}    timeout=${timeout}
    IF  $SSH_MEASUREMENT=='${EMPTY}'
        SKIP    Power measurement agent is not available.
    END

Require BAT0 Discharging
    Switch to vm    ${HOST}
    TRY
        ${battery_status}     Run Command    cat /sys/class/power_supply/BAT0/status
    EXCEPT
        SKIP    BAT0 power supply is not available.
    END
    ${battery_status}     Strip String    ${battery_status}
    IF  '${battery_status}' != 'Discharging'
        SKIP    BAT0 status is ${battery_status}; run this test without charger connected.
    END

Prepare Network Power Load
    Should Be Equal As Integers    ${MIRROR_BENCH_ITERATIONS}    1
    ...    Network power tests require exactly one ON/OFF pair.
    Switch to vm    ${NET_VM}
    ${state}    Run Command    systemctl is-active ids-mirror    rc_match=skip
    Should Match Regexp    ${state}    ^(active|inactive)$
    Set Test Variable    ${NETWORK_POWER_MIRROR_STATE}    ${state}
    Run Command    command -v iperf3
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}'
        ${server}    Run Command    printf '%s' "$SSH_CONNECTION" | cut -d ' ' -f 1
        Should Not Be Empty    ${server}    Cannot determine Robot runner address for local iperf3 server.
        Set Test Variable    ${MIRROR_BENCH_IPERF_SERVER}    ${server}
        ${probe}    Run Process    iperf3    -c    ${server}    -t    1    -b    1M
        ...    timeout=10s    on_timeout=kill
        IF  ${probe.rc} != 0
            Start Process    iperf3    -s    -B    ${server}    alias=network-power-iperf-server
            ...    stdout=${OUTPUT_DIR}/network-power-iperf-server.log    stderr=STDOUT
            Sleep    1s
            ${running}    Process.Is Process Running    network-power-iperf-server
            Should Be True    ${running}    Could not start local iperf3 server; check port 5201.
        END
    END
    ${server}    Evaluate    shlex.quote($MIRROR_BENCH_IPERF_SERVER)    modules=shlex
    ${route}    Run Command    ip -j route get ${server}
    ${interface}    Evaluate    shlex.quote(json.loads($route)[0]['dev'])    modules=json,shlex
    Set Test Variable    ${NETWORK_POWER_INTERFACE}    ${interface}
    Set Network Power Mirroring    active

Set Network Power Mirroring
    [Arguments]    ${state}
    Switch to vm    ${NET_VM}
    ${action}    Set Variable If    '${state}' == 'active'    start    stop
    ${previous_log_level}    Set Log Level    NONE
    TRY
        Run Command    systemctl ${action} ids-mirror    sudo=True
    FINALLY
        Set Log Level    ${previous_log_level}
    END
    Verify Network Power Mirroring    ${state}

Verify Network Power Mirroring
    [Arguments]    ${expected}
    ${state}    Run Command    systemctl is-active ids-mirror    rc_match=skip
    Should Be Equal    ${state}    ${expected}    Unexpected mirroring service state.
    IF  '${NETWORK_POWER_INTERFACE}' != '${EMPTY}'
        Run Command    tc -s filter show dev ${NETWORK_POWER_INTERFACE} ingress
        ${filters}    Run Command    tc -s filter show dev ${NETWORK_POWER_INTERFACE} egress
        IF  '${expected}' == 'active'
            Should Match Regexp    ${filters}    (?i)mirred.*mirror to device mirror
        ELSE
            Should Not Match Regexp    ${filters}    (?i)mirred.*mirror to device mirror
        END
    END

Log Clock Offset
    [Documentation]    Check synchronization of clocks once; otherwise rely on lab NTP synchronization.
    TRY
        ${before}    DateTime.Get Current Date    UTC    result_format=epoch
        ${remote}    Run Command    date +%s.%N    timeout=5
        ${after}    DateTime.Get Current Date    UTC    result_format=epoch
        Log Network Power Clock Offset    ${remote}    ${before}    ${after}
    EXCEPT    AS    ${message}
        Log    Could not read power recorder clock: ${message}    WARN
    END

Run Mirror Bench And Measure Load Window
    [Arguments]
    ...    ${mirroring_on_start_timestamp}
    ...    ${mirroring_on_end_timestamp}
    ...    ${mirroring_off_start_timestamp}
    ...    ${mirroring_off_end_timestamp}
    ...    ${bench_end_timestamp}=${EMPTY}
    ${safe_test_name}    Replace String    ${TEST NAME}    ${SPACE}    _
    ${bench_dir}    Set Variable    ${OUTPUT_DIR}/mirror-bench/${safe_test_name}
    Create Directory    ${bench_dir}
    ${on_start}    ${on_end}    Run Network Power Iperf Phase    on    active    ${bench_dir}
    ${off_start}    ${off_end}    Run Network Power Iperf Phase    off    inactive    ${bench_dir}
    Set Test Variable    ${${mirroring_on_start_timestamp}}    ${on_start}
    Set Test Variable    ${${mirroring_on_end_timestamp}}    ${on_end}
    Set Test Variable    ${${mirroring_off_start_timestamp}}    ${off_start}
    Set Test Variable    ${${mirroring_off_end_timestamp}}    ${off_end}
    Set Network Power Mirroring    active
    IF  '${bench_end_timestamp}' != '${EMPTY}'
        Set timestamp    ${bench_end_timestamp}    exclude_millis=no
    END

Run Network Power Iperf Phase
    [Documentation]    Save actual iperf3 rates and exclude uncertain command startup/shutdown from power windows.
    ...    Preserve timestamp precision internally and warn about timing discrepancies.
    [Arguments]    ${phase}    ${state}    ${bench_dir}
    Set Network Power Mirroring    ${state}
    ${server}    Evaluate    shlex.quote($MIRROR_BENCH_IPERF_SERVER)    modules=shlex
    ${before}    DateTime.Get Current Date    UTC    result_format=epoch
    ${out}    ${err}    ${rc}    Execute Command
    ...    timeout ${MIRROR_BENCH_TIMEOUT} iperf3 -c ${server} -t ${MIRROR_BENCH_WINDOW} -i 1 -J
    ...    timeout=${MIRROR_BENCH_TIMEOUT}
    ...    return_stderr=True    return_rc=True
    ${after}    DateTime.Get Current Date    UTC    result_format=epoch
    OperatingSystem.Create File    ${bench_dir}/iperf-${phase}.json    ${out}
    OperatingSystem.Create File    ${bench_dir}/iperf-${phase}.stderr    ${err}
    Should Be Equal As Integers    ${rc}    0    iperf3 mirroring ${phase} failed: ${err}
    Verify Network Power Mirroring    ${state}
    ${start}    ${end}    ${sent}    ${received}    Record Network Power Iperf
    ...    ${bench_dir}/iperf-${phase}.json    ${phase}    ${before}    ${after}    ${MIRROR_BENCH_WINDOW}
    Log    Iperf mirroring ${phase}: validated power window ${start} to ${end} UTC
    ...    console=True
    Log    Iperf mirroring ${phase}: sender ${sent} Mbps; receiver ${received} Mbps
    ...    console=True
    RETURN    ${start}    ${end}

Plot Network Power Results
    [Arguments]    ${plot_events}    ${power_file}    ${divider}=1
    ${safe_test_name}    Replace String    ${TEST NAME}    ${SPACE}    _
    ${name}    Set Variable    network_power_${safe_test_name}
    Plot Network Power Measurements    ${LOGGED_PARAMS_DIR}${name}.csv    ${PLOT_DIR}${name}.png
    ...    ${plot_events}    ${power_file}    ${divider}
    Log    <img src="${REL_PLOT_DIR}${name}.png" alt="Power and measured iperf3 rates" width="1200">    HTML

Restore Network Power Mirroring
    IF  '${NETWORK_POWER_MIRROR_STATE}' != '${EMPTY}'
        Set Network Power Mirroring    ${NETWORK_POWER_MIRROR_STATE}
    END

Prepare Network Power Iperf Server
    Set Suite Variable    ${IPERF_SERVER_LOCK_ACQUIRED}    ${False}
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}'
        Log    Using local Robot runner iperf3 server; TCP 5201 must already be allowed.    console=True
        Set Suite Variable    ${MIRROR_BENCH_IPERF_SERVER}    ${EMPTY}
        RETURN
    END
    Connect To Dedicated Iperf Server
    Skip If Dedicated Iperf Server Is Reserved
    Acquire Dedicated Iperf Server Lock
    Open Dedicated Iperf Server Port
    Start Dedicated Iperf Server
    Set Suite Variable    ${MIRROR_BENCH_IPERF_SERVER}    ${TEST_SERVER_IP}

Skip If Dedicated Iperf Server Is Reserved
    Switch Connection    ${IPERF_SERVER_CONNECTION}
    ${lock_value}     Execute Command    cat ${IPERF_SERVER_LOCK_FILE} 2>/dev/null || echo 0
    ${lock_value}     Strip String    ${lock_value}
    IF  '${lock_value}' == '1'
        SKIP    Dedicated iperf server ${TEST_SERVER_IP}:5201 is locked by another network power test run.
    END

Acquire Dedicated Iperf Server Lock
    Switch Connection    ${IPERF_SERVER_CONNECTION}
    Execute Command      echo 1 > ${IPERF_SERVER_LOCK_FILE}
    Set Suite Variable   ${IPERF_SERVER_LOCK_ACQUIRED}    ${True}

Check Network Power Iperf Server Variables
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}'
        RETURN
    END
    TRY
        Require Dedicated Iperf Server Variables
    EXCEPT    AS    ${message}
        SKIP    ${message}
    END

Require Dedicated Iperf Server Variables
    ${previous_log_level}     Set Log Level    NONE
    ${server_ip}             Check variable availability    TEST_SERVER_IP
    ${server_login}          Check variable availability    LOGIN_SERVER
    ${server_password}       Check variable availability    PASSWORD_SERVER
    Set Log Level            ${previous_log_level}
    IF  not ${server_ip}
        FAIL    TEST_SERVER_IP is not defined. Set LOCAL_IPERF_SERVER to use the Robot runner instead.
    END
    IF  not ${server_login} or not ${server_password}
        FAIL    LOGIN_SERVER or PASSWORD_SERVER is not defined for the dedicated iperf server.
    END

Connect To Dedicated Iperf Server
    ${connection}     Open Connection    ${TEST_SERVER_IP}    prompt=$    timeout=15
    Login            username=${LOGIN_SERVER}    password=${PASSWORD_SERVER}
    Set Suite Variable    ${IPERF_SERVER_CONNECTION}    ${connection}

Open Dedicated Iperf Server Port
    Switch Connection    ${IPERF_SERVER_CONNECTION}
    ${out}    ${err}    ${rc}     Execute Command
    ...    iptables -I INPUT -p tcp --dport 5201 -j ACCEPT
    ...    sudo=True
    ...    sudo_password=${PASSWORD_SERVER}
    ...    return_stderr=True
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}    0    Failed to open TCP 5201 on iperf server: ${err}

Start Dedicated Iperf Server
    Switch Connection    ${IPERF_SERVER_CONNECTION}
    ${out}    ${err}    ${rc}     Execute Command
    ...    pgrep -f "[i]perf3.*-[s]"
    ...    return_stderr=True
    ...    return_rc=True
    IF  ${rc} == 0
        Log    Reusing iperf3 server on ${TEST_SERVER_IP}:5201    console=True
        Set Suite Variable    ${IPERF_SERVER_STARTED}    ${False}
        RETURN
    END
    ${server_command}     Set Variable    timeout ${IPERF_SERVER_TIMEOUT} iperf3 -s
    Execute Command    nohup nix-shell -p iperf3 --run '${server_command}' > /tmp/robot-iperf3-server.log 2>&1 &
    Wait Until Keyword Succeeds    60s    2s    Check Dedicated Iperf Server Running
    Set Suite Variable    ${IPERF_SERVER_STARTED}    ${True}

Check Dedicated Iperf Server Running
    ${out}    ${err}    ${rc}     Execute Command
    ...    pgrep -f "[i]perf3.*-[s]"
    ...    return_stderr=True
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}    0    Failed to start iperf3 server: ${err}

Close Dedicated Iperf Server
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}' or '${IPERF_SERVER_CONNECTION}' == '${EMPTY}'
        RETURN
    END
    TRY
        Switch Connection    ${IPERF_SERVER_CONNECTION}
        Close Dedicated Iperf Server Port
        IF  ${IPERF_SERVER_STARTED}
            Execute Command    pkill -f "[i]perf3.*-[s]"
        END
        IF  ${IPERF_SERVER_LOCK_ACQUIRED}
            Execute Command    echo 0 > ${IPERF_SERVER_LOCK_FILE}
        END
    EXCEPT    AS    ${error}
        Log    Close Dedicated Iperf Server failed: ${error}    console=True
    END

Close Dedicated Iperf Server Port
    ${out}    ${err}    ${rc}     Execute Command
    ...    iptables -D INPUT -p tcp --dport 5201 -j ACCEPT
    ...    sudo=True
    ...    sudo_password=${PASSWORD_SERVER}
    ...    return_stderr=True
    ...    return_rc=True
    IF  ${rc} != 0
        Log    TCP 5201 cleanup on iperf server skipped or failed: ${err}    console=True
    END

Calculate BAT0 average power over interval
    [Arguments]    ${start_time}    ${end_time}
    Save measurement interval
    ...    bat0_power_logger.csv
    ...    '${start_time}'
    ...    '${end_time}'
    ...    bat0_power_interval.csv
    ...    ${False}
    ...    1000
    ${mean_power}     Mean power    bat0_power_interval.csv
    RETURN            ${mean_power}

Physical Power Test Teardown
    Run Keyword And Continue On Failure    Restore Network Power Mirroring
    Run Keyword And Ignore Error    Terminate Process    network-power-iperf-server
    Stop recording power
    Close Dedicated Iperf Server
    Close All Connections

BAT0 Power Test Teardown
    Run Keyword And Continue On Failure    Restore Network Power Mirroring
    Run Keyword And Ignore Error    Terminate Process    network-power-iperf-server
    TRY
        Switch to vm    ${HOST}
        Kill process by name    bat0_power_logger    True    ${False}
    EXCEPT    AS    ${error}
        Log    BAT0 logger cleanup failed on ${HOST}: ${error}    console=True
        Log    BAT0 logger will anyway terminate soon due to internal timeout    console=True
    END
    Close Dedicated Iperf Server
    Close All Connections
