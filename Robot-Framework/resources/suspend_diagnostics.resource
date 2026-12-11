# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Resource            ../resources/ssh_keywords.resource


*** Keywords ***
Start Suspend Diagnostics
    [Documentation]    Record UART before each suspend test, including kernel INFO messages
    IF    $SERIAL_PORT == 'NONE'
        Log    Suspend UART diagnostics skipped: serial port is not configured    console=True
        RETURN
    END
    ${started}    Start Suspend UART Capture    ${OUTPUT_DIR}/outputs/uart/${TEST_NAME}.txt
    IF    not ${started}
        RETURN
    END
    Switch to vm    ${HOST}
    # Save the current console log level to restore it after the test
    ${printk}    Run Command    cat /proc/sys/kernel/printk
    ${console_level}    Evaluate    int($printk.split()[0])
    Set Test Variable    ${suspend_console_level}    ${console_level}
    # Include kernel INFO messages such as PM: suspend entry/exit in the console output
    Run Command    dmesg -n 7    sudo=True
    Switch to vm    ${GUI_VM}    user=${USER_LOGIN}

Stop Suspend Diagnostics
    [Documentation]    Release UART before recovery and restore the previous console log level
    Stop Suspend UART Capture
    ${log_file}    Get Variable Value    ${suspend_uart_log_file}    ${None}
    IF    $log_file is not None
        ${directory}    ${filename}    Split Path    ${log_file}
        Log    <a href="../outputs/uart/${filename}">Suspend UART log</a>    html=True
    END
    Run Keyword And Warn On Failure    Restore Suspend Console Level

Restore Suspend Console Level
    ${console_level}    Get Variable Value    ${suspend_console_level}    ${None}
    IF    $console_level is None
        RETURN
    END
    Switch to vm    ${HOST}    timeout=5
    Run Command    dmesg -n ${console_level}    sudo=True    timeout=5
