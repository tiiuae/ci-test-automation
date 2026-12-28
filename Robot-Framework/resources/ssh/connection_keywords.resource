# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       SSH connection and VM keywords.

Library             ../../lib/helper_functions.py
Library             OperatingSystem
Library             SSHLibrary
Library             String
Resource            ../../config/variables.robot
Resource            ../common_keywords.resource


*** Variables ***
${NETVM_NAME}       ${EMPTY}
${NETVM_SYNTAX}     ghaf-[0-9]{10}


*** Keywords ***
Login with timeout
    [Arguments]       ${expected_output}   ${username}=${LOGIN}   ${password}=${PASSWORD}   ${timeout}=10   ${jumphost}=None
    [Timeout]         ${timeout}
    ${status}   ${login_output}   Run Keyword And Ignore Error   Login   username=${username}    password=${password}    jumphost_index_or_alias=${jumphost}
    IF   '${status}' == 'FAIL'
        FAIL   ${login_output}, trying again
        RETURN
    END
    IF   '${expected_output}' == '${NET_VM}'
        ${status}  ${output}  Run Keyword And Ignore Error   Should Match Regexp    ${login_output}   ${NETVM_SYNTAX}
        IF   '${status}' == 'PASS'
            ${netvm_name}        Get Regexp Matches    ${login_output}    ${NETVM_SYNTAX}
            Set Global Variable  ${NETVM_NAME}    ${netvm_name}[0]
        END
    ELSE
        ${status}  ${output}  Run Keyword And Ignore Error   Should Contain   ${login_output}   ${expected_output}
    END
    IF   '${status}' != 'PASS'
        ${matches}    Get Regexp Matches   ${login_output}    @([^:]+):~   1
        # If connection was opened to host collect logs to find out why
        IF   '${HOST}' in $login_output
            Run Keyword And Ignore Error   Run Command    journalctl   timeout=5
            Run Keyword And Ignore Error   Run Command    systemctl status ${NETVM_SERVICE}   timeout=5
        END
        FAIL   Connected to ${matches}[0] instead, trying again
    END

Open connection and login
    [Arguments]    ${connection_point}   ${username}   ${password}   ${target_output}   ${jumphost}=None   ${timeout}=60
    Log    Connecting to ${connection_point} as ${username}, target output ${target_output}
    Log To Console    Connecting to ${connection_point} as ${username}...   no_newline=True
    WHILE    True    limit=${timeout} seconds
        TRY
            ${connection}     Open Connection   ${connection_point}   port=22   prompt=\$   timeout=10
        EXCEPT     Keyword timeout 10 seconds exceeded.
            Log    Opening connection timeout 10 seconds reached, trying again    console=True
        EXCEPT    AS    ${error_message}
            Log    ${error_message}   console=True
        ELSE
            TRY
                Login with timeout   username=${username}   password=${password}   timeout=10   jumphost=${jumphost}   expected_output=${target_output}
            EXCEPT     Keyword timeout 10 seconds exceeded.
                Log    Login timeout 10 seconds reached, trying again    console=True
            EXCEPT    AS    ${error_message}
                Log    ${error_message}   console=True
            ELSE
                Log To Console   Connected to ${connection_point}
                RETURN           ${connection}
            END
            Close Connection
        END
        Sleep    2
    END
    FAIL   Failed to login to ${connection_point} as ${username}

Connect
    [Documentation]   Set up SSH connection to ${target}
    [Arguments]       ${target}   ${timeout}=60
    [Timeout]         ${timeout}
    IF   '${target}' == '${NET_VM}' or '${target}' == '${NETVM_NAME}'   FAIL  Use 'Switch to vm  ${NET_VM}' instead of calling this keyword directly
    Open connection and login   connection_point=${DEVICE_IP_ADDRESS}   username=${LOGIN}   password=${PASSWORD}   target_output=${target}   timeout=${timeout}

Connect to VM
    [Documentation]   Connect to any VM or ghaf-host over internal virtual network
    [Tags]            robot:private  robot:stop-on-failure   # Use 'Switch to vm' instead of calling this keyword directly
    [Arguments]       ${vm_name}    ${user}=${LOGIN}   ${pw}=${PASSWORD}   ${timeout}=60
    Switch to vm      ${NET_VM}
    Check if ssh is ready on vm        ${vm_name}   ${timeout}
    ${connection}     Open connection and login   connection_point=${vm_name}   username=${user}   password=${pw}   target_output=${vm_name}   jumphost=${NET-VM_GHAF_SSH}   timeout=${timeout}
    RETURN   ${connection}

Open VM connection with recovery key
    [Documentation]    Open a new VM connection using a recovery key for authentication.
    [Arguments]        ${vm_name}    ${user}    ${recovery_key}
    ${connection}      Connect to VM    ${vm_name}    user=${user}    pw=${recovery_key}
    RETURN             ${connection}

Check if ssh is ready on vm
    [Arguments]    ${vm}  ${timeout}=40
    IF  $vm=='${NETVM_NAME}'
        Log To Console   WARNING: Use of net-vm hostname in ssh keywords is not recommended.
        Log To Console   Skipping the keyword 'Check if ssh is ready on vm'
        RETURN
    END
    ${start_time}                   Get Time	epoch
    FOR    ${i}    IN RANGE    ${timeout}
        ${status}  ${out}   Run Keyword And Ignore Error   Run Command    timeout 4 nc -zvw3 ${vm} 22  timeout=5
        IF   '${status}' == 'PASS'
            BREAK
        END
        Sleep        ${PING_SPACING}
        ${diff}     Evaluate    int(time.time()) - int(${start_time})
        IF   ${diff} > ${timeout}
            BREAK
        END
    END
    IF   '${status}' == 'FAIL'    FAIL    Port 22 of ${vm} is not ready after ${timeout} seconds

Get Ssh Status
    [Arguments]    ${ip_address}
    ${rc}  	${output}	 Run And Return Rc And Output   nc -zvw3 ${ip_address} 22
    IF    ${rc} == 0
        RETURN    ${True}   ${output}
    ELSE
        RETURN    ${False}  ${output}
    END

Check Ssh Status
    [Arguments]    ${ip_address}    ${connection_succeeded}=${True}
    ${rc}  	${output}	 Run And Return Rc And Output   nc -zvw3 ${ip_address} 22
    IF    ${rc} == 0
        ${connected}    Set Variable    ${True}
    ELSE
        ${connected}    Set Variable    ${False}
    END
    Should Be Equal     ${connected}    ${connection_succeeded}
    RETURN    ${output}

Wait Until Ssh Is Ready On Device
    [Arguments]    ${ip_address}    ${timeout}=50s
    [Timeout]    ${timeout}
    ${is_ready}    Set Variable    ${False}
    ${output}     Wait Until Keyword Succeeds    ${timeout}   ${PING_SPACING}    Check Ssh Status    ip_address=${ip_address}
    ${is_ready}    Set Variable    ${True}
    Log   ${output}     console=True
    [Teardown]    Run Keyword If    not ${is_ready}
    ...                             Log  Port 22 (ssh) of ${ip_address} is not ready after ${timeout}   console=True

Switch to vm
    [Arguments]         ${hostname}   ${user}=ghaf   ${timeout}=60
    Log    Switching to vm ${hostname} as ${user}, timeout ${timeout}
    Set Log Level           NONE
    IF  $user=='ghaf'
        ${pw}   Set Variable    ${PASSWORD}
    ELSE
        ${pw}   Set Variable    ${USER_PASSWORD}
    END
    Set Log Level           INFO

    ${c_hostname}       Convert To Uppercase    ${hostname}
    ${c_user}           Convert To Uppercase    ${user}
    ${ssh_connection}   Set Variable    ${c_hostname}_${c_user}_SSH

    ${variable_exists}    Check variable availability     ${ssh_connection}

    IF  ${variable_exists}
        ${connection_index}     Set Variable    ${${ssh_connection}}
        ${status}   Try to switch to active vm connection   ${connection_index}   ${hostname}   ${user}

        IF   ${status}   RETURN
    END
    IF  '${hostname}' == '${NET_VM}'
        ${connection_index}   Open connection and login   connection_point=${DEVICE_IP_ADDRESS}   username=${LOGIN}   password=${PASSWORD}   target_output=${NET_VM}   timeout=${timeout}
    ELSE
        ${connection_index}   Connect to VM    ${hostname}   ${user}   ${pw}   ${timeout}
    END
    Set Variable By Name     ${ssh_connection}    ${connection_index}

Try to switch to active vm connection
    [Tags]             robot:private
    [Arguments]        ${ssh_index}    ${hostname}   ${user}
    ${connection_status}  ${previous_connection}   Run Keyword And Ignore Error    Switch Connection   ${ssh_index}

    ${status}   ${output_user}    Run Keyword And Ignore Error   Run Command    whoami
    ${user_status}    Run Keyword And Return Status    Should Be Equal    ${output_user}    ${user}

    ${status}   ${output_host}    Run Keyword And Ignore Error   Run Command    hostname
    IF  $hostname=='${NET_VM}' or $hostname=='${NETVM_NAME}'
        ${host_status}    Run Keyword And Return Status    Should Be Equal    ${output_host}    ${NETVM_NAME}
    ELSE
        ${host_status}    Run Keyword And Return Status    Should Be Equal    ${output_host}    ${hostname}
    END

    IF   $connection_status=='FAIL' or not ${user_status} or not ${host_status}
        RETURN   False
    ELSE
        IF  '${previous_connection}' != '${ssh_index}'   Log    Switched to ${hostname} as ${user}   console=True
        RETURN   True
    END
