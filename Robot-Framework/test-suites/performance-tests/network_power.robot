# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Network load power consumption tests
...                 Clones Ghaf's feat/ids-vm branch for run-mirror-bench.sh, unless GHAF_REPO_PATH is provided.
...                 Each case records idle and OFF/ON comparisons, with server-interface RX/TX rates.
...                 Phase labels use received benchmark messages and are approximate; clocks rely on lab NTP.

Library             ../../lib/NetworkPowerMeasurements.py
Library             Collections
Library             OperatingSystem
Library             Process
Library             String
Resource            ../../config/variables.robot
Resource            ../../resources/measurement_keywords.resource
Resource            ../../resources/ssh_keywords.resource

# TEMPORARY: Remove the measurement-agent IP override once the Orin agent config is deployed via ghaf-infra.
Suite Setup         Run Keywords    Set Suite Variable    ${RPI_IP_ADDRESS}    172.18.9.9
...                 AND             Check Network Power Iperf Server Variables
...                 AND             Ensure balanced power profile
...                 AND             Prepare Ghaf Benchmark Checkout
Suite Teardown      Remove Ghaf Benchmark Checkout
Test Teardown       Network Power Test Teardown


*** Variables ***
${TEST_NATIVE_ETH_INTERFACE}      ${False}
${GHAF_REPO_PATH}                 ${EMPTY}
${GHAF_REPO_URL}                  https://github.com/enesoztrk/ghaf.git
${GHAF_REPO_BRANCH}               feat/ids-vm
${NETWORK_POWER_CHECKOUT_DIRECTORY}    ${EMPTY}
${MIRROR_BENCH_SCRIPT}            ${GHAF_REPO_PATH}/.claude/skills/ghaf-mirror-bench/scripts/run-mirror-bench.sh
${NETWORK_POWER_FLOW_RATE}        200
${NETWORK_POWER_SOURCE}           ${EMPTY}
${NETWORK_POWER_PROFILE}          iperf
${NETWORK_POWER_MIRROR_STATE}     ${EMPTY}
${NETWORK_POWER_INTERFACE}        ${EMPTY}
${NETWORK_POWER_CLIENT_ADDRESS}   ${EMPTY}
${NETWORK_POWER_SERVER_DIRECTORY}    ${EMPTY}
${NETWORK_POWER_RECORDING_STARTED}    ${False}
${NETWORK_POWER_OPEN_PORTS}       ${EMPTY}
${NETWORK_POWER_SERVER_SCRIPT}    ${CURDIR}/../../test-files/network_power_server.py
${LOCAL_IPERF_SERVER}             ${EMPTY}
${MIRROR_BENCH_IPERF_SERVER}       ${EMPTY}
${IPERF_SERVER_CONNECTION}        ${EMPTY}
${IPERF_SERVER_STARTED}           ${False}
${IPERF_SERVER_LOCK_FILE}         /tmp/robot-network-power-iperf.lock
${IPERF_SERVER_LOCK_ACQUIRED}     ${False}


*** Test Cases ***
Power During Iperf 50M With Noise Check
    [Tags]             network-load-bulk  network-load-matchall  network-load-power  network-power-iperf-50m-noise
    ...    lab-only
    [Setup]            Require Power Measurement Agent
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    physical    bandwidth=50M
    ...    classifier=matchall    noise_check=${True}

Power During Iperf 100M
    [Tags]             network-load-bulk  network-load-matchall  network-load-power  network-power-iperf-100m  lab-only
    [Setup]            Require Power Measurement Agent
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    physical    bandwidth=100M
    ...    classifier=matchall    noise_check=${False}

Power During Iperf 500M
    [Tags]             network-load-bulk  network-load-matchall  network-load-power  network-power-iperf-500m  lab-only
    [Setup]            Require Power Measurement Agent
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    physical    bandwidth=500M
    ...    classifier=matchall    noise_check=${False}

