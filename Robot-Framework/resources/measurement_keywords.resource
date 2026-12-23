# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***    # robotidy: off
Resource            ../config/variables.robot  # Variables need to be imported before ParseMeasurementData.py
Library             ../lib/ParseMeasurementData.py    ${LOGGED_PARAMS_DIR}    ${PLOT_DIR}
Library             DateTime
Library             SSHLibrary
Resource            ../resources/common_keywords.resource
Resource            ../resources/file_keywords.resource
Resource            ../resources/performance_keywords.resource
Resource            ../resources/ssh_keywords.resource


*** Variables ***
${SSH_MEASUREMENT}        ${EMPTY}
${DATA_PROCESS_ERROR}     ${False}
${POWER_RECORD_PATH}      ${EMPTY}


*** Keywords ***
Require Power Measurement Agent
    ${availability}     Check variable availability    RPI_IP_ADDRESS
    IF  ${availability} == False
        SKIP    Power measurement agent IP address not defined. Skipping the test
    END

Ensure balanced power profile
    IF    ${IS_LAPTOP}
        Set power profile    gui-balanced
    END

Start power measurement
    [Documentation]    Connect to the measurement agent and run script to start collecting measurement results
    [Arguments]        ${id}=power_data   ${timeout}=200
    ${availability}            Check variable availability  RPI_IP_ADDRESS
    Set Global Variable        ${SSH_MEASUREMENT}  ${EMPTY}
    IF  ${availability}==False
        Log To Console    Power measurement agent IP address not defined. Ignoring all power measurement related keywords.
        RETURN
    ELSE IF    "${DEVICE_TYPE}" == "x1-sec-boot"
        Log To Console    Power measurement is not av available for Secure Boot Lenovo X1. Ignoring all power measurement related keywords.
        RETURN
    END
    ${status}    ${connection}    Run Keyword And Ignore Error    Connect to measurement agent
    IF    $status != 'PASS'
        Set Global Variable    ${SSH_MEASUREMENT}    ${EMPTY}
        Log To Console    Power measurement agent unavailable: ${connection}. Ignoring power measurement.
        RETURN
    END
    # Multiple logging processes not allowed (for now)
    Stop recording power
    Start recording power      ${id}  ${timeout}
    Set timestamp              power_meas_start

Connect to measurement agent
    [Documentation]    Connect to the RPi NixOS power-meter account with the test agent's SSH identity.
    [Arguments]    ${IP}=${RPI_IP_ADDRESS}    ${PORT}=22
    Log To Console    Connecting to measurement agent at ${IP}
    ${connection}    Open Connection    ${IP}    port=${PORT}    prompt=\$    timeout=15
    TRY
        Login With Public Key    power-meter    ${RPI_SSH_KEY}
    EXCEPT    AS    ${error}
        Close Connection
        Fail    Cannot connect to power meter at ${IP}: ${error}
    END
    Set Global Variable    ${SSH_MEASUREMENT}    ${connection}
    RETURN    ${SSH_MEASUREMENT}

Start recording power
    [Arguments]    ${file_name}    ${timeout}
    IF    $SSH_MEASUREMENT == ''
        RETURN
    END
    Log To Console    Starting to record power measurements for ${file_name}
    Switch Connection    ${SSH_MEASUREMENT}
    Set Global Variable    ${POWER_RECORD_PATH}    /var/lib/measure-power/${file_name}.csv
    Run Command    measure-power start --duration ${timeout} --output ${POWER_RECORD_PATH}    timeout=10

Stop recording power
    IF    $SSH_MEASUREMENT == ''
        RETURN
    END
    Log To Console    Stopping power recording
    TRY
        Switch Connection    ${SSH_MEASUREMENT}
        ${output}    ${error}    ${rc}    Execute Command    measure-power stop
        ...    return_stderr=True    return_rc=True    timeout=15
        IF    $rc in (0, 5)
            RETURN
        END
        Log To Console    Could not stop power recording (rc=${rc}): ${error}. Ignoring power measurement.
    EXCEPT    AS    ${error}
        Log To Console    Could not stop power recording: ${error}.
    END

