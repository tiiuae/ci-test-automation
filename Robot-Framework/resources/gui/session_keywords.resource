# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Keywords for GUI login, logout, and session state.

Resource            ../app_keywords.resource
Resource            ../common_keywords.resource
Resource            ../file_keywords.resource
Resource            ../ssh.resource
Resource            screenshot_keywords.resource
Resource            ydotool_keywords.resource


*** Variables ***
${DISABLE_LOGOUT}    ${False}
${LOCK_ICON}         lock.png
${APP_MENU_LAUNCHER}   launcher.png


*** Keywords ***
Log in, unlock and verify
    [Documentation]   Open desktop by logging in or unlocking. Verify that desktop is available.
    # Make sure that either greeter or user are controlling the screen before continuing
    ${logout_status}    Check if logged out   1
    IF  not ${logout_status}
        ${user_session}    Run Keyword And Return Status    Verify login session
        IF  not ${user_session}
            Log    Neither a user nor a greeter session is on a seat yet, re-checking    console=True
            ${logout_status}    Check if logged out   10
        END
    END
    IF  ${logout_status}
        Log in via GUI
        ${start_time}        Get Time    epoch
        Wait Until Keyword Succeeds      10s    1s    Verify login session
        Wait for desktop readiness       iterations=100
        ${end_time}          Get Time    epoch
        ${LOGIN_TIME}        Evaluate    ${end_time} - ${start_time}
        Log                  Desktop opened after ${LOGIN_TIME} seconds   console=True
        Set Test Variable    ${LOGIN_TIME}
    ELSE
        ${lock}       Check if locked
        IF  ${lock}   Unlock
        Wait for desktop readiness
    END

    Kill Initial Setup
    Disable automatic suspension
    Set do not disturb state   true

Log out and verify
    [Documentation]   Log out. Verify that session was logged out.
    Set do not disturb state   false
    # Allow disabling logout in case of running test automation locally from ghaf-host.
    # This prevents terminal from being shutdown and allows test run to finish.
    IF  ${DISABLE_LOGOUT}
        Log To Console    Log out disabled. Skipping log out procedure.
        RETURN
    END
    ${logout_status}      Check if logged out    1
    IF  not ${logout_status}
        ${lock}       Check if locked
        IF  ${lock}   Unlock
        Log out with loginctl
        ${logout_status}  Check if logged out
        IF  not ${logout_status}    FAIL  Failed to log out.
    END

Log in via GUI
    [Documentation]   Log in by typing password
    [Arguments]       ${password}=${USER_PASSWORD}   ${sleep_seconds}=5
    Log To Console    Logging in
    Wait Until Keyword Succeeds    60s    1s    Verify login session    greeter
    # Sleep is needed to make sure that greeter is ready, screenshots can't be used because greeter has control of the screen
    Sleep    ${sleep_seconds}
    # Make sure that password field is active by clicking on screen
    Run ydotool command   mousemove --absolute -x 50 -y 50   sudo=True
    Click   sudo=True

    IF  "${DEVICE_TYPE}" == "dell-7330"    Sleep  5
    Confidential password write  ${password}   user=${LOGIN}

Log out with loginctl
    [Documentation]   Log out from the laptop
    # Allow disabling logout in case of running test automation locally from ghaf-host.
    # This prevents terminal from being shutdown and allows test run to finish.
    IF  ${DISABLE_LOGOUT}
        Log To Console    Log out disabled. Skipping log out procedure.
        RETURN
    END
    Switch to vm          ${GUI_VM}
    ${session_ids}        Run Command      loginctl list-sessions --no-legend | awk '$3 == "${USER_LOGIN}" && $4 == "seat0" {print $1}'
    Run Command           loginctl         # For debugging
    @{session_ids}        Split To Lines    ${session_ids}
    Should Not Be Empty   ${session_ids}    No active session found for ${USER_LOGIN}
    ${session_count}      Get Length        ${session_ids}
    IF    ${session_count} > 1    Log Error    Multiple sessions    Logged out ${session_count} sessions
    FOR    ${session_id}    IN    @{session_ids}
        Run Command       loginctl terminate-session ${session_id}   sudo=True
    END
    [Teardown]   Switch to vm   ${GUI_VM}  user=${USER_LOGIN}

