# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Testing automatic suspension

Library             ../../lib/output_parser.py
Resource            ../../resources/app_keywords.resource
Resource            ../../resources/common_keywords.resource
Resource            ../../resources/device_control.resource
Resource            ../../resources/gui-vm_keywords.resource
Resource            ../../resources/gui.resource
Resource            ../../resources/measurement_keywords.resource
Resource            ../../resources/setup_keywords.resource
Resource            ../../resources/ssh_keywords.resource
Resource            ../../resources/suspend_diagnostics.resource


*** Test Cases ***
Automatic suspension
    [Documentation]   Wait and check that
    ...               in the beginning brightness is 100 %
    ...               in 5 min - the screen locks and turns off
    ...               in 15 min - the laptop is suspended
    ...               in 20 min press the button and check that laptop woke up
    [Tags]            SP-T162  lenovo-x1  darter-pro  lab-only
    [Setup]           Test setup

    ${suspended_power_limit}     Set Variable    3500
    ${rel_power_change_limit}    Set Variable    25

    Check the screen state   on
    Check screen brightness  ${max_brightness}

    Start power measurement  ${BUILD_ID}   timeout=1500
    Switch to vm    ${GUI_VM}   user=${USER_LOGIN}

    Wait With Suspend UART Capture    60
    Set timestamp            before_suspend_start
    Wait With Suspend UART Capture    60
    Set timestamp            before_suspend_end
    Wait With Suspend UART Capture    200

    Check the screen state   off

    Wait With Suspend UART Capture    610

    Wait For Device Going Offline   ${DEVICE_IP_ADDRESS}

    Wait With Suspend UART Capture    60
    Set timestamp            suspend_start
    Wait With Suspend UART Capture    240
    Set timestamp            suspend_end

    Wake up device
    Close All Connections
    Start ydotoold
    Switch to vm             ${GUI_VM}   user=${USER_LOGIN}

    # Sometimes screen wakeup has required a mouse move
    Wiggle cursor

    Wait Until Keyword Succeeds   30s   2s    Check the screen state   on

    Log To Console           Checking if the screen is in locked state after wake up
    ${locked}                Check if locked   iterations=3   debug_screenshot=True
    Should Be True           ${locked}    Screen lock not active after wake up

    Unlock
    Wait for desktop readiness

    # Power level comparison in the same login gui state as in the beginning
    # Applied only if power measurement agent is available in the setup
    IF  $SSH_MEASUREMENT!='${EMPTY}'
        Wait                     120
        Set timestamp            after_suspend_start
        Wait                     60
        Set timestamp            after_suspend_end

        Generate power plot      ${BUILD_ID}   ${TEST NAME}
        Stop recording power

        ${max_suspended_power}   Check max power during suspension   ${BUILD_ID}
        ${power_changed}         Measure power level change  ${BUILD_ID}  ${rel_power_change_limit}  ${before_suspend_start}  ${before_suspend_end}  ${after_suspend_start}  ${after_suspend_end}

        IF  ${max_suspended_power} > ${suspended_power_limit}
            FAIL    Power consumption exceptionally high during suspension\nMax suspended power: ${max_suspended_power}mW\nTest limit: ${suspended_power_limit}mW
        END

        IF  ${power_changed}!=${False}
            FAIL  Max suspended power ${max_suspended_power}mW (test limit ${suspended_power_limit}mW)\nPower consumption level increased ${power_changed}% over suspension and wake up (test limit ${rel_power_change_limit}%)
        END
    END
    [Teardown]        Test teardown

Suspend and wake up with apps running
    [Documentation]   Launch several apps in different VM and verify, that they are still running after suspension
    [Tags]            SP-T208  lenovo-x1  darter-pro  lab-only
    [Setup]           GUI App Test Setup
    ${screen_before_apps}       Take Remote Screenshot And Download     to=${GUI_OUTPUT_DIR}/suspend_and_wake_up_before_apps.jpeg
    ${app_statuses}   Launch several apps in different VMs
    Suspend device via GUI and wake up     ${app_statuses}
    Check apps are running after wake up   ${app_statuses}      ${screen_before_apps}
    [Teardown]        App suspension test teardown


*** Keywords ***
Test setup
    Start screen recording
    Enable automatic suspension
    Save max brightness
    Set display to max brightness
    Wiggle cursor
    Start Suspend Diagnostics

Test teardown
    Stop Suspend Diagnostics
    IF  $TEST_STATUS!='PASS'
        Hard Reboot Device And Connect
    END
    Switch to vm   ${GUI_VM}   user=${USER_LOGIN}
    Stop screen recording   ${TEST_STATUS}   ${TEST_NAME}

App suspension test teardown
    Stop Suspend Diagnostics
    ${ssh_available}    Try To Check Ssh On Device    retry=3x    interval=1s    ssh_timeout=5s
    IF    not ${ssh_available}
        Hard Reboot Device And Connect
    ELSE
        Kill App in VM    ${Google Chrome}    status=PASS    require_exists=False
        Kill App in VM    ${Zoom}             status=PASS    require_exists=False
        Kill App in VM    ${Gala}             status=PASS    require_exists=False
        Kill App in VM    ${COSMIC Files}     status=PASS    require_exists=False
    END
    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
    GUI App Test Teardown    ${TEST_STATUS}    ${TEST_NAME}
    Run Keyword If Test Passed    Remove Captured Screenshots

