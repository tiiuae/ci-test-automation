# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Keywords for controlling ydotool.

Library             ../../lib/GuiTesting.py
Resource            ../ssh_keywords.resource


*** Variables ***
${YDOTOOL_SOCKET}      /tmp/.ydotool_socket


*** Keywords ***
Start ydotoold
    [Documentation]    Start ydotool daemon if it is not already running.
    [Setup]            Switch to vm    ${GUI_VM}
    ${ydotoold_state}     Run Command    sh -c 'ps aux | grep ydotoold | grep -v grep'  rc_match=skip
    IF  $ydotoold_state == '${EMPTY}'
        Log To Console    Starting ydotool daemon
        Run Keyword And Ignore Error  Run Command  systemd-run --unit=ydotoold-persistent /run/current-system/sw/bin/ydotoold --socket-path /tmp/.ydotool_socket  sudo=True  timeout=3
        ${ydotoold_state}     Run Command    sh -c 'ps aux | grep ydotoold | grep -v grep'
        Should Not Be Empty  ${ydotoold_state}  failed to start ydotool daemon
        # Allow all users to use Ydotool
        Run Command       chmod 666 /tmp/.ydotool_socket  sudo=True
    ELSE
        Log To Console    Check: ydotool daemon running
    END

Stop ydotoold
    [Documentation]   Stop ydotool daemon
    [Setup]           Switch to vm    ${GUI_VM}
    ${ydotoold_state}     Run Command    sh -c 'ps aux | grep ydotoold | grep -v grep'  rc_match=skip
    IF  $ydotoold_state == '${EMPTY}'
        Confirmed that ydotoold is not running
    ELSE
        Log To Console    Stopping ydotool daemon
        Run Command       systemctl stop ydotoold-persistent.service    sudo=True
    END

Run ydotool command
    [Arguments]    ${command}   ${sudo}=False
    IF   $sudo == "True"
        Switch to vm    ${GUI_VM}
        Log To Console   Running ydotool command with ghaf user
        Run Command   ydotool ${command}  sudo=True
        Switch to vm    ${GUI_VM}  user=${USER_LOGIN}
    ELSE
        Run Command    YDOTOOL_SOCKET=${YDOTOOL_SOCKET} ydotool ${command}
    END
    Sleep   0.2

Click
    [Arguments]   ${double_click}=False  ${wiggle}=False   ${sudo}=False
    IF   ${wiggle}   Wiggle cursor
    IF  ${double_click}
        Log   Double-clicking
        Run ydotool command   click --next-delay 100 0xC0 0xC0   sudo=${sudo}
    ELSE
        Log   Clicking
        Run ydotool command   click 0xC0   sudo=${sudo}
    END

Type string
    [Arguments]    ${string}=${EMPTY}  ${enter_at_end}=False   ${sudo}=False
    Log To Console    Typing "${string}"
    IF  $string != '${EMPTY}'
        Run ydotool command   type "${string}"  ${sudo}
    END
    Run Keyword If  ${enter_at_end}    Press Key(s)   ENTER   ${sudo}

Tab and enter
    [Arguments]    ${tabs}=1
    Log To Console      Pressing Tab ${tabs} times and then Enter to select
    FOR  ${i}  IN RANGE  ${tabs}
        Press Key(s)   TAB
    END
    Press Key(s)       ENTER

Move cursor to corner
    [Documentation]    Move the cursor to the upper left corner so that it will not block searching further gui screenshots
    Log To Console    Moving cursor to corner from blocking further image detection
    Run ydotool command   mousemove --absolute -x 50 -y 50

Wiggle cursor
    [Documentation]    Wiggle is sometimes needed for the window to recognize the mouse
    Log To Console    Moving the mouse a bit
    Run ydotool command   mousemove 1 1
    Run ydotool command   mousemove -- -1 -1

Press Key(s)
    [Documentation]    Simulates key press(es) using ydotool. If there are multiple keys they must be separated with '+'.
    ...   Check the correct key name from https://github.com/torvalds/linux/blob/master/include/uapi/linux/input-event-codes.h
    [Arguments]        ${key_combination}   ${sudo}=False
    ${ydotool_command}    Generate Ydotool Key Command   ${key_combination}
    Log                   ${ydotool_command}
    Log To Console        Pressing key(s): ${key_combination}
    Run ydotool command   ${ydotool_command}   ${sudo}

Confidential password write
    [Arguments]      ${pw}   ${user}=${USER_LOGIN}
    [Setup]          Switch to vm     ${GUI_VM}   user=${user}
    Log To Console   Typing password secretly
    ${command}       Set Variable    printf '%s' "$CONFIDENTIAL_INPUT" | YDOTOOL_SOCKET=${YDOTOOL_SOCKET} ydotool type -f -
    Run Command With Confidential Input    ${pw}    ${command}    ${user}@
    ${sudo}          Set Variable If   '${user}' == '${USER_LOGIN}'   False   True
    Press Key(s)     ENTER   sudo=${sudo}
    [Teardown]       Switch to vm   ${GUI_VM}  user=${USER_LOGIN}
