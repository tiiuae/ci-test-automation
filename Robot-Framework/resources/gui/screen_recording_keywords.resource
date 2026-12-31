# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Keywords for recording the GUI screen.

Resource            ../file_keywords.resource
Resource            ../ssh/command_keywords.resource
Resource            screenshot_keywords.resource
Resource            ydotool_keywords.resource


*** Keywords ***
Start screen recording
    [Arguments]      ${unit_name}=robot-screen-recording   ${video_file}=${EMPTY}   ${log_file}=/tmp/gpu-screen-recorder.log
    [Timeout]        2 minutes
    [Setup]          Stop screen recording service   ${unit_name}
    Log To Console   Starting screen recording
    Set Test Variable   ${LOG_FILE}     ${log_file}
    IF   '${video_file}' == '${EMPTY}'
        ${test_name}     Replace String   ${TEST_NAME}   ${SPACE}   _
        ${video_file}    Set Variable     /home/${USER_LOGIN}/Videos/${test_name}.mkv
    END
    TRY
        Start portal screen recording   ${unit_name}   ${video_file}   ${log_file}
        FAIL   Fail on purpose
    EXCEPT
        Log Error    Screen recording    Portal recording failed during ${test_name}
        Log          Portal recording failed, trying to record screen directly    console=True
        Stop screen recording service    ${unit_name}
        Run Keyword And Ignore Error    Run Command    cat ${log_file}    rc_match=skip
        Start direct screen recording   ${unit_name}   ${video_file}   ${log_file}
    END
    [Teardown]       Run Keyword If   '${KEYWORD_STATUS}' == 'FAIL'   Run Keywords   Timestamp last screenshot
    ...              AND   Run Command   cat ${log_file}

Start portal screen recording
    [Arguments]    ${unit_name}    ${video_file}    ${log_file}
    Start screen recording service    ${unit_name}    ${video_file}    ${log_file}    portal    -restore-portal-session yes
    TRY
        Wait for screen recording to start    ${video_file}    ${unit_name}
    EXCEPT
        Select a display to record
        Wait for screen recording to start    ${video_file}    ${unit_name}
    END

Start direct screen recording
    [Arguments]    ${unit_name}    ${video_file}    ${log_file}
    Start screen recording service    ${unit_name}    ${video_file}    ${log_file}    eDP-1
    Wait Until Keyword Succeeds    10x    0.5s    Verify Text Is On The Screen    Authentication required
    Confidential password write    ${PASSWORD}
    Wait for screen recording to start    ${video_file}    ${unit_name}

Start screen recording service
    [Arguments]    ${unit_name}    ${video_file}    ${log_file}    ${source}    ${source_options}=${EMPTY}
    Remove file    ${video_file}    rc_match=skip
    Check file doesn't exist    ${video_file}
    ${cmd}     Catenate    SEPARATOR=${SPACE}
    ...    systemd-run --user --collect --no-block --unit=${unit_name}
    ...    --property=PartOf=graphical-session.target --property=KillMode=control-group
    ...    /bin/sh -lc 'WAYLAND_DISPLAY=wayland-1 exec gpu-screen-recorder
    ...    -w ${source} -c mkv -k h264 -ac opus -f 60 -cursor yes ${source_options}
    ...    -cr limited -encoder gpu -q very_high -a device:default_output
    ...    -o ${video_file} </dev/null >${log_file} 2>&1'
    Run Command      ${cmd}

Wait for screen recording to start
    [Arguments]    ${video_file}    ${unit_name}
    Wait Until Keyword Succeeds    10x    0.5s    Run Command    ls -la ${video_file}
    Wait Until Keyword Succeeds    20x    0.5s    Run Command    flock -n "$XDG_RUNTIME_DIR/ghaf-screen-record.lock" true
    Verify service status          range=5   service=${unit_name}   user=True

Select a display to record
    [Documentation]   Try to allow screen capture if recording file was not created
    TRY
        Wait Until Keyword Succeeds    5x    0.5s    Verify Text Is On The Screen    Share your screen
    EXCEPT
        Log   Did not find a window to allow screen capture, probably already allowed   console=True
    ELSE
        Run ydotool command   mousemove --absolute -x 500 -y 300
        Click
        Press Key(s)          ENTER
    END

Stop screen recording
    [Arguments]      ${test_status}   ${test_name}=""
    Log To Console   Stopping screen recording
    Stop screen recording service
    Save screen recording   ${test_status}   ${test_name}
    [Teardown]    Run Keyword If   '${KEYWORD_STATUS}' == 'FAIL' or '${test_status}' == 'FAIL'   Run Command   cat ${LOG_FILE}

Stop screen recording service
    [Arguments]         ${unit_name}=robot-screen-recording
    ${service_state}    Run Command    systemctl --user is-active ${unit_name}.service    rc_match=skip
    IF   '${service_state}' == 'active'
        Log           Screen recorder is ${service_state}, stopping it            console=True
        Run Command   systemctl --user stop ${unit_name}.service                  rc_match=skip
        Verify service status    range=30    service=${unit_name}.service    expected_state=inactive    expected_substate=dead    user=${True}
    END

Save screen recording
    [Arguments]    ${test_status}   ${test_name}
    # Get the name of the last recording
    ${video_file}    Run Command   ls /home/${USER_LOGIN}/Videos -Art | tail -n 1
    # For debugging
    Run Command      ls -la /home/${USER_LOGIN}/Videos

    ${test_name}     Replace String   ${test_name}   ${SPACE}   _
    # Make sure that the last video is from the current test
    IF   $test_name in $video_file
        # Save the video file if the test failed
        IF  $test_status=='FAIL' or $test_status=='SKIP'
            Log To Console        Saving video file
            SSHLibrary.Get File   /home/${USER_LOGIN}/Videos/${video_file}   ${GUI_OUTPUT_DIR}/${video_file}
        END
        Run Command   rm /home/${USER_LOGIN}/Videos/${video_file}
    END
