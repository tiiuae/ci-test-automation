# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Network interface and VM IP keywords.

Library             String
Resource            ../ssh/command_keywords.resource


*** Keywords ***
Get Ethernet Interface By Type
    [Documentation]    Returns ethernet interface filtered by usb or non-usb.
    [Arguments]        ${usb}=True
    IF    ${usb}
        ${if_name}    Run Command    for i in /sys/class/net/*; do [ "$(cat "$i/type" 2>/dev/null)" = "1" ] || continue; path=$(readlink -f "$i"); echo "$path" | grep -q usb && basename "$i"; done | head -n 1
    ELSE
        ${if_name}    Run Command    for i in /sys/class/net/*; do [ "$(cat "$i/type" 2>/dev/null)" = "1" ] || continue; path=$(readlink -f "$i"); echo "$path" | grep -q usb || basename "$i"; done | head -n 1
    END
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

Get VM IP
    [Arguments]   ${if_name}=eth
    ${output}     Run Command    ifconfig
    ${ip}         Get ip from ifconfig    ${output}   ${if_name}
    Should Not Be Empty    ${ip}    Couldn't get IP for the interface ${if_name}
    RETURN        ${ip}