Power During Iperf 1G
    [Tags]             network-load-bulk  network-load-matchall  network-load-power  network-power-iperf-1g  lab-only
    [Setup]            Require Power Measurement Agent
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    physical    bandwidth=1G
    ...    classifier=matchall    noise_check=${False}

Power During Short HTTP And TLS Flows
    [Tags]             network-load-http  network-load-matchall  network-load-power  network-load-tls
    ...    network-power-http-tls  lab-only
    [Setup]            Require Power Measurement Agent
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    short-flows,short-tls-flows    physical    bandwidth=${EMPTY}
    ...    classifier=matchall    noise_check=${False}

Power During Iperf 500M With Selective Mirroring
    [Tags]             network-load-bulk  network-load-power  network-load-selective  network-power-iperf-500m-selective
    ...    lab-only
    [Setup]            Require Power Measurement Agent
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    physical    bandwidth=500M
    ...    classifier=deployed    noise_check=${False}

BAT0 Power During Iperf 50M With Noise Check
    [Tags]             network-load-bat0  network-load-bulk  network-load-matchall  network-power-bat0-iperf-50m-noise
    [Setup]            Require BAT0 Discharging
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    bat0    bandwidth=50M
    ...    classifier=matchall    noise_check=${True}

BAT0 Power During Iperf 100M
    [Tags]             network-load-bat0  network-load-bulk  network-load-matchall  network-power-bat0-iperf-100m
    [Setup]            Require BAT0 Discharging
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    bat0    bandwidth=100M
    ...    classifier=matchall    noise_check=${False}

BAT0 Power During Iperf 500M
    [Tags]             network-load-bat0  network-load-bulk  network-load-matchall  network-power-bat0-iperf-500m
    [Setup]            Require BAT0 Discharging
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    bat0    bandwidth=500M
    ...    classifier=matchall    noise_check=${False}

BAT0 Power During Iperf 1G
    [Tags]             network-load-bat0  network-load-bulk  network-load-matchall  network-power-bat0-iperf-1g
    [Setup]            Require BAT0 Discharging
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    bat0    bandwidth=1G
    ...    classifier=matchall    noise_check=${False}

BAT0 Power During Short HTTP And TLS Flows
    [Tags]             network-load-bat0  network-load-http  network-load-matchall  network-load-tls
    ...    network-power-bat0-http-tls
    [Setup]            Require BAT0 Discharging
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    short-flows,short-tls-flows    bat0    bandwidth=${EMPTY}
    ...    classifier=matchall    noise_check=${False}

BAT0 Power During Iperf 500M With Selective Mirroring
    [Tags]             network-load-bat0  network-load-bulk  network-load-selective
    ...    network-power-bat0-iperf-500m-selective
    [Setup]            Require BAT0 Discharging
    Set Test Variable    ${MIRROR_BENCH_WINDOW}    120
    Measure Network Power    iperf    bat0    bandwidth=500M
    ...    classifier=deployed    noise_check=${False}


*** Keywords ***
Prepare Ghaf Benchmark Checkout
    IF  '${GHAF_REPO_PATH}' == '${EMPTY}'
        ${directory}    Evaluate    tempfile.mkdtemp(prefix='robot-network-power-ghaf-')    modules=tempfile
        Set Suite Variable    ${NETWORK_POWER_CHECKOUT_DIRECTORY}    ${directory}
        Set Suite Variable    ${GHAF_REPO_PATH}    ${directory}/ghaf
        ${result}    Run Process    git    clone    --depth    1    --single-branch
        ...    --branch    ${GHAF_REPO_BRANCH}    ${GHAF_REPO_URL}    ${GHAF_REPO_PATH}
        ...    timeout=5min    on_timeout=kill
        Should Be Equal As Integers    ${result.rc}    0    Ghaf clone failed: ${result.stderr}
    END
    Set Suite Variable    ${MIRROR_BENCH_SCRIPT}
    ...    ${GHAF_REPO_PATH}/.claude/skills/ghaf-mirror-bench/scripts/run-mirror-bench.sh
    OperatingSystem.File Should Exist    ${MIRROR_BENCH_SCRIPT}

Remove Ghaf Benchmark Checkout
    IF  '${NETWORK_POWER_CHECKOUT_DIRECTORY}' != '${EMPTY}'
        OperatingSystem.Remove Directory    ${NETWORK_POWER_CHECKOUT_DIRECTORY}    recursive=True
        Set Suite Variable    ${NETWORK_POWER_CHECKOUT_DIRECTORY}    ${EMPTY}
    END

Measure Network Power
    [Arguments]    ${profile}    ${source}=physical    ${bandwidth}=${EMPTY}
    ...    ${classifier}=matchall    ${noise_check}=${False}
    Set Test Variable    ${NETWORK_POWER_SOURCE}    ${source}
    Set Test Variable    ${NETWORK_POWER_PROFILE}    ${profile}
    ${ports}    Configure Network Power Profile    ${profile}    ${NETWORK_POWER_FLOW_RATE}
    Set Test Variable    ${NETWORK_POWER_SERVER_PORTS}    ${ports}
    ${safe_name}    Replace String    ${TEST NAME}    ${SPACE}    _
    Set Test Variable    ${NETWORK_POWER_BENCH_DIR}    ${OUTPUT_DIR}/mirror-bench/${safe_name}
    Set Test Variable    ${NETWORK_POWER_RECORD_ID}    ${BUILD_ID}-${safe_name}
    OperatingSystem.Create Directory    ${NETWORK_POWER_BENCH_DIR}
    Set Network Power Timeouts    ${noise_check}
    Prepare Network Power Load
    Prepare Network Power Server
    IF  '${source}' == 'physical'
        Start Required Power Measurement    ${NETWORK_POWER_RECORD_ID}    timeout=${POWER_LOG_TIMEOUT}
        Set Test Variable    ${NETWORK_POWER_POWER_FILE}    ${NETWORK_POWER_RECORD_ID}.csv
        Set Test Variable    ${NETWORK_POWER_POWER_DIVIDER}    1
    ELSE
        Start BAT0 power logging    timeout=${POWER_LOG_TIMEOUT}    overwrite=true
        Set Test Variable    ${NETWORK_POWER_POWER_FILE}    bat0_power_logger.csv
        Set Test Variable    ${NETWORK_POWER_POWER_DIVIDER}    1000
    END
    Set Test Variable    ${NETWORK_POWER_RECORDING_STARTED}    ${True}
    Log Clock Offset
    Set timestamp    network_idle_start    exclude_millis=no
    Wait    ${MIRROR_BENCH_WINDOW}
    Set timestamp    network_idle_end    exclude_millis=no
    Run Network Power Load Phase    off    off-before    ${bandwidth}    ${classifier}
    Run Network Power Load Phase    on    on    ${bandwidth}    ${classifier}
    IF  $noise_check
        Run Network Power Load Phase    off    off-after    ${bandwidth}    ${classifier}
    END
    Set timestamp    network_idle_after_start    exclude_millis=no
    Wait    ${MIRROR_BENCH_WINDOW}
    Set timestamp    network_idle_after_end    exclude_millis=no
    Stop Network Power Server
    ${events}    Validate Network Power Timeline
    ...    ${network_idle_start}    ${network_idle_end}    ${network_idle_after_start}    ${network_idle_after_end}
    IF  '${source}' == 'physical'
        Get power record    ${NETWORK_POWER_POWER_FILE}
    ELSE
        Switch to vm    ${HOST}
        Kill process by name    bat0_power_logger    True    ${False}
        SSHLibrary.Get File    /tmp/bat0_power_logger.csv    ${LOGGED_PARAMS_DIR}${NETWORK_POWER_POWER_FILE}
    END
    Plot Network Power Results    ${events}
    Log Network Power Average    Idle before    ${network_idle_start}    ${network_idle_end}
    ${phases}    Get Network Power Phases
    FOR    ${phase}    IN    @{phases}
        Log Network Power Average    ${phase}[label]    ${phase}[start]    ${phase}[end]
    END
    Log Network Power Average    Idle after    ${network_idle_after_start}    ${network_idle_after_end}

