# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Library             ../lib/output_parser.py
Resource            ../resources/common_keywords.resource
Resource            ../resources/file_keywords.resource
Resource            ../resources/gui.resource
Resource            ../resources/service_keywords.resource
Resource            ../resources/ssh_keywords.resource
Variables           ../config/apps.json


*** Variables ***
${APP_OUTPUT_FILE}           /home/${USER_LOGIN}/output.log
${APP_WINDOW_WATCH_SCRIPT}   /tmp/robot-app-window-watcher.sh
@{RUNNING_VMS}


*** Keywords ***
GUI App Test Setup
    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
    ${timestamp}    Run Command    date +%s
    Set Test Variable    ${GUI_TEST_START_TIME}    ${timestamp}
    Start screen recording

GUI App Test Teardown
    [Arguments]    ${test_status}    ${test_name}
    Stop screen recording    ${test_status}    ${test_name}
    IF    $test_status == 'FAIL'
        Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
        # "|| true" makes sure that the command won't fail even when there are no matches
        ${journal}    Run Command   journalctl --since '@${GUI_TEST_START_TIME}' --no-pager | grep waypipe || true
        IF    'waypipe-secctx-' in $journal and 'ECONNREFUSED' in $journal
            Log Error    Waypipe socket    Waypipe security-context socket connection refused in ${TEST_NAME} (SSRCSP-9093)
            SKIP    Known issue: SSRCSP-9093 (Waypipe security-context socket connection refused)
        END
    END

App Launch Test Template
    [Arguments]   ${app_key}
    Set Test Documentation   Start ${app_key}[display_name] and verify process started
    Start App in VM          ${app_key}
    [Teardown]    Kill App in VM   ${app_key}   ${APP_OUTPUT_FILE}   status=${KEYWORD_STATUS}

Start App in VM
    [Documentation]    Use always_check_vm=True if calling from tests other than functional
    ...                After calling for this keyword use "Kill App in VM" in the test teardown
    [Arguments]    ${app_key}   ${always_check_vm}=False    ${params_string}=${EMPTY}

    IF    '${app_key}[VM]' not in ${RUNNING_VMS} or ${always_check_vm}   Check that appVM is running   ${app_key}
    Check that App is not running in VM    ${app_key}   range=1   before_launch_check=True

    ${toplevels_before}   Get GUI VM toplevels
    Start application     ${app_key}[display_name]    params_string=${params_string}
    Check that App is running in VM    ${app_key}   range=5
    ${wait_start}          Get Time    epoch
    Set Test Variable      ${APP_LAUNCH_WAIT_START}    ${wait_start}
    Wait for app window    ${app_key}    ${toplevels_before}
    # Known issue SSRCSP-9250 on storeDisk images
    [Teardown]   Run Keyword If   "${KEYWORD_STATUS}" == 'FAIL' and 'intel-laptop-storeDisk-debug' in $JOB
    ...          Wait for app window on storeDisk   ${app_key}    ${toplevels_before}

Wait for app window on storeDisk
    [Arguments]    ${app_key}   ${toplevels_before}
    TRY
        # Give storeDisk image extra time to open the window
        Wait for app window    ${app_key}    ${toplevels_before}   iterations=20x
    EXCEPT    AS    ${error}
        ${wait_end}         Get Time    epoch
        ${wait_duration}    Evaluate    int(${wait_end}) - int(${APP_LAUNCH_WAIT_START})
        FAIL    App window is not open ${wait_duration} seconds after process started (${error})
    ELSE
        ${wait_end}         Get Time    epoch
        ${wait_duration}    Evaluate    int(${wait_end}) - int(${APP_LAUNCH_WAIT_START})
        Log Error   StoreDisk app window   App window for ${app_key}[display_name] took ${wait_duration} seconds to open after process started
        SKIP    Known Issue: SSRCSP-9250 (App window was too slow, it opened ${wait_duration} seconds after process started)
    END

Get GUI VM toplevels
    [Documentation]    Return the Wayland toplevels currently shown by the GUI VM compositor.
    Switch to vm    ${GUI_VM}      user=${USER_LOGIN}
    ${toplevels}    Run Command    WAYLAND_DISPLAY=wayland-1 lswt --custom at
    RETURN    ${toplevels}

Wait for app window
    [Documentation]    Wait until the GUI VM has more toplevels and any expected app ID or title appears.
    [Arguments]        ${app_key}    ${toplevels_before}   ${iterations}=10x
    ${expected_windows}   Get expected app windows   ${app_key}
    TRY
        Wait Until Keyword Succeeds    ${iterations}    0.5s    App window should be open    ${toplevels_before}    @{expected_windows}
    EXCEPT    AS    ${error}
        Run Keyword And Ignore Error    Run Keywords
        ...    Take Remote Screenshot And Download
        ...    AND    Timestamp last screenshot
        Fail    ${error}
    END