Verify login session
    [Documentation]   Confirm that the given user has an active login session on a seat
    [Arguments]       ${session_user}=${USER_LOGIN}
    Run Command       loginctl list-sessions   # For debugging
    ${sessions}       Run Command   loginctl list-sessions | grep seat   rc_match=skip
    IF    $session_user in $sessions
        Log   Found active GUI session for ${session_user}   console=True
        RETURN
    END
    Log     No active GUI session found for ${session_user}   console=True
    FAIL    User ${session_user} is not logged in

Check if logged out
    [Documentation]    Check if system is in logged out state
    [Arguments]        ${iterations}=10
    FOR   ${i}   IN RANGE  ${iterations}
        ${status}    ${output}    Run Keyword And Ignore Error    Verify login session    greeter
        IF    '${status}' == 'PASS'
            Log      Found active greeter session, user is logged out  console=True
            RETURN    ${True}
        ELSE
            Log      No active greeter session found, user is logged in  console=True
        END
        Sleep  1
    END
    RETURN    ${False}

Check if locked
    [Documentation]    Check if the screen lock is active
    [Arguments]        ${iterations}=1    ${debug_screenshot}=False
    ${status}   ${output}      Run Keyword And Ignore Error   Locate on screen  image  ${LOCK_ICON}  0.95  ${iterations}  debug_screenshot=${debug_screenshot}
    IF  '${status}' == 'PASS'
        Log To Console    Screen is locked
        RETURN    ${True}
    END
    Log To Console    Screen lock is not active
    RETURN    ${False}

Unlock
    [Documentation]    Unlock the screen be typing password
    # Make sure that password field is active by clicking it
    Locate and click   image  ${LOCK_ICON}   0.95  10
    Confidential password write  ${USER_PASSWORD}
    Sleep   2

Wait for desktop readiness
    [Documentation]   Wait until launcher icon is visible and portal service is running
    [Tags]            robot:recursive-stop-on-failure
    [Arguments]       ${iterations}=30
    Log To Console    Verifying login by trying to detect the launcher icon
    Locate on screen  image  ${APP_MENU_LAUNCHER}  0.95  ${iterations}
    Verify service status   range=${iterations}   service=xdg-desktop-portal.service   expected_state=active   expected_substate=running    user=${True}

Disable automatic suspension
    [Documentation]   Make sure that the device does not turn off during tests
    Log To Console    Disabling automated lock and suspend
    Run Command       echo None > /home/${USER_LOGIN}/.config/cosmic/com.system76.CosmicIdle/v1/screen_off_time
    Run Command       echo None > /home/${USER_LOGIN}/.config/cosmic/com.system76.CosmicIdle/v1/suspend_on_ac_time
    Run Command       echo None > /home/${USER_LOGIN}/.config/cosmic/com.system76.CosmicIdle/v1/suspend_on_battery_time

Enable automatic suspension
    [Documentation]   Switch back to default suspension times
    Log To Console    Enabling automated lock and suspend
    Remove file       /home/${USER_LOGIN}/.config/cosmic/com.system76.CosmicIdle/v1/screen_off_time
    Remove file       /home/${USER_LOGIN}/.config/cosmic/com.system76.CosmicIdle/v1/suspend_on_ac_time
    Remove file       /home/${USER_LOGIN}/.config/cosmic/com.system76.CosmicIdle/v1/suspend_on_battery_time

Set do not disturb state
    [Documentation]   Set do not disturb to true or false
    [Arguments]       ${state}
    Log To Console    Setting Do Not Disturb to ${state}
    Run Command   echo ${state} > ~/.config/cosmic/com.system76.CosmicNotifications/v1/do_not_disturb
    # Make sure that currently shown notifications get closed
    IF   $state == "true"
        Run Command   echo 0 > ~/.config/cosmic/com.system76.CosmicNotifications/v1/max_notifications
    ELSE
        Run Command   echo 3 > ~/.config/cosmic/com.system76.CosmicNotifications/v1/max_notifications
    END

Kill Initial Setup
    TRY
        Check file exists   .config/cosmic-initial-setup-done
    EXCEPT
        # Wait for the initial setup to start
        Run Keyword and Ignore Error     Check that App is running in VM   ${Cosmic Initial Setup}   range=5
        # Kill the initial setup so that it does not interfere with tests
        Kill process by name   ${Cosmic Initial Setup}[process_name]   sudo=False   require_exists=False
    END