Log Network Power Average
    [Arguments]    ${label}    ${start}    ${end}
    ${interval}    Set Variable    ${NETWORK_POWER_RECORD_ID}-interval.csv
    Save measurement interval    ${NETWORK_POWER_POWER_FILE}    '${start}'    '${end}'
    ...    ${interval}    ${False}    ${NETWORK_POWER_POWER_DIVIDER}
    ${mean}    Mean power    ${interval}
    Log Network Power Phase Mean    ${NETWORK_POWER_SOURCE}    ${label}    ${mean}
    ...    ${NETWORK_POWER_BENCH_DIR}/server-traffic.csv    ${start}    ${end}

Set Network Power Timeouts
    [Arguments]    ${noise_check}
    ${phases}    Set Variable If    ${noise_check}    3    2
    ${mirror_bench_timeout}    Evaluate    int($MIRROR_BENCH_WINDOW) + 180
    ${power_log_timeout}    Evaluate    2 * int($MIRROR_BENCH_WINDOW) + int($phases) * $mirror_bench_timeout + 120
    ${server_timeout}    Evaluate    $power_log_timeout + 120
    Set Test Variable    ${MIRROR_BENCH_TIMEOUT}    ${mirror_bench_timeout}
    Set Test Variable    ${IPERF_SERVER_TIMEOUT}    ${server_timeout}
    Set Test Variable    ${POWER_LOG_TIMEOUT}    ${power_log_timeout}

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

Prepare Network Power Server
    ${ports}    Create List
    Set Test Variable    ${NETWORK_POWER_OPEN_PORTS}    ${ports}
    Set Test Variable    ${IPERF_SERVER_STARTED}    ${False}
    Set Test Variable    ${IPERF_SERVER_LOCK_ACQUIRED}    ${False}
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}'
        Switch to vm    ${NET_VM}
        ${server}    Run Command    printf '%s' "$SSH_CONNECTION" | cut -d ' ' -f 1
        Should Not Be Empty    ${server}    Cannot determine Robot runner address.
        Set Test Variable    ${MIRROR_BENCH_IPERF_SERVER}    ${server}
        Log    Local network power server requires TCP ports ${NETWORK_POWER_SERVER_PORTS} allowed.    console=True
        IF  'iperf' in $NETWORK_POWER_PROFILE.split(',')
            ${probe}    Run Process    iperf3    -c    ${server}    -t    1    -b    1M
            ...    timeout=10s    on_timeout=kill
            IF  ${probe.rc} != 0
                Start Process    iperf3    -s    -B    ${server}    alias=network-power-iperf-server
                ...    stdout=${NETWORK_POWER_BENCH_DIR}/iperf-server.log    stderr=STDOUT
                Sleep    1s
                ${running}    Process.Is Process Running    network-power-iperf-server
                Should Be True    ${running}    Could not start local iperf3 server on TCP 5201.
            END
        END
    ELSE
        Connect To Dedicated Iperf Server
        Skip If Dedicated Iperf Server Is Reserved
        Acquire Dedicated Iperf Server Lock
        FOR    ${port}    IN    @{NETWORK_POWER_SERVER_PORTS}
            Open Dedicated Iperf Server Port    ${port}
        END
        IF  'iperf' in $NETWORK_POWER_PROFILE.split(',')
            Start Dedicated Iperf Server
        END
        Set Test Variable    ${MIRROR_BENCH_IPERF_SERVER}    ${TEST_SERVER_IP}
    END
    Prepare Network Power Route
    Start Network Power Server