Get power record
    [Arguments]    ${file_name}=power_data.csv    ${use_switch}=${False}
    IF    $SSH_MEASUREMENT == ''
        Log To Console    No connection to power measurement device. Ignoring all power measurement related keywords.
        RETURN
    END
    IF    ${use_switch}
        Switch Connection    ${SSH_MEASUREMENT}
    ELSE
        ${status}    ${connection}    Run Keyword And Ignore Error    Connect to measurement agent
        IF    $status != 'PASS'
            Set Global Variable    ${SSH_MEASUREMENT}    ${EMPTY}
            Log To Console    Power measurement agent unavailable: ${connection}. Ignoring power measurement.
            RETURN
        END
    END
    Should Not Be Empty    ${POWER_RECORD_PATH}    No power recording has been started.
    SSHLibrary.Get File    ${POWER_RECORD_PATH}    ${LOGGED_PARAMS_DIR}${file_name}

Save measurement interval
    [Documentation]   Extract measurement data within given time interval
    [Arguments]       ${file_name}   ${start_time}   ${end_time}   ${output_filename}  ${check_freq}=${False}  ${divider}=1
    Log To Console    Extract data from given time interval
    ${time_interval}  DateTime.Subtract Date From Date  ${end_time}  ${start_time}  exclude_millis=True
    IF  ${time_interval} < 0
        Log To Console    Invalid timestamp criteria for extracting data
        RETURN
    END
    ${keyword_status}  ${return_value}  Run Keyword And Ignore Error  Extract time interval  ${file_name}  ${start_time}  ${end_time}  ${output_filename}  ${check_freq}  ${divider}
    IF  $keyword_status=='FAIL'
        Set Suite Variable   ${DATA_PROCESS_ERROR}   ${True}
    END

Generate power plot
    [Documentation]   Extract power data from start timestamp to current time.
    ...               Plot power vs time and save to png file.
    [Arguments]       ${id}   ${test_name}   ${event_lines}=${EMPTY}
    IF  $SSH_MEASUREMENT=='${EMPTY}'
        Log To Console    No connection to power measurement device. Ignoring all power measurement related keywords.
        RETURN
    END
    ${end_timestamp}            Get current timestamp
    Get power record            ${id}.csv
    IF    $SSH_MEASUREMENT == ''
        RETURN
    END
    Save measurement interval   ${id}.csv  '${power_meas_start}'  '${end_timestamp}'  power_interval.csv  ${True}
    IF  ${DATA_PROCESS_ERROR}
        Log To Console          Data processing error. Aborting plot generation.
        RETURN
    END
    Generate power graph        power_interval.csv  ${test_name}  ${event_lines}
    Log                         <img src="${REL_PLOT_DIR}power_${test_name}.png" alt="Power plot" width="1200">    HTML

Check max power during suspension
    [Arguments]       ${id}
    IF  $SSH_MEASUREMENT=='${EMPTY}'
        Log To Console    No connection to power measurement device. Ignoring all power measurement related keywords.
        RETURN
    END
    Save measurement interval   ${id}.csv  '${suspend_start}'  '${suspend_end}'  suspend_interval.csv  ${False}
    ${max_power_during_suspension}  Measured max power    suspend_interval.csv
    RETURN  ${max_power_during_suspension}

Calculate average power over interval
    [Arguments]      ${id}  ${start_time}  ${end_time}
    IF  $SSH_MEASUREMENT=='${EMPTY}'
        Log To Console    No connection to power measurement device. Ignoring all power measurement related keywords.
        RETURN
    END
    Save measurement interval   ${id}.csv  '${start_time}'  '${end_time}'  temp_interval.csv  ${False}
    ${keyword_status}   ${mean_P}     Run Keyword And Ignore Error  Mean power   temp_interval.csv
    RETURN              ${mean_P}

Measure power level change
    [Documentation]   Check that power consumption has not increased between ref and check intervals
    ...               more than max_relative_change given in %
    [Arguments]      ${id}  ${max_relative_change}  ${ref_power_start}  ${ref_power_end}  ${check_power_start}  ${check_power_end}
    IF  $SSH_MEASUREMENT=='${EMPTY}'
        Log To Console    No connection to power measurement device. Ignoring all power measurement related keywords.
        RETURN  ${False}
    END
    ${power_before_suspension}  Calculate average power over interval   ${id}  ${ref_power_start}    ${ref_power_end}
    ${power_after_suspension}   Calculate average power over interval   ${id}  ${check_power_start}  ${check_power_end}
    ${relative_change}          Evaluate    int((${power_after_suspension} - ${power_before_suspension}) / ${power_before_suspension} * 100)
    IF   ${relative_change} > ${max_relative_change}
        RETURN  ${relative_change}
    END
    RETURN  ${False}

