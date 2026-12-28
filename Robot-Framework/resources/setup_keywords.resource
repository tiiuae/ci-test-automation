# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Library             SSHLibrary
Resource            ../resources/common_keywords.resource
Resource            ../resources/device_control.resource
Resource            ../resources/file_keywords.resource
Resource            ../resources/gui.resource
Resource            ../resources/ssh.resource


*** Variables ***
${CONNECTION_TYPE}           ssh
${ROBOT_SUDOERS_BOOT_ID}     ${EMPTY}


*** Keywords ***
Prepare Test Environment
    [Timeout]     5 minutes
    Check If Device Is Available
    ${timestamp}          Run Command    date '+%Y-%m-%d %H:%M:%S'
    Set Suite Variable    ${SUITE_START_TIME}   ${timestamp}

    Log versions and device unique data
    IF  ${IS_LAPTOP}
        Verify boot from expected device
        Create user
        Save login and logout icons
        Login to laptop
    ELSE
        Ensure Robot sudoers is installed in all VMs
    END

Verify boot from expected device
    [Setup]   Switch to vm    ${HOST}
    IF  '${JOB}' == '${DEVICE_TYPE}'
        # Avoid blocking custom local test runs
        RETURN
    END
    Log To Console    Verifying boot from expected device...
    ${expect_internal_boot}    Run Keyword And Return Status    Should Contain    ${JOB}    installer
    IF  ${expect_internal_boot}
        Check that System And Boot Disk Match    nvme0n1
    ELSE
        Check that System And Boot Disk Match    sda
    END

Check that System And Boot Disk Match
    [Documentation]    Check that /boot and / are backed by the same physical disk and match the expected disk.
    [Arguments]        ${expected_disk}
    ${boot_disk}       Get Backing Disk For Mountpoint    /boot
    ${root_disk}       Get Backing Disk For Mountpoint    /
    Should Be Equal    ${boot_disk}       ${expected_disk}    Laptop booted from ${boot_disk}, expected ${expected_disk}
    Should Be Equal    ${root_disk}       ${boot_disk}        / is mounted from ${root_disk}, expected ${boot_disk}
    Log                Correct boot device verified: ${expected_disk}    console=True

Clean Up Test Environment
    [Timeout]     5 minutes
    IF    ${IS_AVAILABLE} == True and "${CONNECTION_TYPE}" == "ssh"
        IF   "${SUITE STATUS}" != "PASS"    Save host journalctl
        IF   ${IS_LAPTOP}                   Log out from laptop
    END
    Close All Connections

Save host journalctl
    [Setup]        Switch to vm   ${HOST}
    Run Command    journalctl --since "${SUITE_START_TIME}" > /tmp/jrnl.txt
    Run Command    ls -lh /tmp/jrnl.txt
    # Copy journal log file to Robot outputs
    SSHLibrary.Get file  /tmp/jrnl.txt   ${OUTPUT_DIR}/journal_${SUITE_NAME}.txt
    OperatingSystem.File Should Exist    ${OUTPUT_DIR}/journal_${SUITE_NAME}.txt
    [Teardown]         Reboot Orin if ssh connection dropped    Save host journalctl

Log versions and device unique data
    [Setup]             Switch to vm    ${HOST}
    ${ghaf_commit}      Get File Content Or Default        /persist/build_commit
    ${build_job}        Get File Content Or Default        /persist/job

    Log                 ---- Versions ----                 console=True
    Log                 Ghaf build commit file on the device: ${ghaf_commit}  console=True
    Log                 Test run commit variable: ${COMMIT_HASH}  console=True
    ${ghaf_version}     Run Command   ghaf-version
    Log                 Ghaf version: ${ghaf_version}      console=True
    ${nixos_version}    Run Command   nixos-version
    Log                 Nixos version: ${nixos_version}    console=True
    Log                 NetVM hostname: ${NETVM_NAME}      console=True
    Get Actual Device ID
    # Save the Robot Framework version
    ${robot_version}    Run   robot --version
    Log                 Robot version of the tests: ${robot_version}   console=True
    Log                 Device: ${DEVICE}                  console=True
    Log                 Device type: ${DEVICE_TYPE}        console=True
    Log                 Job file on device: ${build_job}   console=True
    Log                 Test run job variable: ${JOB}      console=True
    Log                 --------                           console=True

Create user
    [Documentation]      Check if ${USER_LOGIN} already exists and if not create it
    [Setup]              Switch to vm    ${GUI_VM}
    TRY
        Run Command      id -u ${USER_LOGIN}
    EXCEPT   *no such user*   type=GLOB
        Provision user confidentially
        Run Command      id -u ${USER_LOGIN}
    ELSE
        Log              User ${USER_LOGIN} already exists   console=True
    END

Provision user confidentially
    [Documentation]        Run user-provision with its password entered through hidden terminal input.
    [Setup]                Switch to vm    ${GUI_VM}
    ${previous_log_level}   Set Variable   ${LOG_LEVEL}
    TRY
        Elevate to superuser
        Log                    Creating user ${USER_LOGIN}    console=True
        ${provision_command}   Set Variable   printf '%s' "$CONFIDENTIAL_INPUT" | user-provision --non-interactive --username '${USER_LOGIN}' --realname '${USER_LOGIN}'
        ${previous_log_level}  Set Log Level   NONE
        ${provision_output}    Run Command With Confidential Input    ${USER_PASSWORD}    ${provision_command}    ready_prompt=root@
        Should Contain         ${provision_output}   User creation completed    msg=User creation was not completed    values=False
        Log                    Created user ${USER_LOGIN}     console=True
        Run Keyword And Ignore Error    Save Recovery Key    ${provision_output}
    EXCEPT
        FAIL    Failed to create user; details hidden to protect credentials.
    FINALLY
        Run Keyword And Ignore Error   SSHLibrary.Write       exit
        Run Keyword And Ignore Error   SSHLibrary.Read Until  ${LOGIN}@
        Set Log Level    ${previous_log_level}
    END
    Run Command      systemctl stop user-provision-interactive.service   sudo=True

Save Recovery Key
    [Documentation]    Extract the recovery key and save it in persistent storage.
    [Arguments]        ${provision_output}
    ${recovery_key}    Get Regexp Matches    ${provision_output}    [a-z-]{71}
    Should Not Be Empty    ${recovery_key}    Recovery key was not found in user-provision output
    ${key_command}    Catenate    SEPARATOR=${SPACE}
    ...    install -o root -g root -m 0600 /dev/null /etc/common/recovery-key
    ...    && printf '%s' "$CONFIDENTIAL_INPUT" > /etc/common/recovery-key
    Run Command With Confidential Input    ${recovery_key}[0]    ${key_command}    ready_prompt=root@

Get icon
    [Documentation]    Copy an icon file to the test agent machine, then crop, resize and convert it to png.
    [Arguments]        ${path}   ${icon_name}   ${crop}=0   ${background}=none   ${resize}=none   ${output_filename}=icon.png
    SSHLibrary.Get File  ${path}/${icon_name}   ${ICONS_DIR}/icon.svg
    Convert app icon  ${crop}   ${background}   ${resize}   input_file=${ICONS_DIR}/icon.svg  output_file=${ICONS_DIR}/${output_filename}

Save login and logout icons
    [Documentation]         Save the icons that are used in login and logout
    ...                     Save path to icons
    [Setup]                 Switch to vm    ${GUI_VM}  user=${USER_LOGIN}
    Log To Console          Saving login and logout icons
    ${icons}                Run Command   find $(echo $XDG_DATA_DIRS | tr ':' ' ') -type d -name "icons" 2>/dev/null   rc_match=skip
    Get icon                ${icons}/hicolor/scalable/apps  com.system76.CosmicAppLibrary.svg  crop=0  background=black  output_filename=launcher.png
    Get icon                ${icons}/Cosmic/scalable/actions  system-lock-screen-symbolic.svg  background=black  output_filename=lock.png

