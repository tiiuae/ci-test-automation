# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       Keywords for GUI screenshots and visual detection.

Library             ../../lib/GuiTesting.py
Library             DateTime
Resource            ../common_keywords.resource
Resource            ../ssh/command_keywords.resource


*** Variables ***
${GUI_OUTPUT_DIR}    ${OUTPUT_DIR}/outputs/gui
${ICONS_DIR}         ${OUTPUT_DIR}/outputs/icons
${SCREENSHOT_GHAF}   /home/${USER_LOGIN}/test-images/screenshot.jpeg
${SCREENSHOT_LOCAL}  ${GUI_OUTPUT_DIR}/screenshot.jpeg


*** Keywords ***
Take Remote Screenshot And Download
    [Arguments]    ${from}=${SCREENSHOT_GHAF}     ${to}=${SCREENSHOT_LOCAL}
    Run Command             mkdir -p test-images
    ${_}  ${screenshot}     Take a screenshot
    SSHLibrary.Get File     ${from}  ${to}
    RETURN    ${to}

Verify Text Is On The Screen
    [Arguments]    ${text}    ${expected}=${True}    ${scale}=1     ${precision_percent}=100    ${config}=${EMPTY}
    ${screenshot_path}      Take Remote Screenshot And Download
    Log                     Checking for text "${text}", expected: ${expected}    console=True
    ${is_visible}  ${_}     Is Text On The Screen   ${screenshot_path}   ${text}   scale=${scale}
    ...                     precision=${precision_percent}    config=${config}
    Should Be Equal         ${is_visible}    ${expected}
    ...                     msg=Text '${text}' is on the screen: ${is_visible}, expected: ${expected}

Verify Image On The Screen
    [Arguments]    ${image}    ${expected}=${True}    ${confidence}=0.99
    ${screenshot_path}      Take Remote Screenshot And Download
    Log                     Checking for image "${image}", expected: ${expected}   console=True
    ${is_visible}           Is Image On The Screen   ${screenshot_path}   ${ICONS_DIR}/${image}   ${confidence}
    Should Be Equal         ${is_visible}    ${expected}
    ...                     msg=Image '${image}' is on the screen: ${is_visible}, expected: ${expected}

Locate on screen
    [Documentation]    Take a screenshot. Locate given image or text on the screenshot.
    ...                Return center coordinates of the item in mouse coordinate system.
    [Arguments]        ${type}  ${searched_item}  ${confidence}=0.99   ${iterations}=10
    ...                ${expected_result}=PASS  ${debug_screenshot}=True   ${timeout}=120   ${scale}=1
    ...                ${precision_percent}=100    ${config}=${EMPTY}
    [Timeout]          ${timeout} seconds
    ${coordinates}         Set Variable  ${EMPTY}
    ${locate_status}       Set Variable  FAIL
    Run Command            mkdir -p test-images
    Log To Console         Taking a screenshot to locate ${type} ${searched_item}   no_newline=True
    FOR   ${i}   IN RANGE   1   ${iterations}+1
        ${screenshot_status}  ${result}     Take a screenshot
        Log To Console        ${SPACE}${i}   no_newline=True
        IF  '${screenshot_status}' == 'PASS'
            SSHLibrary.Get File  ${SCREENSHOT_GHAF}  ${SCREENSHOT_LOCAL}
            IF  $type=="image"
                ${locate_status}    ${coordinates}  Run Keyword And Ignore Error  Locate image  ${SCREENSHOT_LOCAL}  ${ICONS_DIR}/${searched_item}   ${confidence}
            ELSE IF  $type=="text"
                ${locate_status}    ${coordinates}  Run Keyword And Ignore Error  Locate text
                ...    ${SCREENSHOT_LOCAL}  ${searched_item}   scale=${scale}
                ...    precision=${precision_percent}    config=${config}
            ELSE
                FAIL    Wrong type ${type} given for image recognition
            END
            IF    $locate_status=='PASS'   BREAK
        ELSE
            ${error}     Get Regexp Matches   ${result}   (?s)Error:\s*(.+)$
            ${log_msg}   Set Variable If   ${error}   ${error}[0]   ${result}
            Log     Screenshot failed: ${log_msg}   console=True
            Sleep   0.5
        END
    END
    Log To Console    ${EMPTY}
    IF  ${debug_screenshot} and ($locate_status != $expected_result)
        Log    Image recognition status ${locate_status} but expected_result=${expected_result}    console=True
        Timestamp last screenshot
    END
    IF  $locate_status=='PASS'
        Log   Found, coordinates: ${coordinates}  console=True
        ${mouse_x}  Get From Dictionary   ${coordinates}  x
        ${mouse_y}  Get From Dictionary   ${coordinates}  y
        RETURN  ${mouse_x}  ${mouse_y}
    ELSE
        Log    Could not find ${type} ${searched_item} after ${iterations} attempts   console=True
        FAIL   Could not find ${type} ${searched_item} after ${iterations} attempts
    END