Start BAT0 power logging
    [Arguments]               ${timeout}=180   ${overwrite}=false
    Start parameter logging   ${HOST}   bat0_power_logger   5   ${timeout}   ${overwrite}

Plot BAT0 power log
    [Arguments]             ${event_lines}=${EMPTY}
    Plot parameter log      ${HOST}  power  mW  bat0_power_logger  1000  ${event_lines}

Start parameter logging
    [Documentation]         Keyword for logging any parameter in given vm on the target device.
    ...                     The actual commands for extracting desired parameters are defined in test-files/log_params
    [Arguments]             ${vm}   ${script}=log_params   ${log_interval}=1   ${timeout}=300   ${extra_args}=${EMPTY}
    Switch to vm                    ${vm}
    Kill process by name            ${script}   True   ${False}
    Transfer Shell Script To DUT    ../test-files   ${script}   /tmp
    Log                             Launching ${script} script in ${vm}     console=True
    Set timestamp                   ${script}_log_start
    ${command}                      Set Variable
    ...                             /tmp/${script} /tmp/${script}.csv ${log_interval} ${timeout} ${extra_args}
    Run Command                     nohup ${command} > /tmp/output.log 2>&1 &

Plot parameter log
    [Documentation]   Extract power data from start timestamp to current time.
    ...               Plot parameter vs time and save to png file.
    [Arguments]                  ${vm}  ${param_label}  ${param_unit}  ${script}=log_params
    ...                          ${divider}=1  ${event_lines}=${EMPTY}
    Switch to vm                 ${vm}
    Kill process by name         ${script}   True   ${False}
    SSHLibrary.Get file          /tmp/${script}.csv   ${LOGGED_PARAMS_DIR}${script}.csv
    ${end_timestamp}             Get current timestamp
    Save measurement interval    ${script}.csv  '${${script}_log_start}'  '${end_timestamp}'  ${script}_interval.csv  ${False}  ${divider}
    IF  ${DATA_PROCESS_ERROR}
        Log To Console           Data processing error. Aborting plot generation.
        RETURN
    END
    Generate param graph         ${script}_interval.csv  ${param_label}  ${param_unit}  ${BUILD_ID}
    ...                          ${event_lines}
    Log                          <img src="${PLOT_DIR}${param_label}_${BUILD_ID}.png" alt="Stats plot" width="1200">    HTML

Save measurement history data
    [Documentation]    Save one build worth of measurement series values and plot the accumulated history.
    [Arguments]        ${test_name}    ${metric_name}    ${unit}    ${graph_value_limit}=${None}    &{measurements}
    ${build_id}    Set Variable    ${BUILD_ID}-${COMMIT_HASH_SHORT}
    Append measurement history result    ${test_name}    ${metric_name}    ${unit}    ${build_id}    ${DEVICE}    ${measurements}
    Generate measurement history graph    ${test_name}    ${metric_name}    ${DEVICE}    ${graph_value_limit}
    Log    <img src="${REL_PLOT_DIR}${DEVICE}_${test_name}__${metric_name}.png" alt="${metric_name} history" width="1200">    HTML

Preview measurement history data
    [Documentation]    Plot current measurement together with history without saving it to history.
    [Arguments]        ${test_name}    ${metric_name}    ${unit}    ${graph_value_limit}=${None}    &{measurements}
    ${build_id}    Set Variable    ${BUILD_ID}-${COMMIT_HASH_SHORT}
    Preview measurement history result    ${test_name}    ${metric_name}    ${unit}    ${build_id}    ${DEVICE}    ${measurements}    ${graph_value_limit}
    Log    <img src="${REL_PLOT_DIR}${DEVICE}_${test_name}__${metric_name}.png" alt="${metric_name} history" width="1200">    HTML