Prepare Network Power Route
    Switch to vm    ${NET_VM}
    ${native}    Convert To Boolean    ${TEST_NATIVE_ETH_INTERFACE}
    IF  ${native}
        ${interface}    Get Interface name    native-eth
        Configure Network Power Native Route    ${MIRROR_BENCH_IPERF_SERVER}    ${interface}
    END
    ${server}    Evaluate    shlex.quote($MIRROR_BENCH_IPERF_SERVER)    modules=shlex
    ${route}    Run Command    ip -j route get ${server}
    ${interface}    Evaluate    json.loads($route)[0]['dev']    modules=json
    ${address}    Evaluate    json.loads($route)[0].get('prefsrc') or json.loads($route)[0]['src']    modules=json
    Set Test Variable    ${NETWORK_POWER_INTERFACE}    ${interface}
    Set Test Variable    ${NETWORK_POWER_CLIENT_ADDRESS}    ${address}
    Log    Network load uses ${interface}, source ${address}, server ${MIRROR_BENCH_IPERF_SERVER}.    console=True

Start Network Power Server
    ${target}    Evaluate    shlex.quote($NETWORK_POWER_CLIENT_ADDRESS)    modules=shlex
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}'
        ${route}    Run Process    ip    -j    route    get    ${NETWORK_POWER_CLIENT_ADDRESS}
        Should Be Equal As Integers    ${route.rc}    0
        ${route_json}    Set Variable    ${route.stdout}
        ${directory}    Set Variable    ${NETWORK_POWER_BENCH_DIR}/server
        Set Test Variable    ${NETWORK_POWER_SERVER_DIRECTORY}    ${directory}
        OperatingSystem.Remove File    ${directory}/ready
        ${interface}    Evaluate    json.loads($route_json)[0]['dev']    modules=json
        ${python}    Evaluate    sys.executable    modules=sys
        ${server_args}    Create List    ${python}    ${NETWORK_POWER_SERVER_SCRIPT}
        ...    --bind    ${MIRROR_BENCH_IPERF_SERVER}    --directory    ${directory}
        ...    --load    ${NETWORK_POWER_PROFILE}    --timeout    ${IPERF_SERVER_TIMEOUT}
        ...    --interface    ${interface}
        IF  'short-tls-flows' in $NETWORK_POWER_PROFILE.split(',')
            ${command}    Evaluate    shlex.join(map(str, $server_args))    modules=shlex
            ${server_args}    Create List    nix-shell    -p    openssl    --run    ${command}
        END
        Start Process    @{server_args}
        ...    alias=network-power-flow-server
        ...    stdout=${NETWORK_POWER_BENCH_DIR}/flow-server.log    stderr=STDOUT
    ELSE
        Switch Connection    ${IPERF_SERVER_CONNECTION}
        ${route_json}    Run Command    ip -j route get ${target}
        ${interface}    Evaluate    shlex.quote(json.loads($route_json)[0]['dev'])    modules=json,shlex
        ${directory}    Run Command    mktemp -d /tmp/robot-network-power-server.XXXXXX
        Set Test Variable    ${NETWORK_POWER_SERVER_DIRECTORY}    ${directory}
        SSHLibrary.Put File    ${NETWORK_POWER_SERVER_SCRIPT}    ${directory}/server.py
        ${command}    Catenate
        ...    exec python3 ${directory}/server.py --bind ${MIRROR_BENCH_IPERF_SERVER}
        ...    --directory ${directory} --load ${NETWORK_POWER_PROFILE} --timeout ${IPERF_SERVER_TIMEOUT}
        ...    --interface ${interface}
        ${launch}    Catenate
        ...    nohup nix-shell -p python3 openssl --run '${command}'
        ...    > ${directory}/server.log 2>&1 < /dev/null & echo $! > ${directory}/launcher.pid
        Execute Command    ${launch}
    END
    Log    Sampling entire server interface ${interface}: RX/TX includes unrelated traffic.    console=True
    Wait Until Keyword Succeeds    60s    1s    Check Network Power Flow Server Ready

