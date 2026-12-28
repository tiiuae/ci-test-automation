# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Testing target device booting up.

Library             ../../lib/output_parser.py
Resource            ../../resources/boot_time_keywords.resource
Resource            ../../resources/device_control.resource
Resource            ../../resources/file_keywords.resource
Resource            ../../resources/logging_keywords.resource
Resource            ../../resources/network/ping_keywords.resource
Resource            ../../resources/serial_keywords.resource
Resource            ../../resources/service_keywords.resource
Resource            ../../resources/ssh.resource

Suite Teardown      Teardown

Test Tags           ssh_boot_test


*** Variables ***
${CONNECTION_TYPE}           ssh
${IS_AVAILABLE}              False
${DEVICE_TYPE}               ${EMPTY}
${SAVE_BOOT_LOGS_ON_PASS}    ${True}
${BOOT_PING_TIME}             ${EMPTY}


*** Test Cases ***
Verify booting after restart by power
    [Documentation]    Restart device by power and verify init service is running
    [Tags]             SP-T514  relayboot  orin-agx  orin-agx-64  orin-nx
    ${boot_start_time}    Get Time    epoch
    Reboot Orin
    Start UART Log Capture

    Check If Device Is Up   retry=180s

    IF    ${IS_AVAILABLE} == False
        FAIL    The device did not start
    ELSE
        Log To Console  The device started
    END

    Sleep  30

    IF  "${CONNECTION_TYPE}" == "ssh"
        Switch to vm    ${HOST}
        Save commit hash on target device
        Verify service status   service=init.scope
    ELSE IF  "${CONNECTION_TYPE}" == "serial"
        Verify init.scope status via serial
    END
    Drain Serial Output    save_output=${True}    max_seconds=30    completion_marker=ghaf-host login:
    Save Time To Ping On Target Device    ${boot_start_time}    timeout=30

    [Teardown]   Test Teardown

Verify booting laptop
    [Documentation]    Restart the laptop by power and verify init service is running
    [Tags]             SP-T287  relayboot  lenovo-x1  darter-pro  dell-7330
    Start UART Log Capture
    ${boot_start_time}    Get Time    epoch
    Reboot Laptop      verify_shutdown=False
    IF    "installer" in "${JOB}"
        Check If Device Is Up    retry=500s
    ELSE
        Check If Device Is Up    retry=150s
    END
    IF    ${IS_AVAILABLE} == False
        Log To Console    Turning device on again...
        ${boot_start_time}    Get Time    epoch
        Turn Laptop On
        Check If Device Is Up    retry=150s
    END
    IF    ${IS_AVAILABLE} == False
        FAIL    The device did not start
    ELSE
        Log To Console  The device started
    END
    IF  "${CONNECTION_TYPE}" == "ssh"
        Switch to vm    ${HOST}
        Save commit hash on target device
        Verify service status   service=init.scope
    ELSE IF  "${CONNECTION_TYPE}" == "serial"
        Verify init.scope status via serial
    END
    Drain Serial Output    save_output=${True}    max_seconds=10    completion_marker=ghaf-host login:
    Save Time To Ping On Target Device    ${boot_start_time}    timeout=10

    [Teardown]   Test Teardown

Turn OFF Device
    [Documentation]   Turn off device
    [Tags]            SP-T510  relay-turnoff
    [Setup]     Run Keyword If  "${DEVICE_IP_ADDRESS}" == "NONE"    Get ethernet IP address
    Log To Console    ${\n}Turning device off...
    IF  ${IS_LAPTOP}
        Press Button      ${SWITCH_BOT}-OFF
    ELSE
        Turn Off Power
    END

    Wait For Device Going Offline    hostname=${DEVICE_IP_ADDRESS}    timeout=30s

Turn ON Device
    [Documentation]   Turn on device
    [Tags]            SP-T511  relay-turnon
    Log To Console    ${\n}Turning device on...
    IF  ${IS_LAPTOP}
        Press Button      ${SWITCH_BOT}-ON
    ELSE
        Turn On Power
    END
    Sleep    5
    Check If Device Is Up
    IF    ${IS_AVAILABLE} == False
        FAIL  The device did not start
    ELSE IF  "${CONNECTION_TYPE}" == "serial"
        Log    The device is available only via serial.     level=WARN
    ELSE
        Log To Console  The device started
    END

Run installer
    [Documentation]   Reboot laptop and run installer, will not turn off after test, boot test is required after this
    [Tags]            SP-T509  installer  lenovo-x1  darter-pro
    Reboot Laptop     verify_shutdown=False
    Check If Device Is Up   retry=100s
    IF    ${IS_AVAILABLE} == False
        Log To Console    Turning device on again...
        Turn Laptop On
        Check If Device Is Up   retry=100s
    END
    Run Keyword If    ${IS_AVAILABLE} == False   FAIL    The device did not start

    IF  "${CONNECTION_TYPE}" == "ssh"
        Connect           target=@ghaf-installer
        Run ghaf-installer
    ELSE IF  "${CONNECTION_TYPE}" == "serial"
        FAIL    SSH is not available and running installer via serial is not supported by test.
    END