Save gui icons and icon path
    [Documentation]         Save the icons that are used in GUI tests
    Log To Console          Saving GUI test icons
    ${icons}                Run Command   find $(echo $XDG_DATA_DIRS | tr ':' ' ') -type d -name "icons" 2>/dev/null   rc_match=skip
    # Window controls
    Get icon                ${icons}/Cosmic/scalable/actions  window-close-symbolic.svg  crop=0  background=white  output_filename=window-close.png
    Negate app icon         ${ICONS_DIR}/window-close.png  ${ICONS_DIR}/window-close-neg.png
    OperatingSystem.Copy File    ../test-files/ghaf-next.png    ${ICONS_DIR}/
    OperatingSystem.Copy File    ../test-files/gala_signin_arrow.png    ${ICONS_DIR}/
    OperatingSystem.Copy File    ../test-files/osk-toggle-off.png    ${ICONS_DIR}/
    OperatingSystem.Copy File    ../test-files/osk-shift.png    ${ICONS_DIR}/
    Get icon                ${icons}/Cosmic/scalable/actions    edit-clear-symbolic.svg    background=white    resize=20x20    output_filename=osk-backspace.png
    Negate app icon         ${ICONS_DIR}/osk-backspace.png    ${ICONS_DIR}/osk-backspace.png
    # Desktop
    Get icon                ${icons}/Cosmic/scalable/actions  system-search-symbolic.svg  crop=0  background=white  output_filename=search.png
    Negate app icon         ${ICONS_DIR}/search.png  ${ICONS_DIR}/search-neg.png
    Get icon                ${icons}/Cosmic/scalable/actions  system-shutdown-symbolic.svg  crop=0  background=black  output_filename=power.png
    Get icon                ${icons}/Cosmic/scalable/actions  system-suspend-symbolic.svg  crop=0  background=white  output_filename=suspend.png
    Negate app icon         ${ICONS_DIR}/suspend.png  ${ICONS_DIR}/suspend-neg.png
    # App icons
    Get icon                ${icons}/Cosmic/scalable/actions    view-more-symbolic.svg   background=black   output_filename=wifi-view-more.png
    Get icon                ${icons}/hicolor/scalable/apps  Zoom.svg  crop=0  background=black  resize=48x48  output_filename=${Zoom}[icon]
    Get icon                ${icons}/hicolor/48x48/apps  com.system76.CosmicSettings.svg  background=black  output_filename=${COSMIC Settings}[icon]
    Switch to vm            ${Trusted Browser}[VM]
    ${open_normal_path}     Search nix store    open-normal
    Get icon                ${open_normal_path}    ghaf-logo-512px.png  crop=0  background=black  resize=16x16  output_filename=open-normal-browser.png
    [Teardown]              Switch to vm    ${GUI_VM}    user=${USER_LOGIN}

Login to laptop
    [Documentation]   Log in to the laptop
    Ensure Robot sudoers is installed in all VMs
    Start ydotoold
    Switch to vm   ${GUI_VM}  user=${USER_LOGIN}
    Log in, unlock and verify

Log out from laptop
    [Documentation]   Log out from the laptop
    Start ydotoold
    Switch to vm    ${GUI_VM}  user=${USER_LOGIN}
    Log out and verify
    Stop ydotoold

Is first graphical login
    [Documentation]   Returns True if there has only been one graphical login and False if there has been more than one
    ${result}   Run Command    journalctl --user -u graphical-session.target | grep "Reached target Current graphical user session"
    ${lines}    Count lines    ${result}
    IF  ${lines} <= 1   RETURN   True
    RETURN      False

Ensure Robot sudoers is installed in all VMs
    [Arguments]     ${skip_boot_check}=False
    Switch to vm    ${HOST}
    ${current_boot_id}    Run Command    cat /proc/sys/kernel/random/boot_id
    IF    '${ROBOT_SUDOERS_BOOT_ID}' == '${current_boot_id}' and not ${skip_boot_check}
        Log    Robot sudoers already installed in this boot, skipping    console=True
        RETURN
    END

    @{vm_list_with_host}    Get VM list    with_host=True
    ${robot_sudoers_install_script_remote}   Set Variable   /tmp/install_robot_sudoers.sh
    ${skipped_vms}    Create List

    # Start an installation in all reachable VMs and on host.
    FOR    ${vm}    IN    @{vm_list_with_host}
        TRY
            Switch to vm    ${vm}
        EXCEPT    AS    ${switch_error}
            Log               Skipping sudoers install in ${vm}: ${switch_error}   console=True
            Append To List    ${skipped_vms}    ${vm}
            CONTINUE
        END
        Log            Starting sudoers install in ${vm}    console=True
        Put File       ../test-files/install_robot_sudoers.sh    ${robot_sudoers_install_script_remote}
        Run Command    chmod 755 ${robot_sudoers_install_script_remote}
        Start Command  ${robot_sudoers_install_script_remote}    sudo=True    sudo_password=${PASSWORD}
    END
    FOR    ${vm}    IN    @{skipped_vms}
        Log Error    Sudoers installation failed    Sudoers not installed to ${vm}
    END
    # Check that installation has finished everywhere
    FOR    ${vm}    IN    @{vm_list_with_host}
        IF    $vm in $skipped_vms
            Log          Skipping sudoers install verification in ${vm} because install was skipped   console=True
            CONTINUE
        END
        Switch to vm    ${vm}
        ${install_out}    Read Command Output
        Should Contain    ${install_out}    __ROBOT_SUDOERS_INSTALL_DONE__    Sudoers install failed in ${vm}, output: ${install_out}
        Log               Sudoers install completed in ${vm}    console=True
    END
    Set Global Variable    ${ROBOT_SUDOERS_BOOT_ID}    ${current_boot_id}
