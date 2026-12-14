# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Launch applications via GUI

Library             Collections
Resource            ../../resources/app_keywords.resource
Resource            ../../resources/gui.resource
Resource            ../../resources/performance_data_processing.resource
Resource            ../../resources/ssh_keywords.resource
Variables           ../../lib/performance_thresholds.py

Suite Teardown      Create App Launch Montage And Move Graphs
Test Setup          GUI App Test Setup
Test Teardown       GUI App Test Teardown   ${TEST_STATUS}   ${TEST_NAME}
Test Template       Launch App And Save Time

Test Tags           gui-app-launch  lenovo-x1  darter-pro


*** Test Cases ***
Start Advanced Network Configuration via GUI
    [Tags]            SP-T463
    ${Advanced Network Configuration}
Start App Store via GUI
    [Tags]            SP-T460
    ${App Store}
Start Calculator via GUI
    [Tags]            SP-T416
    ${Calculator}
Start COSMIC Document Reader via GUI
    [Tags]            SP-T381
    ${COSMIC Document Reader}
Start COSMIC Files via GUI
    [Tags]            SP-T421
    ${COSMIC Files}
Start COSMIC Media Player via GUI
    [Tags]            SP-T442
    ${COSMIC Media Player}
Start COSMIC Settings via GUI
    [Tags]            SP-T430
    ${COSMIC Settings}
    [Teardown]    Start COSMIC Settings via GUI Teardown
Start COSMIC System Monitor via GUI
    [Tags]            SP-T481
    ${COSMIC System Monitor}
Start COSMIC Terminal via GUI
    [Tags]            SP-T432
    ${COSMIC Terminal}
Start COSMIC Text Editor via GUI
    [Tags]            SP-T426
    ${COSMIC Text Editor}
Start COSMIC Viewer via GUI
    [Tags]            SP-T525
    ${COSMIC Viewer}
Start Element via GUI
    [Tags]            SP-T501
    ${Element}    verify_is_killed=${False}
Start Fingerprints via GUI
    [Tags]            SP-T475
    ${Fingerprints}
Start Fortinet VPN via GUI
    [Tags]            SP-T537
    ${Fortinet VPN}
Start Gala via GUI
    [Tags]            SP-T379
    ${Gala}
Start Getting Started via GUI
    [Tags]            SP-T471
    ${Getting Started}
Start Ghaf Control Panel via GUI
    [Tags]            SP-T420
    ${Ghaf Control Panel}
Start Google Chrome via GUI
    [Tags]            SP-T499
    ${Google Chrome}
Start GPU Screen Recorder via GUI
    [Tags]            SP-T439
    ${GPU Screen Recorder}
Start Microsoft 365 via GUI
    [Tags]            SP-T394
    ${Microsoft 365}
Start Outlook via GUI
    [Tags]            SP-T390
    ${Outlook}
Start Slack via GUI
    [Tags]            SP-T398
    ${Slack}
Start Sticky Notes via GUI
    [Tags]            SP-T414
    ${Sticky Notes}
Start Teams via GUI
    [Tags]            SP-T392
    ${Teams}
Start Trusted Browser via GUI
    [Tags]            SP-T396
    ${Trusted Browser}
Start Volume Control via GUI
    [Tags]            SP-T465
    ${Volume Control}
Start VPN via GUI
    [Tags]            SP-T412
    ${VPN}
Start Zoom via GUI
    [Tags]            SP-T425
    ${Zoom}


*** Keywords ***
Launch App And Save Time
    [Arguments]    ${app_key}    ${verify_is_killed}=${True}
    Set Test Documentation   Start ${app_key}[display_name] via GUI and measure launch time
    ${launch_time}     Start app via GUI   ${app_key}   measure_time=True
    Save launch time   ${app_key}    ${launch_time}
    [Teardown]    Close app via GUI    ${app_key}    verify_is_killed=${verify_is_killed}

Create App Launch Montage And Move Graphs
    [Documentation]   Combine all graphs to one image and move the single graphs to their own folder
    Run Process    sh    -c    montage *"Start"*.png -tile 4x -geometry +0+0 app_launch_times.png
    Create Directory    ${OUTPUT_DIR}/outputs/graphs/
    Run Process    sh    -c    mv *"Start"*.png "${OUTPUT_DIR}/outputs/graphs/"

Save launch time
    [Documentation]    Evaluate the device-measured app launch duration.
    ...                Threshold is read from apps.json for non-storeDisk app-specific limits.
    ...                Otherwise performance_thresholds.py is used (storeDisk uses its dedicated value).
    [Arguments]        ${app_key}    ${launch_time}
    IF    "storeDisk" in "${JOB}"
        ${threshold}    Set Variable    ${static_thresholds}[app_launch_time_storedisk]
    ELSE
        # To define separate launch time for one app, add limits for the app in apps.json
        # "app_launch_time_thresholds": {
        #     "lenovo-x1": 6,
        #     "darter-pro": 8.5
        # }
        ${has_app_thresholds}    Run Keyword And Return Status    Dictionary Should Contain Key    ${app_key}    app_launch_time_thresholds
        IF    ${has_app_thresholds}
            ${threshold}    Get App Launch Threshold
            ...    ${app_key}[app_launch_time_thresholds]    ${static_thresholds}[app_launch_time]    ${JOB}    ${DEVICE_TYPE}
        ELSE
            ${threshold}    Set Variable    ${static_thresholds}[app_launch_time]
        END
    END
    &{results}     Create Dictionary
    Set To Dictionary  ${results}    time_to_launch  ${launch_time}
    ${passed}      Save App Launch Time Data   ${TEST NAME}  ${results}  ${threshold}
    Log  <img src="${DEVICE}_${TEST NAME}.png" alt="Launch Time of ${app_key}[process_name]" width="1200">    HTML
    IF    not ${passed}
        FAIL    ${app_key}[display_name] was started in ~${launch_time} sec, expected <=${threshold} sec
    END

Start COSMIC Settings via GUI Teardown
    GUI App Test Teardown   ${TEST_STATUS}   ${TEST_NAME}
    IF  $TEST_STATUS == 'FAIL' and 'storeDisk' in $JOB and 'was started in' in $TEST_MESSAGE
        Log Error   StoreDisk Settings   ${TEST_MESSAGE}
        SKIP        Known Issue: SSRCSP-9414 (${TEST_MESSAGE})
    END