Wipe installed Ghaf from internal memory
    [Documentation]   Turn on device and wipe internal memory using ghaf-installer
    [Tags]            SP-T513  wiping  lenovo-x1  darter-pro
    Log To Console    ${\n}Turning device on...
    Turn Laptop On
    Check If Device Is Up   retry=60s
    Run Keyword If    ${IS_AVAILABLE} == False   FAIL    The device did not start

    IF  "${CONNECTION_TYPE}" == "ssh"
        Connect           target=@ghaf-installer
        Wipe system with ghaf-installer    ${device}
    ELSE IF  "${CONNECTION_TYPE}" == "serial"
        FAIL    SSH is not available and running installer via serial is not supported by test.
    END

Break the system
    [Documentation]   Wipe boot partition
    [Tags]            SP-T512  break  lenovo-x1  darter-pro
    Check If Device Is Up    retry=5x
    IF    ${IS_AVAILABLE} == False
        Turn Laptop On
        Check If Device Is Up    retry=240s
        IF    ${IS_AVAILABLE} == False
            FAIL    Darter is not available, Wiping is not possible, requires manual maintenance.
        END
    END
    Switch to vm      ${HOST}
    Log               Trying to remove EFI partition   console=True
    ${efi_partition}  Run Command    lsblk -lpno NAME,MOUNTPOINT | awk '$2=="/boot"{print $1}'
    Run Command       mkdir -p /mnt                sudo=True
    Run Command       mount ${efi_partition} /mnt  sudo=True
    Run Command       rm -rf /mnt/EFI              sudo=True
    Run Command       sync                         sudo=True


*** Keywords ***
Test Teardown
    IF  ${IS_AVAILABLE} and ${IS_LAPTOP}
        IF  "${CONNECTION_TYPE}" == "ssh"
            Run Keyword If Test Failed    Run Keyword And Ignore Error    logging_keywords.Save log
        ELSE IF  "${CONNECTION_TYPE}" == "serial"
            Run Keyword If Test Failed    Run Keyword And Ignore Error    serial_keywords.Save log
        END
    END
    IF  "${CONNECTION_TYPE}" == "serial"
        Run Keyword And Ignore Error    Collect Failure Diagnostics Via Serial
    ELSE
        Run Keyword If Test Failed    Run Keyword And Ignore Error    Collect Failure Diagnostics Via Serial
    END
    IF    ${UART_CAPTURE_ACTIVE} and "${CONNECTION_TYPE}" == "ssh" and not ${SAVE_BOOT_LOGS_ON_PASS}
        Run Keyword If Test Passed    OperatingSystem.Remove File    ${UART_CAPTURE_FILE}
    END

Teardown
    Close All Connections
    Delete All Ports
    Set Global Variable    ${UART_CAPTURE_ACTIVE}    ${False}
    Close Relay Board Connection

Run ghaf-installer
    Write             sudo ghaf-installer -e
    ${output} 	      SSHLibrary.Read Until 	]:
    Should Contain 	  ${output}    Device name
    ${device}         Extract Device Hint    ${output}
    Write             ${device}
    ${output}  	      SSHLibrary.Read Until    [y/N]
    Should Contain 	  ${output}    Do you want to continue? [y/N]
    Write             y
    Log To Console    Start installation
    FOR    ${i}    IN RANGE    20
        ${output}     SSHLibrary.Read
        ${found}      Run Keyword And Return Status    Should Contain    ${output}    Installation done. Please remove the installation media and reboot
        Run Keyword If    ${found}    Exit For Loop
        Sleep    5s
    END
    Should Contain    ${output}    Installation done.
    Log To Console    Installation done.

Wipe system with ghaf-installer
    [Arguments]       ${device}
    Write             sudo ghaf-installer -w
    ${output} 	      SSHLibrary.Read Until 	]:
    Should Contain 	  ${output}    Device name
    ${device}         Extract Device Hint    ${output}
    Write             ${device}
    ${output}  	      SSHLibrary.Read Until    [y/N]
    Should Contain 	  ${output}    Do you want to continue? [y/N]
    Write             y
    Log To Console    Start wiping
    FOR    ${i}    IN RANGE    20
        ${output}     SSHLibrary.Read
        ${found}      Run Keyword And Return Status    Should Contain    ${output}    Wipe done.
        Run Keyword If    ${found}    Exit For Loop
        Sleep    5s
    END
    Write             echo $?
    ${raw}            Read Until Prompt
    ${rc}             Evaluate    [s for s in """${raw}""".splitlines() if s.strip().isdigit()][-1]
    Should Be Equal As Integers    ${rc}   0    Wiping was not successful

Save commit hash on target device
    ${commit_path}    Set Variable    /persist/build_commit
    ${job_path}       Set Variable    /persist/job
    ${file_found}     Run Keyword And Return Status    Check file exists    ${commit_path}    sudo=True
    ${flashed_bool}   Convert To Boolean    ${FLASHED}
    IF  ${file_found}
        ${saved_commit}    Get File Content Or Default        /persist/build_commit
        ${saved_job}       Get File Content Or Default        /persist/job
        Log    Ghaf commit hash entry found on the target device: ${saved_commit}    console=True
        Log    Job entry found on the target device: ${saved_job}                    console=True
        IF  ${flashed_bool}
            FAIL    Expected fresh installation but found existing ${commit_path}\nProbably something has gone wrong in flashing or installing.
        END
        RETURN
    END
    IF  ${flashed_bool}
        Create text file    ${COMMIT_HASH}    ${commit_path}    sudo=True
        Create text file    ${JOB}    ${job_path}    sudo=True
    END