App window should be open
    [Arguments]    ${toplevels_before}    @{expected_windows}
    ${toplevels_after}    Get GUI VM toplevels
    ${before_count}    Get Line Count    ${toplevels_before}
    ${after_count}     Get Line Count    ${toplevels_after}
    Should Be True    ${after_count} > ${before_count}    msg=Expected new windows for @{expected_windows}, but no new ones were found after app started
    Should Contain Any    ${toplevels_after}    @{expected_windows}   msg=None of the expected windows ${expected_windows} appeared in ${toplevels_after}

Get expected app windows
    [Documentation]    Return configured app ID and possible window title for an app.
    [Arguments]        ${app_key}
    ${expected_windows}    Create List
    FOR    ${key}    IN    app_id    alternative_title
        ${value}    Get From Dictionary    ${app_key}    ${key}    default=${EMPTY}
        IF    $value    Append To List    ${expected_windows}    ${value}
    END
    RETURN    ${expected_windows}

Launch app and wait for window
    [Documentation]   Press Enter and return the elapsed time when the app window appears.
    [Arguments]       ${app_key}
    [Setup]           Switch to vm   ${GUI_VM}  user=${USER_LOGIN}
    Put File             ${CURDIR}/../test-files/app_window_watcher.sh   ${APP_WINDOW_WATCH_SCRIPT}
    Run Command          chmod 755 ${APP_WINDOW_WATCH_SCRIPT}
    ${expected_windows}  Get expected app windows   ${app_key}
    ${quoted_windows}    Create List
    FOR  ${window}  IN  @{expected_windows}
        Append To List   ${quoted_windows}   '${window}'
    END
    ${command}           Catenate   SEPARATOR=${SPACE}   ${APP_WINDOW_WATCH_SCRIPT}   @{quoted_windows}
    ${output}            Run Command   ${command}   timeout=15
    ${launch_time}       Convert To Number   ${output}
    RETURN               ${launch_time}

Check that appVM is running
    [Arguments]    ${app_key}
    Check if ssh is ready on vm   ${app_key}[VM]   timeout=60
    Switch to vm      ${app_key}[VM]
    # Wait until VM systemctl status is not at starting
    Verify Systemctl status

    Append To List   ${RUNNING_VMS}   ${app_key}[VM]
    Log    ${RUNNING_VMS}

Start application
    [Arguments]      ${app_name}    ${params_string}=${EMPTY}
    [Setup]    Switch to vm   ${GUI_VM}  user=${USER_LOGIN}
    Log    Starting ${app_name}   console=True
    Run Command  nohup sh -c 'ghaf-open "${app_name}" ${params_string}' > ${APP_OUTPUT_FILE} 2>&1 &

Check that App is running in VM
    [Arguments]    ${app_key}   ${range}=2
    ${user}        Set Variable If   '${app_key}[VM]' == '${GUI_VM}'   ${USER_LOGIN}   ghaf
    Switch to vm   ${app_key}[VM]   user=${user}
    Wait Until Keyword Succeeds    ${range}x    1s   Check that process is running   ${app_key}[process_name]

Check that App is not running in VM
    [Arguments]   ${app_key}   ${range}=2   ${before_launch_check}=False
    ${user}              Set Variable If   '${app_key}[VM]' == '${GUI_VM}'   ${USER_LOGIN}   ghaf
    Switch to vm         ${app_key}[VM]   user=${user}
    ${error_message}     Set Variable If      ${before_launch_check}   already running    still running
    Wait Until Keyword Succeeds    ${range}x    1s    Check that process is not running    ${app_key}[process_name]    ${error_message}

Log and remove app output
    [Documentation]    Save app output from ${GUI_VM} and remove the output file.
    [Arguments]   ${file}
    Switch to vm  ${GUI_VM}  user=${USER_LOGIN}
    Run Command   cat ${file}
    Remove file   ${file}

Log app vm journalctl
    [Documentation]    Log journalctl from ${app_key}[VM]
    [Arguments]   ${app_key}
    ${user}       Set Variable If   '${app_key}[VM]' == '${GUI_VM}'   ${USER_LOGIN}   ghaf
    Switch to vm  ${app_key}[VM]  user=${user}
    Run Command   journalctl -b

