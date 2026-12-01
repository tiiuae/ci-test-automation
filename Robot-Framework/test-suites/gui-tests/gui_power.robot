# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Testing power options

Resource            ../../resources/common_keywords.resource
Resource            ../../resources/device_control.resource
Resource            ../../resources/gui-vm_keywords.resource
Resource            ../../resources/gui_keywords.resource
Resource            ../../resources/measurement_keywords.resource
Resource            ../../resources/serial_keywords.resource
Resource            ../../resources/setup_keywords.resource
Resource            ../../resources/ssh_keywords.resource

Test Setup          GUI Power Test Setup
Test Teardown       GUI Power Test Teardown

Test Tags           gui-power


*** Test Cases ***
Suspend and wake up from power menu
    [Documentation]   Suspend the device via GUI taskbar suspend icon and wake up.
    ...               Logs device power consumption during the test
    ...               if power measurement tooling is set.
    [Tags]            SP-T492  lenovo-x1  darter-pro  lab-only
    Start power measurement       ${BUILD_ID}   timeout=180
    # Connect back to gui-vm after power measurement has been started
    Switch to vm    ${GUI_VM}   user=${USER_LOGIN}

    Select power menu option   x=815   y=120
    Confirm suspension and wake up the device

    Generate power plot           ${BUILD_ID}   ${TEST NAME}
    Stop recording power

Lock and Unlock from power menu
    [Documentation]   Lock the screen via GUI power menu lock icon and check that the screen is locked.
    ...               Unlock lock screen by typing the password and check that desktop is available.
    [Tags]            SP-T493  lock  lenovo-x1  darter-pro
    Select power menu option   text=Lock
    ${lock}           Check if locked   iterations=3   debug_screenshot=True
    IF  not ${lock}   FAIL    Failed to lock the screen
    Unlock
    Wait for desktop readiness

Lock screen with shortcut
    [Documentation]   Lock the screen via shortcut and verify locked state.
    ...               Unlock lock screen by typing the password and check that desktop is available.
    [Tags]            SP-T401  lock  lenovo-x1  darter-pro
    Press Key(s)      LEFTMETA+ESC
    ${lock}           Check if locked   iterations=3   debug_screenshot=True
    IF  not ${lock}   FAIL    Failed to lock the screen
    Unlock
    Wait for desktop readiness

Reboot from power menu
    [Documentation]   Reboot the device via GUI power menu reboot icon.
    ...               Check that it shuts down. Check that it turns on and boots to login screen.
    [Tags]            SP-T494  lenovo-x1  darter-pro  lab-only
    Select power menu option   x=870   y=120   confirmation=True
    ${start_time}     Get Time    epoch
    Verify shutdown via network
    Connect After Reboot   soft_reboot=True
    ${end_time}       Get Time    epoch
    Login to laptop
    ${elapsed}        Evaluate    ${end_time} - ${start_time}
    ${reboot_limit}   Convert To Integer    90
    Log               Reboot took ${elapsed} seconds   console=True

    IF    ${elapsed} > ${reboot_limit}
        ${switchbot_retry_time}    Get Switchbot Retry Time    # Always zero on Lenovo; SwitchBot is only used on Darter here.
        IF    ${elapsed} - ${switchbot_retry_time} <= ${reboot_limit}
            Log Error    SwitchBot retry delay    Reboot took ${elapsed}s, including ${switchbot_retry_time}s of SwitchBot retries.
            Skip         Reboot took too long: ${elapsed} seconds, including ${switchbot_retry_time} seconds of SwitchBot retries.
        END
        Skip If Gui-vm Timed Out On Previous Boot   message=Reboot took too long: ${elapsed} seconds (expected < ${reboot_limit})
    END
    Should Not Be True    ${elapsed} > ${reboot_limit}    msg=Reboot took too long: ${elapsed} seconds (expected < ${reboot_limit})

