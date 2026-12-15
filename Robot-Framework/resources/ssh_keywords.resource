# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Library             ../lib/helper_functions.py
Library             ../lib/output_parser.py
Library             OperatingSystem
Library             Process
Library             SSHLibrary
Library             String
Resource            ../config/variables.robot
Resource            ../resources/common_keywords.resource
Resource            ../resources/serial_keywords.resource


*** Variables ***
${NETVM_NAME}       ${EMPTY}
${NETVM_SYNTAX}     ghaf-[0-9]{10}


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

Get Ethernet Interface By Type
    [Documentation]    Returns a physical Ethernet interface filtered by usb or non-usb.
    [Arguments]        ${usb}=True
    ${match}    Set Variable If    ${usb}    -q    -qv
    ${command}    Catenate
    ...    for i in /sys/class/net/*; do
    ...    [ -e "$i/device" ] && [ ! -d "$i/wireless" ] || continue;
    ...    [ "$(cat "$i/type" 2>/dev/null)" = "1" ] || continue;
    ...    driver=$(readlink "$i/device/driver" 2>/dev/null || true);
    ...    [ "$(basename "$driver")" != virtio_net ] || continue;
    ...    path=$(readlink -f "$i");
    ...    if echo "$path" | grep ${match} usb; then basename "$i"; fi; done | head -n 1
    ${if_name}    Run Command    ${command}
    ${if_name}    Strip String    ${if_name}
    RETURN        ${if_name}

Get First Interface By Nmcli Type
    [Documentation]    Returns first interface by nmcli type (wifi/ethernet).
    [Arguments]        ${type}
    ${if_name}    Run Command    nmcli -t -f DEVICE,TYPE device status | awk -F: '$2=="${type}" {print $1; exit}'
    ${if_name}    Strip String    ${if_name}
    RETURN        ${if_name}

Get Interface name
    [Documentation]    Returns system interface name for given type.
    ...                Supported values for ${interface}: wifi, eth, native-eth, usb-eth
    ...                For 'eth', USB ethernet is preferred. If no USB ethernet is found, any ethernet is returned.
    [Arguments]    ${interface}

    IF    '${interface}' == 'wifi'
        ${if_name}    Get First Interface By Nmcli Type    wifi
    ELSE IF    '${interface}' == 'eth'
        ${usb_eth}    Get Ethernet Interface By Type    usb=True

        IF    '${usb_eth}' != ''
            ${if_name}    Set Variable    ${usb_eth}
        ELSE
            ${if_name}    Get First Interface By Nmcli Type    ethernet
        END
    ELSE IF    '${interface}' == 'native-eth'
        ${if_name}    Get Ethernet Interface By Type    usb=False
    ELSE IF    '${interface}' == 'usb-eth'
        ${if_name}    Get Ethernet Interface By Type    usb=True
    ELSE
        Fail    Unsupported interface type '${interface}'
    END

    Should Not Be Empty    ${if_name}    No interface found for type '${interface}'
    RETURN    ${if_name}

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

Save log
    [Arguments]       ${host}=${HOST}  ${since}=${EMPTY}
    Switch to vm  ${host}
    ${journalctl_cmd}    Set Variable    journalctl
    IF    '${since}' != '${EMPTY}'
        ${journalctl_cmd}    Set Variable    journalctl --since "@${since}"
    END
    Run Command   ${journalctl_cmd} > /tmp/jrnl.txt${\n}
    Run Command   cat /tmp/jrnl.txt${\n}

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

Get VM IP
    [Arguments]   ${if_name}=eth
    ${output}     Run Command    ifconfig
    ${ip}         Get ip from ifconfig    ${output}   ${if_name}
    Should Not Be Empty    ${ip}    Couldn't get IP for the interface ${if_name}
    RETURN        ${ip}

Transfer Shell Script To DUT
    [Arguments]        ${source_path}   ${file_name}   ${target_path}
    Put File           ${source_path}/${file_name}    ${target_path}
    Run Command        chmod 777 ${target_path}/${file_name}

Transfer Shell Script To VM
    [Arguments]        ${vm}    ${script_name}
    ${vm_fail}    ${result}    Run Keyword And Ignore Error    Switch to vm    ${vm}
    IF    '${vm_fail}' == 'FAIL'
        Append To List   ${FAILED_VMS}   ${vm}
        RETURN           ${vm_fail}
    END
    Log       Successfully connected to ${vm}  console=True
    Transfer Shell Script To DUT    performance-tests   ${script_name}   /tmp

Elevate to superuser
    Log       Elevating to superuser   console=True
    SSHLibrary.Read
    Write     sudo su
    ${out}    SSHLibrary.Read Until Regexp    (?i)(password for .*:|root@)
    IF  'password for ${LOGIN}' in $out
        TRY
            ${previous_log_level}    Set Log Level    NONE
            Write     ${PASSWORD}
            ${out}    SSHLibrary.Read Until Regexp    root@
            Should Contain    ${out}    root@
        EXCEPT
            FAIL    Failed to elevate to superuser; details hidden to protect credentials.
        FINALLY
            Set Log Level    ${previous_log_level}
        END
    ELSE IF    'root@' not in $out
        FAIL    Failed to elevate to superuser; root prompt was not confirmed.
    END
    Log    Elevated to superuser successfully   console=True

Run Nix Shell
    [Arguments]      ${package}
    SSHLibrary.Read
    Set Client Configuration  timeout=60
    Write                     nix-shell -p ${package}
    SSHLibrary.Read Until     [nix-shell:
