# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Test WireGuard VPN connections through the GUI

Resource            ../../resources/gui.resource

Test Setup          Prepare WireGuard Test
Test Teardown       Clean Up WireGuard Test

Test Tags           gui-wireguard  lenovo-x1  darter-pro  lab-only


*** Variables ***
${WIREGUARD_CONFIG}          /run/secrets/wireguard-config
${WIREGUARD_TUNNEL}          robot-wg
${WIREGUARD_IMPORT_PATH}     /tmp/${WIREGUARD_TUNNEL}.conf
${WIREGUARD_PROFILE}         /etc/wireguard/configs/${WIREGUARD_TUNNEL}.conf


*** Test Cases ***
Set up Wireguard connection
    [Documentation]    Import the robot-wg config, connect, verify ping, then disconnect and remove the profile
    [Tags]             SP-T259
    # Do not enable --log-level debug: the GUI writes the full config, including the private key, to the log
    Run Command        givc-cli start app --vm chrome-vm wireguard-gui
    Click WireGuard Text     Import Tunnel
    Press Key(s)       LEFTCTRL+L
    Type string        ${WIREGUARD_IMPORT_PATH}    enter_at_end=True
    Click WireGuard Text     Save
    Locate WireGuard Text    Configuration saved to
    Press Key(s)       ENTER
    Toggle WireGuard Tunnel        ${WIREGUARD_TUNNEL}
    Verify WireGuard Connection    10.10.10.1    ${WIREGUARD_TUNNEL}
    Disable WireGuard Tunnel       ${WIREGUARD_TUNNEL}
    Remove WireGuard Config
    Verify WireGuard Profile Is Removed    ${WIREGUARD_PROFILE}


*** Keywords ***
Prepare WireGuard Test
    Switch to vm    ${CHROME_VM}
    Put File        ${WIREGUARD_CONFIG}    ${WIREGUARD_IMPORT_PATH}    mode=0600
    Run Command     chown appuser:users ${WIREGUARD_IMPORT_PATH}    sudo=True
    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
    # In case if some previous GUI test have left recording active (WireGuard displays the private key)
    Stop screen recording service

Click WireGuard Text
    [Arguments]    ${text}
    ${x}    ${y}    Locate WireGuard Text    ${text}
    Run ydotool command    mousemove --absolute -x ${x} -y ${y}
    Click

Toggle WireGuard Tunnel
    [Arguments]    ${tunnel}
    ${x}    ${y}    Locate WireGuard Text    ${tunnel}    profile_list=True
    # Aim at the center of the switch to the left of the tunnel label.
    ${switch_x}    Evaluate    ${x} - 31
    Run ydotool command    mousemove --absolute -x ${switch_x} -y ${y}
    Click

Verify WireGuard Connection
    [Arguments]    ${host}    ${tunnel}
    Switch to vm    ${CHROME_VM}
    Check Network Availability    ${host}    range=30    interface=${tunnel}
    [Teardown]    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}

Disable WireGuard Tunnel
    [Arguments]    ${tunnel}
    Toggle WireGuard Tunnel    ${tunnel}
    Switch to vm    ${CHROME_VM}
    Wait Until Keyword Succeeds    5x    1s    Check that WireGuard Interface is Absent    ${tunnel}
    [Teardown]    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}

Check that WireGuard Interface is Absent
    [Arguments]    ${tunnel}
    Run Command    test ! -e /sys/class/net/${tunnel}

Remove WireGuard Config
    Click WireGuard Text     Remove
    # Wait for Cancel to confirm that the removal dialog has opened
    Locate WireGuard Text    Cancel    config=--psm 11
    Press Key(s)             ENTER

Verify WireGuard Profile Is Removed
    [Arguments]    ${profile}
    Switch to vm    ${CHROME_VM}
    Wait Until Keyword Succeeds    5x    1s    Run Command    test ! -e ${profile}    sudo=True

Locate WireGuard Text
    [Documentation]    Return text coordinates without retaining screenshots or OCR logs that may expose the private key
    ...    With profile_list=True, crop to the left list to exclude the duplicate profile name in the editor
    ...    Remove local and remote screenshots and restore the previous log level even if lookup fails
    [Arguments]    ${text}    ${profile_list}=${False}    ${config}=${EMPTY}
    ${previous_level}    Set Log Level    NONE
    IF    ${profile_list}
        # Use Remove as the crop boundary to exclude the duplicate profile name in the editor
        ${remove_x}    ${_}    Locate on screen    text    Remove    debug_screenshot=False
        ${right}    Evaluate   ${remove_x} * 2
        # Top Panel is cropped so that it does not disturb text recognition
        ${panel_Bottom}    Get Top Panel Bottom    ${SCREENSHOT_LOCAL}    ${ICONS_DIR}
        ${top}    Evaluate    ${panel_Bottom} * 2
        Crop Image    ${SCREENSHOT_LOCAL}    ${SCREENSHOT_LOCAL}    right=${right}    top=${top}
        ${coordinates}    Locate text    ${SCREENSHOT_LOCAL}    ${text}
        ${x}           Get From Dictionary    ${coordinates}    x
        ${offset_y}    Get From Dictionary    ${coordinates}    y
        ${y}    Evaluate    $offset_y + $panel_Bottom
    ELSE
        ${x}    ${y}    Locate on screen    text    ${text}    debug_screenshot=False    config=${config}
    END
    RETURN    ${x}    ${y}
    [Teardown]    Run Keywords    OperatingSystem.Remove File    ${SCREENSHOT_LOCAL}
    ...    AND    Run Command     rm -f ${SCREENSHOT_GHAF}
    ...    AND    Set Log Level   ${previous_level}

Clean Up WireGuard Test
    Switch to vm    ${CHROME_VM}
    ${tunnel_stopped}    Run Keyword And Return Status    Check that WireGuard Interface is Absent    ${WIREGUARD_TUNNEL}
    IF    not ${tunnel_stopped}
        Run Command    wg-quick down ${WIREGUARD_PROFILE}    sudo=True
    END
    Kill process by name    wireguard-gui    require_exists=False
    Run Command    rm -f ${WIREGUARD_PROFILE}    sudo=True
    Run Command    rm -f ${WIREGUARD_IMPORT_PATH}    sudo=True
    [Teardown]    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
