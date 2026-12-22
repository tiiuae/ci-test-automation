# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Testing launching files

Resource            ../../resources/app_keywords.resource
Resource            ../../resources/common_keywords.resource
Resource            ../../resources/file_keywords.resource
Resource            ../../resources/ssh_keywords.resource

Test Tags           files  bat  lenovo-x1  darter-pro


*** Variables ***
${OUTPUT_FILE}   /tmp/out.log


*** Test Cases ***
Open PDF from chrome-vm
    [Documentation]    Open PDF file from ${CHROME_VM} and check that ${Ghaf Isolated Document Viewer}[display_name] started
    [Tags]             SP-T383  pre-merge
    Open PDF from app-vm    ${CHROME_VM}

Open PDF from comms-vm
    [Documentation]    Open PDF file from ${COMMS_VM} and check that ${Ghaf Isolated Document Viewer}[display_name] started
    [Tags]             SP-T384
    Open PDF from app-vm    ${COMMS_VM}

Open PDF from business-vm
    [Documentation]    Open PDF file from ${BUSINESS_VM} and check that ${Ghaf Isolated Document Viewer}[display_name] started
    [Tags]             SP-T385
    Open PDF from app-vm    ${BUSINESS_VM}

Open PDF from gui-vm
    [Documentation]    Open PDF file from ${GUI_VM} and check that ${Ghaf Isolated Document Viewer}[display_name] started
    [Tags]             SP-T386
    Open PDF from app-vm    ${GUI_VM}  user=${USER_LOGIN}  sudo=False

Open image with Ghaf Isolated Image Viewer
    [Documentation]    Open PNG image from ${GUI_VM} and check that ${Ghaf Isolated Image Viewer}[display_name] started
    [Tags]             SP-T197  pre-merge
    Switch to vm       ${GUI_VM}  user=${USER_LOGIN}
    Run Command        WAYLAND_DISPLAY=wayland-1 grim ./screenshot.png   timeout=5
    Open file with XDG handler   ./screenshot.png   sudo=False
    Check that App is running in VM    ${Ghaf Isolated Image Viewer}    range=10
    [Teardown]  Run Keywords  Remove the file in VM       ./screenshot.png  ${GUI_VM}   ${USER_LOGIN}   AND
    ...                       Kill app and XDG process    ${Ghaf Isolated Image Viewer}[process_name]

Open video with COSMIC Media Player
    [Documentation]    Record a video in ${GUI_VM} and check that ${Ghaf Isolated Media Player}[display_name] started
    [Tags]             SP-T367
    Switch to vm       ${GUI_VM}  user=${USER_LOGIN}
    ${test_name}       Replace String   ${TEST_NAME}   ${SPACE}   _
    ${video_file}      Set Variable     /home/${USER_LOGIN}/Videos/${test_name}.mkv
    Start screen recording   unit_name=robot-video-file-test-recording   video_file=${video_file}   log_file=/tmp/gpu-screen-recorder-video-file-test.log
    Sleep              3s
    Stop screen recording service   robot-video-file-test-recording
    Check file exists              ${video_file}
    Open file with XDG handler     ${video_file}   sudo=False
    Check that App is running in VM    ${Ghaf Isolated Media Player}   range=10
    [Teardown]  Run Keywords  Switch to vm    ${GUI_VM}  user=${USER_LOGIN}   AND
    ...                       Stop screen recording service   robot-video-file-test-recording   AND
    ...                       Remove the file in VM       ${video_file}  ${GUI_VM}   ${USER_LOGIN}   AND
    ...                       Kill app and XDG process    ${Ghaf Isolated Media Player}[process_name]

Open text file with COSMIC Text Editor
    [Documentation]    Open text file and check that ${COSMIC Text Editor}[display_name] started
    [Tags]             SP-T262  pre-merge
    Switch to vm       ${GUI_VM}  user=${USER_LOGIN}
    Create text file   test    /tmp/test_text.txt
    Open file to gui-vm with XDG handler    /tmp/test_text.txt
    Check that App is running in VM         ${COSMIC Text Editor}   range=10
    [Teardown]  Run Keywords  Remove the file in VM    /tmp/test_text.txt    ${GUI_VM}    ${USER_LOGIN}    AND
    ...                       Kill App in VM    ${COSMIC Text Editor}    log_file=${OUTPUT_FILE}

Open Multiple Images Same Time
    [Documentation]    Open two images concurrently and check both windows in GUI_VM and viewer processes in MEDIA_VM.
    [Tags]    SP-T543
    ${image_1}    ${image_2}    Create Two Images
    Check that App is not running in VM                ${Ghaf Isolated Image Viewer}

    Run Media App And Wait For The Window              ${Ghaf Isolated Image Viewer}    ${image_1}
    Wait Until Keyword Succeeds    3x   2s
    ...   Check Processes Are Running For Media App    ${Ghaf Isolated Image Viewer}    ${image_1}

    Run Media App And Wait For The Window              ${Ghaf Isolated Image Viewer}    ${image_2}
    Wait Until Keyword Succeeds    3x   2s
    ...   Check Processes Are Running For Media App    ${Ghaf Isolated Image Viewer}    ${image_1}     ${image_2}

    Check Windows Are Still Opened      app=${Ghaf Isolated Image Viewer}   count=2
    [Teardown]    Kill app and XDG process    ${Ghaf Isolated Image Viewer}[process_name]