Kill App in VM
    [Documentation]   Connects to app-vm and kills app ${app_key}[display_name].
    ...    Use after "Start application in VM", call this keyword from the test teardown.
    [Arguments]   ${app_key}   ${log_file}=None   ${status}=${TEST_STATUS}   ${require_exists}=True
    ${user}      Set Variable If      '${app_key}[VM]' == '${GUI_VM}'     ${USER_LOGIN}   ghaf
    ${sudo}      Set Variable If      '${app_key}[VM]' == '${GUI_VM}'     False           True

    Switch to vm    ${app_key}[VM]    user=${user}
    # Capture D-state diagnostics before cleanup when a GUI application failed to start.
    IF    '${status}' == 'FAIL' and '${app_key}[VM]' == '${GUI_VM}'
        Run Keyword And Ignore Error    Log blocked process diagnostics
    END
    Kill process by name    ${app_key}[process_name]    sudo=${sudo}    require_exists=${require_exists}

    IF    '${log_file}' != 'None'    Log and remove app output    ${log_file}
    IF    '${status}' == 'FAIL'      Log app vm journalctl        ${app_key}

Start app via GUI
    [Documentation]    Start Application via GUI and verify related process started
    [Arguments]        ${app_key}   ${measure_time}=False
    Check that appVM is running          ${app_key}
    Check that App is not running in VM   ${app_key}   range=1   before_launch_check=True

    Open app menu
    TRY
        Wait Until Keyword Succeeds    2x    0.3s    Type and verify app search text    ${app_key}[display_name]
    EXCEPT    AS    ${error}
        Press Key(s)    ESC
        FAIL    ${error}
    END

    # In some cases correct app is not the first one that is listed
    ${menu_result_offset}    Get From Dictionary    ${app_key}    menu_result_offset    default=0
    FOR    ${i}    IN RANGE    ${menu_result_offset}
        Press Key(s)    TAB
    END

    IF   ${measure_time}
        ${launch_time}   Launch app and wait for window    ${app_key}
        Log              Launch time of ${app_key}[display_name]: ${launch_time}    console=True
        RETURN           ${launch_time}
    ELSE
        Press Key(s)      ENTER
        Check that App is running in VM   ${app_key}   range=10
    END
    [Teardown]   Switch to vm   ${GUI_VM}  user=${USER_LOGIN}

Type and verify app search text
    [Documentation]    Clear and type the app name; log a missing search text before failing so the caller can retry
    [Arguments]        ${app_name}
    Press Key(s)       LEFTCTRL+A
    Press Key(s)       BACKSPACE
    Type string        ${app_name}
    ${text_matches}    Run Keyword And Return Status    Wait Until Keyword Succeeds     3x    0.3s
    ...                Verify app search text    ${app_name}
    IF    ${text_matches}    RETURN
    Timestamp last screenshot
    ${message}   Set Variable    App Library search field did not show ${app_name} (${TEST_NAME})
    Log Error    App Library search text not found    ${message}
    FAIL         ${message}

Verify app search text
    [Documentation]    Check only the search field in the default 1920x1200 layout
    [Arguments]        ${app_name}
    ${screenshot}      Take Remote Screenshot And Download
    ${cropped}         Crop Image    ${screenshot}    ${GUI_OUTPUT_DIR}/app_search.png
    ...    left=${800}    top=${82}    right=${1152}    bottom=${110}
    ${is_visible}    ${_}    Is Text On The Screen    ${cropped}    ${app_name}    precision=85
    Should Be True   ${is_visible}    App Library search text did not contain '${app_name}'

Open app menu
    [Documentation]   Open app menu and focus its search field
    [Setup]           Switch to vm   ${GUI_VM}  user=${USER_LOGIN}
    Log To Console    Opening app menu
    Press Key(s)       LEFTMETA
    TRY
        # Find the app menu magnifying glass to confirm the menu is open and click it to focus the search field
        Locate and click  image    search-neg.png    confidence=0.90    iterations=10
    EXCEPT
        Log To Console    App menu did not open, trying again (it might have already been open)
        Locate and click  image  ${APP_MENU_LAUNCHER}  0.95  10
        Locate and click  image    search-neg.png    confidence=0.90    iterations=10
    END

Close app via GUI
    [Documentation]    Close Application via GUI and verify related process stopped
    [Arguments]        ${app_key}   ${verify_is_killed}=True
    Check that App is running in VM    ${app_key}   range=5
    Switch to vm       ${GUI_VM}  user=${USER_LOGIN}
    Log To Console     Clicking the close button of the application window
    Locate and click   image  ${app_key}[close_button]  0.92  iterations=25  wiggle=True
    IF  ${verify_is_killed}
        ${status}          Run Keyword And Return Status  Check that App is not running in VM    ${app_key}   range=5
        Should Be True     ${status}   Failed to close the application
    END
    # In case closing the app via GUI failed
    [Teardown]     Run Keywords   Kill App in VM   ${app_key}   status=${KEYWORD_STATUS}  require_exists=${False}
    ...            AND   Switch to vm   ${GUI_VM}  user=${USER_LOGIN}   AND   Move cursor to corner
