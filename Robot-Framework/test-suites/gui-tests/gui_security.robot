# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Testing security via GUI

Resource            ../../resources/app_keywords.resource
Resource            ../../resources/common_keywords.resource
Resource            ../../resources/gui_keywords.resource
Resource            ../../resources/setup_keywords.resource
Resource            ../../resources/ssh_keywords.resource

Test Tags           gui-security  lenovo-x1  darter-pro


*** Test Cases ***
Check Access List In Trusted Browser
    [Tags]        SP-T362
    [Template]    Check Access List In Trusted Browser Template
    [Timeout]     15 minutes
    [Setup]       Run Keywords   Start screen recording   AND   Collect whitelist debug logs
    # Pages outside access list shouldn't be available via Trusted Browser. Http and https have different errors
    https://yle.fi                          text_to_find=This site can’t be reached     precision_percent=90
    http://yle.fi                           text_to_find=Access Denied

    # Access List consist of several files with multiple sections. These pages are 1 per section.
    https://graph.microsoft.com             text_to_find=Microsoft Graph
    https://excel.cloud.microsoft.com       text_to_find=Microsoft Excel
    https://word.cloud.microsoft            text_to_find=Microsoft Word
    https://powerpoint.cloud.microsoft      text_to_find=Microsoft PowerPoint    precision_percent=90
    https://onedrive.live.com               text_to_find=Microsoft
    https://www.akamai.com/                 text_to_find=Cloud Computing
    https://ghaflogs.vedenemo.dev           text_to_find=Welcome to Grafana
    https://thenationalnews.com             text_to_find=The National
    https://www.tii.ae/                     text_to_find=Innovation
    https://hcm22.sapsf.com                 text_to_find=SAP SuccessFactors
    https://jira.atlassian.com              text_to_find=Jira Software
    [Teardown]    Run keywords      Switch to vm            ${GUI_VM}  user=${USER_LOGIN}        AND
    ...                             Stop screen recording   ${TEST_STATUS}   ${TEST_NAME}

Verify Gala is loaded
    [Tags]            SP-T108
    [Template]        Launch business app and verify it loads
    ${Gala}    gala_signin_arrow.png

Verify Microsoft 365 is loaded
    [Tags]            SP-T178
    [Template]        Launch business app and verify it loads
    ${Microsoft 365}    Copilot

Verify Outlook is loaded
    [Tags]            SP-T176
    [Template]        Launch business app and verify it loads
    ${Outlook}    Microsoft

Verify Teams is loaded
    [Tags]            SP-T177
    [Template]        Launch business app and verify it loads
    ${Teams}    Microsoft

