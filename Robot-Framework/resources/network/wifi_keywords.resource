# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Resource            ../ssh.resource
Resource            interface_keywords.resource
Resource            ping_keywords.resource


*** Keywords ***
Configure wifi
    [Documentation]     Pass the password variable name to keep its value out of TRACE logs
    [Arguments]         ${SSID}  ${password_variable}
    Switch to vm        ${NET_VM}
    Wait Until Keyword Succeeds     10x   1s   Scan for Wifi   ${SSID}
    Log To Console      Configuring Wifi
    Wait Until Keyword Succeeds   3x   1s   Try to connect wifi   ${SSID}  ${password_variable}

Try to connect wifi
    [Arguments]         ${SSID}  ${password_variable}
    [Timeout]    2min
    ${previous_log_level}    Set Log Level    NONE
    ${passw}    Get Variable Value    \${${password_variable}}
    IF    not $passw
        FAIL    Wi-Fi password is empty or missing
    END
    ${quoted_ssid}    Evaluate    shlex.quote($SSID)    modules=shlex
    # Keep nmcli output out of SSH timeout errors and Robot reports.
    ${command}    Catenate    SEPARATOR=${SPACE}
    ...    printf '%s\\n' "$CONFIDENTIAL_INPUT" | sudo -n nmcli --ask device wifi connect ${quoted_ssid}
    ...    >/dev/null 2>&1; printf '\\nWIFI_RC:%s\\n' "$?"
    ${output}    Run Command With Confidential Input    ${passw}    ${command}
    ${codes}    Get Regexp Matches    ${output}    (?m)^WIFI_RC:([0-9]+)\\r?$    1
    Should Not Be Empty    ${codes}    Configuring wifi failed: no exit code was received
    Should Be Equal As Integers    ${codes}[0]    0    Configuring wifi failed (nmcli exit code ${codes}[0])
    [Teardown]    Set Log Level    ${previous_log_level}

Remove Wifi configuration
    [Arguments]         ${SSID}
    Switch to vm        ${NET_VM}
    Log To Console      Removing Wifi configuration
    Run Command         nmcli connection delete id ${SSID}  sudo=True

Remove Wifi configuration if present
    [Documentation]    Delete the profile if present
    [Arguments]    ${SSID}
    Switch to vm     ${NET_VM}
    ${connections}    Run Command    nmcli --escape no -g NAME connection show
    ${connections}    Split To Lines    ${connections}
    IF    $SSID in $connections
        Remove Wifi configuration    ${SSID}
    END

Verify Wi-Fi connection
    [Documentation]    Check IP and ping the gateway and Internet through Wi-Fi
    Switch to vm    ${NET_VM}
    Get wifi IP
    ${gateway}    Get gateway    wifi
    Check Network Availability    ${gateway}    range=20    limit_freq=${False}    interface=wifi
    Check Network Availability    8.8.8.8    range=20    limit_freq=${False}    interface=wifi

Verify Wi-Fi disconnected
    [Documentation]    Wait for the explicit disconnected state and verify that the Wi-Fi IP address is removed
    Switch to vm    ${NET_VM}
    ${if_name}      Get Interface name    wifi
    Verify nmcli device status    ${if_name}    disconnected
    ${output}    Run Command    ifconfig
    ${ip}    Get ip from ifconfig    ${output}    ${if_name}
    Should Be Equal    ${ip}    ${None}    Expected no IP address on the Wi-Fi interface after disconnecting.

Turn OFF WiFi
    [Arguments]         ${SSID}
    Switch to vm        ${NET_VM}
    Log To Console      Turning off Wifi
    Run Command         nmcli con down id ${SSID}   sudo=True

Turn ON WiFi
    [Arguments]         ${SSID}
    Switch to vm        ${NET_VM}
    Log To Console      Turning on Wifi
    Run Command         nmcli con up id ${SSID}    sudo=True

Scan for Wifi
    [Arguments]         ${SSID}
    Switch to vm        ${NET_VM}
    Log                 Scanning for ${SSID}   console=True
    ${output}           Run Command   nmcli dev wifi list --rescan yes   sudo=True
    Should Contain      ${output}   ${SSID}

Get wifi IP
    [Documentation]     Parse ifconfig output and looks for wifi IP
    ${if_name}     Get Interface name    wifi
    ${is_ready}    Set Variable    False
    FOR    ${i}    IN RANGE    20
        ${output}     Run Command      ifconfig
        ${ip}         Get ip from ifconfig    ${output}   ${if_name}
        ${status}     Run Keyword And Return Status    Should Not Be Equal As Strings    ${ip}    None
        IF  ${status}
            Log To Console     Ip is ${ip}
            ${is_ready}   Set Variable    True
            BREAK
        END
        Sleep    1
    END
    IF   ${status} == False    FAIL    NetVM hasn't gotten an IP

Get gateway
    [Documentation]     Parse route table and return gateway for the default route of selected interface type
    [Arguments]         ${interface}=wifi
    ${if_name}          Get Interface name   ${interface}
    ${output}           Run Command          route -n
    ${pattern}          Set Variable         (?m)^0\\.0\\.0\\.0\\s+(\\S+)\\s+.*\\s${if_name}\\s*$
    @{matches}          Get Regexp Matches   ${output}    ${pattern}    1
    Should Not Be Empty    ${matches}    Could not find gateway for interface ${if_name} in route table
    ${gateway}          Get From List        ${matches}    0
    Log                 ${interface} gateway is ${gateway}    console=True
    RETURN              ${gateway}

Verify nmcli device status
    [Documentation]    Check state of the interface in the output of `nmcli device status`
    ...                and compare with expected: connected | disconnected | absent
    [Arguments]        ${if_name}    ${expected}    ${range}=20
    Switch to vm  ${NET_VM}
    FOR    ${i}    IN RANGE    ${range}
        ${output}          Run Command      nmcli device status

        # Format nmcli: DEVICE  TYPE  STATE  CONNECTION
        ${pattern}         Set Variable    (?m)^${if_name}\\s+\\S+\\s+(\\S+)

        @{matches}         Get Regexp Matches    ${output}    ${pattern}    1
        ${count}           Get Length    ${matches}

        IF    ${count} == 0
            ${actual}      Set Variable    absent
        ELSE
            ${actual}       Get From List    ${matches}    0
        END

        ${status}     Run Keyword And Return Status    Should Be Equal    ${actual}    ${expected}
        IF   ${status} == True    BREAK
        Sleep    0.5
    END
    IF   ${status} == False    FAIL    Expected nmcli device status: ${expected}, actual: ${actual}