Open Multiple Videos Same Time
    [Documentation]    Open two videos concurrently and check both windows in GUI_VM and viewer processes in MEDIA_VM.
    [Tags]    SP-T545
    ${video_1}    ${video_2}    Create Two Videos
    Check that App is not running in VM                ${Ghaf Isolated Media Player}

    Run Media App And Wait For The Window              ${Ghaf Isolated Media Player}    ${video_1}
    Wait Until Keyword Succeeds    3x   2s
    ...   Check Processes Are Running For Media App    ${Ghaf Isolated Media Player}    ${video_1}

    Run Media App And Wait For The Window              ${Ghaf Isolated Media Player}    ${video_2}
    Wait Until Keyword Succeeds    3x   2s
    ...   Check Processes Are Running For Media App    ${Ghaf Isolated Media Player}    ${video_1}    ${video_2}

    Check Windows Are Still Opened      app=${Ghaf Isolated Media Player}   count=2
    [Teardown]    Multiple Videos Teardown


*** Keywords ***
Check Windows Are Still Opened
    [Arguments]    ${app}    ${count}
    ${toplevels}           Get GUI VM toplevels
    ${actual_count}        Get Count   ${toplevels}    ${app}[app_id]
    Should be equal as integers     ${count}    ${actual_count}    msg=${app}[display_name] should have ${count} windows opened, but has ${actual_count}

Multiple Videos Teardown
    Kill app and XDG process    ${Ghaf Isolated Media Player}[process_name]
    Stop screen recording service   robot-video-file-test-recording

Create Two Images
    Take a screenshot
    ${directory}    ${filename}    OperatingSystem.Split Path    ${SCREENSHOT_GHAF}

    ${first_image}     Set variable    ${SCREENSHOT_GHAF}
    ${second_image}    Set variable    ${directory}/open_multiple_images_same_time.jpg

    Copy file            ${SCREENSHOT_GHAF}    ${second_image}
    RETURN    ${first_image}    ${second_image}

Create Two Videos
    [Arguments]    ${video_1}=/home/${USER_LOGIN}/Videos/video_1.mkv   ${video_2}=/home/${USER_LOGIN}/Videos/video_2.mkv
    Switch to vm       ${GUI_VM}  user=${USER_LOGIN}
    Start screen recording   unit_name=robot-video-file-test-recording   video_file=${video_1}   log_file=/tmp/gpu-screen-recorder-video-file-test.log
    Sleep              3s
    Stop screen recording service   robot-video-file-test-recording
    Check file exists              ${video_1}
    Copy file        ${video_1}    ${video_2}

    RETURN    ${video_1}    ${video_2}

Run Media App And Wait For The Window
    [Arguments]    ${app}   ${file}
    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}
    ${toplevels_before}    Get GUI VM toplevels
    Open file with XDG handler   ${file}   sudo=False
    Wait for app window     ${app}    ${toplevels_before}

Check Processes Are Running For Media App
    [Arguments]     ${app}    @{files_paths}
    Switch to vm    ${MEDIA_VM}
    ${viewer_processes}     Run Command    pgrep -f "${app}[process_name]" -a

    FOR    ${filepath}    IN    @{files_paths}
        ${_}    ${filename}    OperatingSystem.Split Path    ${filepath}
        Should Contain    ${viewer_processes}    ${filename}   msg=No viewer processes for ${filename}
    END

Remove the file in VM
    [Arguments]        ${file_name}    ${vm}   ${user}=ghaf
    Switch to vm       ${vm}   user=${user}
    Remove file        ${file_name}

Kill app and XDG process
    [Arguments]        ${app}
    Switch to vm           ${MEDIA_VM}
    Log                    Killing ${app} and xdg-open process in ${MEDIA_VM}    console=true
    Kill process by name   ${app}|xdg-open   sudo=True   require_exists=False

Open PDF from app-vm
    [Arguments]       ${vm}   ${user}=ghaf   ${sudo}=True
    Switch to vm                 ${vm}   user=${user}
    Put File                     ../test-files/test_pdf.pdf   /tmp/test_pdf_${vm}.pdf
    Open file with XDG handler   /tmp/test_pdf_${vm}.pdf   sudo=${sudo}
    Check that App is running in VM    ${Ghaf Isolated Document Viewer}   range=10
    [Teardown]    Run Keywords   Remove the file in VM        /tmp/test_pdf_${vm}.pdf   ${vm}  ${user}
    ...                    AND   Kill app and XDG process     ${Ghaf Isolated Document Viewer}[process_name]

Open file with XDG handler
    [Arguments]      ${file}  ${sudo}=True
    Log To Console   Trying to open ${file}
    Run Command      WAYLAND_DISPLAY=wayland-1 xdg-open ${file}   sudo=${sudo}

Open file to gui-vm with XDG handler
    [Arguments]      ${text_file}
    Log To Console   Trying to open ${text_file}
    Run Command      WAYLAND_DISPLAY=wayland-1 nohup sh -c 'xdg-open ${text_file}' > ${OUTPUT_FILE} 2>&1 &