Shutdown from power menu
    [Documentation]   Shutdown the device via GUI power menu shutdown icon.
    ...               Check that it shuts down and then wakes up with a short power button press.
    [Tags]            SP-T495  lenovo-x1  darter-pro  lab-only
    Select power menu option   x=925   y=120   confirmation=True
    Set Test Variable          ${max_elapsed}  25

    ${start_time}     Get Time    epoch
    ${end_time}       Wait Until Device Is Down
    ${elapsed}        Evaluate    ${end_time} - ${start_time}
    Log               Shutdown took ${elapsed} seconds   console=True
    #  Wait time extended from 10 to 20 due to SSRCSP-9231
    IF    ${elapsed} <= ${max_elapsed}
        ${wait_time}  Evaluate    ${max_elapsed} - ${elapsed} + 20
        Wait          ${wait_time}
    ELSE
        Wait          20
    END
    Turn Laptop On
    Connect After Reboot
    Login to laptop

    IF    ${elapsed} > ${max_elapsed}
        Skip If Gui-vm Timed Out On Previous Boot   message=Shutdown took too long: ${elapsed} seconds (expected < ${max_elapsed})
    END
    Should Not Be True    ${elapsed} > ${max_elapsed}    msg=Shutdown took too long: ${elapsed} seconds (expected < ${max_elapsed})

Log out and log in from power menu
    [Documentation]   Logout via GUI power menu icon and verify logged out state.
    ...               Login and verify that desktop is available.
    [Tags]            SP-T496  logoutlogin  lenovo-x1  darter-pro
    Skip If    ${DISABLE_LOGOUT}    This test can't run when logging out is disabled
    Select power menu option   text=LogOut   confirmation=True
    ${logout_status}            Check if logged out
    Should Be True              ${logout_status}    Logout failed
    Log in, unlock and verify

Log out and log in with shortcut
    [Documentation]   Logout via logout shortcut and verify logged out state.
    ...               Login and verify that desktop is available.
    [Tags]            SP-T402  lenovo-x1  darter-pro
    Skip If    ${DISABLE_LOGOUT}    This test can't run when logging out is disabled
    Press Key(s)                LEFTMETA+LEFTSHIFT+ESC
    Locate on screen            text  Quit  10
    Tab and enter               tabs=1
    ${logout_status}            Check if logged out
    Should Be True              ${logout_status}    Logout failed
    Log in, unlock and verify

Suspend and wake up from lock screen
    [Documentation]   Suspend the device from lock screen suspend icon and wake up.
    [Tags]            SP-T245  lenovo-x1  darter-pro  lab-only
    Press Key(s)          LEFTMETA+ESC
    Locate on screen      image  ${LOCK_ICON}      0.95
    Locate and click      image  suspend-neg.png   0.95
    Confirm suspension and wake up the device


*** Keywords ***
GUI Power Test Setup
    ${gui_power_log_since}    BuiltIn.Get Time   epoch
    Set Test Variable         ${gui_power_log_since}
    Switch to vm    ${GUI_VM}   user=${USER_LOGIN}
    Start screen recording

GUI Power Test Teardown
    IF  $TEST_STATUS != 'PASS' and 'took too long' not in $TEST_MESSAGE
        Hard Reboot Device And Connect
        IF    ${IS_AVAILABLE}
            ssh_keywords.Save log   ${GUI_VM}  ${gui_power_log_since}
            ssh_keywords.Save log   ${HOST}    ${gui_power_log_since}
            Switch to vm            ${GUI_VM}  user=${USER_LOGIN}
            Save screen recording   ${TEST_STATUS}   ${TEST_NAME}
        END
    ELSE
        Switch to vm    ${GUI_VM}   user=${USER_LOGIN}
        Stop screen recording   ${TEST_STATUS}   ${TEST_NAME}
    END

Skip If Gui-vm Timed Out On Previous Boot
    [Documentation]    Check if SSRCSP-9231 caused extended shutdown/reboot and skip the test if it did.
    [Arguments]    ${message}
    Switch to vm    ${HOST}
    ${timeout_log}    Run Command
    ...    journalctl -b -1 --no-pager | grep -F "microvm@gui-vm.service: Failed with result 'timeout'."
    ...    sudo=True    rc_match=skip
    IF    $timeout_log != ''
        Log Error    Gui-vm timeout    gui-vm timed out during the previous boot
        SKIP    Known issue: SSRCSP-9231 (gui-vm timed out during the previous boot) (${message})
    END