Check Network Power Flow Server Ready
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}'
        ${running}    Process.Is Process Running    network-power-flow-server
        Should Be True    ${running}    Flow server exited; inspect ${NETWORK_POWER_BENCH_DIR}/flow-server.log
        OperatingSystem.File Should Exist    ${NETWORK_POWER_SERVER_DIRECTORY}/ready
    ELSE
        Switch Connection    ${IPERF_SERVER_CONNECTION}
        Run Command    test -f ${NETWORK_POWER_SERVER_DIRECTORY}/ready    timeout=5
    END

Prepare Network Power Load
    Switch to vm    ${NET_VM}
    ${state}    Run Command    systemctl is-active ids-mirror    rc_match=skip
    Should Match Regexp    ${state}    ^(active|inactive)$
    Set Test Variable    ${NETWORK_POWER_MIRROR_STATE}    ${state}
    Run Command    command -v ids-mirror-bench
    Run Command    ids-mirror-bench --help | grep -- --phase-mode
    ${existing}    Execute Command    pgrep -f '[/]ids-mirror-bench( |$)' || true
    Should Be Empty    ${existing}    Another mirror benchmark is running on the target.
    Set Network Power Mirroring    active

Run Network Power Load Phase
    [Arguments]    ${phase}    ${name}    ${bandwidth}    ${classifier}
    Switch to vm    ${NET_VM}
    Run Network Power Benchmark    ${MIRROR_BENCH_SCRIPT}    ${DEVICE_IP_ADDRESS}
    ...    ${NETWORK_POWER_INTERFACE}    ${MIRROR_BENCH_IPERF_SERVER}    ${NETWORK_POWER_PROFILE}
    ...    ${MIRROR_BENCH_WINDOW}    ${NETWORK_POWER_FLOW_RATE}    ${bandwidth}    ${classifier}
    ...    ${phase}    ${NETWORK_POWER_BENCH_DIR}/${name}    ${MIRROR_BENCH_TIMEOUT}

Plot Network Power Results
    [Arguments]    ${events}
    ${name}    Set Variable    network_power_${NETWORK_POWER_RECORD_ID}
    Plot Network Power Measurements    ${LOGGED_PARAMS_DIR}${name}.csv    ${PLOT_DIR}${name}.png
    ...    ${events}    ${LOGGED_PARAMS_DIR}${NETWORK_POWER_POWER_FILE}    ${NETWORK_POWER_POWER_DIVIDER}
    ...    ${NETWORK_POWER_BENCH_DIR}/server-traffic.csv
    Log    <img src="${REL_PLOT_DIR}${name}.png" alt="Power and measured traffic rates" width="1200">    HTML

Restore Network Power Mirroring
    IF  '${NETWORK_POWER_MIRROR_STATE}' != '${EMPTY}'
        Set Network Power Mirroring    ${NETWORK_POWER_MIRROR_STATE}
    END

Set Network Power Mirroring
    [Arguments]    ${state}
    Switch to vm    ${NET_VM}
    ${action}    Set Variable If    '${state}' == 'active'    restart    stop
    ${previous_log_level}    Set Log Level    NONE
    TRY
        Run Command    systemctl ${action} ids-mirror    sudo=True
    FINALLY
        Set Log Level    ${previous_log_level}
    END

Network Power Test Teardown
    Run Keyword And Continue On Failure    Stop Network Power Benchmark
    Run Keyword And Continue On Failure    Restore Network Power Mirroring
    IF  ${NETWORK_POWER_RECORDING_STARTED}
        IF  '${NETWORK_POWER_SOURCE}' == 'physical'
            Run Keyword And Continue On Failure    Stop recording power
        ELSE
            Run Keyword And Ignore Error    Switch to vm    ${HOST}
            Run Keyword And Ignore Error    Kill process by name    bat0_power_logger    True    ${False}
        END
    END
    Run Keyword And Continue On Failure    Stop Network Power Server
    Run Keyword And Ignore Error    Terminate Process    network-power-iperf-server
    Run Keyword And Continue On Failure    Close Dedicated Iperf Server
    Run Keyword And Continue On Failure    Restore Network Power Route
    Close All Connections