Save max brightness
    ${device}     Run Command    ls /sys/class/backlight/
    ${max}        Run Command    cat /sys/class/backlight/${device}/max_brightness
    Set Test Variable  ${max_brightness}     ${max}
    Log                Max brightness value is ${max}  console=True

Set display to max brightness
    [Setup]   Switch to vm    ${GUI_VM}
    ${current_brightness}    Get screen brightness   log_brightness=False
    IF   ${current_brightness} != ${max_brightness}
        Set brightness   100%
        ${current_brightness}   Get screen brightness
        Should be Equal As Numbers    ${current_brightness}   ${max_brightness}
    END
    [Teardown]   Switch to vm    ${GUI_VM}  user=${USER_LOGIN}

Check screen brightness
    [Arguments]       ${expected_brightness}
    ${output}     Get screen brightness
    Should be Equal As Numbers   ${output}  ${expected_brightness}   The screen brightness is ${output}, expected ${expected_brightness}

Suspend device via GUI and wake up
    [Arguments]    ${app_statuses}
    ${any_app_started}    Evaluate    any($app_statuses.values())
    IF    not ${any_app_started}
        FAIL    PRECONDITION FAILED: No applications were launched. The test could not be performed.
    END
    Start Suspend Diagnostics
    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
    Select power menu option   x=815   y=120
    Confirm suspension and wake up the device

Launch several apps in different VMs
    ${app_statuses}      Create Dictionary
    ${started}           Run Keyword And Return Status    Start app via GUI    ${COSMIC Files}
    Set To Dictionary    ${app_statuses}    files=${started}
    ${started}           Run Keyword And Return Status    Start App in VM    ${Gala}
    Set To Dictionary    ${app_statuses}    gala=${started}
    ${started}           Run Keyword And Return Status    Start App in VM    ${Zoom}
    Set To Dictionary    ${app_statuses}    zoom=${started}
    IF    ${started}
        Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
        Accept Chrome Terms Of Service If Shown    ${Zoom}    attempts=2    interval=500ms
    END
    ${started}           Run Keyword And Return Status    Start App in VM    ${App Store}
    Set To Dictionary    ${app_statuses}    app_store=${started}
    RETURN    ${app_statuses}

Check apps are running after wake up
    [Documentation]    The order is important:
    ...                It should be reverse to the order from the keyword 'Launch several apps in different VMs'.
    ...                Expecting Apps to be opened in the same order.
    [Arguments]    ${app_statuses}      ${screen_before_apps}
    Run Keyword And Continue On Failure    Run Keyword If    ${app_statuses}[app_store]    Check that App is running and visible    ${App Store}        Explore     ${screen_before_apps}
    Run Keyword And Continue On Failure    Run Keyword If    ${app_statuses}[zoom]         Check that App is running and visible    ${Zoom}             Zoom       ${screen_before_apps}
    Run Keyword And Continue On Failure    Run Keyword If    ${app_statuses}[gala]         Check that App is running and visible    ${Gala}             business   ${screen_before_apps}
    Run Keyword And Continue On Failure    Run Keyword If    ${app_statuses}[files]        Check that App is running and visible    ${COSMIC Files}     Shares     ${screen_before_apps}
    [Teardown]    Verify app launch precondition    ${app_statuses}    ${KEYWORD_STATUS}

Check that App is running and visible
    [Arguments]     ${app_key}    ${text_to_check}  ${screen_before_apps}
    Check that App is running in VM    ${app_key}
    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
    ${cropped}    Capture Changes Since Screenshot  ${screen_before_apps}   ${app_key}[display_name]

    #  The header of an inactive window may contain light-gray text on a dark-gray background
    #  Increasing contrast for grey color and inverting colors for better text recognition.
    Convert Image    ${cropped}    options=-colorspace Gray -level 10%,50% -negate
    ${is_found}   ${_}    Is Text On The Screen    ${cropped}    ${text_to_check}
    Should Be True    ${is_found}    msg=Expected to find text '${text_to_check}' for the app '${app_key}[display_name]' after wake up, but failed to find

    [Teardown]   Kill App in VM    ${app_key}    status=${KEYWORD_STATUS}

Verify app launch precondition
    [Arguments]    ${app_statuses}    ${check_status}
    ${failed_to_start}    Evaluate    ', '.join(name for name, started in $app_statuses.items() if not started)
    ${started_apps}    Evaluate    ', '.join(name for name, started in $app_statuses.items() if started)
    IF    not $failed_to_start
        RETURN
    ELSE IF    $check_status == 'PASS'
        FAIL    PRECONDITION PARTIALLY SATISFIED: Failed to launch: ${failed_to_start}. Suspend/wake verification passed for: ${started_apps}.
    ELSE
        FAIL    PRECONDITION PARTIALLY SATISFIED: Failed to launch: ${failed_to_start}. Suspend/wake verification also failed.
    END