Take a screenshot
    ${screenshot_status}  ${result}   Run Keyword And Ignore Error  Run Command  WAYLAND_DISPLAY=wayland-1 grim -t jpeg -q 100 ${SCREENSHOT_GHAF}   timeout=5
    RETURN   ${screenshot_status}  ${result}

Locate Item And Verify Coordinates
    [Arguments]    ${expected_x}   ${expected_y}   ${searched_type}   ${searched_item}   ${tolerance}   ${confidence}=0.99
    ${actual_x}   ${actual_y}    Locate on screen   ${searched_type}   ${searched_item}   ${confidence}   10   timeout=120   scale=2
    ${x_in_range}    Evaluate    abs(${actual_x} - ${expected_x}) <= ${tolerance}
    ${y_in_range}    Evaluate    abs(${actual_y} - ${expected_y}) <= ${tolerance}
    IF    not ${x_in_range} or not ${y_in_range}
        FAIL    Item '${searched_item}' is in unexpected location: expected around (${expected_x}, ${expected_y}), got (${actual_x}, ${actual_y}).
    END

Verify Text In Cropped Region
    [Documentation]    Capture and crop a region around the expected point, then verify its text.
    [Arguments]        ${text}   ${expected_x}   ${expected_y}   ${tolerance}   ${config}=--psm 7
    Log    Searching for ${text} in ${expected_x}x ${expected_y}y with tolerance of ${tolerance}   console=True
    ${image_identity}       Set Variable   ${text}-${expected_x}x-${expected_y}y
    ${before_screenshot}    Set Variable   ${GUI_OUTPUT_DIR}/before-crop-${image_identity}.jpeg
    ${cropped_screenshot}   Set Variable   ${GUI_OUTPUT_DIR}/cropped-${image_identity}.jpeg
    Take Remote Screenshot And Download    to=${before_screenshot}
    Crop Image Around Coordinates   ${before_screenshot}   ${cropped_screenshot}  ${expected_x}   ${expected_y}   ${tolerance}
    ${is_visible}  ${_}    Is Text On The Screen    ${cropped_screenshot}    ${text}    config=${config}
    Should Be True    ${is_visible}    msg=Text '${text}' is not in the expected screen region
    Log    Found ${text} in expected screen region   console=True
    OperatingSystem.Remove Files    ${before_screenshot}    ${cropped_screenshot}

Timestamp last screenshot
    ${current_time}  DateTime.Get Current Date  result_format=%Y%m%d_%H%M%S
    Log              Saving debug screenshot screenshot_${current_time}.jpeg   console=True
    Run Process      cp  ${SCREENSHOT_LOCAL}  ${GUI_OUTPUT_DIR}/screenshot_${current_time}.jpeg

Capture Action Changes
    [Documentation]    Return the cropped screenshot path and the wrapped keyword's return value.
    ...    Forward positional and named arguments to the wrapped keyword.
    ...    Use before_screenshot as the initial image if provided and register it for cleanup.
    [Arguments]    ${action}    @{args}    ${before_screenshot}=${None}    &{kwargs}
    ${suffix}     Get current timestamp

    ${before}     Set Variable    ${before_screenshot}
    IF    not $before
        ${before}     Take Remote Screenshot And Download
        ...    to=${GUI_OUTPUT_DIR}/before_${suffix}.jpeg
    END

    ${result}     Run Keyword    ${action}    @{args}    &{kwargs}

    ${cropped}    Capture Changes Since Screenshot    ${before}    ${suffix}
    RETURN    ${cropped}    ${result}

Capture Changes Since Screenshot
    [Arguments]    ${screenshot_before}    ${suffix}
    Add To The Screenshot List    ${screenshot_before}

    ${after}     Take Remote Screenshot And Download
    ...    to=${GUI_OUTPUT_DIR}/after_${suffix}.jpeg
    Add To The Screenshot List    ${after}

    ${cropped}     Get Diff Images    ${screenshot_before}    ${after}
    Add To The Screenshot List    ${cropped}

    RETURN    ${cropped}

Add To The Screenshot List
    [Arguments]    ${screenshot}
    ${screenshots}     Get Variable Value    ${CAPTURED_SCREENSHOTS}    ${None}
    IF    $screenshots is None
        ${screenshots}     Create List
        Set Test Variable    ${CAPTURED_SCREENSHOTS}    ${screenshots}
    END
    Append To List    ${screenshots}    ${screenshot}

Remove Captured Screenshots
    [Documentation]    Remove only the local screenshots registered by the current test.
    ${screenshots}     Get Variable Value    ${CAPTURED_SCREENSHOTS}    ${None}
    IF    $screenshots
        OperatingSystem.Remove Files    @{screenshots}
        Set Test Variable    ${CAPTURED_SCREENSHOTS}    ${None}
    END