Stop Network Power Server
    IF  '${NETWORK_POWER_SERVER_DIRECTORY}' == '${EMPTY}'
        RETURN
    END
    IF  '${LOCAL_IPERF_SERVER}' != '${EMPTY}'
        Terminate Process    network-power-flow-server
        Wait For Process    network-power-flow-server    timeout=10s    on_timeout=kill
        OperatingSystem.Copy File    ${NETWORK_POWER_SERVER_DIRECTORY}/traffic.csv
        ...    ${NETWORK_POWER_BENCH_DIR}/server-traffic.csv
    ELSE
        Switch Connection    ${IPERF_SERVER_CONNECTION}
        ${command}    Catenate
        ...    for name in server launcher; do file=${NETWORK_POWER_SERVER_DIRECTORY}/$name.pid;
        ...    if test -f "$file"; then kill -TERM "$(cat "$file")" 2>/dev/null || true; fi; done
        Run Command    ${command}
        Wait Until Keyword Succeeds    10s    1s
        ...    Run Command    test ! -f ${NETWORK_POWER_SERVER_DIRECTORY}/server.pid    timeout=5
        SSHLibrary.Get File    ${NETWORK_POWER_SERVER_DIRECTORY}/traffic.csv
        ...    ${NETWORK_POWER_BENCH_DIR}/server-traffic.csv
        SSHLibrary.Get File    ${NETWORK_POWER_SERVER_DIRECTORY}/server.log    ${NETWORK_POWER_BENCH_DIR}/flow-server.log
    END
    Set Test Variable    ${NETWORK_POWER_SERVER_DIRECTORY}    ${EMPTY}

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
    Set Test Variable   ${IPERF_SERVER_LOCK_ACQUIRED}    ${True}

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
    Set Test Variable    ${IPERF_SERVER_CONNECTION}    ${connection}

Open Dedicated Iperf Server Port
    [Arguments]    ${port}=5201
    Switch Connection    ${IPERF_SERVER_CONNECTION}
    ${out}    ${err}    ${rc}     Execute Command
    ...    iptables -I INPUT -p tcp --dport ${port} -j ACCEPT
    ...    sudo=True
    ...    sudo_password=${PASSWORD_SERVER}
    ...    return_stderr=True
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}    0    Failed to open TCP ${port} on network power server: ${err}
    Append To List    ${NETWORK_POWER_OPEN_PORTS}    ${port}

Start Dedicated Iperf Server
    Switch Connection    ${IPERF_SERVER_CONNECTION}
    ${out}    ${err}    ${rc}     Execute Command
    ...    pgrep -f "[i]perf3.*-[s]"
    ...    return_stderr=True
    ...    return_rc=True
    IF  ${rc} == 0
        Log    Reusing iperf3 server on ${TEST_SERVER_IP}:5201    console=True
        Set Test Variable    ${IPERF_SERVER_STARTED}    ${False}
        RETURN
    END
    ${server_command}     Set Variable    timeout ${IPERF_SERVER_TIMEOUT} iperf3 -s
    Execute Command    nohup nix-shell -p iperf3 --run '${server_command}' > /tmp/robot-iperf3-server.log 2>&1 &
    Wait Until Keyword Succeeds    60s    2s    Check Dedicated Iperf Server Running
    Set Test Variable    ${IPERF_SERVER_STARTED}    ${True}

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
        FOR    ${port}    IN    @{NETWORK_POWER_OPEN_PORTS}
            Close Dedicated Iperf Server Port    ${port}
        END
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
    [Arguments]    ${port}=5201
    ${out}    ${err}    ${rc}     Execute Command
    ...    iptables -D INPUT -p tcp --dport ${port} -j ACCEPT
    ...    sudo=True
    ...    sudo_password=${PASSWORD_SERVER}
    ...    return_stderr=True
    ...    return_rc=True
    IF  ${rc} != 0
        Log    TCP ${port} cleanup on network power server skipped or failed: ${err}    console=True
    END