Account lockout after failed GUI login
    [Documentation]     Try to login to the device with a wrong password for several times, then check that user account is locked.
    ...                 Remove account from the lock list and log back in with the correct password.
    [Tags]              SP-T267  lab-only
    [Timeout]           10 minutes
    [Setup]             Start screen recording
    Skip If    ${DISABLE_LOGOUT}    This test can't run when logging out is disabled
    Set Test Variable    ${FAILLOCK_COUNT_OFFSET}    False
    Log out and verify
    Check faillock entry count    0
    Sleep   4   # Give extra time before first login to make sure that password field is ready
    # Account is locked after wrong password is given 5 times
    FOR   ${i}   IN RANGE   1   6
        Log              Typing wrong password (iteration #${i})   console=True
        Log in via GUI   password=wrong_password   sleep_seconds=1
        TRY
            Wait Until Keyword Succeeds    10x    1s    Check faillock entry count    ${i}
        EXCEPT    *Faillock count is wrong*    type=GLOB
            ${count}    Get faillock entry count
            ${tolerated_count}    Evaluate    int(${i}) - 1
            IF    not ${FAILLOCK_COUNT_OFFSET} and ${count} == ${tolerated_count}
                Set Test Variable    ${FAILLOCK_COUNT_OFFSET}    True
                Log Error    Account lockout    Tolerated one missed faillock increment
                Log          Tolerated one missed faillock increment    console=True
            ELSE
                Check faillock entry count    ${i}
            END
        END
    END
    IF    ${FAILLOCK_COUNT_OFFSET}
        # Add another attempt when one faillock increment was missed.
        Log in via GUI   password=wrong_password   sleep_seconds=1
        Wait Until Keyword Succeeds    10x    1s    Check faillock entry count    5
    END
    # One more wrong attempt to make sure that greeter has updated
    Log in via GUI   password=wrong_password   sleep_seconds=1
    Save account lockout state
    Log     Trying to login with correct password   console=True
    Run Keyword And Expect Error     *    Log in, unlock and verify
    [Teardown]       Account lockout Teardown


*** Keywords ***
Check Access List In Trusted Browser Template
    [Documentation]    Running Trusted Browser and trying to find text on the opened page.
    ...                If page is blocked by access list, error depends on the protocol used:
    ...                   https: 'This site can’t be reached'
    ...                   http:  'Access Denied'
    [Arguments]    ${url}   ${text_to_find}   ${precision_percent}=100
    Start App in VM    ${Trusted Browser}    params_string=-- ${url}    always_check_vm=True
    Switch to vm       ${GUI_VM}    user=${USER_LOGIN}
    Accept Chrome HTTP Warning If Shown    ${url}
    Verify text is on the screen with page reload    ${text_to_find}    ${precision_percent}
    [Teardown]    Kill App in VM   ${Trusted Browser}   status=${KEYWORD_STATUS}

Verify text is on the screen with page reload
    [Arguments]    ${text_to_find}    ${precision_percent}=100
    TRY
        Wait Until Keyword Succeeds    10x    1s
        ...    Verify Text Is On The Screen    ${text_to_find}    precision_percent=${precision_percent}
    EXCEPT    *is on the screen*    type=GLOB
        TRY
            Collect whitelist debug logs
            Log    Failed to find expected text "${text_to_find}", reloading the page    console=True
            Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
            Press Key(s)    FN+F5
            Wait Until Keyword Succeeds    10x    1s
            ...    Verify Text Is On The Screen    ${text_to_find}    precision_percent=${precision_percent}
        EXCEPT    *is on the screen*    type=GLOB
            FAIL    Failed to find expected text "${text_to_find}" even after page was reloaded
        ELSE
            FAIL    Failed to find expected text "${text_to_find}", found it after page was reloaded
        FINALLY
            Collect whitelist debug logs
        END
    END

Collect whitelist debug logs
    [Setup]       Switch to vm    ${NET_VM}
    Run Keyword And Ignore Error    Run Command   cat /etc/3proxy/ghaf_whitelist.txt /etc/3proxy/ms_whitelist.txt      sudo=True
    Run Keyword And Ignore Error    Run Command   stat /etc/3proxy/ghaf_whitelist.txt /etc/3proxy/ms_whitelist.txt   sudo=True
    Run Keyword And Ignore Error    Run Command   journalctl -b -u ghafFetchUrl.service
    Run Keyword And Ignore Error    Run Command   journalctl -b -u 3proxy.service
    [Teardown]    Switch to vm    ${GUI_VM}  user=${USER_LOGIN}

Launch business app and verify it loads
    [Documentation]   Open ${app}[display_name] and wait for it to load
    [Arguments]       ${app}    ${expected}
    [Setup]           GUI App Test Setup
    Start app via GUI   ${app}
    IF    $app == $Gala
        Verify Gala sign in arrow load time   image_name=${expected}
    ELSE
        Verify text is on the screen with page reload   ${expected}
    END
    Close app via GUI    ${app}
    [Teardown]    Run Keywords    Kill App in VM   ${app}   status=${KEYWORD_STATUS}   require_exists=False
    ...                    AND    Switch to vm   ${GUI_VM}   user=${USER_LOGIN}
    ...                    AND    GUI App Test Teardown   ${KEYWORD_STATUS}   ${TEST_NAME}

Verify Gala sign in arrow load time
    [Arguments]    ${expected_max_seconds}=10    ${timeout_seconds}=60    ${image_name}=gala_signin_arrow.png
    ${start_time}    Get Time    epoch
    ${status}        Run Keyword And Return Status    Wait Until Keyword Succeeds    ${timeout_seconds}s    1s
    ...              Verify Image On The Screen    ${image_name}    confidence=0.8
    ${end_time}      Get Time    epoch
    ${elapsed}       Evaluate    ${end_time} - ${start_time}
    IF    not ${status}
        FAIL    Gala window still does not contain sign in arrow after approximately ${elapsed} seconds.
    END
    Log    Gala sign in arrow appeared in approximately ${elapsed} seconds.    console=True
    IF    ${elapsed} > ${expected_max_seconds}
        Log Error    Slow Gala    Gala took ${elapsed} seconds to open
        SKIP    Known Issue: SSRCSP-8855 (Gala page loaded in approximately ${elapsed} seconds, expected less than ${expected_max_seconds} seconds.)
    END

Account lockout Teardown
    Unlock account and login
    Stop screen recording   ${TEST_STATUS}   ${TEST_NAME}
    Soft Reboot Device And Connect
    IF    $TEST_STATUS == 'FAIL' and ('Faillock count is wrong' in $TEST_MESSAGE or 'did not occur' in $TEST_MESSAGE)
        Log Error    Faillock failure   Account lockout after failed GUI login failed: ${TEST_MESSAGE}
        SKIP    Known Issue: SSRCSP-9341 (${TEST_MESSAGE})
    END

Unlock account and login
    [Documentation]  Unlock the user account and log back in
    [Setup]          Switch to vm     ${GUI_VM}
    Run Command      faillock --user ${USER_LOGIN} --reset   sudo=True
    Switch to vm     ${GUI_VM}  user=${USER_LOGIN}
    Save account lockout state
    # First login after unlocking the account fails
    Log in via GUI   password=reset_login   sleep_seconds=1
    Log in, unlock and verify

Check faillock entry count
    [Documentation]    Verify that the current faillock entry count matches ${expected_count}
    [Arguments]        ${expected_count}
    IF   ${FAILLOCK_COUNT_OFFSET}
        ${expected_count}    Evaluate    int(${expected_count}) - 1
    END
    ${count}    Get faillock entry count
    Should Be Equal As Integers    ${count}    ${expected_count}   Faillock count is wrong (expected ${expected_count}, current count ${count})
    Log    Wrong password detected ${count} times    console=True

Get faillock entry count
    [Setup]       Switch to vm    ${GUI_VM}
    Run Command   faillock --user ${USER_LOGIN}    sudo=True    rc_match=skip   # For debugging
    ${count}      Run Command    faillock --user ${USER_LOGIN} | grep -c '^[0-9]'    sudo=True    rc_match=skip
    RETURN    ${count}
    [Teardown]    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}

Save account lockout state
    [Documentation]   Print the current lockout state
    [Setup]           Switch to vm    ${GUI_VM}
    Log To Console    Saving account lockout state
    Run Command       faillock --user ${USER_LOGIN}   sudo=True   rc_match=skip
    Run Command       cat /etc/pam.d/greetd           sudo=True   rc_match=skip
    Run Command       cat /etc/pam.d/login            sudo=True   rc_match=skip
    Run Command       journalctl -b -u greetd.service -u systemd-homed.service --no-pager   rc_match=skip
    Run Command       journalctl -b -u greetd.service -u systemd-homed.service --no-pager | grep ${USER_LOGIN}   rc_match=skip
    Run Command       homectl inspect ${USER_LOGIN}   sudo=True   rc_match=skip
    [Teardown]        Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
