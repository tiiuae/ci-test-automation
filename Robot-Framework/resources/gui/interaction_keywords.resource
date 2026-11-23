# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Keywords for GUI desktop interactions.

Library             Collections
Resource            screenshot_keywords.resource
Resource            ydotool_keywords.resource


*** Variables ***
@{CHROME_TERMS_CHECKED_VMS}


*** Keywords ***
Locate and click
    [Tags]        robot:stop-on-failure
    [Arguments]   ${type}  ${searched_item}  ${confidence}=0.99  ${iterations}=10  ${timeout}=120
    ...           ${scale}=1  ${wiggle}=False   ${double_click}=False   ${precision_percent}=100    ${config}=${EMPTY}
    ${mouse_x}  ${mouse_y}  Locate on screen  ${type}  ${searched_item}  ${confidence}  ${iterations}
    ...                         timeout=${timeout}  scale=${scale}  precision_percent=${precision_percent}    config=${config}
    Run ydotool command   mousemove --absolute -x ${mouse_x} -y ${mouse_y}
    Click    ${double_click}   ${wiggle}

Accept Chrome HTTP Warning If Shown
    [Documentation]    Chrome may ask for permission before continuing over HTTP.
    [Arguments]        ${url}
    IF    'http://' in $url
        ${status}    Run Keyword And Return Status     Wait Until Keyword Succeeds    3x    1s
        ...          Verify Text Is On The Screen      Continue to site     scale=2
        IF    ${status}
            Locate and click    text    Continue to site     scale=2
        END
    END

Accept Chrome Terms Of Service If Shown
    [Documentation]    Chrome Terms of Service dialog is shown only on some fresh profiles.
    [Arguments]    ${app_key}    ${attempts}=3    ${interval}=1s   ${add_to_checked_vms}=True
    IF    $app_key['VM'] in $CHROME_TERMS_CHECKED_VMS    RETURN
    ${status}    Run Keyword And Return Status
    ...    Wait Until Keyword Succeeds    ${attempts}x    ${interval}    Verify Text Is On The Screen    Terms of Service    scale=2
    IF    ${status}
        Press Key(s)    ENTER
        Wait Until Keyword Succeeds    2x    1s    Verify Text Is On The Screen    Terms of Service    expected=${False}    scale=2
    END
    IF    ${add_to_checked_vms}    Append To List    ${CHROME_TERMS_CHECKED_VMS}    ${app_key}[VM]

Select power menu option
    [Documentation]    Open power menu by clicking the icon.
    ...                Search the correct text or click given coordinates.
    [Arguments]        ${text}=${EMPTY}   ${x}=0   ${y}=0   ${confirmation}=False   ${tabs}=1
    Log To Console     Opening power menu
    Locate and click   image  power.png  0.95  10
    # Wait for menu to open and stop retrying when successful
    ${menu_opened}     Run Keyword And Return Status   Locate on screen   text   Settings   iterations=3
    IF  not ${menu_opened}
        FAIL    Failed to open power menu: 'Settings' not visible.
    END
    IF  '${text}'
        Locate and click   text   ${text}
    ELSE IF  ${x} != 0 and ${y} != 0
        Log To Console        Clicking the coordinates of the icon {'x': ${x}, 'y': ${y}}
        Run ydotool command   mousemove --absolute -x ${x} -y ${y}
        Click
    ELSE
        FAIL   No type provided
    END
    Sleep   1
    # Some options have a separate confirmation window that needs to be clicked.
    # Error is ignored because the connection is sometimes lost before the last Enter returns a value.
    IF  ${confirmation}   Run Keyword And Ignore Error   Tab and enter   tabs=${tabs}
    Sleep   1

Save current document from COSMIC Text Editor to Shares
    [Arguments]      ${file_name}
    Press Key(s)       LEFTCTRL+LEFTSHIFT+S
    Locate and click   text   Shares
    Locate and click   text   comms-vm    wiggle=True   double_click=True
    Type string        ${file_name}
    Press Key(s)       ENTER
